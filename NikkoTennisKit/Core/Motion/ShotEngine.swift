import Foundation

/// Things that must be heard or felt immediately.
enum ShotCue: Equatable, Sendable {
    /// Beeps are due after these many seconds; the last one is the hit.
    case rhythm(beats: [Double])
    case hit(Shot)
    case missed
    case lesson(LessonEvent)
}

/// How exactly the player has to meet the ball.
enum TimingHelp: String, Codable, CaseIterable, Sendable {
    /// Finds the hit near the last beep.
    case easy
    case normal
    /// Whatever the racket does at the beep counts.
    case exact

    /// Around the last beep, s. In a real session most hits came 0.1 to 0.4 s early.
    var beatWindow: ClosedRange<Double> {
        switch self {
        case .easy: return -0.6...0.45
        case .normal: return -0.15...0.15
        case .exact: return 0...0
        }
    }

    /// Around the press, s. Presses in real recordings were up to 0.29 s after and 0.18 s
    /// before the peak.
    var pressWindow: ClosedRange<Double> {
        switch self {
        case .easy: return -0.35...0.20
        case .normal: return -0.12...0.08
        case .exact: return 0...0
        }
    }
}

/// SIMULATED toss: thrown up in front of the racket, the ball is at its highest point, and
/// so at rest, exactly on the last beep.
struct BallToss: Codable, Equatable, Sendable {
    /// How long before the beep the ball appears, s.
    static let rise = 0.40
    /// How long it is drawn towards the racket before the beep, s.
    static let approach = 0.15

    var apexTime: Double
    /// Where the hit is expected, court axes.
    var apex: Vector3

    init(apexTime: Double, handedness: Handedness, displacement: Vector3 = .zero) {
        self.apexTime = apexTime
        let side = handedness == .right ? 1.0 : -1.0
        let beside = Vector3(displacement.x + side * 0.55, -0.05, displacement.z - 0.45)
        apex = Court.handHome(handedness) + beside
    }

    /// Nil before the ball appears.
    func position(at time: Double, racketHead: Vector3?) -> Vector3? {
        guard time >= apexTime - Self.rise else { return nil }
        var center = apex
        if let racketHead {
            let share = min(max((time - apexTime + Self.approach) / Self.approach, 0), 1)
            // Only over a short way: this hides small position errors, not a missing swing.
            if (racketHead - apex).magnitude < 0.8, time <= apexTime { center += (racketHead - apex) * share }
        }
        let since = time - apexTime
        center.y = max(center.y - BallPhysics.gravity / 2 * since * since, BallPhysics.radius)
        return center
    }
}

struct ShotConfiguration: Sendable {
    /// From one hit to the next, s.
    var interval = 4.0
    static let intervalRange: ClosedRange<Double> = 3...8
    /// First hit after recording starts, s.
    var firstHit = 3.0
    /// Beeps before the hit, s. The last one is the hit.
    var beats = [1.4, 0.7, 0.0]
    /// Beeps are announced this much ahead, so sound has time to start, s.
    var notice = 0.15
    /// Time to see the result before the next beeps, s.
    var pause = 0.6
    var timing = TimingHelp.easy
    /// A steep or sideways swing in rhythm mode reaches at least this head speed, m/s.
    var minimumSpeed = 2.5
    /// An ordinary stroke is decided once its speed towards the net falls to this share of
    /// its peak, and must have reached at least this, m/s.
    var peakShare = 0.85
    var minimumForwardSpeed = 1.2
    /// Long before the beep only a clear stroke counts, not the start of a backswing, m/s.
    var earlyForwardSpeed = 2.2
    var early = 0.35
    /// Any other swing is decided when it hasn't become faster for this long, s. The racket
    /// drop before a forehand is fast too, but the stroke follows within this time.
    var steepDelay = 0.30
    /// Moving away from the net with more than this share of the speed is a backswing.
    var backswingShare = 0.4
    /// A swing whose best speed towards the net is at least this share of its top speed is
    /// an ordinary stroke; less, and it goes up, down or sideways.
    var forwardShare = 0.5
}

