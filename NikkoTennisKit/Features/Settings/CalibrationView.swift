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
            Label("Then point the tip at the sky, with the screen facing you, and hold still", systemImage: "4.circle.fill")
            Spacer()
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
        return VStack(spacing: 24) {
            Spacer()
            Image(systemName: upright ? "arrow.up" : "arrow.up.forward")
                .font(.system(size: 80, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(upright ? "Hold upright" : "Tip forward")
                .font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
            Text(upright ? "Tip to the sky, screen facing you. Keep still."
                 : "Tip the racket straight ahead, away from you, until it is level. Then keep still.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            ProgressView(value: progress).tint(Theme.accent)
            Text("Two short pulses tell you when a step is done.")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
            Spacer()
        }
    }

    private func power(_ swings: Int) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Text("Now 3 normal forehands").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text("\(swings) of \(PowerCalibration.swingsNeeded)")
                .font(.system(size: 72, weight: .bold)).monospacedDigit().foregroundStyle(Theme.accent)
            Text("Face the net and swing as you will in training. Hold still for a second after each swing; two pulses tell you it counted.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            Spacer()
            HStack(spacing: 12) {
                Button("Start over") { controller.measurePower() }.buttonStyle(SecondaryButtonStyle())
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
                 ? "Power assist is on: the ball flies as if you swung \(String(format: "%.1f", value)) times as fast. You can change this on the Train screen."
                 : "You swing at full rally speed, so the ball needs no extra power.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            Spacer()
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
