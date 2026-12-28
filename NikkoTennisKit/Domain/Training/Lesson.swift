import Foundation

/// Area on the far side where the ball should land, court axes, m.
struct CourtTarget: Codable, Equatable, Sendable {
    var x: Double
    var z: Double
    var halfWidth: Double
    var halfDepth: Double

    func contains(_ point: Vector3) -> Bool {
        abs(point.x - x) <= halfWidth + BallPhysics.radius && abs(point.z - z) <= halfDepth + BallPhysics.radius
    }

    var mirrored: CourtTarget { CourtTarget(x: -x, z: z, halfWidth: halfWidth, halfDepth: halfDepth) }
}

struct LessonLevel: Sendable {
    enum Goal: Sendable {
        case step(SwingStep)
        case fullSwing
        /// Land in the target, with at least this much spin in rpm: topspin positive, backspin
        /// negative.
        case target(CourtTarget, spin: Double?)
    }

    var title: String
    var instruction: String
    var goal: Goal
    var clip: DemoClip
    /// Good repeats to pass.
    var needed: Int
}

enum Lesson: String, Codable, CaseIterable, Identifiable, Sendable {
    case shadow, distance, direction, topspin, backspin

    var id: String { rawValue }
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    var title: String {
        switch self {
        case .shadow: return "Forehand in four steps"
        case .distance: return "Control the distance"
        case .direction: return "Aim with the racket face"
        case .topspin: return "Topspin"
        case .backspin: return "Backspin"
        }
    }

    var summary: String {
        switch self {
        case .shadow: return "Learn each step without a ball, then join them."
        case .distance: return "Find out how hard to swing."
        case .direction: return "Down the line, middle and cross-court."
        case .topspin: return "Brush up so the ball dips into the court."
        case .backspin: return "Brush down so the ball floats and stays low."
        }
    }

    var usesBall: Bool { self != .shadow }

    /// Swing slowly enough in lesson 2 and the ball stays short, so the angle must not make
    /// up for the speed there.
    var aim: BallAssist.Aim { self == .distance ? .overNet : .deep }

    /// The animated player stands beside the user, on the side away from the racket, so
    /// neither hides the other. Further away when a ball is in play.
    func demoOffset(_ handedness: Handedness) -> Vector3 {
        Vector3((usesBall ? 2 : 1.3) * (handedness == .right ? -1 : 1), 0, 0)
    }

    private static let repeats = 8
    private static let hits = 5

    /// For right-handers; targets are mirrored for left-handers.
    var levels: [LessonLevel] {
        switch self {
        case .shadow:
            return SwingStep.allCases.map {
                LessonLevel(title: "Step \($0.rawValue): \($0.title)", instruction: $0.instruction, goal: .step($0), clip: $0.clip, needed: Self.repeats)
            } + [LessonLevel(title: "All four steps", instruction: "Now the whole swing in one go, at your own speed.",
                             goal: .fullSwing, clip: .forehand, needed: Self.repeats)]
        case .distance:
            return [level("Just over the net", "Swing gently. The ball should land in the front of the court.", 0, -3.6, 4.1, 2.4),
                    level("To the service line", "A little faster now.", 0, -6.9, 4.1, 1.9),
                    level("Deep", "Swing through. Land close to the baseline.", 0, -9.7, 4.1, 2.1)]
        case .direction:
            return [level("Middle", "Strings straight to the net at the hit.", 0.4, -7.2, 1.5, 4.4),
                    level("Down the line", "Strings a little towards your racket side.", 2.8, -7.2, 1.3, 4.4),
                    level("Cross-court", "Hit a little earlier, strings towards the other side.", -2.6, -7.2, 1.5, 4.4),
                    level("Short cross-court", "The same angle, but softer.", -2.9, -4.4, 1.2, 2.4)]
        case .topspin:
            return [level("Brush up", "Start low, end high. The strings brush up the back of the ball.", 0, -6.9, 4.1, 5, spin: 1800, clip: .topspin),
                    level("Topspin deep", "The same brush, with more speed.", 0, -8.9, 4.1, 3, spin: 2400, clip: .topspin)]
        case .backspin:
            return [level("Cut under", "Start high, strings a little open, and cut down through the ball.", 0, -6.9, 4.1, 5, spin: -600, clip: .backspin),
                    level("Low and controlled", "Keep it short of the service line.", 0, -4.2, 4.1, 2.6, spin: -900, clip: .backspin)]
        }
    }

    private func level(_ title: String, _ instruction: String, _ x: Double, _ z: Double, _ halfWidth: Double, _ halfDepth: Double,
                       spin: Double? = nil, clip: DemoClip = .forehand) -> LessonLevel {
        LessonLevel(title: title, instruction: instruction,
                    goal: .target(CourtTarget(x: x, z: z, halfWidth: halfWidth, halfDepth: halfDepth), spin: spin),
                    clip: clip, needed: Self.hits)
    }
}

