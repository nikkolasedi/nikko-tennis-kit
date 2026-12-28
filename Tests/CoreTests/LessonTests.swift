import XCTest
#if canImport(NikkoCore)
@testable import NikkoCore
#else
@testable import NikkoTennisKit
#endif

final class LessonTests: XCTestCase {
    private func pose(_ clip: DemoClip, _ time: Double, _ hand: Handedness) -> SwingPose {
        let frame = clip.frame(at: time, handedness: hand)
        return SwingPose(orientation: frame.orientation, hand: frame.hand - Court.handHome(hand), handedness: hand)
    }

    func testDemonstrationsShowWhatTheyTeach() {
        for hand in Handedness.allCases {
            XCTAssertTrue(pose(.racketBack, 2, hand).isIn(.racketBack))
            XCTAssertTrue(pose(.openToNet, 2.2, hand).isIn(.openToNet))
            XCTAssertTrue(pose(.pushThrough, 2.2, hand).isIn(.pushThrough))
            XCTAssertTrue(pose(.finish, 2.2, hand).isIn(.finish))
            XCTAssertFalse(pose(.racketBack, 0, hand).isIn(.racketBack))
            // The calibration poses must be the ones the calibration asks for.
            let mapper = CoordinateMapper(calibration: .assumedAlignment(handedness: hand), geometry: .init())
            let upright = mapper.pose(attitude: SyntheticMotion.upright).orientation
            XCTAssertLessThan(DemoClip.holdUpright.frame(at: 2, handedness: hand).orientation.angle(to: upright), 0.01)
            let tipped = DemoClip.tipForward.frame(at: 3, handedness: hand).orientation
            XCTAssertLessThan(tipped.angle(to: upright * Quaternion(axis: .unitX, angle: -.pi / 2)), 0.01)
        }
    }

    func testFigureStaysInOnePiece() {
        for clip in DemoClip.allCases {
            for hand in Handedness.allCases {
                for stance in [Stance.open, .closed] {
                    for t in stride(from: 0.0, to: clip.duration, by: 0.1) {
                        let frame = clip.frame(at: t, handedness: hand, stance: stance)
                        XCTAssertEqual(frame.bones.count, DemoFrame.boneCount)
                        XCTAssertEqual(frame.orientation.norm, 1, accuracy: 1e-6)
                        XCTAssertLessThan((frame.bones[4].to - frame.hand).magnitude, 1e-9)
                        XCTAssertLessThan((frame.bones[3].from - frame.hand).magnitude, 0.95, "\(clip) arm too long at \(t)")
                        XCTAssertTrue(frame.bones.allSatisfy { $0.from.y > 0 && $0.to.y > 0 && $0.from.isFinite && $0.to.isFinite })
                    }
                }
            }
        }
    }

    /// Copies a demonstration for as long as given and counts good repeats.
    private func imitate(_ clip: DemoClip, _ runner: inout LessonRunner, seconds: Double, hand: Handedness = .right) -> [LessonEvent] {
        var events: [LessonEvent] = []
        var before: DemoFrame?
        for i in 0..<Int(seconds * 100) {
            let t = Double(i) / 100
            let frame = clip.frame(at: t, handedness: hand)
            let turned = before.map { $0.orientation.angle(to: frame.orientation) * 100 } ?? 0
            let head = { (f: DemoFrame) in f.hand + f.orientation.act(Vector3(0, 0.41, 0)) }
            let velocity = before.map { (head(frame) - head($0)) * 100 } ?? .zero
            before = frame
            if let event = runner.process(SwingPose(orientation: frame.orientation, hand: frame.hand - Court.handHome(hand), handedness: hand),
                                          headVelocity: velocity, time: t, angularSpeed: turned) { events.append(event) }
        }
        return events
    }

    func testCopyingTheDemonstrationPassesEveryStep() {
        for hand in Handedness.allCases {
            for step in SwingStep.allCases {
                var runner = LessonRunner(lesson: .shadow, level: step.rawValue - 1, handedness: hand)
                let events = imitate(step.clip, &runner, seconds: step.clip.duration * 8.6, hand: hand)
                // The loop runs on a little into the next level.
                XCTAssertEqual(Array(events.prefix(8)), Array(repeating: .good, count: 7) + [.levelDone(level: step.rawValue - 1)], "\(step)")
            }
            var runner = LessonRunner(lesson: .shadow, level: 4, handedness: hand)
            XCTAssertEqual(imitate(.forehand, &runner, seconds: DemoClip.forehand.duration * 8.6, hand: hand).last, .lessonDone)
            XCTAssertTrue(runner.status.isFinished)
        }
    }

