import Foundation

/// Converts iPhone attitude into the pose of the virtual racket.
///
/// device --(calibration)--> racket
/// device --(attitude)--> reference --(heading)--> player --(axis change)--> scene
///
/// Player axes: x right, y forward, z up. Scene axes: x right, y up, z backwards.
struct CoordinateMapper: Sendable {
    let calibration: CalibrationProfile
    let geometry: RacketGeometry
    var headingYaw: Double

    /// (x, y, z) player -> (x, z, -y) scene.
    private static let playerToScene = Quaternion(axis: .unitX, angle: -.pi / 2)

    init(calibration: CalibrationProfile, geometry: RacketGeometry, headingYaw: Double = 0) {
        self.calibration = calibration
        self.geometry = geometry
        self.headingYaw = headingYaw
    }

    /// Core Motion's reference frame to scene axes.
    var referenceToScene: Quaternion { Self.playerToScene * Quaternion(axis: .unitZ, angle: headingYaw) }

    /// From the hand to the phone, scene axes, m.
    func phoneLever(attitude: Quaternion) -> Vector3 {
        pose(attitude: attitude).orientation.act(Vector3(0, geometry.phoneOffset, 0))
    }

    /// Real acceleration of the phone in scene axes, m/s².
    func sceneAcceleration(_ sample: MotionSample) -> Vector3 {
        referenceToScene.act(sample.attitude.act(sample.physicalAcceleration))
    }

    /// The racket head in court axes, from orientation, rotation rate and hand movement.
    func moment(_ sample: MotionSample, tracker: TranslationTracker, home: Vector3) -> RacketMoment {
        let pose = pose(attitude: sample.attitude)
        let spin = referenceToScene.act(sample.attitude.act(sample.rotationRate))
        let phoneToHead = pose.orientation.act(Vector3(0, geometry.handToHeadCenter - geometry.phoneOffset, 0))
        return RacketMoment(timestamp: sample.timestamp,
                            headPosition: home + tracker.displacement + pose.headCenter,
                            headVelocity: tracker.phoneVelocity + spin.cross(phoneToHead),
                            faceNormal: pose.orientation.act(.unitZ), isReliable: tracker.isReliable)
    }

    func pose(attitude: Quaternion) -> RacketPose {
        let racketToReference = attitude * calibration.deviceToRacket.inverse
        let orientation = (referenceToScene * racketToReference).normalized
        let head = orientation.act(Vector3(0, geometry.handToHeadCenter, 0))
        return RacketPose(orientation: orientation, headCenter: head)
    }

    /// Most the racket may point up or down while aiming at the net, radians.
    static let maximumAimElevation = (35.0).radians

    /// Heading when the racket points at the net like a finger. Nil if it points too far up
    /// or down to show a direction. Unlike `headingYaw` this can't mistake one pose for another.
    static func aimYaw(attitude: Quaternion, calibration: CalibrationProfile) -> Double? {
        let tip = (attitude * calibration.deviceToRacket.inverse).act(.unitY)
        guard abs(tip.z) < sin(maximumAimElevation) else { return nil }
        return .pi / 2 - atan2(tip.y, tip.x)
    }

    /// Heading that makes the direction the racket faces now count as "forward".
    ///
    /// With the racket upright and the screen towards the player, forward is the back of
    /// the phone. With the racket pointing ahead, forward is the tip. Whichever is
    /// closer to horizontal is used.
    static func headingYaw(attitude: Quaternion, calibration: CalibrationProfile) -> Double {
        let racketToReference = attitude * calibration.deviceToRacket.inverse
        let back = racketToReference.act(-Vector3.unitZ)
        let tip = racketToReference.act(.unitY)
        let backLength = (back.x * back.x + back.y * back.y).squareRoot()
        let tipLength = (tip.x * tip.x + tip.y * tip.y).squareRoot()
        let forward = tipLength > backLength ? tip : back
        return .pi / 2 - atan2(forward.y, forward.x)
    }
}
