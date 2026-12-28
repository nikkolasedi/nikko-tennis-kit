import Foundation

/// Things that must be heard or felt immediately.
enum ShotCue: Equatable, Sendable {
    /// Beeps are due after these many seconds; the last one is the hit.
    case rhythm(beats: [Double])
    case hit(Shot)
    case missed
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
    /// The hit is looked for this long around the last beep, s. Generous on purpose:
    /// the rhythm only replaces the button.
    var beatWindow = 0.45
    /// Presses in real recordings were up to 0.29 s after and 0.18 s before the peak.
    var pressWindow: ClosedRange<Double> = -0.35...0.20
    /// A steep or sideways swing in rhythm mode reaches at least this head speed, m/s.
    var minimumSpeed = 2.5
    /// An ordinary stroke is decided once its speed towards the net falls to this share of
    /// its peak, and must have reached at least this, m/s.
    var peakShare = 0.85
    var minimumForwardSpeed = 1.2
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
    }

    mutating func process(_ moment: RacketMoment, clipped: Bool) -> [ShotCue] {
        let now = moment.timestamp
        history.append((moment, clipped))
        history.removeAll { now - $0.moment.timestamp > 1 }
        switch mode {
        case .off:
            return []
        case .volumeButton:
            guard let press, now >= press + configuration.pressWindow.upperBound else { return [] }
            self.press = nil
            return hit(in: (press + configuration.pressWindow.lowerBound)...(press + configuration.pressWindow.upperBound), beat: nil)
        case .automatic:
            return keepRhythm(moment)
        }
    }

    private mutating func keepRhythm(_ moment: RacketMoment) -> [ShotCue] {
        let c = configuration
        let now = moment.timestamp
        let next = nextBeat ?? now + c.firstHit
        nextBeat = next

        guard let beat else {
            guard now >= next - (c.beats.first ?? 0) - c.notice else { return [] }
            self.beat = next
            isDecided = false
            ball = nil
            lastMissed = false
            return [.rhythm(beats: c.beats.map { max(next - $0 - now, 0) })]
        }

        let window = (beat - c.beatWindow)...(beat + c.beatWindow)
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
            let landed = (ball?.decided ?? 0) + c.pause + (c.beats.first ?? 0)
            nextBeat = max(beat + c.interval, landed)
        }
        return cues
    }

    private func isOver(_ fastest: RacketMoment, in window: ClosedRange<Double>, now: RacketMoment) -> Bool {
        let c = configuration
        let top = swingSpeed(fastest)
        let forward = mostForward(in: window)?.forwardSpeed ?? 0
        let isEnding = now.timestamp >= window.upperBound
        if forward >= max(c.minimumForwardSpeed, c.forwardShare * top) {
            return isEnding || now.forwardSpeed < c.peakShare * forward
        }
        return top >= c.minimumSpeed && (isEnding || now.timestamp - fastest.timestamp >= c.steepDelay)
    }

    private func mostForward(in window: ClosedRange<Double>) -> RacketMoment? {
        history.map(\.moment).filter { window.contains($0.timestamp) }.max { $0.forwardSpeed < $1.forwardSpeed }
    }

    /// Head speed, or zero while the racket is taken back.
    private func swingSpeed(_ moment: RacketMoment) -> Double {
        let speed = moment.headVelocity.magnitude
        return moment.headVelocity.z > configuration.backswingShare * speed ? 0 : speed
    }

    private func fastest(in window: ClosedRange<Double>) -> RacketMoment? {
        history.map(\.moment).filter { window.contains($0.timestamp) }.max { swingSpeed($0) < swingSpeed($1) }
    }

    private func contact(in window: ClosedRange<Double>) -> RacketMoment? {
        guard let fastest = fastest(in: window) else { return nil }
        guard let forward = mostForward(in: window), forward.forwardSpeed >= configuration.forwardShare * swingSpeed(fastest) else { return fastest }
        return forward
    }

    private mutating func hit(in window: ClosedRange<Double>, beat: Double?) -> [ShotCue] {
        guard let moment = contact(in: window) else { return [] }
        let shot = Shot(mode: mode, handedness: handedness, contact: moment,
                        timingOffset: beat.map { moment.timestamp - $0 },
                        clipped: history.contains(where: \.clipped), assist: assist)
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
