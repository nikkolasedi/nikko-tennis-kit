import Foundation

/// One MEASURED reading from the iPhone's motion sensors, never filtered or altered.
///
/// All vectors are in the iPhone's own axes: +x right, +y towards the top edge,
/// +z out of the screen.
struct MotionSample: Codable, Equatable, Sendable {
    /// Seconds since the device booted (Core Motion's clock), not wall-clock time.
    let timestamp: TimeInterval
    /// Rotates device axes into Core Motion's reference frame, whose z axis points up
    /// and whose heading is arbitrary each time the sensors start.
    let attitude: Quaternion
    /// Radians per second.
    let rotationRate: Vector3
    /// In g (1 g = 9.80665 m/s²), gravity removed. Stored exactly as Core Motion reports
    /// it, which is OPPOSITE to the direction the phone speeds up in: pushed to the right,
    /// it reads negative x. Use `physicalAcceleration` for motion.
    let userAcceleration: Vector3
    /// In g. Points down.
    let gravity: Vector3

    /// The way the phone really accelerates, device axes, m/s².
    var physicalAcceleration: Vector3 { -userAcceleration * 9.80665 }

    /// omega = sqrt(x*x + y*y + z*z), radians per second.
    var angularSpeed: Double { rotationRate.magnitude }

    /// Magnitude of user acceleration in g.
    var accelerationMagnitude: Double { userAcceleration.magnitude }

    var isValid: Bool {
        timestamp.isFinite && rotationRate.isFinite && userAcceleration.isFinite
            && gravity.isFinite && abs(attitude.norm - 1) < 0.05
    }

    /// Angle in radians between the gravity reported by the sensors and the gravity
    /// implied by `attitude`. Close to zero when attitude is interpreted correctly.
    var gravityMismatch: Double {
        guard let measured = gravity.normalized else { return .pi }
        let implied = attitude.inverse.act(-Vector3.unitZ)
        return acos(min(max(measured.dot(implied), -1), 1))
    }
}
