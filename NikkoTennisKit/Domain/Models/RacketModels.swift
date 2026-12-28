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
    /// The ball: calculated from the estimated racket, never measured.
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
    /// Middle of the hand to the middle of the phone. The sensors sit in the phone, so
    /// this separates turning the wrist from moving the hand.
    var phoneOffset: Double = 0.18

    static let phoneOffsetRange: ClosedRange<Double> = 0.05...0.35

    init() {}

    /// Older recordings lack newer fields; those get their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RacketGeometry()
        length = try c.decodeIfPresent(Double.self, forKey: .length) ?? d.length
        handOffset = try c.decodeIfPresent(Double.self, forKey: .handOffset) ?? d.handOffset
        headLength = try c.decodeIfPresent(Double.self, forKey: .headLength) ?? d.headLength
        headWidth = try c.decodeIfPresent(Double.self, forKey: .headWidth) ?? d.headWidth
        phoneOffset = try c.decodeIfPresent(Double.self, forKey: .phoneOffset) ?? d.phoneOffset
    }

    static let lengthRange: ClosedRange<Double> = 0.53...0.74

    /// Distance from the hand to the centre of the racket head.
    var handToHeadCenter: Double { length - headLength / 2 - handOffset }
}

/// ESTIMATED racket pose in scene axes: +x player's right, +y up, +z towards the
/// player. `headCenter` is relative to the hand; the hand's own movement comes from
/// `TranslationTracker` and is much less certain than the orientation.
struct RacketPose: Equatable, Sendable {
    var orientation: Quaternion
    var headCenter: Vector3
}
