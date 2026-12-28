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
                userAcceleration: -q.inverse.act(acceleration) / BallPhysics.gravity + (trueUp - believedUp),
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
        XCTAssertLessThan(worstError(smooth, from: 0, to: 2.5, hit: 2), 0.05)
    }

    func testOneDegreeLevelErrorStaysWithinPromisedRange() {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2], levelError: (1.0).radians)
        let live = SyntheticStroke.moments(samples).map(\.tracker.displacement)
        let smooth = HandTrack.displacements(samples: samples, maximumGap: 0.25) { _ in SyntheticStroke.mapper }
        let liveError = worstError(live, from: 0, to: 2.4, hit: 2)
        let smoothError = worstError(smooth, from: 0, to: 2.5, hit: 2)
        print("hand error with 1 degree level error: live \(liveError) m, replay \(smoothError) m")
        XCTAssertLessThan(liveError, 0.4)
        XCTAssertLessThan(smoothError, 0.05)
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
                                userAcceleration: -s.attitude.inverse.act(a) / BallPhysics.gravity, gravity: s.gravity)
        }
        let furthest = SyntheticStroke.moments(exact).map(\.tracker.displacement.magnitude).max() ?? 1
        XCTAssertLessThan(furthest, 0.02)
    }

    func testDriftIsBounded() {
        // Constant error without a still moment for a long time.
        let samples = SyntheticMotion.samples(duration: 20, accelerationRadius: 0) { t in
            t > 1 ? Vector3(0, 1, 0) : .zero
        }.map {
            MotionSample(timestamp: $0.timestamp, attitude: $0.attitude, rotationRate: $0.rotationRate,
                         userAcceleration: Vector3(0, 0.25, 0), gravity: $0.gravity)
        }
        let track = SyntheticStroke.moments(samples).map(\.tracker)
        XCTAssertLessThanOrEqual(track.map(\.displacement.magnitude).max()!, 1.5)
        XCTAssertFalse(track[1500].isReliable)
    }

    func testRacketStaysWhereThePlayerStops() {
        // The stroke is stopped after the follow-through and held there for five seconds.
        let stroke = SyntheticStroke.samples(duration: 3, hits: [2])
        let last = stroke[227]
        let held = (1...500).map {
            MotionSample(timestamp: last.timestamp + Double($0) / 100, attitude: last.attitude, rotationRate: .zero,
                         userAcceleration: .zero, gravity: last.gravity)
        }
        let track = SyntheticStroke.moments(Array(stroke[...227]) + held).map(\.tracker.displacement)
        let stop = SyntheticStroke.hand(2.27, hit: 2)
        XCTAssertGreaterThan(stop.magnitude, 0.5)
        for i in stride(from: 300, to: track.count, by: 50) { assertClose(track[i], stop, 0.05) }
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

    private func run(_ mode: HitMode, _ samples: [MotionSample], pressAt: Double? = nil,
                     assist: BallAssist = .real) -> (LiveSnapshot, [ShotCue], [HeadingReference]) {
        let cues = Cues()
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(),
                                        hitMode: mode, assist: assist, onCue: { cues.all.append($0) })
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

    /// Recording starts one second before the samples.
    private let firstBeat = ShotConfiguration().firstHit - 1

    func testRhythmHitIsFoundNearTheThirdBeep() throws {
        for late in [-0.2, 0.0, 0.2] {
            let (live, cues, _) = run(.automatic, SyntheticStroke.samples(duration: 6, hits: [firstBeat + late]))
            let shot = try XCTUnwrap(live.shots.first)
            XCTAssertEqual(try XCTUnwrap(shot.timingOffset), late, accuracy: 0.06)
            XCTAssertEqual(cues.prefix(2).last, .hit(shot))
            guard case .rhythm(let beats) = cues.first else { return XCTFail("No beeps") }
            XCTAssertEqual(beats[2] - beats[0], 1.4, accuracy: 1e-9)
            XCTAssertLessThan(shot.ballVelocity.z, 0, "A forward swing sends the ball forward")
            XCTAssertTrue(shot.contact.isReliable)
        }
    }

    func testRhythmKeepsGoingWithoutHoldingStill() {
        // Constant slow turning: never still, never a swing.
        let restless = SyntheticMotion.samples(duration: 22, accelerationRadius: 0) { _ in Vector3(0, 0.9, 0) }
        let (live, cues, _) = run(.automatic, restless)
        XCTAssertTrue(live.shots.isEmpty)
        XCTAssertEqual(cues.filter { $0 == .missed }.count, 5, "Hits are due at 2, 6, 10, 14 and 18 s")
    }

    func testNaturalPoseBetweenHitsDoesNotChangeTheNextOne() throws {
        // Two equal strokes; before the second the racket hangs down for a while.
        let one = SyntheticStroke.samples(duration: 4, hits: [firstBeat])
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(), hitMode: .automatic)
        pipeline.startRecording()
        let q = SyntheticMotion.upright
        pipeline.ingest(MotionSample(timestamp: one[0].timestamp - 1, attitude: q, rotationRate: .zero,
                                     userAcceleration: .zero, gravity: q.inverse.act(-Vector3.unitZ)))
        one.forEach(pipeline.ingest)
        // Lower the racket, wait, raise it again, all within the pause.
        let start = one[0].attitude
        for i in 1..<200 {
            let t = Double(i) / 100
            let angle = 1.4 * (SyntheticStroke.ramp(t, 0, 0.5) - SyntheticStroke.ramp(t, 1.4, 1.9))
            let speed = (SyntheticStroke.ramp(t + 0.001, 0, 0.5) - SyntheticStroke.ramp(t - 0.001, 0, 0.5)
                         - SyntheticStroke.ramp(t + 0.001, 1.4, 1.9) + SyntheticStroke.ramp(t - 0.001, 1.4, 1.9)) * 1.4 / 0.002
            let attitude = start * Quaternion(axis: .unitZ, angle: -angle)
            pipeline.ingest(MotionSample(timestamp: one[0].timestamp + 4 + t, attitude: attitude, rotationRate: Vector3(0, 0, -speed),
                                         userAcceleration: .zero, gravity: attitude.inverse.act(-Vector3.unitZ)))
        }
        // The second stroke arrives on the next beat, four seconds after the first.
        for sample in one.dropFirst() where sample.timestamp - one[0].timestamp > 0 {
            pipeline.ingest(MotionSample(timestamp: sample.timestamp + 6, attitude: sample.attitude, rotationRate: sample.rotationRate,
                                         userAcceleration: sample.userAcceleration, gravity: sample.gravity))
        }
        let shots = pipeline.snapshot().shots
        XCTAssertEqual(pipeline.headingReferences.count, 1, "The direction of the net is never reset by itself")
        XCTAssertGreaterThanOrEqual(shots.count, 1)
    }

    /// A racket moved in a straight line without turning, tip towards the net.
    private func straightSwing(_ path: Vector3) -> LiveSnapshot {
        let pose = Quaternion(columnsX: Vector3(-1, 0, 0), y: Vector3(0, 0, -1), z: Vector3(0, -1, 0))
        let attitude = SyntheticStroke.sceneToReference * pose
        func hand(_ t: Double) -> Vector3 { path * SyntheticStroke.ramp(t, firstBeat - 0.25, firstBeat + 0.25) }
        let h = 0.001
        let samples = (0...400).map { i -> MotionSample in
            let t = Double(i) / 100
            let acceleration = (hand(t + h) + hand(t - h) - hand(t) * 2) / (h * h)
            return MotionSample(timestamp: 500 + t, attitude: attitude, rotationRate: .zero,
                                userAcceleration: -pose.inverse.act(acceleration) / BallPhysics.gravity,
                                gravity: attitude.inverse.act(-Vector3.unitZ))
        }
        return run(.automatic, samples, assist: BallAssist(power: 4, lift: true)).0
    }

    func testExtremeSwings() throws {
        let up = try XCTUnwrap(straightSwing(Vector3(0, 1.2, 0)).shots.first)
        XCTAssertGreaterThan(up.launchAngle.degrees, 85)
        XCTAssertGreaterThan(try XCTUnwrap(up.peakHeight), 10)
        XCTAssertEqual(up.outcome, .short)
        XCTAssertLessThan(try XCTUnwrap(up.distance), 1)
        let steep = try XCTUnwrap(straightSwing(Vector3(0, 1.2, -0.3)).shots.first)
        XCTAssertGreaterThan(steep.launchAngle.degrees, 70, "Net help must not bend a steep shot")
        let down = try XCTUnwrap(straightSwing(Vector3(0, -1.2, 0)).shots.first)
        XCTAssertLessThan(down.launchAngle.degrees, -85)
        XCTAssertTrue(straightSwing(Vector3(0, 0, 1.2)).shots.isEmpty, "Taking the racket back is not a hit")
    }

    func testRhythmWaitsForAHighBall() throws {
        var engine = ShotEngine(mode: .automatic, handedness: .right, assist: BallAssist(power: 4, lift: true))
        engine.configuration.interval = 3
        engine.configuration.firstHit = 2
        var beats: [Double] = []
        for i in 0..<1200 {
            let time = Double(i) / 100
            let speed = SyntheticMotion.bump(time, at: 2, width: 0.08, height: 4)
            let cues = engine.process(RacketMoment(timestamp: time, headPosition: Vector3(0.6, 1, 11.4), headVelocity: Vector3(0, speed, 0),
                                                   faceNormal: .unitY, isReliable: true), clipped: false)
            for case .rhythm(let due) in cues { beats.append(time + due[0]) }
        }
        XCTAssertGreaterThan(beats[1], try XCTUnwrap(engine.shots.first?.flight.bounces.first?.time) + 2)
        XCTAssertEqual(beats[2] - beats[1], 3, accuracy: 0.03, "Then back to the chosen interval")
    }

    /// The racket pushed straight at the ball without turning, after a short, shaky pause.
    func testFlatPushFliesStraightAlongTheFace() throws {
        let face = Quaternion(axis: .unitX, angle: 0.06) * SyntheticStroke.forehandBase
        let attitude = SyntheticStroke.sceneToReference * face
        // A steady error of 0.03 g, and never quite still.
        let error = Vector3(0.2, 0.1, 0.25)
        func hand(_ t: Double) -> Vector3 {
            Vector3(0, 0.05, -0.8) * SyntheticStroke.ramp(t, firstBeat - 0.35, firstBeat + 0.25)
                + Vector3(0.002 * sin(9 * t), 0.002 * cos(7 * t), 0)
        }
        let h = 0.001
        let samples = (0...330).map { i -> MotionSample in
            let t = Double(i) / 100
            let acceleration = (hand(t + h) + hand(t - h) - hand(t) * 2) / (h * h) + error
            return MotionSample(timestamp: 500 + t, attitude: attitude, rotationRate: Vector3(0.7, 0, 0),
                                userAcceleration: -face.inverse.act(acceleration) / BallPhysics.gravity,
                                gravity: attitude.inverse.act(-Vector3.unitZ))
        }
        let shot = try XCTUnwrap(run(.automatic, samples, assist: BallAssist(power: 5, lift: true)).0.shots.first)
        XCTAssertTrue(shot.contact.isReliable)
        XCTAssertLessThan(shot.ballVelocity.z, -9)
        XCTAssertLessThan(abs(shot.ballVelocity.x / shot.ballVelocity.z), tan((8.0).radians), "Straight ahead")
        XCTAssertLessThan(abs(shot.topspin) * 60 / (2 * .pi), 500, "Hardly any spin")
        XCTAssertEqual(shot.outcome, .good)
    }

    func testTimingLevels() throws {
        let early = SyntheticStroke.samples(duration: 5, hits: [firstBeat - 0.3])
        func shots(_ timing: TimingHelp, _ samples: [MotionSample]) -> LiveSnapshot {
            let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(), hitMode: .automatic)
            pipeline.update(assist: .real, interval: 4, timing: timing)
            pipeline.startRecording()
            let q = SyntheticMotion.upright
            pipeline.ingest(MotionSample(timestamp: samples[0].timestamp - 1, attitude: q, rotationRate: .zero,
                                         userAcceleration: .zero, gravity: q.inverse.act(-Vector3.unitZ)))
            for sample in samples where sample.timestamp < samples[0].timestamp + firstBeat + 0.5 { pipeline.ingest(sample) }
            return pipeline.snapshot()
        }
        XCTAssertEqual(try XCTUnwrap(shots(.easy, early).shots.first?.timingOffset), -0.3, accuracy: 0.05)
        let exact = shots(.exact, early)
        XCTAssertNotEqual(exact.shots.first?.contact.forwardSpeed ?? 0, shots(.easy, early).shots.first?.contact.forwardSpeed)
        let onTime = SyntheticStroke.samples(duration: 5, hits: [firstBeat])
        for timing in TimingHelp.allCases {
            XCTAssertEqual(try XCTUnwrap(shots(timing, onTime).shots.first?.timingOffset), 0, accuracy: 0.06)
        }
    }

    func testTossIsHighestOnTheBeep() throws {
        let toss = BallToss(apexTime: 10, handedness: .right)
        XCTAssertNil(toss.position(at: 9.5, racketHead: nil))
        let heights = [9.7, 9.9, 10.0, 10.1].map { toss.position(at: $0, racketHead: nil)!.y }
        XCTAssertEqual(heights.max(), heights[2])
        let head = toss.apex + Vector3(0.2, 0.1, 0.2)
        assertClose(toss.position(at: 10, racketHead: head)!, head, 1e-9)
        assertClose(toss.position(at: 10, racketHead: toss.apex + Vector3(2, 0, 0))!, toss.apex, 1e-9)
        XCTAssertEqual(toss.position(at: 13, racketHead: nil)!.y, BallPhysics.radius)
    }

    func testSessionWaitsUntilTheRacketPointsAtTheNet() {
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init())
        pipeline.startWhenAimed()
        func hold(_ q: Quaternion, from: Double) {
            for i in 0..<100 {
                pipeline.ingest(MotionSample(timestamp: from + Double(i) / 100, attitude: q, rotationRate: .zero, userAcceleration: .zero,
                                             gravity: q.inverse.act(-Vector3.unitZ)))
            }
        }
        hold(SyntheticMotion.upright, from: 0)
        XCTAssertTrue(pipeline.snapshot().isAiming, "Straight up shows no direction")
        // Tip level, towards some arbitrary compass direction.
        hold(Quaternion(axis: .unitZ, angle: 1.9) * SyntheticMotion.upright * Quaternion(axis: .unitX, angle: -1.4), from: 1)
        let state = pipeline.snapshot()
        XCTAssertFalse(state.isAiming)
        XCTAssertTrue(state.isRecording)
        XCTAssertLessThan(state.pose!.orientation.act(.unitY).z, -0.95, "The racket points at the net on screen")
    }

    func testNetHelpFadesOutSmoothly() {
        XCTAssertEqual(BallAssist.help(launchAngle: 0), 1)
        XCTAssertEqual(BallAssist.help(launchAngle: (40.0).radians), 0.5, accuracy: 1e-9)
        XCTAssertEqual(BallAssist.help(launchAngle: (76.0).radians), 0)
        XCTAssertEqual(BallAssist.help(launchAngle: (-45.0).radians), 0)
    }

    func testEarlyOrLatePressStillFindsTheHit() throws {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2])
        let onTime = try XCTUnwrap(run(.volumeButton, samples, pressAt: 2.0).0.shots.first)
        for press in [1.85, 2.25] {
            let shot = try XCTUnwrap(run(.volumeButton, samples, pressAt: press).0.shots.first)
            XCTAssertEqual(onTime.contact.timestamp, shot.contact.timestamp, accuracy: 0.011)
            XCTAssertNil(shot.timingOffset)
        }
        XCTAssertTrue(run(.volumeButton, samples).0.shots.isEmpty, "No press, no ball")
        XCTAssertTrue(run(.off, samples, pressAt: 2).0.shots.isEmpty)
    }

    func testAssistCarriesAGentleSwingOverTheNetWithoutTouchingRacketData() throws {
        let samples = SyntheticStroke.samples(duration: 5, hits: [2])
        let real = try XCTUnwrap(run(.volumeButton, samples, pressAt: 2).0.shots.first)
        let helped = try XCTUnwrap(run(.volumeButton, samples, pressAt: 2, assist: BallAssist(power: 2.5, lift: true)).0.shots.first)
        XCTAssertNotEqual(real.outcome, .good)
        XCTAssertEqual(helped.outcome, .good)
        XCTAssertEqual(real.contact, helped.contact)
        XCTAssertGreaterThan(helped.ballSpeed, real.ballSpeed * 2)
    }

    func testAssistNeverTurnsABackwardSwingForward() {
        let contact = RacketMoment(timestamp: 0, headPosition: Vector3(0, 1, 11), headVelocity: Vector3(0, 0, 3),
                                   faceNormal: .unitZ, isReliable: true)
        let shot = Shot(mode: .volumeButton, handedness: .right, contact: contact, timingOffset: nil, clipped: false,
                        assist: BallAssist(power: 5, lift: true))
        XCTAssertGreaterThan(shot.ballVelocity.z, 0)
    }

    func testPowerIsLearnedFromThreeSwings() throws {
        var learned = PowerCalibration()
        for (moment, tracker) in SyntheticStroke.moments(SyntheticStroke.samples(duration: 14, hits: [2, 6, 10])) {
            learned.process(moment, isStill: tracker.isStill)
        }
        XCTAssertEqual(learned.peaks.count, 3)
        let power = try XCTUnwrap(learned.power)
        XCTAssertEqual(power * learned.peaks[0], BallAssist.rallySpeed, accuracy: 1)
    }

    func testShotFlightIsRepeatableAndSurvivesStorage() throws {
        let shot = try XCTUnwrap(run(.volumeButton, SyntheticStroke.samples(duration: 5, hits: [2]), pressAt: 2).0.shots.first)
        let copy = try JSONDecoder().decode(Shot.self, from: JSONEncoder().encode(shot))
        XCTAssertEqual(copy, shot)
        XCTAssertEqual(copy.flight.bounces.first?.position, shot.landing)
    }

    func testReplayBallLeavesTheRacketAndLandsWhereRecorded() throws {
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
        assertClose(try XCTUnwrap(ball.landing(at: ball.end)), try XCTUnwrap(entry.shot.landing), 1e-9)
        XCTAssertNil(ball.landing(at: entry.time))
        XCTAssertNil(ball.position(at: entry.time - 0.01))
        XCTAssertGreaterThanOrEqual(timeline.duration, ball.end)
    }
}

