import Foundation

struct CalibrationConfiguration: Codable, Equatable, Sendable {
    /// The phone must stay still this long, seconds.
    var stillDuration = 1.2
    /// Largest angular speed that still counts as "still", rad/s.
    var stillAngularSpeed = 0.25
    /// Largest user acceleration that still counts as "still", g.
    var stillAcceleration = 0.08
    /// How far the racket must be tipped forward, radians.
    var movementAngle: ClosedRange<Double> = (50.0).radians...(130.0).radians
    /// How much the movement may twist away from a clean forward tip, radians.
    var maximumMovementSkew = (30.0).radians
    /// A larger mounting offset than this means a wrong pose or a badly seated phone.
    var maximumMountingOffset = (35.0).radians
    /// Attitude and gravity must agree to within this angle, radians.
    var maximumGravityMismatch = (10.0).radians
}

enum CalibrationFailure: Error, Equatable, Sendable {
    case notUpright
    case movementNotStraight
    case mountingOffsetTooLarge(degrees: Int)
    case inconsistentSensors

    var message: String {
        switch self {
        case .notUpright:
            return "The racket wasn't upright. Point the tip at the sky with the screen facing you."
        case .movementNotStraight:
            return "The racket twisted on the way down. Tip it straight ahead, away from you."
        case .mountingOffsetTooLarge(let degrees):
            return "The phone looks about \(degrees)° out of line with the grip. Check that it is fully seated, with the screen facing you."
        case .inconsistentSensors:
            return "The motion sensors gave readings that don't agree with each other. Hold still and try again."
        }
    }
}

/// Finds the phone-to-racket rotation from two still poses.
///
/// Upright, gravity gives the racket's long axis. Tipping the racket forward turns it
/// around the axis across its face. Together they fix all three directions.
struct CalibrationSession: Sendable {
    enum Step: Equatable, Sendable {
        /// Hold upright and still. Progress 0...1.
        case holdUpright(progress: Double)
        /// Tip forward and hold. Progress 0...1 of the final hold.
        case tipForward(progress: Double)
        case finished(CalibrationProfile)
        case failed(CalibrationFailure)
    }

    private(set) var step: Step = .holdUpright(progress: 0)
    let handedness: Handedness
    let configuration: CalibrationConfiguration

    private var window: [MotionSample] = []
    private var upright: (attitude: Quaternion, gravity: Vector3)?

    init(handedness: Handedness, configuration: CalibrationConfiguration = .init()) {
        self.handedness = handedness
        self.configuration = configuration
    }

    mutating func process(_ sample: MotionSample) {
        guard sample.isValid else { return }
        switch step {
        case .finished, .failed:
            return
        case .holdUpright:
            let progress = updateStillness(sample)
            guard progress >= 1, let pose = averagePose() else {
                step = .holdUpright(progress: progress)
                return
            }
            guard sample.gravityMismatch < configuration.maximumGravityMismatch else {
                step = .failed(.inconsistentSensors)
                return
            }
            // Gravity points down the phone (-y) when the racket is upright.
            guard pose.gravity.dot(-Vector3.unitY) > cos(configuration.maximumMountingOffset) else {
                step = .failed(.notUpright)
                return
            }
            upright = pose
            window.removeAll()
            step = .tipForward(progress: 0)
        case .tipForward:
            guard let upright else { return }
            // Only a hold after a big enough movement counts.
            let turned = upright.attitude.angle(to: sample.attitude)
            guard configuration.movementAngle.contains(turned) else {
                window.removeAll()
                step = .tipForward(progress: 0)
                return
            }
            let progress = updateStillness(sample)
            guard progress >= 1, let end = averagePose() else {
                step = .tipForward(progress: progress)
                return
            }
            switch Self.solve(uprightAttitude: upright.attitude, uprightGravity: upright.gravity,
                              endAttitude: end.attitude, handedness: handedness,
                              configuration: configuration) {
            case .success(let profile): step = .finished(profile)
            case .failure(let failure): step = .failed(failure)
            }
        }
    }

    static func solve(uprightAttitude: Quaternion, uprightGravity: Vector3, endAttitude: Quaternion,
                      handedness: Handedness, configuration: CalibrationConfiguration = .init(),
                      date: Date = Date()) -> Result<CalibrationProfile, CalibrationFailure> {
        // Racket axes, expressed in device axes.
        guard let longAxis = (-uprightGravity).normalized,
              let turnAxis = (uprightAttitude.inverse * endAttitude).axis else {
            return .failure(.inconsistentSensors)
        }
        // A clean forward tip turns around an axis at right angles to the long axis.
        guard abs(turnAxis.dot(longAxis)) < sin(configuration.maximumMovementSkew) else {
            return .failure(.movementNotStraight)
        }
        // Tipping away from the player is a negative turn around racket +x.
        let across = -turnAxis
        guard let xAxis = (across - longAxis * across.dot(longAxis)).normalized else {
            return .failure(.movementNotStraight)
        }
        let zAxis = xAxis.cross(longAxis)
        let racketToDevice = Quaternion(columnsX: xAxis, y: longAxis, z: zAxis)
        let profile = CalibrationProfile(createdAt: date, source: .guidedCalibration,
                                         handedness: handedness, deviceToRacket: racketToDevice.inverse)
        guard profile.mountingOffset <= configuration.maximumMountingOffset else {
            return .failure(.mountingOffsetTooLarge(degrees: Int(profile.mountingOffset.degrees.rounded())))
        }
        return .success(profile)
    }

    private mutating func updateStillness(_ sample: MotionSample) -> Double {
        guard sample.angularSpeed < configuration.stillAngularSpeed,
              sample.accelerationMagnitude < configuration.stillAcceleration else {
            window.removeAll()
            return 0
        }
        window.append(sample)
        let held = sample.timestamp - (window.first?.timestamp ?? sample.timestamp)
        return min(held / configuration.stillDuration, 1)
    }

    private func averagePose() -> (attitude: Quaternion, gravity: Vector3)? {
        guard let first = window.first else { return nil }
        var sum = (w: 0.0, x: 0.0, y: 0.0, z: 0.0)
        var gravity = Vector3.zero
        for sample in window {
            let q = sample.attitude
            let r = first.attitude
            // q and -q are the same rotation; keep one sign before averaging.
            let sign: Double = (q.w * r.w + q.x * r.x + q.y * r.y + q.z * r.z) < 0 ? -1 : 1
            sum = (sum.w + sign * q.w, sum.x + sign * q.x, sum.y + sign * q.y, sum.z + sign * q.z)
            gravity += sample.gravity
        }
        guard let direction = gravity.normalized else { return nil }
        return (Quaternion(w: sum.w, x: sum.x, y: sum.y, z: sum.z).normalized, direction)
    }
}
