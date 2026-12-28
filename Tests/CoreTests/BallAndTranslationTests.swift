import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

/// SIMULATED strokes with a known hand path, for tests only.
enum SyntheticStroke {
    /// Racket pointing right with the face towards the net, in scene axes.
    static let forehandBase = Quaternion(columnsX: Vector3(0, -1, 0), y: Vector3(1, 0, 0), z: Vector3(0, 0, 1))
    static let sceneToReference = Quaternion(axis: .unitX, angle: .pi / 2)

    /// Smooth step from 0 to 1 between two times.
    static func ramp(_ t: Double, _ from: Double, _ to: Double) -> Double {
        let x = min(max((t - from) / (to - from), 0), 1)
        return x * x * x * (x * (6 * x - 15) + 10)
    }

    /// Angle around the vertical: still, back, through zero at `hit`, on, and back to still.
    static func turn(_ t: Double, hit: Double) -> Double {
        -1.2 * ramp(t, hit - 0.9, hit - 0.35) + 2.4 * ramp(t, hit - 0.25, hit + 0.25) - 1.2 * ramp(t, hit + 0.5, hit + 1.2)
    }

    static func hand(_ t: Double, hit: Double) -> Vector3 {
        let back = Vector3(0.1, -0.15, 0.25), through = Vector3(-0.35, 0.45, -0.8), home = Vector3(0.25, -0.30, 0.55)
        return back * ramp(t, hit - 0.9, hit - 0.35) + through * ramp(t, hit - 0.25, hit + 0.25)
            + home * ramp(t, hit + 0.5, hit + 1.2)
    }

    /// - Parameters:
    ///   - faceTilt: opens the face upwards, radians.
    ///   - levelError: error in the phone's idea of "down", radians.
    static func samples(duration: Double, hits: [Double], faceTilt: Double = 0.05, levelError: Double = 0,
                        swings: Bool = true) -> [MotionSample] {
        let lever = RacketGeometry().phoneOffset
        func orientation(_ t: Double) -> Quaternion {
            let angle = swings ? hits.reduce(0) { $0 + turn(t, hit: $1) } : 0
            return Quaternion(axis: .unitY, angle: angle) * Quaternion(axis: .unitX, angle: faceTilt) * forehandBase
        }
        func phone(_ t: Double) -> Vector3 {
            (swings ? hits.reduce(Vector3.zero) { $0 + hand(t, hit: $1) } : .zero) + orientation(t).act(Vector3(0, lever, 0))
        }
        let h = 0.001
        return (0...Int(duration * 100)).map { i in
            let t = Double(i) / 100
            let q = orientation(t)
            let change = orientation(t - h).inverse * orientation(t + h)
            let acceleration = (phone(t + h) + phone(t - h) - phone(t) * 2) / (h * h)
            let attitude = Quaternion(axis: .unitX, angle: levelError) * sceneToReference * q
            // A wrong idea of "down" leaves part of gravity in the user acceleration.
            let trueUp = (sceneToReference * q).inverse.act(.unitZ)
            let believedUp = attitude.inverse.act(.unitZ)
            return MotionSample(
                timestamp: 500 + t, attitude: attitude,
                rotationRate: (change.axis ?? .zero) * (change.angle / (2 * h)),
                userAcceleration: q.inverse.act(acceleration) / BallPhysics.gravity + (trueUp - believedUp),
                gravity: -believedUp)
        }
    }

    /// Mapper whose player looks at the net, whatever direction the racket starts in.
    static let mapper = CoordinateMapper(calibration: .assumedAlignment(handedness: .right), geometry: .init())

    static func moments(_ samples: [MotionSample]) -> [(moment: RacketMoment, tracker: TranslationTracker)] {
        var tracker = TranslationTracker()
        var previous: MotionSample?
        return samples.map { sample in
            let lever = mapper.phoneLever(attitude: sample.attitude)
            tracker.process(sample, dt: previous.map { sample.timestamp - $0.timestamp },
                            acceleration: mapper.sceneAcceleration(sample), lever: lever,
                            previousLever: previous.map { mapper.phoneLever(attitude: $0.attitude) } ?? lever)
            previous = sample
            return (mapper.moment(sample, tracker: tracker, home: Court.handHome(.right)), tracker)
        }
    }
}

