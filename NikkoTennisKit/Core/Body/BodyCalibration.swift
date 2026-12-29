import Foundation

/// Leads the player through the camera calibration. It only decides what to say and when a
/// step is done; speaking and drawing are done elsewhere.
struct BodyCalibration: Sendable {
    enum Step: String, CaseIterable, Sendable {
        case findBody, stand, armsOut
        case walkLeft, backFromLeft, walkRight, backFromRight
        case sideRight, sideLeft, openStance, closedStance, squat
        case holdObject

        var pose: LearnedPose? {
            switch self {
            case .stand: return .standing
            case .sideRight: return .sideRight
            case .sideLeft: return .sideLeft
            case .openStance: return .openStance
            case .closedStance: return .closedStance
            case .squat: return .squat
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .findBody: return "Step back"
            case .stand: return "Stand straight"
            case .armsOut: return "Arms out"
            case .walkLeft: return "Walk left"
            case .walkRight: return "Walk right"
            case .backFromLeft, .backFromRight: return "Back to the middle"
            case .sideRight: return "Side-on right"
            case .sideLeft: return "Side-on left"
            case .openStance: return "Open stance"
            case .closedStance: return "Closed stance"
            case .squat: return "Squat"
            case .holdObject: return "Show your racket"
            }
        }

        func instruction(_ hand: Handedness) -> String {
            let playing = hand == .right ? "right" : "left", other = hand == .right ? "left" : "right"
            switch self {
            case .findBody: return "Step back until I can see you from head to feet."
            case .stand: return "Good. Stand straight, facing the camera, arms down. Hold still."
            case .armsOut: return "Stretch both arms out to the sides, like a T. Hold still."
            case .walkLeft: return "Now walk slowly to your left, until I say stop."
            case .walkRight: return "Now walk slowly to your right, until I say stop."
            case .backFromLeft, .backFromRight: return "Stop. Come back to the middle."
            case .sideRight: return "Turn your whole body to your right, so your left shoulder points at the camera. Hold still."
            case .sideLeft: return "Now turn to your left, so your right shoulder points at the camera. Hold still."
            case .openStance:
                return "Open stance. Feet wide apart, side by side, facing the camera. Turn only your shoulders to the \(playing), as for a forehand. Hold still."
            case .closedStance:
                return "Closed stance. Step towards the camera with your \(other) foot and turn your shoulders to the \(playing). Hold still."
            case .squat: return "Face the camera and bend your knees, as if you sit down on a low chair. Hold still."
            case .holdObject:
                return "Last step. Hold your racket up next to your head in your \(playing) hand, strings facing the camera. If you play without a racket, show me your open palm."
            }
        }
    }

    enum Event: Equatable, Sendable {
        case say(String)
        case done(Step, score: Int?)
        case finished(BodyProfile)
    }

    private(set) var step = Step.findBody
    private(set) var profile: BodyProfile
    /// 0...1 within the current step.
    private(set) var progress = 0.0
    private(set) var tracker: BodyTracker

    static let hold = 1.2
    private var hasStarted = false
    private var stepStart: Double?
    private var goodSince: Double?
    private var lastGood: Double?
    private var lastSeen: Double?
    private var hintAt: Double?
    private var farthest = 0.0
    private var samples: [PoseFeatures] = []
    private var confidences: [Double] = []
    private var movements: [Double] = []
    private var measured: [BodyLengths] = []
    private var vote = HeldObjectVote()

    init(handedness: Handedness, height: Double, focalLength: Double, engine: BodyEngine = .apple) {
        profile = BodyProfile(handedness: handedness, height: height)
        profile.engine = engine
        tracker = BodyTracker(lengths: profile.lengths, focalLength: focalLength)
    }

    static func share(of step: Step) -> Double { Double(Step.allCases.firstIndex(of: step) ?? 0) / Double(Step.allCases.count) }

