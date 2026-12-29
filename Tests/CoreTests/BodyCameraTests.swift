import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class BodyCameraTests: XCTestCase {
    private static let upright = Quaternion(axis: .unitX, angle: 0)

    /// Plays the whole calibration as an obedient player would.
    private func calibrate(_ player: inout SyntheticPlayer, handedness: Handedness = .right, holdsRacket: Bool = true) -> (BodyProfile, BodyTracker, [BodyCalibration.Event])? {
        var calibration = BodyCalibration(handedness: handedness, height: player.height, focalLength: player.focalLength)
        var log: [BodyCalibration.Event] = []
        var quietFrom = 0.0, x = 0.0
        for i in 0..<9000 {
            let time = Double(i) / 60
            switch calibration.step {
            case .walkLeft: x -= time > quietFrom ? 0.012 : 0
            case .walkRight: x += time > quietFrom ? 0.012 : 0
            default: x *= 0.97
            }
            var pose = SyntheticPlayer.poses[calibration.step] ?? .init()
            if handedness == .left {
                // Mirrored, except for turns that everybody makes the same way.
                let mirrored = pose
                if calibration.step != .sideRight, calibration.step != .sideLeft {
                    pose.shoulders *= -1
                    pose.hips *= -1
                    pose.right = (-mirrored.left.x, mirrored.left.z)
                    pose.left = (-mirrored.right.x, mirrored.right.z)
                    pose.rightHand = mirrored.leftHand * Vector3(-1, 1, 1)
                    pose.leftHand = mirrored.rightHand * Vector3(-1, 1, 1)
                }
            }
            let joints = SyntheticPlayer.joints(pose, height: player.height)
            let racket = calibration.step == .holdObject && holdsRacket ? (Self.upright, joints[.wrist(handedness)]! + Vector3(0, 0.07, 0)) : nil
            let reading = player.reading(joints, time: time, shift: Vector3(x, 0, 0), racket: racket)
            for event in calibration.process(reading, isSpeaking: time < quietFrom) {
                log.append(event)
                if case .say = event { quietFrom = time + 1.5 }
                if case .finished(let profile) = event { return (profile, calibration.tracker, log) }
            }
        }
        return nil
    }

    func testCalibrationLearnsThePlayer() throws {
        for hand in Handedness.allCases {
            var player = SyntheticPlayer()
            let (profile, _, log) = try XCTUnwrap(calibrate(&player, handedness: hand), "Calibration never finished")
            XCTAssertEqual(profile.held, .racket)
            XCTAssertEqual(Set(profile.poses.keys), Set(LearnedPose.allCases))
            let real = BodyLengths(height: player.height)
            XCTAssertEqual(profile.lengths.torso, real.torso, accuracy: 0.04)
            XCTAssertEqual(profile.lengths.shoulders, real.shoulders, accuracy: 0.03)
            XCTAssertEqual(profile.lengths.upperArm, real.upperArm, accuracy: 0.03)
            // The picture ends 2.19 m beside the middle at this distance.
            XCTAssertEqual(try XCTUnwrap(profile.reachLeft), 2.1, accuracy: 0.35)
            XCTAssertEqual(try XCTUnwrap(profile.reachRight), 2.1, accuracy: 0.35)
            for (pose, score) in profile.scores { XCTAssertGreaterThan(score, 60, pose.rawValue) }
            let hints = log.filter { event in if case .say = event { return true } else { return false } }.count
            XCTAssertEqual(hints, BodyCalibration.Step.allCases.count, "No corrections for a player who does it right")
            let copy = try JSONDecoder().decode(BodyProfile.self, from: JSONEncoder().encode(profile))
            XCTAssertEqual(copy.poses, profile.poses)
        }
    }

    func testPositionsAreRecognised() throws {
        var player = SyntheticPlayer()
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        let steps: [LearnedPose: BodyCalibration.Step] = [.standing: .stand, .sideRight: .sideRight, .sideLeft: .sideLeft,
                                                          .openStance: .openStance, .closedStance: .closedStance, .squat: .squat]
        var right = 0, all = 0
        for (wanted, step) in steps {
            for repeatIndex in 0..<10 {
                var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
                // Nobody repeats a position exactly.
                var pose = SyntheticPlayer.poses[step] ?? .init()
                let change = Double(repeatIndex) / 9 - 0.5
                pose.shoulders += change * 0.25
                pose.hips += change * 0.2
                pose.right.x += change * 0.06
                pose.left.z += change * 0.06
                let joints = SyntheticPlayer.joints(pose, height: player.height)
                let start = 1000 + Double(repeatIndex)
                for i in 0..<45 { _ = play.process(player.reading(joints, time: start + Double(i) / 60, shift: Vector3(change, 0, change * 0.6))) }
                all += 1
                if play.stance == wanted { right += 1 }
                XCTAssertTrue(play.stance == nil || play.stance == wanted, "\(wanted) was taken for \(String(describing: play.stance))")
            }
        }
        XCTAssertGreaterThanOrEqual(Double(right) / Double(all), 0.9, "\(right) of \(all)")
    }

    func testBodyInSpaceMatchesTheRealOne() throws {
        var player = SyntheticPlayer()
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
        var error = 0.0, count = 0.0
        for i in 0..<240 {
            let demo = SyntheticPlayer.demo(.forehand, at: Double(i) / 60)
            _ = play.process(player.reading(demo.joints, time: 1000 + Double(i) / 60, racket: demo.racket))
            guard i > 30, let body = play.body else { continue }
            for joint in [BodyJoint.rightWrist, .rightElbow, .leftShoulder, .rightShoulder] {
                error += (body[joint] - demo.joints[joint]!).magnitude
                count += 1
            }
        }
        XCTAssertLessThan(error / count, 0.16, "Average joint error in metres")
    }

    func testForehandAndBackhandAreSwings() throws {
        for (clip, isForehand) in [(DemoClip.forehand, true), (.backhand, false), (.topspin, true)] {
            for hand in Handedness.allCases {
                var player = SyntheticPlayer()
                let (profile, tracker, _) = try XCTUnwrap(calibrate(&player, handedness: hand))
                var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .init(power: 2, lift: true))
                let loops = 4
                for i in 0..<Int(Double(loops) * clip.duration * 60) {
                    let t = Double(i) / 60
                    let demo = SyntheticPlayer.demo(clip, at: t, handedness: hand)
                    _ = play.process(player.reading(demo.joints, time: 1000 + t, racket: demo.racket))
                }
                XCTAssertEqual(play.swings.count, loops, "\(clip) \(hand)")
                for (index, swing) in play.swings.enumerated() {
                    XCTAssertEqual(swing.isForehand, isForehand, "\(clip) \(hand)")
                    // The demonstrations meet the ball between 1.75 and 1.8 s.
                    XCTAssertEqual(swing.time - 1000 - Double(index) * clip.duration, 1.8, accuracy: 0.15)
                    XCTAssertGreaterThan(swing.speed, 4)
                }
                XCTAssertTrue(play.shots.allSatisfy { $0.ballVelocity.z < -3 }, "The ball must fly to the net")
            }
        }
    }

    func testStandingAndWalkingAreNotSwings() throws {
        var player = SyntheticPlayer()
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
        for i in 0..<1200 {
            let t = Double(i) / 60
            var pose = SyntheticPlayer.Pose()
            pose.rightHand = Vector3(0.05, -0.53, 0.2 * sin(6 * t))
            pose.leftHand = Vector3(-0.05, -0.53, -0.2 * sin(6 * t))
            let joints = SyntheticPlayer.joints(pose, height: player.height)
            _ = play.process(player.reading(joints, time: 1000 + t, shift: Vector3(0.9 * sin(0.8 * t), 0, 0),
                                            racket: (Quaternion(axis: .unitX, angle: 2.6), joints[.rightWrist]!)))
        }
        XCTAssertEqual(play.swings.count, 0)
    }

    func testFaceAngleFromTheWidth() throws {
        var player = SyntheticPlayer()
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        for lean in [0.0, 0.5, 1.2] {
            for angle in [0.0, 30, 60, 85] {
                var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
                let joints = SyntheticPlayer.joints(SyntheticPlayer.poses[.holdObject]!, height: player.height)
                let q = Quaternion(axis: .unitZ, angle: -lean) * Quaternion(axis: .unitY, angle: angle.radians)
                for i in 0..<40 {
                    _ = play.process(player.reading(joints, time: 1000 + Double(i) / 60, racket: (q, joints[.rightWrist]! + q.act(Vector3(0, 0.07, 0)))))
                }
                XCTAssertEqual(try XCTUnwrap(play.heldPose).faceAngle.degrees, angle, accuracy: 17, "lean \(lean), angle \(angle)")
            }
        }
    }

    func testWhatIsInTheHand() throws {
        var player = SyntheticPlayer()
        XCTAssertEqual(try XCTUnwrap(calibrate(&player, holdsRacket: false)).0.held, .palm)
        var bat = RacketGeometry()
        bat.length = 0.26; bat.headLength = 0.16; bat.headWidth = 0.15; bat.handOffset = 0.05
        let joints = SyntheticPlayer.joints(SyntheticPlayer.poses[.holdObject]!, height: 1.8)
        for (geometry, kind, expected) in [(bat, HeldSighting.Kind.racket, HeldKind.flatObject), (bat, .object, .flatObject), (RacketGeometry(), .racket, .racket)] {
            var vote = HeldObjectVote()
            for i in 0..<30 {
                let reading = player.reading(joints, time: Double(i) / 60, racket: (Self.upright, joints[.rightWrist]!), kind: kind, geometry: geometry)
                vote.add(reading, hand: reading.points[.rightWrist], scale: player.focalLength / player.distance)
            }
            XCTAssertEqual(vote.result, expected)
        }
    }

    func testWrongPositionsGetAHint() {
        var player = SyntheticPlayer()
        var calibration = BodyCalibration(handedness: .right, height: 1.8, focalLength: 1.3)
        let joints = SyntheticPlayer.joints(.init(), height: 1.8)
        var said: [String] = []
        for i in 0..<3000 {
            for event in calibration.process(player.reading(joints, time: Double(i) / 60), isSpeaking: false) {
                if case .say(let text) = event { said.append(text) }
            }
        }
        XCTAssertEqual(calibration.step, .armsOut, "Arms down must not pass as arms out")
        XCTAssertGreaterThan(said.filter { $0 == "Lift both arms to shoulder height." }.count, 2)
    }

    func testPoseCheckCounts() throws {
        var player = SyntheticPlayer()
        let (profile, _, _) = try XCTUnwrap(calibrate(&player))
        var random = SyntheticPlayer.SplitMix(seed: 3)
        var check = PoseCheck(profile: profile, rounds: 2, using: &random)
        XCTAssertEqual(check.order.count, 12)
        XCTAssertFalse(zip(check.order, check.order.dropFirst()).contains { $0 == $1 })
        var time = 0.0, finished = false
        while !finished, time < 200 {
            // Squats are never recognised.
            let shown = check.current == .squat ? nil : check.current
            finished = check.process(shown, time: time, isSpeaking: false).contains(.finished)
            time += 1.0 / 60
        }
        XCTAssertTrue(finished)
        XCTAssertEqual(check.recognised, 10)
    }

    func testFigureSurvivesTheTripToTheScreen() throws {
        var player = SyntheticPlayer()
        var tracker = BodyTracker(lengths: BodyLengths(height: 1.8))
        let body = try XCTUnwrap(tracker.process(player.reading(SyntheticPlayer.joints(.init(), height: 1.8), time: 1)))
        let figure = BodyFigure(body, center: CameraPlay.center(.right))
        XCTAssertEqual(figure.bones.count, DemoFrame.boneCount)
        let copy = try XCTUnwrap(BodyFigure(numbers: figure.numbers))
        assertClose(copy.head, figure.head, 0.001)
        assertClose(copy.bones[10].to, figure.bones[10].to, 0.001)
        XCTAssertNil(BodyFigure(numbers: [1, 2]))
    }
}
