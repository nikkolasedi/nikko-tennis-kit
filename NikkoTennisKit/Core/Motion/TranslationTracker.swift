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
        // Between rhythm hits players never hold quite still: two real sessions had no such
        // moment in over two minutes, but about one of these short pauses per swing.
        var pauseAngularSpeed = 1.5      // rad/s
        var pauseAcceleration = 0.20     // g
        var pauseDuration = 0.12         // s
        /// Real speed that a pause may still hide, m/s. Only more than this is an error.
        var pauseSpeed = 0.35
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
        /// With the camera the player may walk this far, m.
        var courtReach = 8.0
        /// Camera positions count as current for this long, s.
        var cameraMemory = 1.0
        /// Share of the difference taken over with every camera picture.
        var cameraPositionGain = 0.25
        var cameraVelocityGain = 0.15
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
    /// True for the moment at which a short pause was recognised.
    private(set) var isPaused = false
    /// Counts rests and pauses at which the estimate was checked.
    private(set) var restCount = 0
    /// Latest rest. New whenever `restCount` changes.
    private(set) var rest = Rest(position: .zero, speedError: .zero, isCorrected: false)

    private var quietFor = 0.0
    private var pausedFor = 0.0
    private var time = 0.0
    private var lastCamera: TimeInterval?
    /// Last pause that left no doubt about the speed.
    private var checkedAt: TimeInterval?
    /// Recent estimates, to compare with camera pictures that arrive late.
    private var history: [(time: TimeInterval, position: Vector3, velocity: Vector3)] = []
    private var correctionToShow = Vector3.zero
    /// Part of the old offset still to be taken away during this movement.
    private var toForget = Vector3.zero
    private var previousAcceleration: Vector3?

    init(configuration: Configuration = .init()) { self.configuration = configuration }

    var isReliable: Bool {
        movingFor <= configuration.reliableDuration || hasCamera
            || checkedAt.map { time - $0 <= configuration.reliableDuration } ?? false
    }

    /// The camera has confirmed the position a moment ago.
    var hasCamera: Bool { lastCamera.map { time - $0 < configuration.cameraMemory } ?? false }

    mutating func correct(_ fix: CameraFusion.Fix) {
        guard let then = history.min(by: { abs($0.time - fix.timestamp) < abs($1.time - fix.timestamp) }),
              abs(then.time - fix.timestamp) < 0.03 else { return }
        // The first fix after a gap takes over at once, but is shown softly.
        let gain = hasCamera ? configuration.cameraPositionGain : 1
        let step = (fix.hand - then.position) * gain
        unlimited += step
        correctionToShow -= step
        toForget = .zero
        if let velocity = fix.phoneVelocity {
            let change = (velocity - then.velocity) * configuration.cameraVelocityGain
            phoneVelocity += change
            for i in history.indices { history[i].velocity += change }
        }
        for i in history.indices { history[i].position += step }
        lastCamera = fix.timestamp
    }

    /// - Parameters:
    ///   - dt: time since the previous sample; nil after a gap or at the start.
    ///   - acceleration: real acceleration in scene axes, m/s².
    ///   - lever: from the hand to the phone, scene axes, m. The phone swings around the
    ///     hand, and that part must not be mistaken for the hand moving.
    mutating func process(_ sample: MotionSample, dt: Double?, acceleration: Vector3,
                          lever: Vector3, previousLever: Vector3) {
        let c = configuration
        time = sample.timestamp
        guard let dt else {
            self = TranslationTracker(configuration: c)
            time = sample.timestamp
            previousAcceleration = acceleration
            return
        }
        // Speed of the phone around a resting hand.
        let turning = (lever - previousLever) / dt
        let quiet = sample.angularSpeed < c.stillAngularSpeed && sample.accelerationMagnitude < c.stillAcceleration
        quietFor = quiet ? quietFor + dt : 0
        let wasStill = isStill
        isStill = quietFor >= c.stillDuration
        let paused = sample.angularSpeed < c.pauseAngularSpeed && sample.accelerationMagnitude < c.pauseAcceleration
        pausedFor = paused ? pausedFor + dt : 0

        if isStill {
            if !wasStill { settle(speedError: phoneVelocity - turning) }
            stillFor += dt
            movingFor = 0
            phoneVelocity = turning
        } else {
            if wasStill {
                toForget = hasCamera ? .zero : unlimited * c.forgottenShare
            }
            stillFor = 0
            movingFor += dt
            let before = phoneVelocity
            let earlier: Vector3 = previousAcceleration ?? acceleration
            let meanAcceleration: Vector3 = (earlier + acceleration) / 2
            phoneVelocity += meanAcceleration * dt
            let meanVelocity: Vector3 = (before + phoneVelocity) / 2
            let swung: Vector3 = lever - previousLever
            unlimited += meanVelocity * dt
            unlimited -= swung
            let faded = toForget * exp(-acceleration.magnitude * dt / c.forgettingEffort)
            unlimited += faded - toForget
            toForget = faded
            if movingFor > c.correctableDuration, !hasCamera {
                phoneVelocity *= exp(-dt / c.speedDecay)
                unlimited *= exp(-dt / c.speedDecay)
            }
        }
        isPaused = pausedFor >= c.pauseDuration
        if !isStill, isPaused, !hasCamera {
            if (phoneVelocity - turning).magnitude > c.pauseSpeed {
                settle(speedError: phoneVelocity - turning)
                phoneVelocity = turning
                toForget = unlimited * c.forgottenShare
                movingFor = 0
            }
            checkedAt = time
        }
        if isPaused { pausedFor = 0 }
        previousAcceleration = acceleration
        correctionToShow *= exp(-dt / c.settleTime)
        displacement = Self.limit(unlimited + correctionToShow, c, withCamera: hasCamera)
        history.append((sample.timestamp, unlimited, phoneVelocity))
        if history.count > 40 { history.removeFirst() }
    }

    private mutating func settle(speedError: Vector3) {
        let shown = unlimited + correctionToShow
        restCount += 1
        rest = Rest(position: unlimited, speedError: speedError, isCorrected: false)
        if hasCamera {
            rest.isCorrected = false // The camera knows better.
        } else if movingFor <= configuration.correctableDuration {
            // The speed drifts about evenly, so the hand was carried off by half the final
            // error times the duration. On real swings this took the error from 1.5 m to
            // 0.3 m; weighting it by acceleration was only half as good.
            rest.position -= speedError * (movingFor / 2)
            rest.duration = movingFor
            rest.isCorrected = true
        }
        rest.position = Self.limit(rest.position, configuration, withCamera: hasCamera)
        // Correct at once, even if the pause turns out short; only the picture follows softly.
        unlimited = rest.position
        correctionToShow = shown - rest.position
    }

    static func limit(_ v: Vector3, _ c: Configuration, withCamera: Bool = false) -> Vector3 {
        let length = v.magnitude
        if withCamera { return length > c.courtReach ? v * (c.courtReach / length) : v }
        guard length > c.comfortableReach else { return v }
        let extra = c.maximumReach - c.comfortableReach
        return v / length * (c.comfortableReach + extra * tanh((length - c.comfortableReach) / extra))
    }
}