final class TranslationTests: XCTestCase {
    private func worstError(_ track: [Vector3], from: Double, to: Double, hit: Double) -> Double {
        track.enumerated().filter { (from...to).contains(Double($0.offset) / 100) }
            .map { ($0.element - SyntheticStroke.hand(Double($0.offset) / 100, hit: hit)).magnitude }.max() ?? 0
    }

    func testHandPathFollowsTheStroke() {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2])
        let live = SyntheticStroke.moments(samples).map(\.tracker.displacement)
        XCTAssertLessThan(worstError(live, from: 0, to: 2.4, hit: 2), 0.05)
        let smooth = HandTrack.displacements(samples: samples, maximumGap: 0.25) { _ in SyntheticStroke.mapper }
        XCTAssertLessThan(worstError(smooth, from: 0, to: 3.2, hit: 2), 0.05)
    }

    func testOneDegreeLevelErrorStaysWithinPromisedRange() {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2], levelError: (1.0).radians)
        let live = SyntheticStroke.moments(samples).map(\.tracker.displacement)
        let smooth = HandTrack.displacements(samples: samples, maximumGap: 0.25) { _ in SyntheticStroke.mapper }
        let liveError = worstError(live, from: 0, to: 2.4, hit: 2)
        let smoothError = worstError(smooth, from: 0, to: 3.2, hit: 2)
        print("hand error with 1 degree level error: live \(liveError) m, replay \(smoothError) m")
        XCTAssertLessThan(liveError, 0.4)
        XCTAssertLessThan(smoothError, 0.2)
    }

    func testTurningTheWristDoesNotMoveTheHand() {
        // Only the phone swings around a hand that stays put.
        let samples = SyntheticMotion.samples(duration: 3, startAttitude: SyntheticMotion.upright) { t in
            Vector3(SyntheticMotion.bump(t, at: 1.5, width: 0.15, height: 6), 0, 0)
        }
        let lever = Vector3(0, RacketGeometry().phoneOffset, 0)
        let exact = samples.enumerated().map { i, s -> MotionSample in
            guard i > 0, i < samples.count - 1 else { return s }
            func at(_ k: Int) -> Vector3 { samples[k].attitude.act(lever) }
            let a = (at(i + 1) + at(i - 1) - at(i) * 2) / 1e-4
            return MotionSample(timestamp: s.timestamp, attitude: s.attitude, rotationRate: s.rotationRate,
                                userAcceleration: s.attitude.inverse.act(a) / BallPhysics.gravity, gravity: s.gravity)
        }
        let furthest = SyntheticStroke.moments(exact).map(\.tracker.displacement.magnitude).max() ?? 1
        XCTAssertLessThan(furthest, 0.02)
    }

    func testDriftIsBoundedAndReturnsHome() {
        // Constant error without a still moment for a long time, then rest.
        let samples = SyntheticMotion.samples(duration: 23, accelerationRadius: 0) { t in
            t > 1 && t < 20 ? Vector3(0, 1, 0) : .zero
        }.map {
            MotionSample(timestamp: $0.timestamp, attitude: $0.attitude, rotationRate: $0.rotationRate,
                         userAcceleration: Vector3(0, 0.05, 0), gravity: $0.gravity)
        }
        let track = SyntheticStroke.moments(samples).map(\.tracker)
        XCTAssertLessThanOrEqual(track.map(\.displacement.magnitude).max()!, 1.5)
        XCTAssertFalse(track[1500].isReliable)
        XCTAssertLessThan(track.last!.displacement.magnitude, 0.01)
    }
}

final class BallTests: XCTestCase {
    func testBallWithoutAirWouldFollowAParabola() {
        let a = BallPhysics.acceleration(velocity: .zero, spin: .zero)
        assertClose(a, Vector3(0, -9.80665, 0))
        // Air drag shortens the flight.
        let path = BallPath(position: Vector3(0, 1, 11), velocity: Vector3(0, 5, -25), spin: .zero)
        let vacuumTime = (5 + (25 + 2 * 9.80665 * (1 - BallPhysics.radius)).squareRoot()) / 9.80665
        XCTAssertGreaterThan(path.bounces[0].position.z, 11 - 25 * vacuumTime)
        XCTAssertEqual(path.bounces[0].time, vacuumTime, accuracy: 0.15)
    }

