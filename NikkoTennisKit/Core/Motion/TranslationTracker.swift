import Foundation

/// ESTIMATES how the hand moves by integrating acceleration.
///
/// Tiny errors grow quickly. Whenever the phone is still, its real speed is zero, so any
/// speed left in the estimate is error. That error is removed, together with the distance
/// it caused. The racket then stays where the hand stopped, in any pose. What error
/// remains is worked off while the racket moves again, where it is hard to see.
struct TranslationTracker: Sendable {
    struct Configuration: Sendable {
        var stillAngularSpeed = 0.6      // rad/s
        var stillAcceleration = 0.10     // g
        var stillDuration = 0.25         // s
        /// Speed estimates older than this are marked unreliable, s.
        var reliableDuration = 2.5
        /// Longer movements can't be corrected at the end, so they are held back, s.
        var correctableDuration = 5.0
        var speedDecay = 0.8             // s
        /// How fast the correction is shown once the hand rests, s.
        var settleTime = 0.10
        /// Share of the old offset that each new movement takes away. Without it, seven real
        /// swings carried the racket 1.2 m off.
        var forgottenShare = 0.4
        /// It goes within about this much summed acceleration, m/s: early in the movement.
        var forgettingEffort = 3.0
        /// An arm and a step: movement beyond this is squeezed, m.
        var comfortableReach = 1.0
        var maximumReach = 1.5
    }

    /// What was learned when the hand came to rest.
    struct Rest: Sendable {
        /// Where the hand stopped, m.
        var position: Vector3
        /// Speed that was left over although the hand was still, m/s.
        var speedError: Vector3
        /// False if the movement before was too long to correct.
        var isCorrected: Bool
        /// Length of that movement, s.
        var duration = 0.0
    }

    let configuration: Configuration
    /// Movement of the hand from its home position, scene axes, m.
    private(set) var displacement = Vector3.zero
    /// The same without the limit of an arm's reach.
    private(set) var unlimited = Vector3.zero
    /// Speed of the phone, scene axes, m/s.
    private(set) var phoneVelocity = Vector3.zero
    private(set) var isStill = false
    /// How long the phone has been still, s.
    private(set) var stillFor = 0.0
    /// Since the last still moment, s. Infinite before the first one.
    private(set) var movingFor = Double.infinity
    /// Latest rest. New whenever `isStill` turns true.
    private(set) var rest = Rest(position: .zero, speedError: .zero, isCorrected: false)

    private var quietFor = 0.0
    private var correctionToShow = Vector3.zero
    /// Part of the old offset still to be taken away during this movement.
    private var toForget = Vector3.zero
    private var previousAcceleration: Vector3?

    init(configuration: Configuration = .init()) { self.configuration = configuration }

    var isReliable: Bool { movingFor <= configuration.reliableDuration }

    /// - Parameters:
    ///   - dt: time since the previous sample; nil after a gap or at the start.
    ///   - acceleration: real acceleration in scene axes, m/s².
    ///   - lever: from the hand to the phone, scene axes, m. The phone swings around the
    ///     hand, and that part must not be mistaken for the hand moving.
    mutating func process(_ sample: MotionSample, dt: Double?, acceleration: Vector3,
                          lever: Vector3, previousLever: Vector3) {
        let c = configuration
        guard let dt else {
            self = TranslationTracker(configuration: c)
            previousAcceleration = acceleration
            return
        }
        // Speed of the phone around a resting hand.
        let turning = (lever - previousLever) / dt
        let quiet = sample.angularSpeed < c.stillAngularSpeed && sample.accelerationMagnitude < c.stillAcceleration
        quietFor = quiet ? quietFor + dt : 0
        let wasStill = isStill
        isStill = quietFor >= c.stillDuration

        if isStill {
            if !wasStill { settle(speedError: phoneVelocity - turning) }
            stillFor += dt
            movingFor = 0
            phoneVelocity = turning
        } else {
            if wasStill {
                toForget = unlimited * c.forgottenShare
            }
            stillFor = 0
            movingFor += dt
            let before = phoneVelocity
            phoneVelocity += ((previousAcceleration ?? acceleration) + acceleration) / 2 * dt
            unlimited += (before + phoneVelocity) / 2 * dt - (lever - previousLever)
            let faded = toForget * exp(-acceleration.magnitude * dt / c.forgettingEffort)
            unlimited += faded - toForget
            toForget = faded
            if movingFor > c.correctableDuration {
                phoneVelocity *= exp(-dt / c.speedDecay)
                unlimited *= exp(-dt / c.speedDecay)
            }
        }
        previousAcceleration = acceleration
        correctionToShow *= exp(-dt / c.settleTime)
        displacement = Self.limit(unlimited + correctionToShow, c)
    }

    private mutating func settle(speedError: Vector3) {
        let shown = unlimited + correctionToShow
        rest = Rest(position: unlimited, speedError: speedError, isCorrected: false)
        if movingFor <= configuration.correctableDuration {
            // The speed drifts about evenly, so the hand was carried off by half the final
            // error times the duration. On real swings this took the error from 1.5 m to
            // 0.3 m; weighting it by acceleration was only half as good.
            rest.position -= speedError * (movingFor / 2)
            rest.duration = movingFor
            rest.isCorrected = true
        }
        rest.position = Self.limit(rest.position, configuration)
        // Correct at once, even if the pause turns out short; only the picture follows softly.
        unlimited = rest.position
        correctionToShow = shown - rest.position
    }

    static func limit(_ v: Vector3, _ c: Configuration) -> Vector3 {
        let length = v.magnitude
        guard length > c.comfortableReach else { return v }
        let extra = c.maximumReach - c.comfortableReach
        return v / length * (c.comfortableReach + extra * tanh((length - c.comfortableReach) / extra))
    }
}

/// Hand movement for a whole recording. Better than live: the error found at the end of a
/// swing is also taken out of the swing itself.
enum HandTrack {
    static func displacements(samples: [MotionSample], maximumGap: Double,
                              mapper: (TimeInterval) -> CoordinateMapper) -> [Vector3] {
        var tracker = TranslationTracker()
        var result: [Vector3] = []
        result.reserveCapacity(samples.count)
        var raw: [Vector3] = []
        var previousLever: Vector3?
        var movementStart = 0
        for (i, sample) in samples.enumerated() {
            let m = mapper(sample.timestamp)
            let lever = m.phoneLever(attitude: sample.attitude)
            let gap = i > 0 ? sample.timestamp - samples[i - 1].timestamp : .infinity
            let dt: Double? = gap > 0 && gap <= maximumGap ? gap : nil
            let wasStill = tracker.isStill
            tracker.process(sample, dt: dt, acceleration: m.sceneAcceleration(sample), lever: lever,
                            previousLever: previousLever ?? lever)
            previousLever = lever
            raw.append(tracker.unlimited)
            result.append(tracker.isStill ? tracker.rest.position : tracker.displacement)
            if dt == nil || (wasStill && !tracker.isStill) { movementStart = i }
            guard tracker.isStill, !wasStill, tracker.rest.isCorrected else { continue }
            let begin = samples[movementStart].timestamp
            for k in movementStart..<i {
                let time = samples[k].timestamp - begin
                let error = tracker.rest.speedError * (time * time / (2 * tracker.rest.duration))
                result[k] = TranslationTracker.limit(raw[k] - error, tracker.configuration)
            }
        }
        return result
    }
}