/// Hand movement for a whole recording. Better than live: the error found at the end of a
/// swing is also taken out of the swing itself.
enum HandTrack {
    static func displacements(samples: [MotionSample], camera: [CameraSample] = [], maximumGap: Double,
                              mapper: (TimeInterval) -> CoordinateMapper) -> [Vector3] {
        var tracker = TranslationTracker()
        var result: [Vector3] = []
        result.reserveCapacity(samples.count)
        var raw: [Vector3] = []
        var previousLever: Vector3?
        var movementStart = 0
        var fusion = CameraFusion()
        var pictures = camera[...]
        for (i, sample) in samples.enumerated() {
            let m = mapper(sample.timestamp)
            let lever = m.phoneLever(attitude: sample.attitude)
            let gap = i > 0 ? sample.timestamp - samples[i - 1].timestamp : .infinity
            let dt: Double? = gap > 0 && gap <= maximumGap ? gap : nil
            let wasStill = tracker.isStill
            let rests = tracker.restCount
            tracker.process(sample, dt: dt, acceleration: m.sceneAcceleration(sample), lever: lever,
                            previousLever: previousLever ?? lever)
            previousLever = lever
            if !camera.isEmpty {
                if dt == nil { fusion.headingChanged() }
                fusion.add(time: sample.timestamp, deviceToScene: (m.referenceToScene * sample.attitude).normalized, lever: lever)
                while let picture = pictures.first, picture.timestamp <= sample.timestamp {
                    if let fix = fusion.process(picture) { tracker.correct(fix) }
                    pictures.removeFirst()
                }
            }
            raw.append(tracker.unlimited)
            result.append(tracker.isStill ? tracker.rest.position : tracker.displacement)
            if dt == nil || (wasStill && !tracker.isStill) { movementStart = i }
            guard tracker.restCount != rests else { continue }
            defer { movementStart = i }
            guard tracker.rest.isCorrected, tracker.rest.duration > 0 else { continue }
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
