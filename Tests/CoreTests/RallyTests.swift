import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class RallyTests: XCTestCase {
    /// A phone with its own clock, whose player swings at every ball.
    private final class Phone {
        let pipeline: TrainingPipeline
        let clockAhead: Double
        var cues: [ShotCue] = []
        /// Planned hits in own time, and how the player swings.
        var hitAt: Double?
        var side = 0.0
        private let sink = Box()
        final class Box: @unchecked Sendable { var cues: [ShotCue] = [] }

        init(clockAhead: Double, handedness: Handedness, reach: Double) {
            self.clockAhead = clockAhead
            let sink = sink
            pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: handedness), geometry: .init(), hitMode: .automatic,
                                        assist: BallAssist(power: 3, lift: true, aim: .rally), onCue: { sink.cues.append($0) })
            pipeline.playRally(reach: reach)
            pipeline.startRecording()
        }

        func advance(to time: Double) -> [ShotCue] {
            sink.cues.removeAll()
            let own = time + clockAhead
            // The racket is pushed forward around the planned time.
            let h = 0.001
            func hand(_ t: Double) -> Vector3 {
                guard let hitAt else { return .zero }
                let share = SyntheticStroke.ramp(t, hitAt - 0.25, hitAt + 0.25) - SyntheticStroke.ramp(t, hitAt + 0.35, hitAt + 0.85)
                return Vector3(side, 0.2, -0.9) * share
            }
            let q = SyntheticStroke.forehandBase
            let a = (hand(own + h) + hand(own - h) - hand(own) * 2) / (h * h)
            let attitude = SyntheticStroke.sceneToReference * q
            let first = pipeline.snapshot().latest == nil
            // The first sample shows the direction of the net.
            let aim = SyntheticMotion.upright
            pipeline.ingest(MotionSample(timestamp: own, attitude: first ? aim : attitude, rotationRate: .zero,
                                         userAcceleration: first ? .zero : -q.inverse.act(a) / 9.80665,
                                         gravity: (first ? aim : attitude).inverse.act(-Vector3.unitZ)))
            return sink.cues
        }
    }

    private func play(seconds: Double, guestSwings: Bool = true, reach: ReachHelp = .justSwing) -> RallyMatch {
        var match = RallyMatch()
        let phones: [RallyPlayer: Phone] = [.host: Phone(clockAhead: 0, handedness: .right, reach: reach.range),
                                            .guest: Phone(clockAhead: 731.4, handedness: .left, reach: reach.range)]
        func deliver(_ commands: RallyMatch.Commands) {
            for (player, command) in commands {
                let phone = phones[player]!
                switch command {
                case .serve(let time):
                    phone.pipeline.expectBall(at: time + phone.clockAhead, contact: nil)
                    phone.hitAt = time + phone.clockAhead
                case .receive(let ball):
                    phone.pipeline.expectBall(at: ball.arrival! + phone.clockAhead, contact: ball.contact)
                    XCTAssertGreaterThan(ball.contact!.z, 5, "The ball must come to the receiver's side")
                    phone.hitAt = player == .guest && !guestSwings ? nil : ball.arrival! + phone.clockAhead + 0.05
                    phone.side = phone.side == 0 ? 0.3 : -phone.side
                case .watch, .pointOver:
                    break
                }
            }
        }
        for i in 0..<Int(seconds * 100) {
            let now = 100 + Double(i) / 100
            if i == 10 { deliver(match.start(now: now)) }
            for (player, phone) in phones {
                for cue in phone.advance(to: now) {
                    switch cue {
                    case .hit(let shot): deliver(match.hit(by: player, shot: shot, time: shot.contact.timestamp - phone.clockAhead))
                    case .missed: deliver(match.miss(by: player, reason: "Missed", now: now))
                    case .rhythm, .lesson: break
                    }
                }
            }
            if i % 20 == 0 { deliver(match.tick(now: now)) }
        }
        return match
    }

    func testTwoPlayersCanKeepARallyGoing() {
        let match = play(seconds: 40)
        print("RALLY", match.score)
        XCTAssertGreaterThanOrEqual(match.score.best, 8)
    }

    func testPlayerWhoDoesNotSwingLosesThePoint() {
        let match = play(seconds: 30, guestSwings: false)
        print("RALLY one-sided", match.score)
        XCTAssertGreaterThanOrEqual(match.score.host, 2)
        XCTAssertLessThanOrEqual(match.score.best, 2)
    }

    func testPlayerWhoDoesNotMoveMissesDistantBalls() {
        var engine = ShotEngine(mode: .automatic, handedness: .right, assist: .real)
        engine.isRally = true
        engine.reach = ReachHelp.moveToBall.range
        func swing(contact: Vector3, displacement: Vector3) -> [ShotCue] {
            engine.schedule(beat: 2, contact: contact)
            engine.displacement = displacement
            return (0..<300).flatMap { i -> [ShotCue] in
                let t = Double(i) / 100
                let speed = SyntheticMotion.bump(t, at: 2, width: 0.08, height: 8)
                return engine.process(RacketMoment(timestamp: t, headPosition: Vector3(0.7, 1, 11.3), headVelocity: Vector3(0, 0, -speed),
                                                   faceNormal: .unitZ, isReliable: true), clipped: false)
            }
        }
        let far = Vector3(3.5, 0.9, 11.3)
        XCTAssertEqual(swing(contact: far, displacement: .zero).last, .missed)
        engine.reset()
        guard case .hit(let shot)? = swing(contact: far, displacement: Vector3(2, 0, 0)).last else { return XCTFail("No hit after moving") }
        XCTAssertEqual(shot.ballPosition, far, "The racket is brought to the ball")
    }

    func testRallyBallsStayPlayable() {
        for speed in [2.0, 5, 9, 14] {
            for side in [-0.8, 0, 0.8] {
                for x in [-3.0, 0, 3] {
                    let shot = Shot(mode: .automatic, handedness: .right,
                                    contact: RacketMoment(timestamp: 0, headPosition: Vector3(x, 0.9, 11.3), headVelocity: Vector3(speed * side, 1, -speed),
                                                          faceNormal: Vector3(-side, 0, 1).normalized!, isReliable: true),
                                    timingOffset: 0, clipped: false, assist: BallAssist(power: 3, lift: true, aim: .rally))
                    XCTAssertEqual(shot.outcome, .good, "speed \(speed) side \(side) x \(x)")
                    XCTAssertNotNil(RallyMatch.meetingPoint(shot.flight), "speed \(speed) side \(side) x \(x)")
                }
            }
        }
    }

    func testViewFromTheOtherSide() {
        let racket = RallyRacket(orientation: .identity, hand: Vector3(1, 1, 12))
        assertClose(racket.turned.hand, Vector3(-1, 1, -12))
        assertClose(racket.turned.orientation.act(Vector3(1, 0, 0)), Vector3(-1, 0, 0))
        XCTAssertLessThan(racket.turned.turned.orientation.angle(to: racket.orientation), 1e-9)
    }

    func testClocksAgreeDespiteUnevenDelays() {
        var clock = ClockMatch()
        for i in 0..<100 { clock.note(remote: Double(i) / 50, local: Double(i) / 50 + 500 + (i % 7 == 0 ? 0.004 : 0.07)) }
        XCTAssertEqual(clock.toLocal(10)!, 510.004, accuracy: 0.003)
        XCTAssertEqual(clock.toRemote(clock.toLocal(10)!)!, 10, accuracy: 1e-9)
    }

    func testMessagesSurviveTheTrip() throws {
        let shot = Shot(mode: .automatic, handedness: .right,
                        contact: RacketMoment(timestamp: 5, headPosition: Vector3(0.7, 1, 11.3), headVelocity: Vector3(0, 1, -8), faceNormal: .unitZ, isReliable: true),
                        timingOffset: 0, clipped: false, assist: BallAssist(power: 2, lift: true, aim: .rally))
        var match = RallyMatch()
        _ = match.start(now: 0)
        let commands = match.hit(by: .host, shot: shot, time: 5)
        XCTAssertEqual(commands.count, 2)
        let message = RallyMessage(time: 5, commands: commands.map(\.command), score: match.score)
        let data = try message.data()
        XCTAssertLessThan(data.count, 40_000)
        XCTAssertFalse(data.contains(UInt8(ascii: "\n")), "One line per message")
        XCTAssertEqual(try JSONDecoder().decode(RallyMessage.self, from: data), message)
    }
}
