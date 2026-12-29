import AVFoundation
import CoreImage
import CoreML
import ImageIO
import Vision

/// Films the player with a rear camera and finds body, racket and hand in every picture.
/// Pictures stay in memory for a moment and are never kept or sent.
final class BodyCameraService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// One of this iPhone's rear cameras.
    struct Camera: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var advice: String
        /// Speeds it offers in at least 720p, pictures per second.
        var rates: [Int]
    }

    struct Status: Equatable, Sendable {
        /// Pictures per second from the camera, and looked at. Measured.
        var cameraRate = 0
        var analysedRate = 0
        /// Longest exposure allowed at the moment, as 1/x s.
        var shutter = 1000
        /// So dark that even slower exposures don't help.
        var isTooDark = false
        /// Thermal pressure that slows the phone down.
        var isHot = false
        /// Width divided by height of the upright picture, and the turn that makes it upright.
        var aspect = 1.0
        var rotation = 90.0
    }

    /// What to look for in the hand.
    enum HandSearch: Sendable { case objects, palm }

    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "NikkoTennisKit.bodycamera", qos: .userInteractive)
    private let depthQueue = DispatchQueue(label: "NikkoTennisKit.bodycamera.depth", qos: .userInitiated)
    private let lock = NSLock()
    // Behind the lock:
    private var onReading: (@Sendable (BodyReading) -> Void)?
    private var onProblem: (@Sendable (String) -> Void)?
    private var statusValue = Status()
    private var searchValue = HandSearch.objects
    private var handValue = Handedness.right
    private var depths: (time: Double, values: [BodyJoint: Double]) = (0, [:])
    private var isFindingDepth = false

    // Only on `queue`:
    private var device: AVCaptureDevice?
    private var detector: MLModel?
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private let palmRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        return request
    }()
    private let drawing = CIContext(options: [.cacheIntermediates: false])
    private var closeUp: CVPixelBuffer?
    private var aim = HeldAim()
    private var lastCenter: PicturePoint?
    private var arrivals: [Double] = []
    private var analysed: [Double] = []
    private var lastLightCheck = 0.0

    // Only on the main thread:
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationWatch: NSKeyValueObservation?

    private static let shutters = [1000, 500, 250, 120]
    private static let closeUpSize = 416

    var status: Status { lock.withLock { statusValue } }
    var search: HandSearch {
        get { lock.withLock { searchValue } }
        set { lock.withLock { searchValue = newValue } }
    }

    // MARK: Choosing a camera

    static func cameras() -> [Camera] {
        let wanted: [(AVCaptureDevice.DeviceType, String, String)] = [
            (.builtInWideAngleCamera, "Main (1×)", "Best picture and shortest exposure. Needs about 3 m between you and the phone."),
            (.builtInUltraWideCamera, "Ultra wide (0.5×)", "For small rooms: about 2 m is enough. Needs more light, and the racket looks smaller.")
        ]
        return wanted.compactMap { type, title, advice in
            guard let device = AVCaptureDevice.default(type, for: .video, position: .back) else { return nil }
            let rates = [30, 60, 120, 240].filter { format(of: device, rate: $0) != nil }
            return rates.isEmpty ? nil : Camera(id: device.uniqueID, title: title, advice: advice, rates: rates)
        }
    }

    /// The largest picture up to 1080p that reaches the rate.
    private static func format(of device: AVCaptureDevice, rate: Int) -> AVCaptureDevice.Format? {
        device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.width <= 1920, size.width >= 1280 else { return false }
            // 8-bit pictures only; the 10-bit HDR formats cost time and gain nothing here.
            let kind = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            guard kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return false }
            return format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(rate) - 0.5 }
        }.max {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }
    }

    // MARK: Start and stop

    @MainActor
    func start(camera: Camera, rate: Int, handedness: Handedness, onReading: @escaping @Sendable (BodyReading) -> Void,
               onProblem: @escaping @Sendable (String) -> Void) async -> Bool {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            onProblem("Allow the camera for this app in the iPhone's settings.")
            return false
        }
        guard let device = AVCaptureDevice(uniqueID: camera.id) else {
            onProblem("This camera isn't available.")
            return false
        }
        lock.withLock {
            self.onReading = onReading
            self.onProblem = onProblem
            handValue = handedness
            statusValue = Status()
            depths = (0, [:])
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotation = coordinator
        rotationWatch = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = Double(coordinator.videoRotationAngleForHorizonLevelCapture)
            self?.lock.withLock { self?.statusValue.rotation = angle }
        }
        return await withCheckedContinuation { continuation in
            queue.async {
                do {
                    try self.configure(device, rate: rate)
                    self.session.startRunning()
                    continuation.resume(returning: self.session.isRunning)
                } catch {
                    self.report("The camera couldn't be started. \(error.localizedDescription)")
                    continuation.resume(returning: false)
                }
            }
        }
    }

    @MainActor
    func stop() {
        rotationWatch?.invalidate()
        rotationWatch = nil
        rotation = nil
        lock.withLock {
            onReading = nil
            onProblem = nil
        }
        queue.async {
            self.session.stopRunning()
            self.aim = HeldAim()
            self.lastCenter = nil
        }
    }

    private func configure(_ device: AVCaptureDevice, rate: Int) throws {
        if detector == nil, let url = Bundle.main.url(forResource: "HandheldDetector", withExtension: "mlmodelc") {
            detector = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CocoaError(.featureUnsupported) }
        session.addOutput(output)
        guard let format = Self.format(of: device, rate: rate) else { throw CocoaError(.featureUnsupported) }
        try device.lockForConfiguration()
        device.activeFormat = format
        let duration = CMTime(value: 1, timescale: CMTimeScale(rate))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        device.unlockForConfiguration()
        self.device = device
        setShutter(Self.shutters[0])
        lastLightCheck = 0
    }

    // MARK: Light

    /// The camera still adapts to the light, but never exposes longer than this. A racket at
    /// 100 km/h moves 3 cm in 1/1000 s and half a metre in 1/60 s.
    private func setShutter(_ part: Int) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let shortest = device.activeFormat.minExposureDuration, longest = device.activeFormat.maxExposureDuration
        device.activeMaxExposureDuration = CMTimeMaximum(shortest, CMTimeMinimum(longest, CMTime(value: 1, timescale: CMTimeScale(part))))
        lock.withLock { statusValue.shutter = part }
    }

    private func checkLight(_ time: Double) {
        guard time - lastLightCheck > 1, let device else { return }
        lastLightCheck = time
        let shutter = status.shutter
        let index = Self.shutters.firstIndex(of: shutter) ?? 0
        let isAtLimit = device.iso > 0.9 * device.activeFormat.maxISO
        let missing = -device.exposureTargetOffset // In stops.
        if isAtLimit, missing > 0.8, index + 1 < Self.shutters.count { setShutter(Self.shutters[index + 1]) }
        // Go back only with plenty of light, or it would switch to and fro.
        else if device.iso < 0.3 * device.activeFormat.maxISO, index > 0 { setShutter(Self.shutters[index - 1]) }
        let heat = ProcessInfo.processInfo.thermalState
        lock.withLock {
            statusValue.isTooDark = isAtLimit && missing > 0.8 && index + 1 == Self.shutters.count
            statusValue.isHot = heat == .serious || heat == .critical
        }
    }

    // MARK: Pictures

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        count(&arrivals, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard let picture = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        count(&arrivals, time)
        count(&analysed, time)
        checkLight(time)
        let (handler, angle, search, hand) = lock.withLock { (onReading, statusValue.rotation, searchValue, handValue) }
        guard let handler else { return }
        let orientation = Self.orientation(angle)
        let width = Double(CVPixelBufferGetWidth(picture)), height = Double(CVPixelBufferGetHeight(picture))
        let isUpright = Int(angle) % 180 == 0
        let aspect = isUpright ? width / height : height / width
        let (cameraRate, analysedRate) = (arrivals.count, analysed.count)
        lock.withLock {
            statusValue.aspect = aspect
            statusValue.cameraRate = cameraRate
            statusValue.analysedRate = analysedRate
        }

        var reading = BodyReading(time: time)
        try? VNImageRequestHandler(cvPixelBuffer: picture, orientation: orientation).perform([bodyRequest])
        if let person = choosePerson(bodyRequest.results ?? [], aspect) {
            for (joint, name) in Self.names {
                guard let point = person[name], point.confidence > 0.05 else { continue }
                reading.points[joint] = Self.picturePoint(point.location, aspect)
                reading.confidence[joint] = Double(point.confidence)
            }
            if let wrist = reading.points[.wrist(hand)], let elbow = reading.points[.elbow(hand)], let size = torso(reading),
               (reading.confidence[.wrist(hand)] ?? 0) > 0.15 {
                let direction = aim.angle(at: time, wrist: wrist, elbow: elbow)
                // A torso is about half a metre long; turned aside or leaning it looks shorter.
                let metre = size / 0.5
                let found = lookAtHand(picture, orientation, wrist: wrist, direction: direction, metre: metre, search: search)
                reading.held = found
                let kind: HeldKind = search == .palm ? .palm : .racket
                if let best = HeldObjectTracker.best(found, kind: kind, hand: wrist, scale: metre)
                    ?? HeldObjectTracker.best(found, kind: .flatObject, hand: wrist, scale: metre) {
                    aim.found(best, wrist: wrist, time: time)
                }
            }
            findDepth(picture, orientation, time)
            reading.depth = lock.withLock { time - depths.time < 0.3 ? depths.values : [:] }
        } else {
            lastCenter = nil
        }
        handler(reading)
    }

    private func count(_ times: inout [Double], _ time: Double) {
        times.append(time)
        times.removeAll { time - $0 > 1 }
    }

    /// Which way up the sensor's picture is.
    private static func orientation(_ angle: Double) -> CGImagePropertyOrientation {
        switch Int(angle.rounded()) {
        case 0: return .up
        case 180: return .down
        case 270: return .left
        default: return .right
        }
    }

    /// From Vision's 0...1, origin bottom left, to `PicturePoint`. The player faces the
    /// camera, so the picture's right is the player's left.
    private static func picturePoint(_ p: CGPoint, _ aspect: Double) -> PicturePoint {
        PicturePoint((0.5 - Double(p.x)) * aspect, Double(p.y) - 0.5)
    }

    private static let names: [BodyJoint: VNHumanBodyPoseObservation.JointName] = [
        .nose: .nose, .leftShoulder: .leftShoulder, .rightShoulder: .rightShoulder, .leftElbow: .leftElbow, .rightElbow: .rightElbow,
        .leftWrist: .leftWrist, .rightWrist: .rightWrist, .leftHip: .leftHip, .rightHip: .rightHip,
        .leftKnee: .leftKnee, .rightKnee: .rightKnee, .leftAnkle: .leftAnkle, .rightAnkle: .rightAnkle
    ]

    private func torso(_ reading: BodyReading) -> Double? {
        guard let a = reading.points[.leftShoulder], let b = reading.points[.rightShoulder],
              let c = reading.points[.leftHip], let d = reading.points[.rightHip] else { return nil }
        let length = ((a + b) * 0.5 - (c + d) * 0.5).length
        return length > 0.02 ? length : nil
    }

    /// The same person as before, or the largest one.
    private func choosePerson(_ people: [VNHumanBodyPoseObservation], _ aspect: Double) -> [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint]? {
        var best: (points: [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint], center: PicturePoint, value: Double)?
        for person in people {
            guard let points = try? person.recognizedPoints(.all) else { continue }
            let trunk = [VNHumanBodyPoseObservation.JointName.leftShoulder, .rightShoulder, .leftHip, .rightHip].compactMap { points[$0] }.filter { $0.confidence > 0.2 }
            guard trunk.count >= 3 else { continue }
            let places = trunk.map { Self.picturePoint($0.location, aspect) }
            let center = places.reduce(PicturePoint(0, 0), +) * (1 / Double(places.count))
            let size = places.map { ($0 - center).length }.max() ?? 0
            let distance = lastCenter.map { ($0 - center).length } ?? 0
            let value = size - distance
            if value > best?.value ?? -.infinity { best = (points, center, value) }
        }
        lastCenter = best?.center
        return best?.points
    }

    // MARK: Depth

    /// Apple's 3D body model is slow, so it runs beside the pictures, one at a time.
    private func findDepth(_ picture: CVPixelBuffer, _ orientation: CGImagePropertyOrientation, _ time: Double) {
        let isFree = lock.withLock { () -> Bool in
            if isFindingDepth { return false }
            isFindingDepth = true
            return true
        }
        guard isFree else { return }
        depthQueue.async {
            let request = VNDetectHumanBodyPose3DRequest()
            try? VNImageRequestHandler(cvPixelBuffer: picture, orientation: orientation).perform([request])
            var values: [BodyJoint: Double] = [:]
            if let person = request.results?.first {
                let names: [BodyJoint: VNHumanBodyPose3DObservation.JointName] = [
                    .leftShoulder: .leftShoulder, .rightShoulder: .rightShoulder, .leftElbow: .leftElbow, .rightElbow: .rightElbow,
                    .leftWrist: .leftWrist, .rightWrist: .rightWrist, .leftHip: .leftHip, .rightHip: .rightHip,
                    .leftKnee: .leftKnee, .rightKnee: .rightKnee, .leftAnkle: .leftAnkle, .rightAnkle: .rightAnkle
                ]
                for (joint, name) in names {
                    // The distance along the camera's axis; its sign depends on the axis' direction.
                    if let place = try? person.cameraRelativePosition(name) { values[joint] = Double(abs(place.columns.3.z)) }
                }
            }
            self.lock.withLock {
                self.depths = (time, values)
                self.isFindingDepth = false
            }
        }
    }

    // MARK: Hand and racket

    /// Cuts out the surroundings of the hand, turned so that the object stands upright.
    private func lookAtHand(_ picture: CVPixelBuffer, _ orientation: CGImagePropertyOrientation, wrist: PicturePoint, direction: Double,
                            metre: Double, search: HandSearch) -> [HeldSighting] {
        guard let closeUp = closeUp ?? Self.makeBuffer() else { return [] }
        self.closeUp = closeUp
        let size = Double(Self.closeUpSize)
        let image = CIImage(cvPixelBuffer: picture).oriented(orientation)
        let height = Double(image.extent.height), aspect = Double(image.extent.width) / height
        let side = (search == .palm ? 0.5 : 1.1) * metre
        let along = PicturePoint(cos(direction), sin(direction))
        let middle = wrist + along * ((search == .palm ? 0.08 : 0.3) * metre)
        // In pixels, origin bottom left, x to the picture's right.
        let x = (aspect / 2 - middle.x) * height, y = (middle.y + 0.5) * height
        let turn = atan2(along.y, -along.x)
        let zoom = size / (side * height)
        let transform = CGAffineTransform(translationX: size / 2, y: size / 2).scaledBy(x: zoom, y: zoom)
            .rotated(by: .pi / 2 - turn).translatedBy(x: -x - Double(image.extent.minX), y: -y - Double(image.extent.minY))
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        drawing.render(image.transformed(by: transform).composited(over: CIImage(color: .black).cropped(to: bounds)), to: closeUp,
                       bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())

        /// From the close-up, 0...1 with the origin bottom left, back to the picture.
        func back(_ u: Double, _ v: Double) -> PicturePoint {
            let across = (u - 0.5) * side, up = (v - 0.5) * side
            // Up in the close-up is `along`; its right is the picture's right of that.
            return middle + along * up + PicturePoint(-along.y, along.x) * across
        }
        return search == .palm ? findPalm(closeUp, back) : findObjects(closeUp, side: side, direction: direction, back)
    }

    private func findPalm(_ closeUp: CVPixelBuffer, _ back: (Double, Double) -> PicturePoint) -> [HeldSighting] {
        try? VNImageRequestHandler(cvPixelBuffer: closeUp, orientation: .up).perform([palmRequest])
        guard let hand = palmRequest.results?.first, let index = try? hand.recognizedPoint(.indexMCP),
              let little = try? hand.recognizedPoint(.littleMCP), min(index.confidence, little.confidence) > 0.3 else { return [] }
        let a = back(Double(index.location.x), Double(index.location.y)), b = back(Double(little.location.x), Double(little.location.y))
        return [HeldSighting(kind: .palm, confidence: Double(min(index.confidence, little.confidence)), center: (a + b) * 0.5,
                             width: (a - b).length, height: 0)]
    }

    private func findObjects(_ closeUp: CVPixelBuffer, side: Double, direction: Double, _ back: (Double, Double) -> PicturePoint) -> [HeldSighting] {
        guard let detector, let input = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: closeUp)]),
              let result = try? detector.prediction(from: input), let boxes = result.featureValue(for: "boxes")?.multiArrayValue,
              let scores = result.featureValue(for: "scores")?.multiArrayValue else { return [] }
        let count = boxes.shape[0].intValue, classes = scores.shape[1].intValue
        var racket: (index: Int, score: Float) = (0, 0), other: (index: Int, score: Float) = (0, 0)
        scores.withUnsafeBufferPointer(ofType: Float.self) { values in
            let row = scores.strides[0].intValue, column = scores.strides[1].intValue
            for i in 0..<count {
                let score = values[i * row]
                if score > racket.score { racket = (i, score) }
                for k in 1..<classes where values[i * row + k * column] > other.score { other = (i, values[i * row + k * column]) }
            }
        }
        var found: [HeldSighting] = []
        boxes.withUnsafeBufferPointer(ofType: Float.self) { values in
            let row = boxes.strides[0].intValue, column = boxes.strides[1].intValue
            func box(_ i: Int, _ k: Int) -> Double { Double(values[i * row + k * column]) }
            for (kind, best) in [(HeldSighting.Kind.racket, racket), (.object, other)] where best.score > 0.3 {
                let i = best.index
                // The detector counts from the top.
                found.append(HeldSighting(kind: kind, confidence: Double(best.score), center: back(box(i, 0), 1 - box(i, 1)),
                                          width: box(i, 2) * side, height: box(i, 3) * side, angle: direction))
            }
        }
        return found
    }

    private static func makeBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        CVPixelBufferCreate(nil, closeUpSize, closeUpSize, kCVPixelFormatType_32BGRA, options, &buffer)
        return buffer
    }

    private func report(_ text: String) {
        let handler = lock.withLock { onProblem }
        handler?(text)
    }

    /// Focal length in picture heights, for the distance to the player.
    @MainActor
    var focalLength: Double {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return 1.3 }
        // The field of view is measured along the sensor's long side.
        let long = 0.5 / tan(Double(device.activeFormat.videoFieldOfView).radians / 2)
        return status.aspect > 1 ? long * status.aspect : long
    }
}