    func testTopspinDipsAndBackspinFloats() {
        func landing(_ spin: Double) -> Double {
            BallPath(position: Vector3(0, 1, 11), velocity: Vector3(0, 5, -25), spin: Vector3(spin, 0, 0)).bounces[0].position.z
        }
        // Travelling to -z, topspin turns around -x.
        XCTAssertGreaterThan(landing(-250), landing(0) + 1)
        XCTAssertLessThan(landing(250), landing(0) - 1)
    }

    func testBounceNeverAddsEnergyAndHeightMatchesRules() {
        // Dropped from 2.54 m a ball must come back to 1.35-1.47 m; allow for the simple model.
        let path = BallPath(position: Vector3(0, 2.54, 5), velocity: .zero, spin: .zero, maximumBounces: 2)
        let first = Int(path.bounces[0].time / BallPath.step)
        XCTAssertEqual(path.points[first...].map(\.y).max()!, 1.40, accuracy: 0.08)
        for spin in [Vector3(300, 0, 0), Vector3(-300, 100, 40), .zero] {
            let v = Vector3(3, -8, -20)
            func energy(_ v: Vector3, _ w: Vector3) -> Double {
                v.dot(v) + BallPhysics.inertiaFactor * BallPhysics.radius * BallPhysics.radius * w.dot(w)
            }
            let after = BallPhysics.bounce(velocity: v, spin: spin, normal: .unitY, restitution: 0.75, friction: 0.6)
            XCTAssertLessThan(energy(after.velocity, after.spin), energy(v, spin))
            XCTAssertGreaterThan(after.velocity.y, 0)
        }
    }

    func testOutcomes() {
        func outcome(_ v: Vector3) -> ShotOutcome { BallPath(position: Vector3(0, 1, 11), velocity: v, spin: .zero).outcome }
        XCTAssertEqual(outcome(Vector3(0, 5, -22)), .good)
        XCTAssertEqual(outcome(Vector3(0, 0, -20)), .net)
        XCTAssertEqual(outcome(Vector3(0, 9, -35)), .long)
        XCTAssertEqual(outcome(Vector3(8, 5, -22)), .wide)
        XCTAssertEqual(outcome(Vector3(0, 2, -4)), .short)
        XCTAssertEqual(outcome(Vector3(0, 3, 10)), .short)
        XCTAssertLessThan(BallPath(position: Vector3(0, 1, 11), velocity: Vector3(0, 0, -20), spin: .zero).netClearance!, 0)
    }

    func testFeedArrivesAtForehandAfterOneBounce() {
        for hand in Handedness.allCases {
            let feed = BallFeed.forehand(hand)
            XCTAssertEqual(feed.contactPoint.x, hand == .right ? 0.75 : -0.75, accuracy: 0.03)
            XCTAssertEqual(feed.contactPoint.y, 0.95, accuracy: 0.08)
            XCTAssertGreaterThan(feed.path.netClearance!, 0.1)
            XCTAssertEqual(feed.path.bounces.filter { $0.time < feed.arrival }.count, 1)
            XCTAssertGreaterThan(feed.arrival, 1.45, "Must leave time for three beeps")
            XCTAssertLessThan(feed.arrival, 2.5)
        }
    }

