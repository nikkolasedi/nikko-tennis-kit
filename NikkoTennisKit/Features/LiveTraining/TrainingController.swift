import Foundation
import Observation
import UIKit

/// Passes sensor samples to the current pipeline, so the pipeline can be swapped
/// without restarting the sensors.
final class PipelineRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var pipeline: TrainingPipeline?

    var target: TrainingPipeline? {
        get { lock.lock(); defer { lock.unlock() }; return pipeline }
        set { lock.lock(); defer { lock.unlock() }; pipeline = newValue }
    }
}

/// Runs a training session from countdown to saved record.
@MainActor @Observable
final class TrainingController {
    enum State: Equatable {
        case idle
        case countdown(Int)
        case recording
        case paused
    }

    static let countdownSeconds = 5

    private(set) var state: State = .idle
    /// Refreshed about 15 times a second. The 3D view reads the pipeline directly.
    private(set) var snapshot = LiveSnapshot()
    private(set) var sensorError: String?
    private(set) var notice: String?
    /// Set when a session has been saved, so the screen can offer its replay.
    private(set) var lastSavedID: UUID?

    var sensorsAvailable: Bool { motion.isAvailable }
    var hapticsActive: Bool { haptics.isSupported && preferences.value.hapticsEnabled }
    var isSessionActive: Bool { state != .idle }

    @ObservationIgnored private let motion: MotionService
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let haptics: HapticService
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let relay = PipelineRelay()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var session: (record: SessionRecord, manifest: SessionManifest)?
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var announcedSwings = 0
    @ObservationIgnored private var lastSample: (timestamp: TimeInterval, seen: Date)?

    init(motion: MotionService, preferences: PreferencesStore, haptics: HapticService, store: SessionStore) {
        self.motion = motion
        self.preferences = preferences
        self.haptics = haptics
        self.store = store
    }

    // MARK: Screen lifecycle

    func appear() {
        isVisible = true
        if state == .idle { startPreview() }
    }

    func disappear() {
        isVisible = false
        // A running session carries on if the player looks at another tab.
        if state == .idle { stopSensors() }
    }


    func enterBackground() {
        guard isSessionActive else {
            stopSensors()
            return
        }
        if session != nil {
            notice = "Recording paused because the app left the screen. Everything up to then is saved."
        }
        pause()
        stopSensors()
    }

    func enterForeground() {
        // Control Center and banners only make the app inactive. The sensors kept running,
        // and restarting them would change the heading in the middle of a recording.
        guard refreshTask == nil else { return }
        if isSessionActive { startSensors() } else if isVisible { startPreview() }
    }

    // MARK: Controls

    func start() {
        guard state == .idle, sensorsAvailable else { return }
        notice = nil
        lastSavedID = nil
        countDown { [weak self] in self?.beginSession() }
    }

    func resume() {
        guard state == .paused else { return }
        notice = nil
        countDown { [weak self] in
            guard let self else { return }
            relay.target?.startRecording()
            state = .recording
            haptics.play(.trainingStarted)
        }
    }

    func pause() {
        countdownTask?.cancel()
        guard session != nil else {
            // Countdown before the first recording: nothing to keep.
            state = .idle
            UIApplication.shared.isIdleTimerDisabled = false
            return
        }
        relay.target?.stopRecording()
        state = .paused
        refresh()
        save(status: .recording)
    }

    func stop() {
        countdownTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        guard let session else {
            state = .idle
            return
        }
        relay.target?.stopRecording()
        refresh()
        if snapshot.statistics.sampleCount == 0 {
            notice = "No sensor data arrived, so there was nothing to save."
            do { try store.delete(session.record) } catch { notice = error.localizedDescription }
            haptics.play(.warning)
        } else if save(status: .completed) {
            lastSavedID = session.manifest.id
            haptics.play(.trainingCompleted)
        }
        self.session = nil
        state = .idle
        if isVisible { startPreview() } else { stopSensors() }
    }

    func recenter() { relay.target?.recenter() }

    /// Read by the 3D view before each frame.
    func sceneFrame() -> SceneFrame {
        guard sensorError == nil, let live = relay.target?.snapshot() else { return SceneFrame() }
        return SceneFrame(pose: live.pose, trail: live.trail)
    }

