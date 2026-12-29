import AVFoundation

/// Speaks the instructions, for a player who stands too far away to read.
@MainActor
final class VoiceService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice = AVSpeechSynthesisVoice(language: "en-US")
    private var waiting = 0
    private var lastSaid = Date.distantPast

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// True from the moment something is said until it has been heard.
    var isSpeaking: Bool {
        // If the system swallows an announcement, don't wait for ever.
        waiting > 0 && Date().timeIntervalSince(lastSaid) < 15
    }

    /// - Parameter interrupts: drops whatever is still being said.
    func say(_ text: String, interrupts: Bool = false) {
        if interrupts { stop() }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.postUtteranceDelay = 0.1
        waiting += 1
        lastSaid = Date()
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        waiting = 0
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.waiting = max(self.waiting - 1, 0) }
    }
}
