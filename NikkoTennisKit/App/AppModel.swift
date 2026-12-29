import Foundation
import Observation

enum AppTab: Hashable {
    case home, training, replay, history, settings
}

/// Creates the services once and hands them to the screens.
@MainActor @Observable
final class AppModel {
    let preferences: PreferencesStore
    let store: SessionStore
    let training: TrainingController
    let screens = ScreenServer()
    @ObservationIgnored let camera = CameraService()
    @ObservationIgnored let sound: SoundService
    @ObservationIgnored let motion: MotionService
    @ObservationIgnored let haptics: HapticService

    var selectedTab: AppTab = .home
    /// Session to show on the Replay tab; nil means the latest.
    var replaySessionID: UUID?
    var isCalibrating = false
    /// This iPhone shows the court for another one.
    var isScreen = false
    var isRally = false
    /// The camera watches the player; no phone in the hand.
    var isCameraTraining = false
    var showsLessons = false
    var launchWarning: String?
    @ObservationIgnored private var hasRecovered = false

    init(store: SessionStore, motion: MotionService = CoreMotionService()) {
        let preferences = PreferencesStore()
        let haptics = HapticService(preferences: preferences)
        self.preferences = preferences
        self.store = store
        self.motion = motion
        self.haptics = haptics
        let sound = SoundService(preferences: preferences)
        self.sound = sound
        training = TrainingController(motion: motion, preferences: preferences, haptics: haptics, store: store,
                                      sound: sound, screens: screens, camera: camera)
    }

    func recover() async {
        guard !hasRecovered else { return }
        hasRecovered = true
        do { try await store.recoverInterruptedSessions() } catch {
            launchWarning = "An unfinished session couldn't be recovered. \(error.localizedDescription)"
        }
    }

    func openReplay(_ id: UUID) {
        replaySessionID = id
        selectedTab = .replay
    }

    /// Calibration and training share the sensors, so a session must be finished first.
    func startCalibration() {
        guard !training.isSessionActive else { return }
        training.disappear()
        isCalibrating = true
    }

    func becomeScreen() {
        guard !training.isSessionActive else { return }
        training.disappear()
        screens.stop()
        isScreen = true
    }

    func startRally() {
        guard !training.isSessionActive else { return }
        training.disappear()
        isRally = true
    }

    func startCameraTraining() {
        guard !training.isSessionActive else { return }
        training.disappear()
        isCameraTraining = true
    }

    func open(_ lesson: Lesson?) {
        training.choose(lesson)
        showsLessons = false
        selectedTab = .training
    }

    /// Calibration or the court screen was closed: the sensors belong to training again.
    func coverClosed() {
        if selectedTab == .training { training.appear() }
    }
}
