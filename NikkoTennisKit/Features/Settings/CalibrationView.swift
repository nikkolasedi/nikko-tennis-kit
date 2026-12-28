import SwiftUI

struct CalibrationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var controller: CalibrationController

    init(controller: CalibrationController) { _controller = State(initialValue: controller) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                switch controller.stage {
                case .mount: mount
                case .measuring(let step): measuring(step)
                case .review(let profile): review(profile)
                case .aim: aim
                case .power(let swings): power(swings)
                case .powerDone(let value): powerDone(value)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { controller.end(); dismiss() } }
            }
        }
        .onDisappear { controller.end() }
    }

    private var mount: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let failure = controller.failure { NoticeBanner(text: failure, color: Theme.error) }
            if !controller.sensorsAvailable {
                NoticeBanner(text: "Motion sensors aren't available on this device.", color: Theme.error)
            }
            Label("Insert the phone upright in the cradle", systemImage: "1.circle.fill")
            Label("Lock the phone holder and check that nothing moves", systemImage: "2.circle.fill")
            Label("Choose your playing hand", systemImage: "3.circle.fill")
            Picker("Playing hand", selection: $controller.handedness) {
                Text("Left").tag(Handedness.left)
                Text("Right").tag(Handedness.right)
            }
            .pickerStyle(.segmented)
            demo(.holdUpright)
            Text("Next, copy the see-through racket of the animated player. The gold arrow points at the net.")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
            Button("Start calibration") { controller.begin() }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!controller.sensorsAvailable)
        }
        .foregroundStyle(Theme.text)
    }

    private func measuring(_ step: CalibrationSession.Step) -> some View {
        let upright: Bool
        let progress: Double
        switch step {
        case .holdUpright(let value): (upright, progress) = (true, value)
        case .tipForward(let value): (upright, progress) = (false, value)
        case .finished, .failed: (upright, progress) = (false, 1)
        }
        return VStack(spacing: 16) {
            demo(upright ? .holdUpright : .tipForward, isRight: progress > 0)
            Text(upright ? "Hold the racket upright" : "Tip it forward until it is level")
                .font(.title.weight(.bold)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            Text(upright ? "Tip to the sky, screen facing you, back of the phone to the net. Keep still."
                 : "Straight ahead towards the net, like bowing. The screen then looks at the sky. Keep still.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            ProgressView(value: progress).tint(progress > 0 ? Theme.success : Theme.accent)
            Text("The gold racket is yours. Two short pulses tell you when a step is done.")
                .font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
        }
    }

    /// The animated player, with a green frame while the pose is right.
    private func demo(_ clip: DemoClip, isRight: Bool = false) -> some View {
        DemoSceneView(clip: clip, handedness: controller.handedness, geometry: controller.geometry) { controller.ownRacket() }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(isRight ? Theme.success : Theme.secondarySurface, lineWidth: isRight ? 4 : 1) }
            .frame(maxHeight: .infinity)
            .accessibilityLabel("Animated player showing the pose to copy")
    }

    private var aim: some View {
        VStack(spacing: 16) {
            demo(.aimAtNet)
            Text("Point at the net").font(.title.weight(.bold)).foregroundStyle(Theme.text)
            Text("Point the racket straight at your screen or net, like a finger, and hold still. This tells the app which way is forward.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            Button("Skip the swings") { controller.end(); dismiss() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private func power(_ swings: Int) -> some View {
        VStack(spacing: 16) {
            demo(controller.isBackhand ? .backhand : .forehand)
            Text(controller.isBackhand ? "Now 3 backhands" : "Now 3 forehands")
                .font(.title.weight(.bold)).foregroundStyle(Theme.text)
            HStack(spacing: 14) {
                ForEach(0..<PowerCalibration.swingsNeeded, id: \.self) { index in
                    Image(systemName: index < swings ? "checkmark.circle.fill" : "circle")
                        .font(.largeTitle).foregroundStyle(index < swings ? Theme.success : Theme.secondaryText)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(swings) of \(PowerCalibration.swingsNeeded) swings done")
            Text("Swing like the animated player, at your normal speed. Pause for a moment after each swing; two pulses tell you it counted.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 12) {
                Button("Start over") { controller.measurePower(backhand: controller.isBackhand) }.buttonStyle(SecondaryButtonStyle())
                Button("Skip") { controller.end(); dismiss() }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func powerDone(_ value: Double) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 72, weight: .bold)).foregroundStyle(Theme.success)
            Text("Ready to play").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
            Text(value > 1.05
                 ? "Power assist is on for your \(controller.isBackhand ? "backhand" : "forehand"): the ball flies as if you swung \(String(format: "%.1f", value)) times as fast. You can change this on the Train screen."
                 : "You swing at full rally speed, so the ball needs no extra power.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            Spacer()
            if !controller.isBackhand {
                Button("Add my backhand") { controller.measurePower(backhand: true) }.buttonStyle(SecondaryButtonStyle())
            }
            Button("Done") { controller.end(); dismiss() }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private func review(_ profile: CalibrationProfile) -> some View {
        VStack(spacing: 16) {
            RacketSceneView(geometry: controller.geometry) { controller.currentPose() }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .topTrailing) { OriginBadge(origin: .estimated).padding(10) }
            Text("Move the racket. Does the picture follow it?")
                .font(.headline).foregroundStyle(Theme.text)
            Text("The phone sits \(Format.angle(profile.mountingOffset)) out of line with the grip. A few degrees can simply come from holding by eye.")
                .font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
            Button("Set current direction as forward") { controller.recenter() }.font(.footnote)
            HStack(spacing: 12) {
                Button("Repeat") { controller.begin() }.buttonStyle(SecondaryButtonStyle())
                Button("Save and go on") { controller.accept() }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}