    // MARK: Session

    private func countDown(then action: @escaping @MainActor () -> Void) {
        let previous = state
        UIApplication.shared.isIdleTimerDisabled = true
        countdownTask?.cancel()
        state = .countdown(Self.countdownSeconds)
        countdownTask = Task { [weak self] in
            for remaining in stride(from: Self.countdownSeconds, to: 0, by: -1) {
                self?.state = .countdown(remaining)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            // Never start recording while the sensors are silent.
            if sensorError != nil {
                state = previous
                haptics.play(.warning)
            } else {
                action()
            }
        }
    }

    private func beginSession() {
        let settings = preferences.value
        let info = Bundle.main.infoDictionary
        let manifest = SessionManifest(
            id: UUID(), startedAt: Date(), deviceModel: Self.deviceModel,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "unknown",
            requestedRate: settings.samplingRate, calibration: settings.activeCalibration,
            geometry: settings.geometry, detection: settings.detection)
        do {
            let (record, writer) = try store.create(manifest)
            let pipeline = TrainingPipeline(calibration: manifest.calibration, geometry: manifest.geometry,
                                            detection: manifest.detection, sink: writer)
            session = (record, manifest)
            announcedSwings = 0
            pipeline.startRecording()
            relay.target = pipeline
            state = .recording
            haptics.play(.trainingStarted)
        } catch {
            state = .idle
            UIApplication.shared.isIdleTimerDisabled = false
            notice = "The recording couldn't be created. \(error.localizedDescription)"
            haptics.play(.warning)
        }
    }

    @discardableResult
    private func save(status: SessionStatus) -> Bool {
        guard let current = session, let pipeline = relay.target else { return false }
        var manifest = current.manifest
        let result = pipeline.snapshot()
        manifest.swings = result.swings
        manifest.statistics = result.statistics
        manifest.headings = pipeline.headingReferences
        session?.manifest = manifest
        do {
            try store.update(current.record, manifest: manifest, status: status)
            if let problem = result.storageError {
                notice = "Some samples couldn't be saved. \(problem)"
                haptics.play(.warning)
            }
            return true
        } catch {
            notice = "The session couldn't be saved. \(error.localizedDescription)"
            haptics.play(.warning)
            return false
        }
    }

    // MARK: Sensors

    private func startPreview() {
        let settings = preferences.value
        relay.target = TrainingPipeline(calibration: settings.activeCalibration, geometry: settings.geometry)
        startSensors()
    }

    private func startSensors() {
        guard motion.isAvailable else { return }
        sensorError = nil
        lastSample = nil
        let relay = relay
        motion.start(rate: preferences.value.samplingRate,
                     onSample: { relay.target?.ingest($0) },
                     onError: { [weak self] message in
                         Task { @MainActor [weak self] in self?.sensorError = message }
                     })
        let started = Date()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                self?.checkSensors(startedAt: started)
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    private func stopSensors() {
        motion.stop()
        refreshTask?.cancel()
        refreshTask = nil
        if state == .idle {
            relay.target = nil
            snapshot = LiveSnapshot()
        }
    }

    private func refresh() {
        guard let pipeline = relay.target else { return }
        snapshot = pipeline.snapshot()
        let complete = snapshot.swings.filter(\.isComplete).count
        if state == .recording, complete > announcedSwings { haptics.play(.swingCompleted) }
        announcedSwings = complete
    }

    /// Reports silence from the sensors instead of leaving old values on screen.
    private func checkSensors(startedAt: Date) {
        let now = Date()
        if let latest = snapshot.latest, latest.timestamp != lastSample?.timestamp {
            lastSample = (latest.timestamp, now)
            if sensorError != nil { sensorError = nil }
        } else if now.timeIntervalSince(lastSample?.seen ?? startedAt) > 1.5, sensorError == nil {
            sensorError = "The motion sensors stopped sending data."
            if state == .recording { haptics.play(.warning) }
        }
    }

    /// Hardware identifier such as "iPhone16,1".
    private static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
