import Foundation

/// The four steps of a forehand. Limits are starting values taken from one player's real
/// forehands. A coach should review them before they are used to teach.
enum SwingStep: Int, Codable, CaseIterable, Sendable {
    case racketBack = 1, openToNet, pushThrough, finish

    var title: String {
        switch self {
        case .racketBack: return "Racket back"
        case .openToNet: return "Pull forward"
        case .pushThrough: return "Push through"
        case .finish: return "Finish over the shoulder"
        }
    }

    var instruction: String {
        switch self {
        case .racketBack: return "Turn and take the racket behind you, strings facing the ground."
        case .openToNet: return "Pull the racket forward until the strings face the net. Eyes on the ball."
        case .pushThrough: return "Push hand and racket towards the net. Keep the strings facing it."
        case .finish: return "The ball is gone. Let the racket swing up and over your other shoulder."
        }
    }

    var clip: DemoClip {
        switch self {
        case .racketBack: return .racketBack
        case .openToNet: return .openToNet
        case .pushThrough: return .pushThrough
        case .finish: return .finish
        }
    }
}

/// ESTIMATED racket position in terms a player understands. x is the racket side for both
/// hands.
struct SwingPose: Sendable {
    /// From the grip to the tip.
    var tip: Vector3
    /// Out of the strings' hitting side in a forehand.
    var face: Vector3
    /// Hand from its home position, m.
    var hand: Vector3

    init(orientation: Quaternion, hand: Vector3, handedness: Handedness) {
        let mirror = Vector3(handedness == .right ? 1 : -1, 1, 1)
        tip = orientation.act(.unitY) * mirror
        face = -orientation.act(.unitZ) * mirror
        self.hand = hand * mirror
    }

    private static func angle(_ a: Vector3, _ b: Vector3) -> Double {
        acos(min(max((a.normalized ?? .zero).dot(b), -1), 1))
    }

    struct Check: Codable, Equatable, Sendable {
        var title: String
        var hint: String
        /// 1 is exactly at the limit, less is better.
        var error: Double
        var isMet: Bool { error <= 1 }
    }

    func checks(for step: SwingStep) -> [Check] {
        switch step {
        case .racketBack:
            return [Check(title: "Strings to the ground", hint: "Turn the strings towards the ground",
                          error: Self.angle(face, -.unitY) / (55.0).radians),
                    Check(title: "Tip behind you", hint: "Point the racket further behind you",
                          error: tip.x < -0.1 ? 1.6 : Self.angle(tip, .unitZ) / (55.0).radians)]
        case .openToNet, .pushThrough:
            return [Check(title: "Strings to the net", hint: "Turn the strings towards the net",
                          error: Self.angle(face, -.unitZ) / (32.0).radians),
                    Check(title: "Racket beside you", hint: "Keep the racket beside you, not in front",
                          error: Self.angle(tip, .unitX) / (55.0).radians)]
        case .finish:
            return [Check(title: "Racket across the body", hint: "Bring the racket across to your other side",
                          error: tip.x < 0.25 ? 0 : 1 + tip.x),
                    Check(title: "Tip behind your shoulder", hint: "Let the tip drop behind your other shoulder",
                          error: tip.z > 0.25 && tip.y > -0.3 ? 0 : 1.5)]
        }
    }

    func isIn(_ step: SwingStep) -> Bool { checks(for: step).allSatisfy(\.isMet) }
}

/// Counts repeats of a single step, done slowly and held for a moment.
struct StepPractice: Sendable {
    enum Result: Equatable, Sendable { case done, hint(String) }

    static let holdTime = 0.25
    /// The step before must have been shown this recently, s.
    static let startTime = 5.0
    /// The hand must travel this far towards the net in step 3, m.
    static let pushDistance = 0.18

    let step: SwingStep
    private(set) var checks: [SwingPose.Check] = []
    private var isArmed = false
    private var heldSince: Double?
    private var restingSince: Double?
    private var hasHinted = false
    private var startSeen: Double?
    /// Hand position when the push began.
    private var pushStart: Double?

    init(step: SwingStep) { self.step = step }