    func testHitUsesRacketSpeedAndFaceAngle() {
        let still = BallPhysics.hit(ballVelocity: Vector3(0, 0, 10), ballSpin: .zero, racketVelocity: .zero, faceNormal: .unitZ)
        assertClose(still.velocity, Vector3(0, 0, -4), 1e-9)
        let swung = BallPhysics.hit(ballVelocity: Vector3(0, 0, 10), ballSpin: .zero, racketVelocity: Vector3(0, 0, -20), faceNormal: .unitZ)
        assertClose(swung.velocity, Vector3(0, 0, -32), 1e-9)
        // Brushing up gives topspin (around -x for a ball going to -z).
        let brushed = BallPhysics.hit(ballVelocity: Vector3(0, 0, 10), ballSpin: .zero, racketVelocity: Vector3(0, 8, -20), faceNormal: .unitZ)
        XCTAssertLessThan(brushed.spin.x, -50)
        XCTAssertGreaterThan(brushed.velocity.y, 1)
        // Turning the face to the right sends the ball to the right, with either face.
        for side in [1.0, -1.0] {
            let turned = Quaternion(axis: .unitY, angle: -0.1).act(Vector3(0, 0, -side))
            let shot = BallPhysics.hit(ballVelocity: Vector3(0, 0, 10), ballSpin: .zero, racketVelocity: Vector3(0, 0, -20), faceNormal: turned)
            XCTAssertGreaterThan(shot.velocity.x, 1)
        }
    }
}

final class ShotTests: XCTestCase {
    private final class Cues: @unchecked Sendable { var all: [ShotCue] = [] }

