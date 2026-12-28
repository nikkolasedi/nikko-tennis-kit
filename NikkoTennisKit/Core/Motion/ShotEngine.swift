import Foundation

/// Things that must be heard or felt immediately.
enum ShotCue: Equatable, Sendable {
    /// Beeps are due after these many seconds; the last one is the hit.
    case rhythm(beats: [Double])
    case hit(Shot)
    case missed
}

struct ShotConfiguration: Sendable {
    /// Stay still this long and the next rhythm starts, s.
    var readyDuration = 0.5
    /// Beeps after the start, s. The last one is the hit.
    var beats = [0.6, 1.3, 2.0]
    /// The hit is looked for this long around the last beep, s. Generous on purpose:
    /// the rhythm only replaces the button.
    var beatWindow = 0.45
    /// Presses in real recordings were up to 0.29 s after and 0.18 s before the peak.
    var pressWindow: ClosedRange<Double> = -0.35...0.20
    /// The head must move towards the net at least this fast in rhythm mode, m/s.
    var minimumForwardSpeed = 1.2
    /// The hit is over when the forward speed falls to this share of its peak.
    var peakShare = 0.85
    /// Pause after the result is known, s.
    var pause = 1.0
}

/// Decides when the racket hits the ball.
///
/// The hit is the moment of highest head speed towards the net. The face angle at that
/// moment is taken as it is, so a wrong angle sends the ball the wrong way.
struct ShotEngine: Sendable {
    enum Stage: Equatable, Sendable {
        /// The player should hold still so the next rhythm can start.
        case waitingForStill
        /// The last beep is due at this sensor time.
        case rhythm(hit: Double)
        case resting(until: Double)
    }

    let mode: HitMode
    let handedness: Handedness
    let assist: BallAssist
    let configuration: ShotConfiguration
    private(set) var shots: [Shot] = []
    /// Latest ball, for drawing.
    private(set) var ball: BallAnimation?
    private(set) var lastMissed = false
    private(set) var stage: Stage = .waitingForStill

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
        stage = .waitingForStill
        history.removeAll()
        press = nil
        ball = nil
        lastMissed = false
    }

    mutating func process(_ moment: RacketMoment, stillFor: Double, clipped: Bool) -> [ShotCue] {
        let c = configuration
        let now = moment.timestamp
        history.append((moment, clipped))
        history.removeAll { now - $0.moment.timestamp > 1 }

        switch mode {
        case .off:
            return []
        case .volumeButton:
            guard let press, now >= press + c.pressWindow.upperBound else { return [] }
            self.press = nil
            return hit(in: (press + c.pressWindow.lowerBound)...(press + c.pressWindow.upperBound), beat: nil)
        case .automatic:
            switch stage {
            case .resting(let until):
                if now >= until { stage = .waitingForStill }
                return []
            case .waitingForStill:
                guard stillFor >= c.readyDuration, let last = c.beats.last else { return [] }
                stage = .rhythm(hit: now + last)
                ball = nil
                lastMissed = false
                return [.rhythm(beats: c.beats)]
            case .rhythm(let beat):
                let window = (beat - c.beatWindow)...(beat + c.beatWindow)
                guard now >= window.lowerBound else { return [] }
                let best = bestMoment(in: window)?.moment.forwardSpeed ?? 0
                if best >= c.minimumForwardSpeed, moment.forwardSpeed < c.peakShare * best || now >= window.upperBound {
                    return hit(in: window, beat: beat)
                }
                guard now > window.upperBound else { return [] }
                lastMissed = true
                stage = .resting(until: now + c.pause)
                return [.missed]
            }
        }
    }

    private func bestMoment(in window: ClosedRange<Double>) -> (moment: RacketMoment, clipped: Bool)? {
        history.filter { window.contains($0.moment.timestamp) }
            .max { $0.moment.forwardSpeed < $1.moment.forwardSpeed }
    }

    private mutating func hit(in window: ClosedRange<Double>, beat: Double?) -> [ShotCue] {
        guard let best = bestMoment(in: window) else { return [] }
        let shot = Shot(mode: mode, handedness: handedness, contact: best.moment,
                        timingOffset: beat.map { best.moment.timestamp - $0 },
                        clipped: history.contains(where: \.clipped), assist: assist)
        shots.append(shot)
        let animation = BallAnimation(hitTime: best.moment.timestamp, shot: shot)
        ball = animation
        lastMissed = false
        stage = .resting(until: animation.decided + configuration.pause)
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