    /// - Parameter isSpeaking: nothing is judged while the player is still listening.
    mutating func process(_ reading: BodyReading, isSpeaking: Bool) -> [Event] {
        let time = reading.time
        if !hasStarted {
            hasStarted = true
            return begin(.findBody, time)
        }
        let body = tracker.process(reading)
        if body != nil { lastSeen = time }
        if isSpeaking {
            // The step's time starts when the voice has finished.
            stepStart = time
            forget()
            return []
        }
        let start = stepStart ?? time
        stepStart = start
        switch step {
        case .walkLeft, .walkRight: return walk(body, time, start)
        case .backFromLeft, .backFromRight:
            return hold(body.map { abs($0.position.x) < 0.3 } ?? false, for: 0.5, reading, body, time)
        case .findBody:
            return hold(reading.seesWholeBody, for: 0.8, reading, body, time)
        default:
            guard let body, isRight(body, reading) else { return hold(false, for: Self.hold, reading, nil, time) }
            return hold(true, for: Self.hold, reading, body, time)
        }
    }

    /// Goes on without this step.
    mutating func skip(at time: Double) -> [Event] {
        if step == .stand { return [.say("I need this step. " + step.instruction(profile.handedness))] }
        return next(time, score: nil)
    }

    // MARK: Judging

    private func isRight(_ body: BodyPose, _ reading: BodyReading) -> Bool {
        guard body.movement < 0.35 else { return false }
        if step == .holdObject {
            let hand = profile.handedness
            return body[.wrist(hand)].y > (body[.leftHip].y + body[.rightHip].y) / 2 + 0.25
        }
        guard let f = body.features else { return false }
        let standing = profile.poses[.standing]
        let turn = abs(f.shoulderTurn - (standing?.shoulderTurn ?? 0))
        let low = (standing?.hipHeight ?? f.hipHeight) - f.hipHeight
        switch step {
        case .stand: return reading.seesWholeBody && abs(f.shoulderTurn) < 0.6
        case .armsOut:
            let level = [Handedness.left, .right].allSatisfy { abs(body[.wrist($0)].y - body[.shoulder($0)].y) < 0.25 }
            let wide = abs(body[.leftWrist].x - body[.rightWrist].x) > 0.6 * profile.height
            return level && wide
        case .sideRight: return turn > 0.8
        case .sideLeft:
            return turn > 0.8 && (profile.poses[.sideRight].map { f.distance(to: $0) > 0.5 } ?? true)
        case .openStance: return turn > 0.35 && abs(f.feetAcross) > 0.25 && low < 0.3
        case .closedStance:
            return turn > 0.35 && (profile.poses[.openStance].map { f.distance(to: $0) > 0.45 } ?? true)
        case .squat: return low > 0.12 && turn < 0.6
        default: return false
        }
    }

    private var correction: String {
        let other = profile.handedness == .right ? "left" : "right"
        switch step {
        case .findBody: return "I can't see your feet or head yet. Step back, or tilt the phone."
        case .stand: return "Stand still and face the camera."
        case .armsOut: return "Lift both arms to shoulder height."
        case .backFromLeft, .backFromRight: return "Come back to where you started."
        case .sideRight, .sideLeft: return "Turn further. Your shoulders should be in line with the camera."
        case .openStance: return "Put your feet further apart and turn your shoulders more."
        case .closedStance: return "Take a bigger step towards the camera with your \(other) foot."
        case .squat: return "Go a little lower."
        case .holdObject: return "Lift your hand to shoulder height and hold it still."
        case .walkLeft, .walkRight: return "Keep walking."
        }
    }

    private mutating func hold(_ isGood: Bool, for duration: Double, _ reading: BodyReading, _ body: BodyPose?, _ time: Double) -> [Event] {
        guard isGood else {
            // One bad picture doesn't count.
            if let last = lastGood, time - last > 0.3 { forget() }
            guard goodSince == nil, let start = stepStart, time - max(start, hintAt ?? 0) > 7 else { return [] }
            hintAt = time
            return [.say(correction)]
        }
        let since = goodSince ?? time
        goodSince = since
        lastGood = time
        collect(reading, body)
        progress = min((time - since) / duration, 1)
        guard time - since >= duration else { return [] }
        return finishStep(time)
    }

