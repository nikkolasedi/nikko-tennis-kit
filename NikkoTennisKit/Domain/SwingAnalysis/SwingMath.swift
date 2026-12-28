import Foundation

/// Metric calculations. Definitions are in docs/METRICS.md.
enum SwingMath {
    /// Integral of the value over time divided by the elapsed time (trapezoid rule).
    static func timeWeightedMean(_ samples: [MotionSample], _ value: (MotionSample) -> Double) -> Double {
        guard let first = samples.first, let last = samples.last, last.timestamp > first.timestamp else {
            return samples.first.map(value) ?? 0
        }
        var integral = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            integral += (value(a) + value(b)) / 2 * (b.timestamp - a.timestamp)
        }
        return integral / (last.timestamp - first.timestamp)
    }

    /// Largest angle in radians between the first orientation and any later one.
    static func orientationVariation(_ samples: [MotionSample]) -> Double {
        guard let first = samples.first else { return 0 }
        return samples.map { first.attitude.angle(to: $0.attitude) }.max() ?? 0
    }

    /// Compares the turn around the vertical axis with the total turn.
    static func direction(_ samples: [MotionSample]) -> SwingDirection {
        var vertical = 0.0
        var total = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let dt = b.timestamp - a.timestamp
            vertical += a.attitude.act(a.rotationRate).z * dt
            total += a.angularSpeed * dt
        }
        guard total > 0, abs(vertical) / total >= 0.4 else { return .mostlyVertical }
        // Counterclockwise from above carries a racket held in front from right to left.
        return vertical > 0 ? .rightToLeft : .leftToRight
    }
}

/// How alike the complete swings of a session are.
struct ConsistencyReport: Codable, Equatable, Sendable {
    static let minimumSwings = 3

    var swingCount: Int
    /// Coefficients of variation: standard deviation divided by mean. 0 means identical.
    var peakSpeedVariation: Double
    var durationVariation: Double
    var orientationVariation: Double
    /// 100 * (1 - mean of the three variations), limited to 0...100.
    var score: Double

    /// Nil when there are too few complete swings to say anything.
    init?(swings: [SwingEvent]) {
        let complete = swings.filter(\.isComplete).map(\.metrics)
        guard complete.count >= Self.minimumSwings else { return nil }
        swingCount = complete.count
        peakSpeedVariation = Self.variation(complete.map(\.peakAngularSpeed))
        // Active part only: how long someone waits before swinging isn't technique.
        durationVariation = Self.variation(complete.map { $0.accelerationDuration + $0.followThroughDuration })
        orientationVariation = Self.variation(complete.map(\.orientationVariation))
        let mean = (peakSpeedVariation + durationVariation + orientationVariation) / 3
        score = min(max(100 * (1 - mean), 0), 100)
    }

    static func variation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return 0 }
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)
        return variance.squareRoot() / mean
    }
}
