import Foundation

/// ESTIMATES how the hand moves by integrating acceleration.
///
/// Tiny errors grow quickly, so every still moment resets the speed to zero and lets the
/// hand drift back to its home position. Only movement within a swing is meaningful, not
/// walking around.
struct TranslationTracker: Sendable {
    struct Configuration: Sendable {
        var stillAngularSpeed = 0.6      // rad/s
        var stillAcceleration = 0.10     // g
        var stillDuration = 0.25         // s
        /// Speed estimates older than this are held back and marked unreliable, s.
        var reliableDuration = 2.5
        var speedDecay = 0.8             // s
        var returnTime = 0.3             // s
        /// An arm and a step: movement beyond this is squeezed, m.
        var comfortableReach = 1.0
        var maximumReach = 1.5
    }

    let configuration: Configuration
    /// Movement of the hand from its home position, scene axes, m.
    private(set) var displacement = Vector3.zero
    /// Speed of the phone, scene axes, m/s.
    private(set) var phoneVelocity = Vector3.zero
    private(set) var isStill = false
    /// How long the phone has been still, s.
    private(set) var stillFor = 0.0
    /// Since the last still moment, s. Infinite before the first one.
    private(set) var movingFor = Double.infinity

    private var quietFor = 0.0
    private var rawHand = Vector3.zero
    private var previousAcceleration: Vector3?

    init(configuration: Configuration = .init()) { self.configuration = configuration }

    var isReliable: Bool { movingFor <= configuration.reliableDuration }

    /// - Parameters:
    ///   - dt: time since the previous sample; nil after a gap or at the start.
    ///   - acceleration: user acceleration in scene axes, m/s².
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
        let quiet = sample.angularSpeed < c.stillAngularSpeed && sample.accelerationMagnitude < c.stillAcceleration
        quietFor = quiet ? quietFor + dt : 0
        isStill = quietFor >= c.stillDuration
        if isStill {
            stillFor += dt
            movingFor = 0
            // The hand rests, but the phone may still turn slowly around it.
            phoneVelocity = (lever - previousLever) / dt
            rawHand *= exp(-dt / c.returnTime)
        } else {
            stillFor = 0
            movingFor += dt
            let before = phoneVelocity
            phoneVelocity += ((previousAcceleration ?? acceleration) + acceleration) / 2 * dt
            if !isReliable {
                phoneVelocity *= exp(-dt / c.speedDecay)
                rawHand *= exp(-dt / c.speedDecay)
            }
            rawHand += (before + phoneVelocity) / 2 * dt - (lever - previousLever)
        }
        previousAcceleration = acceleration
        displacement = Self.limit(rawHand, c)
    }

    static func limit(_ v: Vector3, _ c: Configuration) -> Vector3 {
        let length = v.magnitude
        guard length > c.comfortableReach else { return v }
        let extra = c.maximumReach - c.comfortableReach
        return v / length * (c.comfortableReach + extra * tanh((length - c.comfortableReach) / extra))
    }
}

/// Hand movement for a whole recording, smoother than live: each swing's speed is
/// corrected so that it also ends at zero, which removes most of the drift.
enum HandTrack {
    static func displacements(samples: [MotionSample], maximumGap: Double,
                              mapper: (TimeInterval) -> CoordinateMapper) -> [Vector3] {
        var tracker = TranslationTracker()
        let c = tracker.configuration
        var live: [Vector3] = [], velocities: [Vector3] = [], levers: [Vector3] = [], steps: [Double?] = []
        var still: [Bool] = []
        for (i, sample) in samples.enumerated() {
            let m = mapper(sample.timestamp)
            let lever = m.phoneLever(attitude: sample.attitude)
            let gap = i > 0 ? sample.timestamp - samples[i - 1].timestamp : .infinity
            let dt: Double? = gap > 0 && gap <= maximumGap ? gap : nil
            tracker.process(sample, dt: dt, acceleration: m.sceneAcceleration(sample), lever: lever,
                            previousLever: levers.last ?? lever)
            live.append(tracker.displacement)
            velocities.append(tracker.phoneVelocity)
            levers.append(lever)
            steps.append(dt)
            still.append(tracker.isStill)
        }

        var result = live
        var i = 1
        while i < samples.count {
            guard still[i - 1], !still[i] else { i += 1; continue }
            let begin = i - 1
            var end = i
            while end < samples.count, !still[end], steps[end] != nil { end += 1 }
            defer { i = max(end, i + 1) }
            // Needs a still moment on both sides, close enough together.
            guard end < samples.count, still[end], steps[end] != nil else { continue }
            let total = samples[end].timestamp - samples[begin].timestamp
            guard total <= c.reliableDuration + 1 else { continue }
            // The phone was already quiet for `stillDuration` when it was declared still.
            let quietStart = samples[end].timestamp - c.stillDuration
            let last = (begin..<end).last { samples[$0].timestamp <= quietStart } ?? end - 1
            // At the end only the slow turn around a resting hand may be left.
            let turning = steps[last].map { (levers[last] - levers[max(last - 1, 0)]) / $0 } ?? .zero
            let drift = velocities[last] - turning
            let span = max(samples[last].timestamp - samples[begin].timestamp, 1e-6)
            var hand = result[begin]
            var previous = velocities[begin]
            for k in (begin + 1)...end {
                let share = (samples[k].timestamp - samples[begin].timestamp) / span
                if share <= 1 {
                    let velocity = velocities[k] - drift * share
                    hand += (previous + velocity) / 2 * (steps[k] ?? 0) - (levers[k] - levers[k - 1])
                    previous = velocity
                }
                result[k] = TranslationTracker.limit(hand, c)
            }
            // Ease home during the still moment that follows.
            var k = end + 1
            while k < samples.count, still[k], let dt = steps[k] {
                hand *= exp(-dt / c.returnTime)
                result[k] = TranslationTracker.limit(hand, c)
                k += 1
            }
        }
        return result
    }
}