    private mutating func collect(_ reading: BodyReading, _ body: BodyPose?) {
        guard let body else { return }
        if let features = body.features { samples.append(features) }
        confidences.append(body.confidence)
        movements.append(body.movement)
        if step == .stand || step == .armsOut { measureLimbs() }
        if step == .holdObject { vote.add(reading, hand: tracker.points[.wrist(profile.handedness)], scale: tracker.scale) }
    }

    private mutating func measureLimbs() {
        if step == .stand { tracker.measureScale(height: profile.height) }
        guard let scale = tracker.scale else { return }
        func mean(_ a: Double?, _ b: Double?, _ old: Double) -> Double {
            guard let a, let b else { return old }
            // Far from average means a joint was misplaced, not an unusual body.
            return min(max((a + b) / 2, old * 0.75), old * 1.25)
        }
        let average = BodyLengths(height: profile.height)
        var new = profile.lengths
        if step == .stand {
            let p = tracker.points
            if let a = p[.leftShoulder], let b = p[.rightShoulder], let c = p[.leftHip], let d = p[.rightHip] {
                let torso = ((a + b) * 0.5 - (c + d) * 0.5).length / scale
                new.torso = mean(torso, torso, average.torso)
            }
            let shoulders = tracker.seenLength(.leftShoulder, .rightShoulder), hips = tracker.seenLength(.leftHip, .rightHip)
            new.shoulders = mean(shoulders, shoulders, average.shoulders)
            new.hips = mean(hips, hips, average.hips)
            new.thigh = mean(tracker.seenLength(.leftHip, .leftKnee), tracker.seenLength(.rightHip, .rightKnee), average.thigh)
            new.shin = mean(tracker.seenLength(.leftKnee, .leftAnkle), tracker.seenLength(.rightKnee, .rightAnkle), average.shin)
        } else {
            new.upperArm = mean(tracker.seenLength(.leftShoulder, .leftElbow), tracker.seenLength(.rightShoulder, .rightElbow), average.upperArm)
            new.forearm = mean(tracker.seenLength(.leftElbow, .leftWrist), tracker.seenLength(.rightElbow, .rightWrist), average.forearm)
        }
        measured.append(new)
    }

    private static func median(_ all: [BodyLengths], _ key: KeyPath<BodyLengths, Double>) -> Double {
        all.map { $0[keyPath: key] }.sorted()[all.count / 2]
    }

    // MARK: Walking

    private mutating func walk(_ body: BodyPose?, _ time: Double, _ start: Double) -> [Event] {
        let side: Double = step == .walkLeft ? -1 : 1
        if let body { farthest = max(farthest, body.position.x * side) }
        progress = min(farthest / 1.5, 0.95)
        let isGone = lastSeen.map { time - $0 > 0.5 } ?? true
        // A small room: stop at the wall.
        let isStuck = time - start > 12
        guard (isGone && farthest > 0.25) || isStuck else {
            if farthest < 0.2, time - max(start, hintAt ?? 0) > 5 {
                hintAt = time
                return [.say(correction)]
            }
            return []
        }
        if step == .walkLeft { profile.reachLeft = farthest } else { profile.reachRight = farthest }
        return next(time, score: nil)
    }

    // MARK: Moving on