/// Decides when the racket hits the ball.
///
/// In an ordinary stroke the hit is the moment of highest speed towards the net. In a
/// steep or sideways swing it is the moment of highest speed. The face angle at that moment
/// is taken as it is, so a wrong angle sends the ball the wrong way.
///
/// The rhythm keeps going by itself and never waits for a certain pose.
struct ShotEngine: Sendable {
    let mode: HitMode
    let handedness: Handedness
    /// May change at any time; applies to the next hit.
    var assist: BallAssist
    var configuration: ShotConfiguration
    private(set) var shots: [Shot] = []
    /// Latest ball, for drawing.
    private(set) var ball: BallAnimation?
    private(set) var lastMissed = false
    /// When the last beep of the current round is due, sensor time. Nil between rounds.
    private(set) var beat: Double?

    /// In a rally the other player's ball sets the time, not a rhythm.
    var isRally = false
    /// Movement of the player from the home position, m.
    var displacement = Vector3.zero
    /// Largest distance between player and ball that is helped over, m.
    var reach = Double.infinity
    /// Where the ball will be hit, court axes. Nil means in front of the racket.
    private(set) var contactPoint: Vector3?

    private var nextBeat: Double?
    private var isDecided = false
    private var history: [(moment: RacketMoment, clipped: Bool)] = []
    private var press: TimeInterval?

    init(mode: HitMode, handedness: Handedness, assist: BallAssist = .real, configuration: ShotConfiguration = .init()) {
        self.mode = mode
        self.handedness = handedness
        self.assist = assist
        self.configuration = configuration
    }

    mutating func pressed() {
        guard mode == .volumeButton, press == nil, let now = history.last?.moment.timestamp else { return }
        press = now
    }

    /// Drops the ball in play, for a pause.
    mutating func reset() {
        beat = nil
        nextBeat = nil
        isDecided = false
        history.removeAll()
        press = nil
        ball = nil
        lastMissed = false
        contactPoint = nil
    }

    /// Rally: hit a ball at this time and place.
    mutating func schedule(beat: Double, contact: Vector3?) {
        reset()
        nextBeat = beat
        contactPoint = contact
    }

    /// Distance from where the player would meet a ball to where it really is, sideways, m.
    func distance(displacement: Vector3) -> Double {
        guard let contactPoint else { return 0 }
        return abs(BallToss(apexTime: 0, handedness: handedness, displacement: displacement).apex.x - contactPoint.x)
    }

    /// The toss to draw while the player waits for the last beep.
    func toss(displacement: Vector3) -> BallToss? {
        guard mode == .automatic, contactPoint == nil, let beat, !isDecided || lastMissed else { return nil }
        return BallToss(apexTime: beat, handedness: handedness, displacement: displacement)
    }

    mutating func process(_ moment: RacketMoment, clipped: Bool) -> [ShotCue] {
        let now = moment.timestamp
        history.append((moment, clipped))
        history.removeAll { now - $0.moment.timestamp > 1.2 }
        switch mode {
        case .off:
            return []
        case .volumeButton:
            guard let press, now >= press + configuration.timing.pressWindow.upperBound else { return [] }
            self.press = nil
            return hit(in: window(press, configuration.timing.pressWindow), beat: nil)
        case .automatic:
            return keepRhythm(moment)
        }
    }

    private mutating func keepRhythm(_ moment: RacketMoment) -> [ShotCue] {
        let c = configuration
        let now = moment.timestamp
        if isRally, nextBeat == nil { return [] }
        let next = nextBeat ?? now + c.firstHit
        nextBeat = next

        guard let beat else {
            guard now >= next - (c.beats.first ?? 0) - c.notice else { return [] }
            self.beat = next
            isDecided = false
            ball = nil
            lastMissed = false
            return [.rhythm(beats: c.beats.map { next - $0 - now }.filter { $0 >= 0 })]
        }

        let window = window(beat, c.timing.beatWindow)
        guard now >= window.lowerBound else { return [] }
        var cues: [ShotCue] = []
        if !isDecided {
            if let fastest = fastest(in: window), isOver(fastest, in: window, now: moment) {
                isDecided = true
                cues = hit(in: window, beat: beat)
            } else if now >= window.upperBound {
                isDecided = true
                lastMissed = true
                cues = [.missed]
            }
        }
        if now >= window.upperBound {
            self.beat = nil
            // A high ball may still be in the air: show where it lands before the next beeps.
            guard !isRally else {
                nextBeat = nil
                return cues
            }
            let landed = (ball?.decided ?? 0) + c.pause + (c.beats.first ?? 0)
            nextBeat = max(beat + c.interval, landed)
        }
        return cues
    }