    func testHoldingTheWrongPositionGivesOneHint() {
        var practice = StepPractice(step: .racketBack)
        // Behind the player, but strings facing sideways.
        let wrong = Quaternion(columnsX: Vector3(0, -1, 0), y: Vector3(0, 0, 1), z: Vector3(-1, 0, 0))
        let results = (0..<400).compactMap {
            practice.process(SwingPose(orientation: wrong, hand: .zero, handedness: .right), time: Double($0) / 100, angularSpeed: 0.1)
        }
        XCTAssertEqual(results, [.hint("Turn the strings towards the ground")])
    }

    func testStepNeedsTheOneBefore() {
        var practice = StepPractice(step: .openToNet)
        let open = pose(.openToNet, 2.2, .right), away = pose(.finish, 2.2, .right)
        var results: [StepPractice.Result] = []
        for i in 0..<200 {
            if let r = practice.process(i < 100 ? away : open, time: Double(i) / 100, angularSpeed: 1) { results.append(r) }
        }
        XCTAssertEqual(results, [.hint("Start from step 1: racket back")])
    }

    private func shot(_ velocity: Vector3, spin: Vector3 = .zero) -> Shot {
        var shot = Shot(mode: .automatic, handedness: .right,
                        contact: RacketMoment(timestamp: 0, headPosition: Vector3(0.7, 1, 11.3), headVelocity: .zero, faceNormal: .unitZ, isReliable: true),
                        timingOffset: 0, clipped: false, assist: .real)
        shot.ballVelocity = velocity
        shot.ballSpin = spin
        let flight = shot.flight
        shot.landing = flight.bounces.first?.position
        shot.outcome = flight.outcome
        return shot
    }

    func testTargetsJudgeDistanceDirectionAndSpin() {
        var runner = LessonRunner(lesson: .distance, level: 0, handedness: .right)
        XCTAssertEqual(runner.judge(shot(Vector3(0, 7, -24))), .tryAgain)
        XCTAssertEqual(runner.status.feedback, "Too long. Swing a little slower.")
        for _ in 0..<4 { XCTAssertEqual(runner.judge(shot(Vector3(0, 7, -13))), .good) }
        XCTAssertEqual(runner.judge(shot(Vector3(0, 7, -13))), .levelDone(level: 0))
        XCTAssertEqual(runner.status.level, 1)

        var left = LessonRunner(lesson: .direction, level: 1, handedness: .left)
        XCTAssertLessThan(left.status.target!.x, 0, "Mirrored for left-handers")
        XCTAssertEqual(left.judge(shot(Vector3(3, 6, -17))), .tryAgain)
        XCTAssertEqual(left.status.feedback, "Too far right. Turn the strings a little to the left.")

        var topspin = LessonRunner(lesson: .topspin, level: 0, handedness: .right)
        XCTAssertEqual(topspin.judge(shot(Vector3(0, 6, -18), spin: Vector3(-50, 0, 0))), .tryAgain)
        XCTAssertEqual(topspin.judge(shot(Vector3(0, 7, -19), spin: Vector3(-260, 0, 0))), .good, "\(topspin.status)")
    }

    func testEveryTargetCanBeReached() {
        for lesson in Lesson.allCases where lesson.usesBall {
            for (index, level) in lesson.levels.enumerated() {
                guard case .target(let target, let spin) = level.goal else { continue }
                XCTAssertTrue(abs(target.x) + target.halfWidth <= Court.singlesHalfWidth + 0.01, "\(lesson) \(index)")
                XCTAssertTrue(target.z - target.halfDepth >= -Court.halfLength - 0.05 && target.z + target.halfDepth <= -0.9)
                // Some ordinary swing with this lesson's help must do it.
                let assist = BallAssist(power: 3, lift: true, aim: lesson.aim)
                var found = false
                for speed in stride(from: 2.0, through: 9, by: 0.25) where !found {
                    for side in stride(from: -0.35, through: 0.35, by: 0.07) where !found {
                        for brush in [0, 0.5, 1.0, -0.4, -0.8] {
                            let face = Quaternion(axis: .unitY, angle: side).act(Vector3(0, brush < 0 ? 0.25 : (brush > 0 ? -0.25 : 0), -1)).normalized!
                            let hit = Shot(mode: .automatic, handedness: .right,
                                           contact: RacketMoment(timestamp: 0, headPosition: Vector3(0.7, 1, 11.3),
                                                                 headVelocity: Quaternion(axis: .unitY, angle: side).act(Vector3(0, speed * brush, -speed)),
                                                                 faceNormal: face, isReliable: true),
                                           timingOffset: 0, clipped: false, assist: assist)
                            if LessonRunner.problem(hit, target: target, spin: spin, handedness: .right) == nil { found = true }
                        }
                    }
                }
                XCTAssertTrue(found, "\(lesson) level \(index + 1) can't be passed")
            }
        }
    }

