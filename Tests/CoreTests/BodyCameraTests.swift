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
                // Only every third picture is searched while the hand rests.
                var skipped = reading
                skipped.held = []
                skipped.lookedAtHand = false
                vote.add(skipped, hand: reading.points[.rightWrist], scale: player.focalLength / player.distance)
                vote.add(skipped, hand: reading.points[.rightWrist], scale: player.focalLength / player.distance)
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

    // MARK: 3D model

    /// Average distance of elbows, wrists and knees from the real ones during a swing, m.
    private func jointError(_ player: inout SyntheticPlayer, _ profile: BodyProfile, _ tracker: BodyTracker, ahead: Double = 0, usesPrediction: Bool = false) -> Double {
        var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
        let swing = SyntheticPlayer.Swing(speed: 17)
        var error = 0.0, count = 0.0
        for i in 0..<Int(swing.duration * 60) {
            let t = Double(i) / 60, now = swing.at(t, height: player.height)
            _ = play.process(player.reading(now.joints, time: 1000 + t, racket: now.racket))
            guard t > 0.3, let body = usesPrediction ? play.prediction.ahead(by: ahead)?.body : play.body else { continue }
            let real = swing.at(t + ahead, height: player.height).joints
            for joint in [BodyJoint.rightWrist, .rightElbow, .leftWrist, .leftElbow, .rightKnee, .leftKnee] {
                error += (body[joint] - real[joint]!).magnitude
                count += 1
            }
        }
        return error / count
    }

    func testA3DModelIsMoreExact() throws {
        var player = SyntheticPlayer()
        player.depthNoise = 0.06
        let (old, oldTracker, _) = try XCTUnwrap(calibrate(&player))
        let before = jointError(&player, old, oldTracker)
        player.spaceNoise = 0.02
        let (new, newTracker, _) = try XCTUnwrap(calibrate(&player))
        let after = jointError(&player, new, newTracker)
        print("joint error with guessed depth \(before) m, with 3D model \(after) m")
        XCTAssertLessThan(after, 0.8 * before)
        XCTAssertLessThan(after, 0.08)
    }

    func testPredictionHidesTheDelay() throws {
        var player = SyntheticPlayer()
        player.spaceNoise = 0.02
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        let late = jointError(&player, profile, tracker, ahead: 0.08)
        let predicted = jointError(&player, profile, tracker, ahead: 0.08, usesPrediction: true)
        print("80 ms late: \(late) m, predicted: \(predicted) m")
        XCTAssertLessThan(predicted, 0.9 * late)
    }

    func testPredictionKeepsStillPlayersStill() throws {
        var player = SyntheticPlayer()
        player.spaceNoise = 0.02
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
        let joints = SyntheticPlayer.joints(.init(), height: player.height)
        for i in 0..<60 { _ = play.process(player.reading(joints, time: 1000 + Double(i) / 60)) }
        let ahead = try XCTUnwrap(play.prediction.ahead(by: 5)).body
        XCTAssertEqual(ahead.time, 1000 + 59.0 / 60 + MovementPrediction.limit, accuracy: 1e-6, "Never further than the limit")
        assertClose(ahead[.rightWrist], joints[.rightWrist]!, 0.12)
    }

    func testSwingSpeedWithDepth() throws {
        var player = SyntheticPlayer()
        player.spaceNoise = 0.02
        let (profile, tracker, _) = try XCTUnwrap(calibrate(&player))
        for speed in [10.0, 17, 24, 33] {
            for (rate, allowed) in [(60.0, 0.2), (120, 0.2)] {
                var play = CameraPlay(profile: profile, tracker: tracker, geometry: .init(), focalLength: player.focalLength, assist: .real)
                let swing = SyntheticPlayer.Swing(speed: speed), real = swing.peak(height: player.height)
                for i in 0..<Int(swing.duration * rate * 5) {
                    let t = Double(i) / rate
                    let now = swing.at(t.truncatingRemainder(dividingBy: swing.duration), height: player.height)
                    _ = play.process(player.reading(now.joints, time: 1000 + t, racket: now.racket))
                }
                let seen = play.swings.map { String(format: "%.1f", $0.speed) }.joined(separator: " ")
                print("speed at \(Int(rate)) fps: real \(String(format: "%.1f", real)), seen \(seen)")
                XCTAssertEqual(play.swings.count, 5, "\(speed) m/s at \(rate)")
                for found in play.swings {
                    XCTAssertTrue(found.isForehand)
                    XCTAssertTrue(found.speedHasDepth)
                    XCTAssertEqual(found.speed, real, accuracy: allowed * real)
                }
            }
        }
    }

    func testReadsBlazePose() throws {
        // A close-up leaning by 20° around a player in the middle of the left half.
        let closeUp = CloseUp(center: PicturePoint(0.3, 0.05), angle: .pi / 2 + 0.35, side: 0.9)
        var points = [Float](repeating: 0, count: 39 * 5), space = [Float](repeating: 0, count: 39 * 3)
        var heat = [Float](repeating: -20, count: 39 * 64 * 64)
        func set(_ i: Int, _ x: Double, _ y: Double) {
            points[i * 5] = Float(x); points[i * 5 + 1] = Float(y); points[i * 5 + 3] = 5
        }
        for i in 0..<39 { set(i, 128, 128) }
        // Right shoulder: on the left in the picture, above the hips.
        set(12, 100, 60)
        space[12 * 3] = -0.18; space[12 * 3 + 1] = -0.5; space[12 * 3 + 2] = 0.1
        // The warm spot lies one cell further right.
        heat[12 * 4096 + 15 * 64 + 26] = 8
        set(34, 128, 20)
        let result = try XCTUnwrap(BlazePoseResult(points: points, score: 0.9, heat: heat, space: space, closeUp: closeUp, time: 5))
        let shoulder = try XCTUnwrap(result.reading.points[.rightShoulder]), wanted = closeUp.point(104 / 256.0, 1 - 60 / 256.0)
        XCTAssertEqual(shoulder.x, wanted.x, accuracy: 0.002)
        XCTAssertEqual(shoulder.y, wanted.y, accuracy: 0.002)
        // Turned back, the shoulder is where the picture shows it from the hips.
        let hips = closeUp.point(0.5, 0.5), flat = shoulder - hips, s = try XCTUnwrap(result.reading.space[.rightShoulder])
        XCTAssertEqual(atan2(s.y, s.x), atan2(flat.y, flat.x), accuracy: 0.08)
        XCTAssertEqual(s.z, 0.1, accuracy: 1e-6)
        XCTAssertEqual(result.next.angle, closeUp.angle, accuracy: 1e-6, "Follows the lean of the body")
        XCTAssertEqual(result.next.side, 2.5 * 108 / 256 * 0.9, accuracy: 1e-6)
        XCTAssertNil(BlazePoseResult(points: points, score: 0.1, heat: heat, space: space, closeUp: closeUp, time: 5))
        // Upright, the player's right is on the left side of the picture.
        let level = CloseUp(center: .init(0, 0), angle: .pi / 2, side: 1)
        XCTAssertGreaterThan(level.point(0.2, 0.5).x, 0)
    }
}