    mutating func process(_ pose: SwingPose, time: Double, angularSpeed: Double) -> Result? {
        checks = pose.checks(for: step)
        let inPose = checks.allSatisfy(\.isMet)
        trackStart(pose, time: time)

        if step == .pushThrough {
            let travelled = (pushStart ?? pose.hand.z) - pose.hand.z
            checks.append(SwingPose.Check(title: "Push forward", hint: "Push your whole hand further towards the net",
                                          error: travelled >= Self.pushDistance ? 0 : 2 - max(travelled, 0) / Self.pushDistance))
        }
        let isRight = checks.allSatisfy(\.isMet)
        if !isArmed {
            // Leave the position before the next repeat counts.
            let isAway = step == .pushThrough ? (pushStart != nil && !isRight) : checks.contains { $0.error > 1.25 }
            if isAway { isArmed = true; hasHinted = false }
            heldSince = nil
            return nil
        }
        if isRight || (step != .pushThrough && inPose) {
            guard angularSpeed < 3 else { heldSince = nil; return nil }
            let since = heldSince ?? time
            heldSince = since
            guard time - since >= Self.holdTime else { return nil }
            heldSince = nil
            isArmed = false
            pushStart = nil
            if let before = SwingStep(rawValue: step.rawValue - 1), startSeen == nil {
                return .hint("Start from step \(before.rawValue): \(before.title.lowercased())")
            }
            startSeen = nil
            return .done
        }
        heldSince = nil
        // Holding still in the wrong position: say what is missing, once. Waiting at the
        // start of the push is fine.
        let isWaiting = step == .pushThrough && checks.dropLast().allSatisfy(\.isMet) && (checks.last?.error ?? 0) > 1.7
        restingSince = angularSpeed < 0.6 && !isWaiting ? (restingSince ?? time) : nil
        if let restingSince, time - restingSince > 0.8, !hasHinted, let worst = checks.max(by: { $0.error < $1.error }) {
            hasHinted = true
            return .hint(worst.hint)
        }
        return nil
    }

    private mutating func trackStart(_ pose: SwingPose, time: Double) {
        guard let before = SwingStep(rawValue: step.rawValue - 1) else { return }
        // Steps 3 and 4 may both begin at the open racket.
        let wanted: SwingStep = before == .pushThrough ? .openToNet : before
        if pose.isIn(wanted) {
            startSeen = time
            if step == .pushThrough { pushStart = max(pushStart ?? pose.hand.z, pose.hand.z) }
        }
        if let seen = startSeen, time - seen > Self.startTime {
            startSeen = nil
            pushStart = nil
        }
    }
}

/// Follows a whole swing at full speed and says which step was missing.
struct FullSwingCheck: Sendable {
    struct Result: Equatable, Sendable {
        var missing: [SwingStep]
        var isComplete: Bool { missing.isEmpty }
    }

    /// From the racket behind the player to the finish, s.
    static let maximumDuration = 3.0
    static let minimumForwardSpeed = 1.5
    /// The head must go this far towards the net with the strings facing it, m.
    static let straightDistance = 0.22

    private var backAt: Double?
    private var strokeAt: Double?
    private var straight = 0.0
    private var hadBack = false
    private var hadOpen = false
    private var lastTime: Double?

    init() {}

    mutating func process(_ pose: SwingPose, headVelocity: Vector3, time: Double) -> Result? {
        let dt = lastTime.map { min(time - $0, 0.05) } ?? 0
        lastTime = time
        if pose.isIn(.racketBack) { backAt = time }
        let forward = -headVelocity.z

        guard let started = strokeAt else {
            if forward >= Self.minimumForwardSpeed {
                strokeAt = time
                straight = 0
                hadOpen = false
                hadBack = backAt.map { time - $0 < 1 } ?? false
            }
            return nil
        }
        if pose.isIn(.racketBack), time - started < 0.4 { hadBack = true }
        let facing = pose.checks(for: .openToNet)[0].error
        if facing <= 1 { hadOpen = true }
        if facing <= 1.3, forward > 0 { straight += forward * dt }
        let finished = hadOpen && forward < Self.minimumForwardSpeed && pose.isIn(.finish)
        guard finished || time - started > Self.maximumDuration / 2 else { return nil }

        var missing: [SwingStep] = []
        if !hadBack { missing.append(.racketBack) }
        if !hadOpen { missing.append(.openToNet) }
        if straight < Self.straightDistance { missing.append(.pushThrough) }
        if !finished { missing.append(.finish) }
        strokeAt = nil
        backAt = nil
        // A small twitch is not a failed swing.
        return straight < 0.1 && missing.count >= 3 ? nil : Result(missing: missing)
    }
}