    func testDistanceLessonAnswersToSpeed() {
        func depth(_ speed: Double) -> Double {
            Shot(mode: .automatic, handedness: .right,
                 contact: RacketMoment(timestamp: 0, headPosition: Vector3(0.7, 1, 11.3), headVelocity: Vector3(0, 0.1 * speed, -speed),
                                       faceNormal: .unitZ, isReliable: true),
                 timingOffset: 0, clipped: false, assist: BallAssist(power: 3, lift: true, aim: .overNet)).landing?.z ?? 0
        }
        let depths = [3.6, 4.5, 5.5, 6.5].map(depth)
        print("DEPTH", depths)
        XCTAssertEqual(depths, depths.sorted(by: >), "Faster must mean longer")
        XCTAssertLessThan(depths[3], depths[0] - 3)
    }

    private func missingSteps(_ file: String, _ q: Quaternion) throws -> [[Int]] {
        let samples = try SampleFile.read(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(file).samples"))
        let calibration = CalibrationProfile(createdAt: Date(timeIntervalSince1970: 0), source: .guidedCalibration, handedness: .right, deviceToRacket: q)
        let pipeline = TrainingPipeline(calibration: calibration, geometry: .init())
        var check = FullSwingCheck()
        var results: [[Int]] = []
        for sample in samples {
            pipeline.ingest(sample)
            let state = pipeline.snapshot()
            guard let pose = state.pose, let moment = state.moment else { continue }
            if let result = check.process(SwingPose(orientation: pose.orientation, hand: state.handDisplacement, handedness: .right),
                                          headVelocity: moment.headVelocity, time: sample.timestamp) {
                results.append(result.missing.map(\.rawValue))
            }
        }
        print("FOUR STEPS", file, results)
        return results
    }

    func testRealSwingsAreJudgedByWhatThePlayerDid() throws {
        // Nine swings that finish over the shoulder.
        let full = try missingSteps("real-full-swings", Quaternion(w: 0.9980408275579543, x: -0.04800009628021543, y: 0.02000157534939712, z: 0.03479129586644099))
        XCTAssertGreaterThanOrEqual(full.filter(\.isEmpty).count, 5)
        XCTAssertLessThanOrEqual(full.count, 10)
        // Seven swings that stop in front of the player.
        let short = try missingSteps("real-rhythm", Quaternion(w: 0.9979073239176318, x: -0.06387872615280413, y: -0.008898099653474448, z: -0.0046157382077597914))
        XCTAssertEqual(short.count, 7)
        XCTAssertTrue(short.allSatisfy { $0.contains(4) })
    }

    func testBackhandHasItsOwnPower() {
        func speed(_ normal: Vector3) -> Double {
            Shot(mode: .automatic, handedness: .right,
                 contact: RacketMoment(timestamp: 0, headPosition: Vector3(0, 1, 11), headVelocity: Vector3(0, 0, -4), faceNormal: normal, isReliable: true),
                 timingOffset: 0, clipped: false, assist: BallAssist(power: 2, lift: false, backhandPower: 4)).ballSpeed
        }
        XCTAssertEqual(speed(-.unitZ), 2 * speed(.unitZ), accuracy: 1e-9)
    }

    func testLessonRunsInTheLivePipelineAndReachesTheScreen() throws {
        let samples = try SampleFile.read(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/real-full-swings.samples"))
        final class Box: @unchecked Sendable { var events: [LessonEvent] = [] }
        let box = Box()
        let pipeline = TrainingPipeline(calibration: .assumedAlignment(handedness: .right), geometry: .init(), onCue: {
            if case .lesson(let event) = $0 { box.events.append(event) }
        })
        pipeline.teach(.shadow, level: 4)
        pipeline.startRecording()
        samples.forEach(pipeline.ingest)
        XCTAssertGreaterThanOrEqual(box.events.filter { $0 != .tryAgain }.count, 3)
        let status = try XCTUnwrap(pipeline.snapshot().lesson)
        XCTAssertGreaterThan(status.attempts, 5)

        let movie = DemoMovie(clip: .forehand, handedness: .right, stance: .open, offset: .zero)
        XCTAssertEqual(movie.frames[0].count, 10 + 6 * DemoFrame.boneCount)
        XCTAssertEqual(movie.radii.count, DemoFrame.boneCount)
        let message = ScreenMessage(demo: movie)
        XCTAssertLessThan(try message.data().count, 60_000)
        XCTAssertEqual(try JSONDecoder().decode(ScreenMessage.self, from: message.data()), message)
        pipeline.teach(nil, level: 0)
        XCTAssertNil(pipeline.snapshot().lesson)
    }
}
