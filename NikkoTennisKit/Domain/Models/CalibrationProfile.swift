import Foundation

/// The fixed rotation between the iPhone and the racket it is mounted on.
///
/// Racket axes: +y from the grip to the tip, +z out of the face on the screen's side,
/// +x across the face so that x, y, z are right-handed.
struct CalibrationProfile: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        /// The phone is assumed to be perfectly aligned with the grip.
        case assumedAlignment
        case guidedCalibration
    }

    static let currentVersion = 1

    var version = CalibrationProfile.currentVersion
    var id = UUID()
    var createdAt: Date
    var source: Source
    var handedness: Handedness
    /// Rotates a vector from iPhone axes into racket axes.
    var deviceToRacket: Quaternion

    /// Angle between the measured mounting and perfect alignment, radians.
    var mountingOffset: Double { deviceToRacket.angle }

    static func assumedAlignment(handedness: Handedness, date: Date = Date()) -> CalibrationProfile {
        CalibrationProfile(createdAt: date, source: .assumedAlignment,
                           handedness: handedness, deviceToRacket: .identity)
    }
}

/// Which way the player faces, from a given moment on. Needed because Core Motion's
/// heading is arbitrary.
struct HeadingReference: Codable, Equatable, Sendable {
    /// First sample timestamp this reference applies to.
    var timestamp: TimeInterval
    /// Rotation around the vertical axis, radians, that turns the player's forward
    /// direction onto +y of the player frame.
    var yaw: Double
}
