import CoreMotion
import Foundation

protocol MotionService: AnyObject {
    /// False in the simulator. There is deliberately no fake fallback.
    var isAvailable: Bool { get }
    /// Handlers run on a background queue. Restarts if already running.
    func start(rate: Double, onSample: @escaping @Sendable (MotionSample) -> Void,
               onError: @escaping @Sendable (String) -> Void)
    func stop()
}

final class CoreMotionService: MotionService {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "NikkoTennisKit.motion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start(rate: Double, onSample: @escaping @Sendable (MotionSample) -> Void,
               onError: @escaping @Sendable (String) -> Void) {
        guard manager.isDeviceMotionAvailable else {
            onError("Motion sensors aren't available on this device.")
            return
        }
        manager.stopDeviceMotionUpdates()
        manager.deviceMotionUpdateInterval = 1 / rate
        // No magnetometer: a cradle, a court fence or a strong magnet would disturb it.
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { motion, error in
            if let motion {
                onSample(MotionSample(motion))
            } else if let error {
                onError(error.localizedDescription)
            }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }
}

extension MotionSample {
    init(_ motion: CMDeviceMotion) {
        let q = motion.attitude.quaternion
        let r = motion.rotationRate
        let a = motion.userAcceleration
        let g = motion.gravity
        self.init(timestamp: motion.timestamp,
                  attitude: Quaternion(w: q.w, x: q.x, y: q.y, z: q.z),
                  rotationRate: Vector3(r.x, r.y, r.z),
                  userAcceleration: Vector3(a.x, a.y, a.z),
                  gravity: Vector3(g.x, g.y, g.z))
    }
}