    private mutating func finishStep(_ time: Double) -> [Event] {
        var score: Int?
        if let pose = step.pose, let average = PoseFeatures.average(samples) {
            let others = profile.poses.filter { $0.key != pose }.values.map { average.distance(to: $0) }
            let seen = confidences.reduce(0, +) / Double(max(confidences.count, 1))
            let spread = samples.map { $0.distance(to: average) }.reduce(0, +) / Double(samples.count)
            let distinct = min((others.min() ?? 1) / 0.8, 1)
            let clear: Double = min(seen / 0.8, 1), steady: Double = max(1 - spread * 2.5, 0)
            let total: Double = 0.4 * clear + 0.3 * steady + 0.3 * distinct
            score = Int((100 * total).rounded())
            profile.poses[pose] = average
            profile.scores[pose] = score
        }
        if step == .stand || step == .armsOut, !measured.isEmpty {
            if step == .stand {
                for key in [\BodyLengths.torso, \.shoulders, \.hips, \.thigh, \.shin] { profile.lengths[keyPath: key] = Self.median(measured, key) }
                tracker.setHome()
            } else {
                for key in [\BodyLengths.upperArm, \.forearm] { profile.lengths[keyPath: key] = Self.median(measured, key) }
            }
            tracker.lengths = profile.lengths
        }
        if step == .holdObject { profile.held = vote.result }
        return next(time, score: score)
    }

    private mutating func next(_ time: Double, score: Int?) -> [Event] {
        let done = Event.done(step, score: score)
        guard let index = Step.allCases.firstIndex(of: step), index + 1 < Step.allCases.count else {
            profile.createdAt = Date()
            return [done, .finished(profile)]
        }
        return [done] + begin(Step.allCases[index + 1], time)
    }

    private mutating func begin(_ new: Step, _ time: Double) -> [Event] {
        step = new
        stepStart = time
        hintAt = nil
        farthest = 0
        progress = 0
        measured = []
        vote = HeldObjectVote()
        forget()
        return [.say(new.instruction(profile.handedness))]
    }

    private mutating func forget() {
        goodSince = nil
        lastGood = nil
        progress = step == .walkLeft || step == .walkRight ? progress : 0
        samples = []
        confidences = []
        movements = []
        if step == .holdObject { vote = HeldObjectVote() }
    }
}

/// Asks for learned positions in a mixed order and counts how many are recognised, so the
/// player sees how far to trust the calibration.
struct PoseCheck: Sendable {
    enum Event: Equatable, Sendable {
        case say(String)
        case judged(LearnedPose, Bool)
        case finished
    }

    struct Result: Equatable, Sendable {
        var pose: LearnedPose
        var wasRecognised: Bool
    }

    static let patience = 6.0
    let order: [LearnedPose]
    private(set) var results: [Result] = []
    private var asked = false
    private var start: Double?
    private var matching: Double?

    init(profile: BodyProfile, rounds: Int = 2) {
        var generator = SystemRandomNumberGenerator()
        self.init(profile: profile, rounds: rounds, using: &generator)
    }

    init(profile: BodyProfile, rounds: Int, using generator: inout some RandomNumberGenerator) {
        var order: [LearnedPose] = []
        for _ in 0..<rounds {
            var round = LearnedPose.allCases.filter { profile.poses[$0] != nil }.shuffled(using: &generator)
            // Never the same position twice in a row: it would count without moving.
            if round.count > 1, round.first == order.last { round.swapAt(0, 1) }
            order += round
        }
        self.order = order
    }

    var current: LearnedPose? { results.count < order.count ? order[results.count] : nil }
    var recognised: Int { results.filter(\.wasRecognised).count }

    mutating func process(_ pose: LearnedPose?, time: Double, isSpeaking: Bool) -> [Event] {
        guard let wanted = current else { return [] }
        if !asked {
            asked = true
            start = nil
            matching = nil
            return [.say(wanted.title)]
        }
        if isSpeaking { return [] }
        let begin = start ?? time
        start = begin
        if pose == wanted {
            let since = matching ?? time
            matching = since
            if time - since > 0.6 { return judge(wanted, true) }
        } else { matching = nil }
        return time - begin > Self.patience ? judge(wanted, false) : []
    }

    private mutating func judge(_ pose: LearnedPose, _ isRight: Bool) -> [Event] {
        results.append(Result(pose: pose, wasRecognised: isRight))
        asked = false
        return [.judged(pose, isRight)] + (current == nil ? [.finished] : [])
    }
}
