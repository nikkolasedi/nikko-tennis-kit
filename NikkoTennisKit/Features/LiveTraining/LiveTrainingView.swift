import SwiftUI

struct LiveTrainingView: View {
    @Environment(AppModel.self) private var model
    @State private var viewpoint: Viewpoint = .player
    @State private var showsAxes = false

    private var training: TrainingController { model.training }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                scene
                notices
                metrics
                controls
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .background(Theme.background)
            .navigationTitle("Live Training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu("View", systemImage: "cube.transparent") {
                    Picker("Viewpoint", selection: $viewpoint) {
                        ForEach(Viewpoint.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Racket axes", isOn: $showsAxes)
                    Button("Set current direction as forward", systemImage: "location.north.line") { training.recenter() }
                }
            }
        }
        .onAppear { training.appear() }
        .onDisappear { training.disappear() }
    }

    private var scene: some View {
        ZStack {
            RacketSceneView(geometry: model.preferences.value.geometry, viewpoint: viewpoint, showsAxes: showsAxes) { _ in
                training.sceneFrame()
            }
            if case .countdown(let seconds) = training.state {
                VStack(spacing: 8) {
                    Text("\(seconds)").font(.system(size: 96, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Theme.accent)
                    Text("Hold the racket upright, screen facing you")
                        .font(.callout).foregroundStyle(Theme.text)
                }
                .padding(24)
                .background(Theme.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .overlay(alignment: .topLeading) { recordingStatus.padding(10) }
        .overlay(alignment: .topTrailing) { OriginBadge(origin: .estimated).padding(10) }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Virtual racket, estimated from the phone's orientation")
    }

    private var recordingStatus: some View {
        HStack(spacing: 6) {
            Circle().fill(statusColor).frame(width: 9, height: 9)
            Text(statusText).font(.caption.weight(.semibold)).monospacedDigit()
            Image(systemName: training.hapticsActive ? "iphone.radiowaves.left.and.right" : "iphone.slash")
                .font(.caption)
                .foregroundStyle(training.hapticsActive ? Theme.accent : Theme.secondaryText)
                .accessibilityLabel(training.hapticsActive ? "Haptics on" : "Haptics off")
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.background.opacity(0.75), in: Capsule())
    }

    private var statusText: String {
        switch training.state {
        case .idle: return "Not recording"
        case .countdown: return "Get ready"
        case .recording: return "REC \(Format.clock(training.snapshot.statistics.activeDuration))"
        case .paused: return "Paused \(Format.clock(training.snapshot.statistics.activeDuration))"
        }
    }

    private var statusColor: Color {
        switch training.state {
        case .idle: return Theme.secondaryText
        case .countdown, .paused: return Theme.warning
        case .recording: return Theme.error
        }
    }

    @ViewBuilder private var notices: some View {
        if !training.sensorsAvailable {
            NoticeBanner(text: "Motion sensors aren't available on this device. Run the app on a real iPhone.", color: Theme.error)
        } else if let error = training.sensorError {
            NoticeBanner(text: error, color: Theme.error)
        }
        if let notice = training.notice { NoticeBanner(text: notice) }
        if model.preferences.value.calibration == nil, training.state == .idle {
            Button { model.startCalibration() } label: {
                NoticeBanner(text: "Not calibrated: the phone is assumed to be perfectly in line with the grip. Tap to calibrate.")
            }
        }
        if let id = training.lastSavedID, training.state == .idle {
            Button { model.openReplay(id) } label: {
                NoticeBanner(text: "Session saved. Tap to replay it.", color: Theme.success, icon: "checkmark.circle.fill")
            }
        }
    }

    private var metrics: some View {
        let live = training.sensorError == nil ? training.snapshot.latest : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                MetricTile(title: "Angular speed", value: live.map { Format.angularSpeed($0.angularSpeed) } ?? "–", unit: "°/s")
                MetricTile(title: "Acceleration", value: live.map { Format.acceleration($0.accelerationMagnitude) } ?? "–", unit: "g")
            }
            HStack(spacing: 8) {
                MetricTile(title: "Swings", value: "\(training.snapshot.swings.filter(\.isComplete).count)")
                MetricTile(title: "Phase (estimated)",
                           value: training.state == .recording ? training.snapshot.phase.title : "–")
            }
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 12) {
            switch training.state {
            case .idle:
                Button("Start") { training.start() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!training.sensorsAvailable)
            case .countdown:
                Button("Cancel") { training.pause() }.buttonStyle(SecondaryButtonStyle())
            case .recording:
                Button("Pause") { training.pause() }.buttonStyle(SecondaryButtonStyle())
                Button("Stop") { training.stop() }.buttonStyle(PrimaryButtonStyle())
            case .paused:
                Button("Resume") { training.resume() }.buttonStyle(SecondaryButtonStyle())
                Button("Stop") { training.stop() }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}