/// What the screens show about a running lesson.
struct LessonStatus: Codable, Equatable, Sendable {
    var lesson: Lesson
    var level: Int
    var levelCount: Int
    var title: String
    var instruction: String
    var count = 0
    var needed: Int
    var attempts = 0
    /// Praise or what to change, for the latest repeat.
    var feedback: String?
    var wasGood: Bool?
    var checks: [SwingPose.Check] = []
    var target: CourtTarget?
    var clip: DemoClip
    var isFinished = false
}

enum LessonEvent: Equatable, Sendable {
    case good, tryAgain, levelDone(level: Int), lessonDone
}

/// Leads a player through the levels of one lesson.
struct LessonRunner: Sendable {
    let lesson: Lesson
    let handedness: Handedness
    private(set) var status: LessonStatus
    private let levels: [LessonLevel]
    private var practice: StepPractice?
    private var swing = FullSwingCheck()

    init(lesson: Lesson, level: Int, handedness: Handedness) {
        self.lesson = lesson
        self.handedness = handedness
        levels = lesson.levels
        let start = min(max(level, 0), levels.count - 1)
        status = LessonStatus(lesson: lesson, level: start, levelCount: levels.count, title: "", instruction: "", needed: 1, clip: .forehand)
        open(start)
    }

    private mutating func open(_ index: Int) {
        let level = levels[index]
        status = LessonStatus(lesson: lesson, level: index, levelCount: levels.count, title: level.title,
                              instruction: level.instruction, needed: level.needed, clip: level.clip)
        practice = nil
        swing = FullSwingCheck()
        switch level.goal {
        case .step(let step): practice = StepPractice(step: step)
        case .fullSwing: break
        case .target(let target, _): status.target = handedness == .right ? target : target.mirrored
        }
    }

    mutating func process(_ pose: SwingPose, headVelocity: Vector3, time: Double, angularSpeed: Double) -> LessonEvent? {
        guard !status.isFinished else { return nil }
        switch levels[status.level].goal {
        case .step:
            let result = practice?.process(pose, time: time, angularSpeed: angularSpeed)
            status.checks = practice?.checks ?? []
            switch result {
            case .done: return finishRepeat(good: true, feedback: "Good!")
            case .hint(let text): return finishRepeat(good: false, feedback: text)
            case nil: return nil
            }
        case .fullSwing:
            guard let result = swing.process(pose, headVelocity: headVelocity, time: time) else { return nil }
            status.checks = SwingStep.allCases.map {
                SwingPose.Check(title: $0.title, hint: $0.instruction, error: result.missing.contains($0) ? 2 : 0)
            }
            return finishRepeat(good: result.isComplete,
                                feedback: result.missing.first.map { "Missing: step \($0.rawValue), \($0.title.lowercased())" } ?? "All four steps!")
        case .target:
            return nil
        }
    }

    mutating func judge(_ shot: Shot) -> LessonEvent? {
        guard !status.isFinished, case .target(_, let spin) = levels[status.level].goal, let target = status.target else { return nil }
        let problem = Self.problem(shot, target: target, spin: spin, handedness: handedness)
        return finishRepeat(good: problem == nil, feedback: problem ?? "In the target!")
    }

    static func problem(_ shot: Shot, target: CourtTarget, spin: Double?, handedness: Handedness) -> String? {
        if shot.outcome == .net { return "Net. Open the strings a little or swing faster." }
        guard let landing = shot.landing, landing.z < 0 else { return "Didn't cross the net. Swing towards it." }
        if landing.z > target.z + target.halfDepth + BallPhysics.radius { return "Too short. Swing a little faster." }
        if landing.z < target.z - target.halfDepth - BallPhysics.radius { return "Too long. Swing a little slower." }
        if !target.contains(landing) {
            return landing.x < target.x ? "Too far left. Turn the strings a little to the right."
                : "Too far right. Turn the strings a little to the left."
        }
        let rpm = shot.topspin * 60 / (2 * .pi)
        if let spin, spin > 0, rpm < spin { return "More topspin: \(Int(max(rpm, 0))) of \(Int(spin)) rpm. Brush up more." }
        if let spin, spin < 0, rpm > spin { return "More backspin: \(Int(max(-rpm, 0))) of \(Int(-spin)) rpm. Cut down more." }
        return nil
    }

    private mutating func finishRepeat(good: Bool, feedback: String) -> LessonEvent {
        status.attempts += 1
        status.feedback = feedback
        status.wasGood = good
        guard good else { return .tryAgain }
        status.count += 1
        guard status.count >= status.needed else { return .good }
        let done = status.level
        if done + 1 < levels.count {
            open(done + 1)
            status.feedback = "Level done. Next one!"
            status.wasGood = true
            return .levelDone(level: done)
        }
        status.isFinished = true
        return .lessonDone
    }

    /// Moves on without passing, or back.
    mutating func select(level: Int) {
        guard levels.indices.contains(level) else { return }
        open(level)
    }
}