/// Part of a session recorded by the player on an iPhone 12 Pro. It guards against wrong
/// assumptions about real sensors, which made-up data can't.
final class RealRecordingTests: XCTestCase {
    /// Seconds into the part at which the player pressed the volume button in a real swing.
    private static let presses = [2.61, 6.31, 11.59, 19.40, 24.27, 28.55]

    private func samples(_ name: String = "real-forehands") throws -> [MotionSample] {
        try SampleFile.read(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).samples"))
    }

    private let rhythmCalibration = CalibrationProfile(
        createdAt: Date(timeIntervalSince1970: 0), source: .guidedCalibration, handedness: .right,
        deviceToRacket: Quaternion(w: 0.9979073239176318, x: -0.06387872615280413, y: -0.008898099653474448, z: -0.0046157382077597914))

    /// The player went back to about the same ready position after every swing, so the
    /// estimate must do the same.
    func testHandDoesNotWanderOffOverManySwings() throws {
        let samples = try samples("real-rhythm")
        let pipeline = TrainingPipeline(calibration: rhythmCalibration, geometry: .init())
        var wasStill = 0.0
        var worst = 0.0
        var previous = Vector3.zero
        for sample in samples {
            pipeline.ingest(sample)
            let hand = pipeline.snapshot().handDisplacement
            wasStill = (hand - previous).magnitude < 1e-4 ? wasStill + 0.01 : 0
            previous = hand
            if wasStill > 0.3 { worst = max(worst, hand.magnitude) }
        }
        XCTAssertLessThan(worst, 1, "Always within reach")
        XCTAssertLessThan(previous.magnitude, 0.8, "It finds its way back after a bad estimate")
    }

