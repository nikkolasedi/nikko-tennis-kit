import ARKit

/// Follows the phone's position with the rear camera. Only positions leave this class;
/// pictures are never kept or sent.
final class CameraService: NSObject, ARSessionDelegate, @unchecked Sendable {
    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    private let session = ARSession()
    private let queue = DispatchQueue(label: "NikkoTennisKit.camera", qos: .userInitiated)
    private let lock = NSLock()
    private var onSample: (@Sendable (CameraSample) -> Void)?
    private var onProblem: (@Sendable (String) -> Void)?

    func start(onSample: @escaping @Sendable (CameraSample) -> Void, onProblem: @escaping @Sendable (String) -> Void) {
        lock.lock()
        self.onSample = onSample
        self.onProblem = onProblem
        lock.unlock()
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        // Many small pictures: less blur between them, less heat.
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats
        let fastest = formats.map(\.framesPerSecond).max() ?? 60
        if let format = formats.filter({ $0.framesPerSecond == fastest }).min(by: { $0.imageResolution.width < $1.imageResolution.width }) {
            configuration.videoFormat = format
        }
        session.delegate = self
        session.delegateQueue = queue
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() {
        session.pause()
        lock.lock()
        onSample = nil
        onProblem = nil
        lock.unlock()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let m = frame.camera.transform
        func column(_ c: SIMD4<Float>) -> Vector3 { Vector3(Double(c.x), Double(c.y), Double(c.z)) }
        // The camera's x axis runs down the phone, its y axis to the right of the screen.
        let toWorld = Quaternion(columnsX: column(m.columns.1), y: -column(m.columns.0), z: column(m.columns.2))
        var isReliable = false
        if case .normal = frame.camera.trackingState { isReliable = true }
        let sample = CameraSample(timestamp: frame.timestamp, position: column(m.columns.3), orientation: toWorld, isReliable: isReliable)
        lock.lock()
        let handler = onSample
        lock.unlock()
        handler?(sample)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        lock.lock()
        let handler = onProblem
        lock.unlock()
        handler?("The camera can't follow you. Allow the camera for this app in the iPhone's settings. \(error.localizedDescription)")
    }
}
