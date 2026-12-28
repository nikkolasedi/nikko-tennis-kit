import Foundation

enum SwingPhase: String, Codable, CaseIterable, Sendable {
    case ready, preparation, acceleration, estimatedContact, followThrough, recovery

    var title: String {
        switch self {
        case .ready: return "Ready"
        case .preparation: return "Preparation"
        case .acceleration: return "Acceleration"
        case .estimatedContact: return "Contact zone (est.)"
        case .followThrough: return "Follow-through"
        case .recovery: return "Recovery"
        }
    }
}

struct SwingPhaseInterval: Codable, Equatable, Sendable {
    var phase: SwingPhase
    var start: TimeInterval
    var end: TimeInterval
    var duration: TimeInterval { end - start }
}

/// Horizontal direction the racket turned during the active part of the swing,
/// seen from above.
enum SwingDirection: String, Codable, Sendable {
    case rightToLeft, leftToRight, mostlyVertical

    var title: String {
        switch self {
        case .rightToLeft: return "Right to left"
        case .leftToRight: return "Left to right"
        case .mostlyVertical: return "Mostly vertical"
        }
    }
}

struct SwingEvent: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    /// Sensor timestamps, seconds since boot.
    var start: TimeInterval
    var peak: TimeInterval
    var end: TimeInterval
    /// Ordered and contiguous, preparation to recovery. `ready` is the state between swings.
    var phases: [SwingPhaseInterval]
    var direction: SwingDirection
    /// False when the recording stopped or paused before the movement ended.
    var isComplete: Bool
    var metrics: SwingMetrics
}

/// Definitions are in docs/METRICS.md.
struct SwingMetrics: Codable, Equatable, Sendable {
    /// Seconds, start to end.
    var duration: Double
    /// rad/s, from unfiltered samples.
    var peakAngularSpeed: Double
    /// rad/s, time-weighted mean of unfiltered samples.
    var averageAngularSpeed: Double
    /// g, gravity excluded.
    var peakAcceleration: Double
    var preparationDuration: Double
    var accelerationDuration: Double
    var followThroughDuration: Double
    /// Radians. Largest angle between the starting orientation and any later one.
    var orientationVariation: Double
    /// True when a sensor probably hit its limit, so the real peaks may be higher.
    var sensorMayHaveClipped: Bool
}
