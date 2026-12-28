import Foundation

/// First-order low-pass filter that uses the real time between samples.
struct LowPassFilter: Sendable {
    let cutoff: Double
    private(set) var value: Double?

    init(cutoff: Double) { self.cutoff = cutoff }

    mutating func process(_ input: Double, dt: Double) -> Double {
        guard let previous = value, dt > 0 else {
            value = input
            return input
        }
        let timeConstant = 1 / (2 * .pi * cutoff)
        let output = previous + (dt / (timeConstant + dt)) * (input - previous)
        value = output
        return output
    }
}

/// Spots readings where a sensor probably reached its limit.
///
/// Apple does not publish the ranges, so this looks for two signs: a rotation rate near
/// ±2000 °/s, the usual full scale of phone gyroscopes, and several equal readings in a
/// row at a high value on one axis.
struct ClippingDetector: Sendable {
    var gyroscopeLimit = (2000.0).radians * 0.98
    var gyroscopePlateauFloor = 15.0
    var accelerometerPlateauFloor = 6.0
    var plateauTolerance = 0.002
    var plateauLength = 3

    private var last = [Double](repeating: 0, count: 6)
    private var runs = [Int](repeating: 1, count: 6)

    init() {}

    mutating func process(_ sample: MotionSample) -> Bool {
        let rate = sample.rotationRate
        // The accelerometer itself senses user acceleration and gravity together.
        let total = sample.userAcceleration + sample.gravity
        let values = [rate.x, rate.y, rate.z, total.x, total.y, total.z]
        var clipped = values[0..<3].contains { abs($0) >= gyroscopeLimit }
        for i in 0..<6 {
            let floor = i < 3 ? gyroscopePlateauFloor : accelerometerPlateauFloor
            let same = abs(values[i] - last[i]) <= plateauTolerance * abs(values[i])
            runs[i] = same && abs(values[i]) >= floor ? runs[i] + 1 : 1
            if runs[i] >= plateauLength { clipped = true }
            last[i] = values[i]
        }
        return clipped
    }
}

/// Checks timestamps and keeps an honest account of the real sampling rate.
struct SampleClock: Sendable {
    enum Verdict: Equatable, Sendable {
        case first
        case step(dt: Double)
        /// Too long since the last sample to treat the movement as continuous.
        case gap(dt: Double)
        /// Same or earlier time than the last accepted sample; must not be used.
        case rejected
    }

    let maximumGap: Double
    private(set) var lastTimestamp: TimeInterval?
    private(set) var acceptedCount = 0
    private(set) var rejectedCount = 0
    private(set) var gapCount = 0
    /// Recorded time without gaps and pauses, seconds.
    private(set) var activeDuration = 0.0
    private var stepCount = 0
    private var resumeExpected = false

    init(maximumGap: Double) { self.maximumGap = maximumGap }

    /// Mean rate over continuous stretches, Hz.
    var measuredRate: Double? { activeDuration > 0 ? Double(stepCount) / activeDuration : nil }

    /// The next jump in time is a deliberate pause and must not count as lost data.
    mutating func expectResume() { resumeExpected = true }

    mutating func process(_ timestamp: TimeInterval) -> Verdict {
        guard let last = lastTimestamp else {
            lastTimestamp = timestamp
            acceptedCount = 1
            resumeExpected = false
            return .first
        }
        let dt = timestamp - last
        guard dt > 0 else {
            rejectedCount += 1
            return .rejected
        }
        lastTimestamp = timestamp
        acceptedCount += 1
        if resumeExpected || dt > maximumGap {
            if !resumeExpected { gapCount += 1 }
            resumeExpected = false
            return .gap(dt: dt)
        }
        activeDuration += dt
        stepCount += 1
        return .step(dt: dt)
    }
}