    func testRealSwingsAreFoundAtTheirPeak() throws {
        // The same swings against a rhythm moved onto each of them in turn.
        let samples = try samples("real-rhythm")
        for peak in [6.27, 13.02, 17.17, 21.54, 27.00, 31.13, 34.92] {
            var engine = ShotEngine(mode: .automatic, handedness: .right, assist: BallAssist(power: 2.5, lift: true))
            engine.configuration.firstHit = peak
            var cues: [ShotCue] = []
            var tracker = TranslationTracker()
            let mapper = CoordinateMapper(calibration: rhythmCalibration, geometry: .init(), headingYaw: -0.26903269047064327)
            var before: MotionSample?
            for sample in samples where sample.timestamp - samples[0].timestamp < peak + 1 {
                let lever = mapper.phoneLever(attitude: sample.attitude)
                tracker.process(sample, dt: before.map { sample.timestamp - $0.timestamp }, acceleration: mapper.sceneAcceleration(sample),
                                lever: lever, previousLever: before.map { mapper.phoneLever(attitude: $0.attitude) } ?? lever)
                before = sample
                cues += engine.process(mapper.moment(sample, tracker: tracker, home: Court.handHome(.right)), clipped: false)
            }
            let shot = try XCTUnwrap(engine.shots.first)
            print("RHYTHM", peak, "offset", shot.timingOffset ?? 9, "ball", shot.ballSpeed * 3.6, shot.outcome, shot.landing?.rounded ?? [])
            XCTAssertLessThan(abs(try XCTUnwrap(shot.timingOffset)), 0.1)
            XCTAssertLessThan(shot.ballVelocity.z, -10)
        }
    }

