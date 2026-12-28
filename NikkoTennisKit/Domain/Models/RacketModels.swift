import Foundation

enum Handedness: String, Codable, CaseIterable, Sendable {
    case right, left
}

/// How far a value is from a direct sensor reading.
enum DataOrigin: String, Codable, Sendable {
    /// iPhone sensor data, or arithmetic on it.
    case measured
    /// Depends on the calibration or on assumptions about the racket and hand.
    case estimated
    /// Not based on sensor data. Unused in this version.
    case simulated
}

/// Dimensions of the virtual racket, in metres.
struct RacketGeometry: Codable, Equatable, Sendable {
    /// Butt cap to tip. A standard adult racket is 27 in = 0.685 m.
    var length: Double = 0.685
    /// Distance from the butt cap to the middle of the hand.
    var handOffset: Double = 0.10
    var headLength: Double = 0.34
    var headWidth: Double = 0.26

    static let lengthRange: ClosedRange<Double> = 0.53...0.74

    /// Distance from the hand to the centre of the racket head.
    var handToHeadCenter: Double { length - headLength / 2 - handOffset }
}

/// ESTIMATED racket pose in scene axes: +x player's right, +y up, +z towards the
/// player. The hand stays at the origin because a phone cannot track its position
/// reliably; only orientation is known.
struct RacketPose: Equatable, Sendable {
    var orientation: Quaternion
    var headCenter: Vector3
}
