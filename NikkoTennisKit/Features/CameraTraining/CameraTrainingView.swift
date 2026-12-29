import SwiftUI

struct CameraTrainingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var controller: CameraTrainingController
    @State private var showsScreens = false

    init(controller: CameraTrainingController) { _controller = State(initialValue: controller) }

    var body: some View {
        NavigationStack {
            Group {
                switch controller.phase {
                case .setup, .starting: setup
                case .calibrating: calibrating
                case .review(let profile): review(profile)
                case .checking: checking
                case .checked(let results): checked(results)
                case .playing: playing
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Camera Training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { controller.leave(); dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showsScreens = true } label: { Label("Screen", systemImage: "tv") }
                }
            }
            .sheet(isPresented: $showsScreens) { SecondScreenSheet() }
        }
        .onDisappear { controller.leave() }
    }

    // MARK: Setup

    private var setup: some View {
        @Bindable var controller = controller
        @Bindable var preferences = controller.preferences
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let problem = controller.problem { NoticeBanner(text: problem, color: Theme.error) }
                Text("Stand the iPhone upright or sideways at hip height, next to your screen, with the rear cameras facing you. A voice leads you through everything.")
                    .foregroundStyle(Theme.secondaryText)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Camera").font(.headline).foregroundStyle(Theme.text)
                    if controller.cameras.isEmpty {
                        NoticeBanner(text: "No usable rear camera on this device.", color: Theme.error)
                    } else {
                        Picker("Camera", selection: $controller.camera) {
                            ForEach(controller.cameras) { Text($0.title).tag(Optional($0)) }
                        }
                        .pickerStyle(.segmented)
                        Text(controller.camera?.advice ?? "").font(.footnote).foregroundStyle(Theme.secondaryText)
                        Picker("Pictures per second", selection: $controller.rate) {
                            ForEach(controller.camera?.rates ?? [], id: \.self) { Text("\($0) fps").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text("Found on this iPhone. 120 suits most rooms; 240 needs a lot of light and drains the battery.")
                            .font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Body model").font(.headline).foregroundStyle(Theme.text)
                    Picker("Body model", selection: $preferences.value.bodyEngine) {
                        ForEach(BodyEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("BlazePose sees the body in 3D, with hands and feet, and measures swing speed with depth. Each model needs its own calibration.")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .card()

                VStack(alignment: .leading, spacing: 12) {
                    Text("You").font(.headline).foregroundStyle(Theme.text)
                    Picker("Playing hand", selection: $preferences.value.handedness) {
                        Text("Left").tag(Handedness.left)
                        Text("Right").tag(Handedness.right)
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: $preferences.value.playerHeight, in: 1.0...2.2, step: 0.01) {
                        LabeledContent("Height", value: "\(Format.centimetres(preferences.value.playerHeight)) cm")
                    }
                    .foregroundStyle(Theme.text)
                    Text("All distances and speeds are measured against your height.").font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .card()

                if controller.phase == .starting {
                    ProgressView("Starting the camera…").frame(maxWidth: .infinity)
                } else if let profile = controller.profile {
                    Button("Play") { Task { await controller.play() } }.buttonStyle(PrimaryButtonStyle())
                    HStack(spacing: 12) {
                        Button("Calibrate again") { Task { await controller.calibrate() } }.buttonStyle(SecondaryButtonStyle())
                        Button("Accuracy check") { Task { await controller.check() } }.buttonStyle(SecondaryButtonStyle())
                    }
                    Text("Calibrated \(profile.createdAt.formatted(date: .abbreviated, time: .shortened)) for: \(profile.held.title). Calibrate again after moving the phone.")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                } else {
                    Button("Start calibration") { Task { await controller.calibrate() } }.buttonStyle(PrimaryButtonStyle())
                }
                Text("Clear the space around you, use a bright room and keep people out of the swing area. Pictures are never saved or sent.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            .padding(20)
        }
        .disabled(controller.phase == .starting)
    }

    // MARK: Picture

    private var picture: some View {
        CameraPreview(session: controller.service.session, snapshot: controller.snapshot, aspect: controller.status.aspect, rotation: controller.status.rotation)
            .background(Color(hex: 0x000000))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .bottomLeading) { cameraStatus.padding(10) }
            .accessibilityLabel("Camera picture with the recognised body")
    }

    private var cameraStatus: some View {
        let status = controller.status
        return VStack(alignment: .leading, spacing: 6) {
            if status.isTooDark { Text("Too dark for fast swings").foregroundStyle(Theme.warning) }
            if status.isHot { Text("iPhone is hot. Take a break").foregroundStyle(Theme.warning) }
            else if status.isWarm { Text("iPhone is warm, analysing less").foregroundStyle(Theme.warning) }
            Text("\(status.modelName) · \(Int(status.workTime.rounded())) ms · delay \(Int(status.delay.rounded())) ms").foregroundStyle(Theme.text)
            Text("\(status.cameraRate) fps · \(status.analysedRate) analysed · 1/\(status.shutter) s").foregroundStyle(Theme.text)
        }
        .font(.caption.weight(.semibold))
        .monospacedDigit()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Calibration

    private var calibrating: some View {
        let step = controller.snapshot.step ?? .findBody
        return VStack(spacing: 16) {
            picture
            Text(step.title).font(.title.weight(.bold)).foregroundStyle(Theme.text)
            Text(controller.spoken).multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            ProgressView(value: controller.snapshot.progress).tint(controller.snapshot.progress > 0 ? Theme.success : Theme.accent)
            Text("Step \((BodyCalibration.Step.allCases.firstIndex(of: step) ?? 0) + 1) of \(BodyCalibration.Step.allCases.count)")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 12) {
                Button("Stop") { controller.backToSetup() }.buttonStyle(SecondaryButtonStyle())
                Button("Skip step") { controller.skipStep() }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(20)
    }

    private func review(_ profile: BodyProfile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Calibration quality").font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                VStack(spacing: 10) {
                    ForEach(LearnedPose.allCases, id: \.self) { pose in
                        scoreRow(pose.title, profile.scores[pose])
                    }
                }
                .card()
                if profile.scores.values.contains(where: { $0 < 60 }) {
                    NoticeBanner(text: "Low scores mean the camera didn't see you clearly or two positions looked alike. More light, plain clothes and bigger differences help.")
                }
                HStack(spacing: 8) {
                    MetricTile(title: "Room to your left", value: profile.reachLeft.map { String(format: "%.1f", $0) } ?? "–", unit: "m")
                    MetricTile(title: "Room to your right", value: profile.reachRight.map { String(format: "%.1f", $0) } ?? "–", unit: "m")
                }
                Text("In your hand").font(.headline).foregroundStyle(Theme.text)
                Picker("In your hand", selection: Binding(get: { profile.held }, set: { controller.setHeld($0) })) {
                    ForEach(HeldKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .card()
                Text("Change this if the camera got it wrong.").font(.footnote).foregroundStyle(Theme.secondaryText)
                Button("Play") { Task { await controller.play() } }.buttonStyle(PrimaryButtonStyle())
                HStack(spacing: 12) {
                    Button("Repeat") { Task { await controller.calibrate() } }.buttonStyle(SecondaryButtonStyle())
                    Button("Accuracy check") { Task { await controller.check() } }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(20)
        }
    }

    private func scoreRow(_ title: String, _ score: Int?) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(score.map { "\($0) / 100" } ?? "Skipped").monospacedDigit()
                .foregroundStyle(score.map { $0 >= 75 ? Theme.success : $0 >= 60 ? Theme.warning : Theme.error } ?? Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Accuracy check

    private var checking: some View {
        VStack(spacing: 16) {
            picture
            Text(controller.spoken).font(.title.weight(.bold)).foregroundStyle(Theme.text)
            Text("Seen now: \(controller.snapshot.stance?.title ?? "nothing learned")").foregroundStyle(Theme.secondaryText)
            Text("\(controller.checkResults.filter(\.wasRecognised).count) of \(controller.checkResults.count) recognised")
                .monospacedDigit().foregroundStyle(Theme.accent)
            Button("Stop") { controller.backToSetup() }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(20)
    }

    private func checked(_ results: [PoseCheck.Result]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(results.filter(\.wasRecognised).count) of \(results.count) recognised").font(.title.weight(.bold)).foregroundStyle(Theme.text)
                VStack(spacing: 10) {
                    ForEach(LearnedPose.allCases, id: \.self) { pose in
                        let own = results.filter { $0.pose == pose }
                        if !own.isEmpty {
                            LabeledContent(pose.title, value: "\(own.filter(\.wasRecognised).count) of \(own.count)")
                                .foregroundStyle(own.allSatisfy(\.wasRecognised) ? Theme.success : Theme.warning)
                        }
                    }
                }
                .card()
                Button("Play") { Task { await controller.play() } }.buttonStyle(PrimaryButtonStyle())
                HStack(spacing: 12) {
                    Button("Check again") { Task { await controller.check() } }.buttonStyle(SecondaryButtonStyle())
                    Button("Calibrate again") { Task { await controller.calibrate() } }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(20)
        }
    }

    // MARK: Play

    private var playing: some View {
        VStack(spacing: 12) {
            picture
            Text(controller.hint).font(.title2.weight(.bold)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            if let swing = controller.lastSwing {
                HStack(spacing: 8) {
                    MetricTile(title: "Racket speed", value: (swing.speedHasDepth ? "" : "≥ ") + Format.kilometresPerHour(swing.speed), unit: "km/h")
                    MetricTile(title: "Path", value: Format.angle(swing.path), unit: swing.path > 0 ? "up" : "down")
                    MetricTile(title: "Face angle", value: swing.faceAngle.map(Format.angle) ?? "–")
                }
                HStack(spacing: 8) {
                    MetricTile(title: "Shoulder turn", value: Format.angle(abs(swing.shoulderTurn)))
                    MetricTile(title: "Stance", value: swing.stance?.title ?? "–")
                    MetricTile(title: "Ball", value: controller.lastShot?.outcome.title ?? "–")
                }
            } else {
                Text("Swing whenever you like. The ball appears on your racket and flies on the second screen.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
            }
            HStack {
                Text("Swings: \(controller.swings.count) · In: \(controller.shots.filter { $0.outcome == .good }.count)").monospacedDigit().foregroundStyle(Theme.secondaryText)
                Spacer()
                OriginBadge(origin: .estimated)
                OriginBadge(origin: .simulated)
            }
            .font(.footnote)
            Button("Stop") { controller.backToSetup() }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(16)
    }
}
