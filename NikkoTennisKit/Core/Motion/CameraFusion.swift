import Foundation

/// Position and orientation of the phone from the camera (ARKit), before alignment.
/// The camera world has y up and an arbitrary heading and origin.
struct CameraSample: Codable, Equatable, Sendable {
    /// Same clock as `MotionSample`.
    var timestamp: TimeInterval
    /// Metres.
    var position: Vector3
    /// Rotates iPhone axes into the camera world.
    var orientation: Quaternion
    /// False while the phone moves too fast or sees too little.
    var isReliable: Bool
}

/// Brings camera positions into scene axes.
///
/// Camera and motion sensors measure the same orientation in two worlds that differ only
/// by a turn around the vertical. Comparing them gives that turn.
struct CameraFusion: Sendable {
    /// ESTIMATED from camera and motion sensors together.
    struct Fix: Sendable {
        var timestamp: TimeInterval
        /// Movement of the hand from its home position, scene axes, m.
        var hand: Vector3
        /// Speed of the phone, m/s. Nil right after tracking has started or resumed.
        var phoneVelocity: Vector3?
    }

    private struct Attitude { var time: TimeInterval; var toScene: Quaternion; var lever: Vector3 }

    /// Both worlds must agree on "up" to within this, radians.
    static let maximumTilt = (12.0).radians
    private static let smoothing = 0.05

    private(set) var yaw: Double?
    private var attitudes: [Attitude] = []
    private var origin: (position: Vector3, lever: Vector3)?
    private var previous: [(time: TimeInterval, position: Vector3)] = []
    private var disagreements = 0

    init() {}

    /// The hand is at home now.
    mutating func recenter() {
        origin = nil
        previous.removeAll()
    }

    /// The direction of the net has changed.
    mutating func headingChanged() {
        yaw = nil
        attitudes.removeAll()
        recenter()
    }

    mutating func add(time: TimeInterval, deviceToScene: Quaternion, lever: Vector3) {
        attitudes.append(Attitude(time: time, toScene: deviceToScene, lever: lever))
        if attitudes.count > 60 { attitudes.removeFirst(attitudes.count - 60) }
    }

    mutating func process(_ sample: CameraSample) -> Fix? {
        guard sample.isReliable, sample.position.isFinite,
              let attitude = attitudes.min(by: { abs($0.time - sample.timestamp) < abs($1.time - sample.timestamp) }),
              abs(attitude.time - sample.timestamp) < 0.03 else {
            previous.removeAll()
            return nil
        }
        let turn = (attitude.toScene * sample.orientation.inverse).normalized
        guard acos(min(max(turn.act(.unitY).y, -1), 1)) < Self.maximumTilt else { return nil }
        let measured = 2 * atan2(turn.y, turn.w)
        if let known = yaw {
            let difference = atan2(sin(measured - known), cos(measured - known))
            disagreements = abs(difference) > (25.0).radians ? disagreements + 1 : 0
            if disagreements > 15 {
                headingChanged() // The camera has started a new world.
                yaw = measured
            } else if disagreements == 0 {
                yaw = known + difference * Self.smoothing
            }
        } else {
            yaw = measured
        }
        guard disagreements == 0, let yaw else { return nil }

        let start = origin ?? (sample.position, attitude.lever)
        origin = start
        let rotation = Quaternion(axis: .unitY, angle: yaw)
        let phone = rotation.act(sample.position - start.position)
        previous.append((sample.timestamp, phone))
        previous.removeAll { sample.timestamp - $0.time > 0.12 }
        var velocity: Vector3?
        if let first = previous.first, sample.timestamp - first.time > 0.06 {
            velocity = (phone - first.position) / (sample.timestamp - first.time)
        }
        return Fix(timestamp: sample.timestamp, hand: phone - (attitude.lever - start.lever), phoneVelocity: velocity)
    }
}
