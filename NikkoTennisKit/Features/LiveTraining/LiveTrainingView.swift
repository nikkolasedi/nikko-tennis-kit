import SwiftUI

struct LiveTrainingView: View {
    @Environment(AppModel.self) private var model
    @State private var viewpoint: Viewpoint = .player
    @State private var showsAxes = false
    @State private var showsScreenSheet = false
    @State private var confirmsCalibration = false

    private var training: TrainingController { model.training }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                scene
                tools
                notices
                if training.activeLesson != nil { LessonPanel(training: training) }
                if training.state == .idle, training.activeLesson == nil { modePicker }
                if training.hitMode != .off { adjustments }
                if training.activeLesson == nil { metrics }
                controls
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .background(Theme.background)
            .navigationTitle("Live Training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(training.activeLesson.map { "Lesson \($0.number)" } ?? "Lessons", systemImage: "graduationcap") { model.showsLessons = true }
                        .labelStyle(.titleAndIcon)
                        .disabled(training.isSessionActive)
                }
                ToolbarItem(placement: .topBarTrailing) {
                Menu("View", systemImage: "cube.transparent") {
                    Picker("Viewpoint", selection: $viewpoint) {
                        ForEach(Viewpoint.choices) { Text($0.title).tag($0) }
                    }
                    Toggle("Racket axes", isOn: $showsAxes)
                }
                }
            }
        }
        .sheet(isPresented: $showsScreenSheet) { SecondScreenSheet() }
        .confirmationDialog("Calibrate now?", isPresented: $confirmsCalibration, titleVisibility: .visible) {
            Button("Save session and calibrate") {
                training.stop()
                model.startCalibration()
            }
        } message: {
            Text("This ends and saves the current session. A new one starts with the new calibration.")
        }
        .onAppear { training.appear() }
        .onDisappear { training.disappear() }
    }

    private var scene: some View {
        ZStack {
            CourtSceneView(geometry: model.preferences.value.geometry, viewpoint: training.activeLesson == .shadow && training.isSessionActive ? .coach : viewpoint, showsAxes: showsAxes) { _ in
                training.courtFrame()
            }
            if training.hitMode == .volumeButton {
                VolumeViewHost(service: training.volumeButtons).frame(width: 1, height: 1).opacity(0.01)
                    .accessibilityHidden(true)
            }
            if case .countdown(let seconds) = training.state {
                VStack(spacing: 8) {
                    Text("\(seconds)").font(.system(size: 96, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Theme.accent)
                    Text("Next, point the racket at the net")
                        .font(.callout).foregroundStyle(Theme.text)
                }
                .padding(24)
                .background(Theme.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 20))
            }
            if training.state == .aiming {
                VStack(spacing: 10) {
                    DemoSceneView(clip: .aimAtNet, handedness: model.preferences.value.handedness)
                        .frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 14))
                    Text("Point the racket at the net").font(.title3.weight(.bold)).foregroundStyle(Theme.accent)
                    Text("Straight at your screen or net, like a finger. Hold still until you feel two pulses.")
                        .font(.footnote).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                }
                .padding(16)
                .background(Theme.background.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
                .padding(16)
            }
        }
        .overlay(alignment: .topLeading) { recordingStatus.padding(10) }
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 4) { Text("Racket").font(.caption2); OriginBadge(origin: .estimated) }
                HStack(spacing: 4) { Text("Ball").font(.caption2); OriginBadge(origin: .simulated) }
            }
            .foregroundStyle(Theme.text)
            .padding(10)
        }
        .overlay(alignment: .bottom) { result.padding(10) }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Tennis court with your racket, estimated from the phone, and a simulated ball")
    }

    @ViewBuilder private var result: some View {
        if training.isSessionActive {
            if training.isCounting {
                BeatDots(on: training.beatsOn)
            } else if training.snapshot.lastBallMissed {
                Text("No swing at the gold beep").font(.callout.weight(.semibold)).foregroundStyle(Theme.warning)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.background.opacity(0.8), in: Capsule())
            } else if let shot = training.decidedShot {
                ShotBadge(shot: shot)
            }
        }
    }

    /// Always in reach, because a wrong calibration spoils every hit.
    private var tools: some View {
        HStack(spacing: 8) {
            tool("Calibrate", icon: "scope",
                 color: model.preferences.value.calibration == nil ? Theme.warning : Theme.success) {
                if training.isSessionActive { confirmsCalibration = true } else { model.startCalibration() }
            }
            tool("Set net", icon: "location.north.line.fill", color: training.snapshot.directionLooksWrong ? Theme.error : Theme.accent) { training.recenter() }
                .accessibilityHint("Makes the direction the racket points now the direction of the net")
            if CameraService.isSupported {
                tool(model.preferences.value.usesCamera ? (training.snapshot.hasCamera ? "Steps on" : "Steps …") : "Steps off", icon: "figure.walk",
                     color: training.snapshot.hasCamera ? Theme.success : (model.preferences.value.usesCamera ? Theme.warning : Theme.secondaryText)) {
                    model.preferences.value.usesCamera.toggle()
                    training.cameraChanged()
                }
                .disabled(training.isSessionActive)
                .accessibilityHint("Follows your steps on the court with the rear camera")
            }
            tool(model.screens.viewerCount > 0 ? "Screen on" : "Screen", icon: "tv",
                 color: model.screens.viewerCount > 0 ? Theme.success : Theme.accent) { showsScreenSheet = true }
        }
    }

    private func tool(_ title: String, icon: String, color: Color, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.secondarySurface, in: RoundedRectangle(cornerRadius: 12))
        }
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
        case .aiming: return "Aim at the net"
        case .recording: return "REC \(Format.clock(training.snapshot.statistics.activeDuration))"
        case .paused: return "Paused \(Format.clock(training.snapshot.statistics.activeDuration))"
        }
    }

    private var statusColor: Color {
        switch training.state {
        case .idle: return Theme.secondaryText
        case .countdown, .aiming, .paused: return Theme.warning
        case .recording: return Theme.error
        }
    }

    /// In reach during a session too; they count from the next hit.
    private var adjustments: some View {
        @Bindable var preferences = model.preferences
        return HStack(spacing: 16) {
            adjustment("Power", value: preferences.value.assistPower < 1.05 ? "Real" : String(format: "%.1f×", preferences.value.assistPower),
                       slider: Slider(value: $preferences.value.assistPower, in: BallAssist.powerRange, step: 0.5))
            if training.hitMode == .automatic {
                adjustment("Hit every", value: String(format: "%.1f s", preferences.value.rhythmInterval),
                           slider: Slider(value: $preferences.value.rhythmInterval, in: ShotConfiguration.intervalRange, step: 0.5))
            }
        }
    }

    private func adjustment(_ title: String, value: String, slider: some View) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).foregroundStyle(Theme.secondaryText)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(Theme.accent)
            }
            .font(.caption.weight(.semibold))
            slider.accessibilityLabel(title).accessibilityValue(value)
        }
    }

    @ViewBuilder private var modePicker: some View {
        @Bindable var preferences = model.preferences
        VStack(spacing: 6) {
            Picker("Hit", selection: $preferences.value.hitMode) {
                Text("Rhythm").tag(HitMode.automatic)
                Text("Volume button").tag(HitMode.volumeButton)
                Text("No ball").tag(HitMode.off)
            }
            .pickerStyle(.segmented)
            if preferences.value.hitMode != .off {
                Picker("Timing", selection: $preferences.value.timing) {
                    Text("Easy timing").tag(TimingHelp.easy)
                    Text("Normal").tag(TimingHelp.normal)
                    Text("Exact").tag(TimingHelp.exact)
                }
                .pickerStyle(.segmented)
            }
            Text(modeHint).font(.caption).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
        }
    }

    private var modeHint: String {
        switch model.preferences.value.hitMode {
        case .automatic: return "The ball is tossed up. Hit it on the last of three beeps. " + timingHint
        case .volumeButton: return "Swing and press a volume button at the hit. " + timingHint
        case .off: return "Records swings without a ball."
        }
    }

    private var timingHint: String {
        switch model.preferences.value.timing {
        case .easy: return "Easy finds your best moment nearby."
        case .normal: return "Normal allows about 0.1 seconds."
        case .exact: return "Exact takes the racket just as it is at that moment."
        }
    }

    @ViewBuilder private var notices: some View {
        if training.snapshot.directionLooksWrong, training.state == .recording {
            NoticeBanner(text: "Your last balls all went sideways. Point the racket at the net and tap Set net.")
        }
        if !training.sensorsAvailable {
            NoticeBanner(text: "Motion sensors aren't available on this device. Run the app on a real iPhone.", color: Theme.error)
        } else if let error = training.sensorError {
            NoticeBanner(text: error, color: Theme.error)
        }
        if let notice = training.notice { NoticeBanner(text: notice) }
        if model.preferences.value.calibration == nil, training.state == .idle {
            NoticeBanner(text: "Not calibrated yet. Tap Calibrate for hits that go where you aim.")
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
                MetricTile(title: "Swings", value: "\(training.snapshot.swings.filter(\.isComplete).count)")
            }
            if training.hitMode == .off {
                MetricTile(title: "Phase (estimated)",
                           value: training.state == .recording ? training.snapshot.phase.title : "–")
            } else if training.isSessionActive {
                let shots = training.snapshot.shots
                let shot = training.decidedShot
                HStack(spacing: 8) {
                    MetricTile(title: "Balls in", value: "\(shots.filter { $0.outcome == .good }.count)/\(shots.count)")
                    MetricTile(title: "Racket head (est.)", value: shot.map { Format.kilometresPerHour($0.contact.headVelocity.magnitude) } ?? "–", unit: "km/h")
                    if training.hitMode == .automatic {
                        MetricTile(title: "Timing", value: shot?.timingOffset.map(Format.timing) ?? "–")
                    } else {
                        MetricTile(title: "Over the net", value: shot?.netClearance.map(Format.centimetres) ?? "–", unit: "cm")
                    }
                }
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
            case .countdown, .aiming:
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
