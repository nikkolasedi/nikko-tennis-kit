import Foundation
import Observation

/// Feeds sensor samples to a `CalibrationSession` on the sensor queue.
private final class CalibrationRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var session: CalibrationSession
    private var latest: MotionSample?
    /// Direction of the net, from the upright pose.
    private var yaw: Double?
    private let nominal: CalibrationProfile

    init(handedness: Handedness) {
        session = CalibrationSession(handedness: handedness)
        nominal = .assumedAlignment(handedness: handedness)
    }

    func ingest(_ sample: MotionSample) {
        lock.lock(); defer { lock.unlock() }
        session.process(sample)
        latest = sample
        if case .tipForward = session.step, yaw == nil {
            yaw = CoordinateMapper.headingYaw(attitude: sample.attitude, calibration: nominal)
        }
    }

    /// How the racket is held right now, as if the phone sat perfectly straight.
    var orientation: Quaternion? {
        lock.lock(); defer { lock.unlock() }
        guard let latest else { return nil }
        let heading = yaw ?? CoordinateMapper.headingYaw(attitude: latest.attitude, calibration: nominal)
        return CoordinateMapper(calibration: nominal, geometry: .init(), headingYaw: heading).pose(attitude: latest.attitude).orientation
    }

    var step: CalibrationSession.Step {
        lock.lock(); defer { lock.unlock() }
        return session.step
    }
}

@MainActor @Observable
final class CalibrationController {
    enum Stage: Equatable {
        case mount
        case measuring(CalibrationSession.Step)
        case review(CalibrationProfile)
        /// Pointing at the net before the swings.
        case aim
        /// Learning how hard the player swings.
        case power(swings: Int)
        case powerDone(Double)
    }

    private(set) var stage: Stage = .mount
    private(set) var failure: String?
    var handedness: Handedness

    var sensorsAvailable: Bool { motion.isAvailable }
    var geometry: RacketGeometry { preferences.value.geometry }

    @ObservationIgnored private let motion: MotionService
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let haptics: HapticService
    private(set) var isBackhand = false
    @ObservationIgnored private var runner: CalibrationRunner?
    @ObservationIgnored private let relay = PipelineRelay()
    @ObservationIgnored private var ownsSensors = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(motion: MotionService, preferences: PreferencesStore, haptics: HapticService) {
        self.motion = motion
        self.preferences = preferences
        self.haptics = haptics
        handedness = preferences.value.handedness
    }

    func begin() {
        failure = nil
        let runner = CalibrationRunner(handedness: handedness)
        self.runner = runner
        stage = .measuring(runner.step)
        ownsSensors = true
        motion.start(rate: 100, onSample: { runner.ingest($0) }, onError: { [weak self] message in
            Task { @MainActor [weak self] in self?.fail(message) }
        })
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                if handle(runner.step) { return }
            }
        }
    }

    /// Returns true when measuring is over.
    private func handle(_ step: CalibrationSession.Step) -> Bool {
        switch step {
        case .holdUpright:
            stage = .measuring(step)
            return false
        case .tipForward:
            if case .measuring(.holdUpright) = stage { haptics.play(.correctPhase) }
            stage = .measuring(step)
            return false
        case .failed(let reason):
            fail(reason.message)
            return true
        case .finished(let profile):
            haptics.play(.correctPhase)
            showResult(profile)
            return true
        }
    }

    private func fail(_ message: String) {
        end()
        failure = message
        stage = .mount
        haptics.play(.warning)
    }

    private func showResult(_ profile: CalibrationProfile) {
        let pipeline = TrainingPipeline(calibration: profile, geometry: geometry, onAimed: { [weak self] in
            Task { @MainActor [weak self] in self?.aimed() }
        })
        runner = nil
        relay.target = pipeline
        let relay = relay
        ownsSensors = true
        motion.start(rate: 100, onSample: { relay.target?.ingest($0) }, onError: { _ in })
        stage = .review(profile)
    }

    func recenter() { relay.target?.recenter() }

    /// Saves the calibration and goes on to the swings.
    func accept() {
        guard case .review(let profile) = stage else { return }
        preferences.value.handedness = profile.handedness
        preferences.value.calibration = profile
        measurePower(backhand: false)
    }

    func measurePower(backhand: Bool) {
        guard let pipeline = relay.target else { return }
        isBackhand = backhand
        pollTask?.cancel()
        pipeline.startWhenAimed()
        stage = .aim
    }

    private func aimed() {
        guard stage == .aim, let pipeline = relay.target else { return }
        haptics.play(.correctPhase)
        pipeline.stopRecording() // Only the direction was needed.
        pipeline.restartPowerCalibration()
        stage = .power(swings: 0)
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                let measured = pipeline.snapshot().powerCalibration
                if case .power(let before) = stage, measured.peaks.count > before { haptics.play(.correctPhase) }
                if let power = measured.power {
                    if isBackhand {
                        preferences.value.backhandRatio = power / max(preferences.value.assistPower, 1)
                    } else {
                        preferences.value.assistPower = power
                        preferences.value.backhandRatio = 1
                    }
                    stage = .powerDone(power)
                    return
                }
                stage = .power(swings: measured.peaks.count)
            }
        }
    }

    /// Safe to call twice: once released, the sensors may already belong to the live view.
    func end() {
        pollTask?.cancel()
        guard ownsSensors else { return }
        ownsSensors = false
        motion.stop()
        relay.target = nil
        runner = nil
    }

    /// The user's racket for the animation, held where the example is.
    func ownRacket() -> (orientation: Quaternion, hand: Vector3)? {
        let home = Court.handHome(handedness)
        if let runner {
            let side = handedness == .right ? 1.0 : -1.0
            return runner.orientation.map { ($0, home + Vector3(-0.15 * side, 0.10, -0.25)) }
        }
        guard let live = relay.target?.snapshot(), let pose = live.pose else { return nil }
        return (pose.orientation, home + live.handDisplacement)
    }

    func currentPose() -> RacketPose? { relay.target?.snapshot().pose }
}
