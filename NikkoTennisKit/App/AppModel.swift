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
    @ObservationIgnored let motion: MotionService
    @ObservationIgnored let haptics: HapticService

    var selectedTab: AppTab = .home
    /// Session to show on the Replay tab; nil means the latest.
    var replaySessionID: UUID?
    var isCalibrating = false
    var launchWarning: String?
    @ObservationIgnored private var hasRecovered = false

    init(store: SessionStore, motion: MotionService = CoreMotionService()) {
        let preferences = PreferencesStore()
        let haptics = HapticService(preferences: preferences)
        self.preferences = preferences
        self.store = store
        self.motion = motion
        self.haptics = haptics
        training = TrainingController(motion: motion, preferences: preferences, haptics: haptics, store: store,
                                      sound: SoundService(preferences: preferences))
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

    /// Calibration and training share the sensors, so calibration waits for the session to end.
    func startCalibration() {
        guard !training.isSessionActive else { return }
        training.disappear()
        isCalibrating = true
    }

    func calibrationEnded() {
        if selectedTab == .training { training.appear() }
    }
}
