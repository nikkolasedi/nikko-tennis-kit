import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Connects a second screen, or turns this iPhone into one.
struct SecondScreenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var server: ScreenServer { model.screens }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.isCameraTraining ? "Watch yourself and the court on another screen while this iPhone films you."
                         : "Watch the court on another screen while this iPhone is your racket.")
                        .foregroundStyle(Theme.secondaryText)
                    switch server.state {
                    case .off:
                        Button("Turn on second screen") { server.start() }.buttonStyle(PrimaryButtonStyle())
                    case .starting:
                        ProgressView().frame(maxWidth: .infinity)
                    case .failed(let message):
                        NoticeBanner(text: message, color: Theme.error)
                        Button("Try again") { server.start() }.buttonStyle(PrimaryButtonStyle())
                    case .running(let address):
                        connection(address)
                    }
                    Divider()
                    Text("Use this iPhone as the screen").font(.headline).foregroundStyle(Theme.text)
                    Text("For when another iPhone with this app is the racket.")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                    Button("Be the screen") {
                        dismiss()
                        model.becomeScreen()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.training.isSessionActive || model.isCameraTraining)
                }
                .padding(20)
            }
            .background(Theme.background)
            .navigationTitle("Second Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear { server.refreshAddress() }
    }

    @ViewBuilder private func connection(_ address: String?) -> some View {
        Label(server.viewerCount == 0 ? "Waiting for a screen" : "Screens connected: \(server.viewerCount)",
              systemImage: server.viewerCount == 0 ? "dot.radiowaves.left.and.right" : "checkmark.circle.fill")
            .foregroundStyle(server.viewerCount == 0 ? Theme.warning : Theme.success)
        if let address, let link = server.link {
            VStack(spacing: 12) {
                Text("Tablet, phone or computer").font(.headline).foregroundStyle(Theme.text)
                if let image = Self.qrCode(link) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 230)
                        .padding(14).background(Color(hex: 0xFFFFFF), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel("QR code that opens the court in a browser")
                }
                Text("Scan it with the camera, or open this address in a browser:")
                    .font(.footnote).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center)
                Text(address).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity)
            .card()
        } else {
            NoticeBanner(text: "Connect this iPhone to Wi-Fi or turn on Personal Hotspot to use a browser as the screen.")
            Button("Check again") { server.refreshAddress() }.buttonStyle(SecondaryButtonStyle())
        }
        HStack {
            Text("Code").foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(server.code).font(.title2.weight(.bold)).monospacedDigit().kerning(4).foregroundStyle(Theme.text)
        }
        .card()
        Text("Both devices must be in the same network. Some public and guest networks block this; a hotspot from this iPhone works then.")
            .font(.footnote).foregroundStyle(Theme.secondaryText)
        Button("Turn off") { server.stop() }.buttonStyle(SecondaryButtonStyle())
    }

    private static func qrCode(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
