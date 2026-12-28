import Foundation

/// Things that must be heard or felt immediately.
enum ShotCue: Equatable, Sendable {
    /// A ball is on its way. Beeps are due after these many seconds; the last is the hit.
    case feedStarted(beats: [Double])
    case hit(Shot)
    case missed
}

struct ShotConfiguration: Sendable {
    /// Stay still this long and the next ball comes, s.
    var readyDuration = 0.6
    /// The hit is looked for this long around the beat, s.
    var beatWindow = 0.25
    /// A press is late more often than early, so more time is searched before it, s.
    var pressWindow: ClosedRange<Double> = -0.20...0.08
    /// The head must move towards the net at least this fast for an automatic hit, m/s.
    var minimumForwardSpeed = 3.0
    /// The hit is over when the forward speed falls to this share of its peak.
    var peakShare = 0.93
    /// Beeps before the hit, s.
    var beats = [1.4, 0.7, 0.0]
    /// Pause after a ball has finished, s.
    var pause = 0.8
}

/// Feeds balls and decides when the racket hits them.
///
/// The hit is the moment of highest head speed towards the net. The face angle at that
/// moment is taken as it is, so a wrong angle sends the ball the wrong way.
struct ShotEngine: Sendable {
    let mode: HitMode
    let handedness: Handedness
    let configuration: ShotConfiguration
    private(set) var shots: [Shot] = []
    /// Ball in the air or due, for drawing. Nil when there is none.
    private(set) var ball: BallAnimation?
    private(set) var lastMissed = false

    private enum State: Equatable { case waiting, feeding(arrival: Double), resting(until: Double) }
    private var state: State = .waiting
    private var history: [(moment: RacketMoment, clipped: Bool)] = []
    private var press: TimeInterval?

    init(mode: HitMode, handedness: Handedness, configuration: ShotConfiguration = .init()) {
        self.mode = mode
        self.handedness = handedness
        self.configuration = configuration
    }

    mutating func pressed() {
        guard mode == .volumeButton, press == nil, let now = history.last?.moment.timestamp else { return }
        press = now
    }

    /// Drops the ball in play, for a pause.
    mutating func reset() {
        state = .waiting
        history.removeAll()
        press = nil
        ball = nil
    }

    mutating func process(_ moment: RacketMoment, stillFor: Double, clipped: Bool) -> [ShotCue] {
        let c = configuration
        let now = moment.timestamp
        history.append((moment, clipped))
        history.removeAll { now - $0.moment.timestamp > 0.8 }

        switch mode {
        case .off:
            return []
        case .volumeButton:
            guard let press, now >= press + c.pressWindow.upperBound else {
                if let ball, now > ball.end { self.ball = nil }
                return []
            }
            self.press = nil
            return hit(in: (press + c.pressWindow.lowerBound)...(press + c.pressWindow.upperBound), beat: nil, now: now)
        case .automatic:
            switch state {
            case .resting(let until):
                if now >= until { state = .waiting; ball = nil }
                return []
            case .waiting:
                guard stillFor >= c.readyDuration else { return [] }
                let arrival = now + BallFeed.forehand(handedness).arrival
                state = .feeding(arrival: arrival)
                ball = BallAnimation(hitTime: arrival, shot: nil, handedness: handedness)
                lastMissed = false
                return [.feedStarted(beats: c.beats.map { arrival - now - $0 })]
            case .feeding(let arrival):
                guard now >= arrival - c.beatWindow else { return [] }
                let window = (arrival - c.beatWindow)...(arrival + c.beatWindow)
                let best = bestMoment(in: window)?.moment.forwardSpeed ?? 0
                if best >= c.minimumForwardSpeed, moment.forwardSpeed < c.peakShare * best || now >= window.upperBound {
                    return hit(in: window, beat: arrival, now: now)
                }
                guard now > window.upperBound else { return [] }
                lastMissed = true
                state = .resting(until: now + c.pause)
                return [.missed]
            }
        }
    }

    private func bestMoment(in window: ClosedRange<Double>) -> (moment: RacketMoment, clipped: Bool)? {
        history.filter { window.contains($0.moment.timestamp) }
            .max { $0.moment.forwardSpeed < $1.moment.forwardSpeed }
    }

    private mutating func hit(in window: ClosedRange<Double>, beat: Double?, now: Double) -> [ShotCue] {
        guard let best = bestMoment(in: window) else { return [] }
        let shot = Shot(mode: mode, handedness: handedness, contact: best.moment,
                        timingOffset: beat.map { best.moment.timestamp - $0 },
                        clipped: history.contains(where: \.clipped))
        shots.append(shot)
        let animation = BallAnimation(hitTime: best.moment.timestamp, shot: shot, handedness: handedness)
        ball = animation
        lastMissed = false
        state = .resting(until: animation.end + configuration.pause)
        return [.hit(shot)]
    }
}
