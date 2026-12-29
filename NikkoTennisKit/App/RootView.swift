import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
            LiveTrainingView()
                .tabItem { Label("Train", systemImage: "figure.tennis") }
                .tag(AppTab.training)
            ReplayView()
                .tabItem { Label("Replay", systemImage: "play.rectangle") }
                .tag(AppTab.replay)
            HistoryView()
                .tabItem { Label("History", systemImage: "list.bullet") }
                .tag(AppTab.history)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .fullScreenCover(isPresented: $model.isCalibrating, onDismiss: { model.coverClosed() }) {
            CalibrationView(controller: CalibrationController(
                motion: model.motion, preferences: model.preferences, haptics: model.haptics))
        }
        .fullScreenCover(isPresented: $model.isScreen, onDismiss: { model.coverClosed() }) { ScreenViewerView() }
        .fullScreenCover(isPresented: $model.isRally, onDismiss: { model.coverClosed() }) { RallyView(session: RallySession(model: model)) }
        .fullScreenCover(isPresented: $model.isCameraTraining, onDismiss: { model.coverClosed() }) {
            CameraTrainingView(controller: CameraTrainingController(model: model))
        }
        .sheet(isPresented: $model.showsLessons) { LessonsView() }
        .task { await model.recover() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // A half-finished calibration can't be trusted after an interruption.
                model.isCalibrating = false
                model.isRally = false
                model.isCameraTraining = false
                model.training.enterBackground()
            }
            if phase == .active { model.training.enterForeground() }
        }
        .alert("Recovery problem", isPresented: Binding(
            get: { model.launchWarning != nil }, set: { if !$0 { model.launchWarning = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.launchWarning ?? "")
        }
    }
}