    private func run(_ mode: HitMode, _ samples: [MotionSample], pressAt: Double? = nil) -> (LiveSnapshot, [ShotCue], [HeadingReference]) {
        let cues = Cues()
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(),
                                        hitMode: mode, onCue: { cues.all.append($0) })
        pipeline.startRecording()
        // As the app asks: recording starts upright, which sets the direction of the net.
        let q = SyntheticMotion.upright
        pipeline.ingest(MotionSample(timestamp: samples[0].timestamp - 1, attitude: q, rotationRate: .zero,
                                     userAcceleration: .zero, gravity: q.inverse.act(-Vector3.unitZ)))
        for (i, sample) in samples.enumerated() {
            pipeline.ingest(sample)
            if let pressAt, i == Int(pressAt * 100) { pipeline.registerPress() }
        }
        let result = pipeline.snapshot()
        pipeline.stopRecording()
        return (result, cues.all, pipeline.headingReferences)
    }

    /// When the first ball arrives if the player is still from the start.
    private var firstBeat: Double {
        // Still is recognised after 0.25 s and must then last 0.6 s.
        0.85 + BallFeed.rightForehand.arrival
    }

    func testAutomaticHitIsFoundAtTheBeat() throws {
        let (live, cues, _) = run(.automatic, SyntheticStroke.samples(duration: 6, hits: [firstBeat]))
        XCTAssertEqual(live.shots.count, 1)
        let shot = try XCTUnwrap(live.shots.first)
        XCTAssertEqual(try XCTUnwrap(shot.timingOffset), 0, accuracy: 0.06)
        XCTAssertTrue(shot.contact.isReliable)
        print("synthetic forehand: head \(shot.contact.forwardSpeed) m/s, ball \(shot.ballSpeed * 3.6) km/h, \(shot.outcome), landing \(shot.landing as Any), spin \(shot.topspin)")
        guard case .feedStarted(let beats) = cues.first else { return XCTFail("No feed") }
        XCTAssertEqual(beats.count, 3)
        XCTAssertTrue(beats.allSatisfy { $0 >= 0 })
        XCTAssertEqual(cues.prefix(2).last, .hit(shot))
    }

    func testOpeningTheFaceLiftsTheBallOverTheNet() throws {
        func shot(_ tilt: Double) throws -> Shot {
            try XCTUnwrap(run(.automatic, SyntheticStroke.samples(duration: 6, hits: [firstBeat], faceTilt: tilt)).0.shots.first)
        }
        let flat = try shot(0.05), open = try shot(0.45)
        print("open face: \(open.outcome) \(open.ballSpeed * 3.6) km/h clearance \(open.netClearance as Any)")
        XCTAssertEqual(flat.outcome, .net)
        XCTAssertGreaterThan(open.launchAngle, flat.launchAngle)
        XCTAssertEqual(open.outcome, .good)
    }

    func testStandingStillMissesTheBall() {
        let (live, cues, _) = run(.automatic, SyntheticStroke.samples(duration: 4, hits: [], swings: false))
        XCTAssertTrue(live.shots.isEmpty)
        XCTAssertTrue(cues.contains(.missed))
        XCTAssertTrue(live.lastBallMissed)
    }

    func testBallsKeepComing() {
        let (_, cues, _) = run(.automatic, SyntheticStroke.samples(duration: 12, hits: [], swings: false))
        XCTAssertGreaterThanOrEqual(cues.filter { $0 == .missed }.count, 3)
    }

    func testLatePressStillFindsTheHit() throws {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2])
        let onTime = try XCTUnwrap(run(.volumeButton, samples, pressAt: 2.0).0.shots.first)
        let late = try XCTUnwrap(run(.volumeButton, samples, pressAt: 2.12).0.shots.first)
        XCTAssertEqual(onTime.contact.timestamp, late.contact.timestamp, accuracy: 0.011)
        XCTAssertNil(late.timingOffset)
        XCTAssertTrue(run(.volumeButton, samples).0.shots.isEmpty, "No press, no ball")
        XCTAssertTrue(run(.off, samples, pressAt: 2).0.shots.isEmpty)
    }

    func testShotFlightIsRepeatableAndSurvivesStorage() throws {
        let shot = try XCTUnwrap(run(.volumeButton, SyntheticStroke.samples(duration: 5, hits: [2]), pressAt: 2).0.shots.first)
        let copy = try JSONDecoder().decode(Shot.self, from: JSONEncoder().encode(shot))
        XCTAssertEqual(copy, shot)
        XCTAssertEqual(copy.flight.bounces.first?.position, shot.landing)
    }

    func testReplayBallMeetsTheRacketAndLandsWhereRecorded() throws {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2])
        let (live, _, headings) = run(.volumeButton, samples, pressAt: 2)
        var manifest = SessionManifest(id: UUID(), startedAt: Date(), deviceModel: "", systemVersion: "", appVersion: "",
                                       requestedRate: 100, calibration: .assumedAlignment(handedness: .right),
                                       geometry: .init(), detection: .init())
        manifest.shots = live.shots
        manifest.headings = headings
        let timeline = ReplayTimeline(manifest: manifest, samples: samples)
        let entry = try XCTUnwrap(timeline.shots.first)
        let ball = try XCTUnwrap(timeline.ball(at: entry.time))
        let pose = try XCTUnwrap(timeline.pose(at: entry.time))
        let head = Court.handHome(.right) + timeline.handDisplacement(at: entry.time) + pose.headCenter
        assertClose(try XCTUnwrap(ball.position(at: entry.time)), head, 0.02)
        assertClose(try XCTUnwrap(ball.position(at: entry.time - 0.001)), head, 0.05)
        assertClose(try XCTUnwrap(ball.landing(at: ball.end)), try XCTUnwrap(entry.shot.landing), 1e-9)
        XCTAssertNil(ball.landing(at: entry.time))
        XCTAssertGreaterThanOrEqual(timeline.duration, ball.end)
    }
}

final class CompatibilityTests: XCTestCase {
    func testSettingsFromFirstVersionKeepCalibration() throws {
        let old = #"{"handedness":"left","racketLength":0.7,"samplingRate":50,"hapticsEnabled":false,"hapticIntensity":0.3,"minimumPeakAngularSpeed":7}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.handedness, .left)
        XCTAssertEqual(p.racketLength, 0.7)
        XCTAssertEqual(p.hitMode, .automatic)
        XCTAssertEqual(p.geometry.phoneOffset, RacketGeometry().phoneOffset)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)), p)
    }

    func testSessionFromFirstVersionStillOpens() throws {
        let manifest = SessionManifest(id: UUID(), startedAt: Date(), deviceModel: "", systemVersion: "", appVersion: "",
                                       requestedRate: 100, calibration: .assumedAlignment(handedness: .right),
                                       geometry: .init(), detection: .init())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        json["shots"] = nil
        json["hitMode"] = nil
        json["geometry"] = ["length": 0.685, "handOffset": 0.1, "headLength": 0.34, "headWidth": 0.26]
        let opened = try JSONDecoder().decode(SessionManifest.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(opened.shots)
        XCTAssertEqual(opened.geometry, RacketGeometry())
    }
}
