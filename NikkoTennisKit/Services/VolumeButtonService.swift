import AVFoundation
import MediaPlayer
import SwiftUI

/// Uses the volume buttons as a trigger. FOR TESTING: App Review guideline 2.5.9 is
/// likely to rule this out in the App Store.
///
/// iOS doesn't report the buttons themselves, only volume changes. The volume is therefore
/// kept away from both ends and put back after every press.
@MainActor
final class VolumeButtonService {
    /// Must be on screen, or iOS shows its own volume indicator.
    private(set) lazy var volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var observation: NSKeyValueObservation?
    private var original: Float?
    private var baseline: Float = 0.5
    private var lastPress = Date.distantPast
    private var onPress: (@MainActor () -> Void)?

    /// The audio session must be active.
    func start(onPress: @escaping @MainActor () -> Void) {
        guard observation == nil else { return }
        self.onPress = onPress
        let session = AVAudioSession.sharedInstance()
        let current = session.outputVolume
        original = current
        baseline = min(max(current, 0.25), 0.75)
        if baseline != current { setVolume(baseline) }
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let volume = change.newValue else { return }
            Task { @MainActor [weak self] in self?.volumeChanged(to: volume) }
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        onPress = nil
        if let original { setVolume(original) }
        original = nil
    }

    private func volumeChanged(to volume: Float) {
        // Our own resets arrive here too.
        guard observation != nil, abs(volume - baseline) > 0.005 else { return }
        let isRepeat = Date().timeIntervalSince(lastPress) < 0.4
        lastPress = Date()
        if !isRepeat { onPress?() }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, observation != nil else { return }
            setVolume(baseline)
        }
    }

    private func setVolume(_ volume: Float) {
        volumeView.subviews.compactMap { $0 as? UISlider }.first?.value = volume
    }
}

struct VolumeViewHost: UIViewRepresentable {
    let service: VolumeButtonService

    func makeUIView(context: Context) -> MPVolumeView { service.volumeView }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