    private let calibration = CalibrationProfile(
        createdAt: Date(timeIntervalSince1970: 0), source: .guidedCalibration, handedness: .right,
        deviceToRacket: Quaternion(w: 0.9945970380284107, x: -0.10282906400955684, y: 0.00479135902222191, z: 0.013414858133835696))

    func testAccelerationPointsAwayFromTheTurn() throws {
        // Turning around the hand, the phone accelerates towards the hand (-y).
        let fast = try samples().filter { $0.angularSpeed > 5 }
        XCTAssertGreaterThan(fast.count, 100)
        XCTAssertLessThan(fast.map(\.physicalAcceleration.y).reduce(0, +) / Double(fast.count), -2)
    }

    func testRealForehandsGoForwardAndIn() throws {
        let samples = try samples()
        let pipeline = TrainingPipeline(calibration: calibration, geometry: .init(), hitMode: .volumeButton,
                                        assist: BallAssist(power: 4, lift: true))
        pipeline.startRecording()
        // The first sample is the start of the original session: it sets the direction of the net.
        var presses = Self.presses[...]
        for sample in samples {
            pipeline.ingest(sample)
            if let next = presses.first, sample.timestamp - samples[1].timestamp >= next {
                pipeline.registerPress()
                presses.removeFirst()
            }
        }
        let shots = pipeline.snapshot().shots
        for shot in shots {
            print("REAL fwd \(shot.contact.forwardSpeed) offset \(shot.contact.timestamp - samples[1].timestamp) ball \(shot.ballSpeed * 3.6) \(shot.outcome) x \(shot.landing?.x ?? 99) z \(shot.landing?.z ?? 99)")
        }
        XCTAssertEqual(shots.count, Self.presses.count)
        XCTAssertTrue(shots.allSatisfy { $0.ballVelocity.z < 0 }, "No ball may go backwards")
        XCTAssertGreaterThanOrEqual(shots.filter { $0.outcome == .good }.count, 3)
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
        let real = try JSONDecoder().decode(Preferences.self, from: Data(#"{"assistEnabled":false,"assistPower":4}"#.utf8))
        XCTAssertEqual(real.assist, .real)
        let assisted = try JSONDecoder().decode(Preferences.self, from: Data(#"{"assistEnabled":true,"assistPower":2.4}"#.utf8))
        XCTAssertEqual(assisted.assist, BallAssist(power: 2.4, lift: true))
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