    /// At least one sample wide, so an exact moment still finds the sample nearest to it.
    private func window(_ center: Double, _ range: ClosedRange<Double>) -> ClosedRange<Double> {
        (center + min(range.lowerBound, -0.006))...(center + max(range.upperBound, 0.006))
    }

    private func isOver(_ fastest: RacketMoment, in window: ClosedRange<Double>, now: RacketMoment) -> Bool {
        let c = configuration
        let top = swingSpeed(fastest)
        let forward = mostForward(in: window)?.forwardSpeed ?? 0
        let isEnding = now.timestamp >= window.upperBound
        if configuration.timing == .exact { return isEnding && max(top, forward) >= c.minimumForwardSpeed }
        if forward >= max(c.minimumForwardSpeed, c.forwardShare * top) {
            return isEnding || now.forwardSpeed < c.peakShare * forward
        }
        return top >= c.minimumSpeed && (isEnding || now.timestamp - fastest.timestamp >= c.steepDelay)
    }

    /// Long before the beep, only clear strokes towards the net.
    private func candidates(in window: ClosedRange<Double>) -> [RacketMoment] {
        history.map(\.moment).filter { moment in
            guard window.contains(moment.timestamp) else { return false }
            guard let beat, moment.timestamp < beat - configuration.early else { return true }
            return moment.forwardSpeed >= configuration.earlyForwardSpeed
        }
    }

    private func mostForward(in window: ClosedRange<Double>) -> RacketMoment? {
        candidates(in: window).max { $0.forwardSpeed < $1.forwardSpeed }
    }

    /// Head speed, or zero while the racket is taken back.
    private func swingSpeed(_ moment: RacketMoment) -> Double {
        let speed = moment.headVelocity.magnitude
        return moment.headVelocity.z > configuration.backswingShare * speed ? 0 : speed
    }

    private func fastest(in window: ClosedRange<Double>) -> RacketMoment? {
        candidates(in: window).max { swingSpeed($0) < swingSpeed($1) }
    }

    private func contact(in window: ClosedRange<Double>) -> RacketMoment? {
        guard let fastest = fastest(in: window) else { return nil }
        guard let forward = mostForward(in: window), forward.forwardSpeed >= configuration.forwardShare * swingSpeed(fastest) else { return fastest }
        return forward
    }

    private mutating func hit(in window: ClosedRange<Double>, beat: Double?) -> [ShotCue] {
        guard let moment = contact(in: window) else { return [] }
        if contactPoint != nil, distance(displacement: displacement) > reach {
            lastMissed = true
            return [.missed]
        }
        let shot = Shot(mode: mode, handedness: handedness, contact: moment,
                        timingOffset: beat.map { moment.timestamp - $0 },
                        clipped: history.contains(where: \.clipped), assist: assist, ballAt: contactPoint)
        shots.append(shot)
        ball = BallAnimation(hitTime: moment.timestamp, shot: shot)
        lastMissed = false
        return [.hit(shot)]
    }
}

/// Learns how much power assist a player's normal swing needs.
struct PowerCalibration: Sendable {
    static let swingsNeeded = 3
    static let minimumSpeed = 0.8

    /// Highest forward speed of each swing so far, m/s.
    private(set) var peaks: [Double] = []
    private var current = 0.0

    var isComplete: Bool { peaks.count >= Self.swingsNeeded }

    /// Brings the middle one of the swings up to a relaxed rally forehand.
    var power: Double? {
        guard isComplete else { return nil }
        let middle = peaks.sorted()[peaks.count / 2]
        let range = BallAssist.powerRange
        return min(max(BallAssist.rallySpeed / middle, range.lowerBound), range.upperBound)
    }

    /// A swing counts once the racket is still again.
    mutating func process(_ moment: RacketMoment, isStill: Bool) {
        guard !isComplete else { return }
        guard isStill else {
            if moment.isReliable { current = max(current, moment.forwardSpeed) }
            return
        }
        if current >= Self.minimumSpeed { peaks.append(current) }
        current = 0
    }
}
