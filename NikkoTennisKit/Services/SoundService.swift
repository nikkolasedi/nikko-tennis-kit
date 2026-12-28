import AVFoundation

/// Beeps for the rhythm and a short thud for the hit, generated in code.
@MainActor
final class SoundService {
    private let preferences: PreferencesStore
    private let engine = AVAudioEngine()
    private let beatPlayer = AVAudioPlayerNode()
    private let hitPlayer = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)
    private lazy var hitBuffer = Self.buffer(format, seconds: 0.16, sounds: [0]) { _, t in
        // Dull body plus a brief crack from the strings.
        0.9 * sin(2 * .pi * 170 * t) * exp(-t * 28) + 0.6 * Double.random(in: -1...1) * exp(-t * 90)
    }

    private var isConnected = false

    init(preferences: PreferencesStore) { self.preferences = preferences }

    /// Also needed for the volume buttons, which only report while audio is active.
    func prepare() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        if preferences.value.soundEnabled {
            try startEngine()
            _ = hitBuffer // Generated now, so the first hit isn't late.
        }
    }

    func shutdown() {
        if isConnected {
            beatPlayer.stop()
            hitPlayer.stop()
            engine.stop()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// One buffer holds all beeps, so their spacing is exact.
    func playBeats(_ beats: [Double]) {
        guard preferences.value.soundEnabled, let last = beats.last else { return }
        let latency = AVAudioSession.sharedInstance().outputLatency
        let times = beats.map { max($0 - latency, 0) }
        let buffer = Self.buffer(format, seconds: last + 0.15, sounds: times) { index, t in
            let pitch = index == times.count - 1 ? 1320.0 : 880.0
            return 0.5 * sin(2 * .pi * pitch * t) * min(t / 0.004, 1) * exp(-t * 30)
        }
        play(buffer, on: beatPlayer)
    }

    func cancelBeats() { if isConnected { beatPlayer.stop() } }

    func playHit() {
        guard preferences.value.soundEnabled else { return }
        play(hitBuffer, on: hitPlayer)
    }

    private func startEngine() throws {
        if !isConnected {
            for player in [beatPlayer, hitPlayer] {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            isConnected = true
        }
        guard !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
    }

    private func play(_ buffer: AVAudioPCMBuffer?, on player: AVAudioPlayerNode) {
        guard let buffer else { return }
        // A call or a route change can stop the engine. Playing on a stopped one crashes.
        do { try startEngine() } catch { return }
        guard engine.isRunning else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        player.play()
    }

    /// Silence with a sound at each start time. Only the sounds are calculated, which
    /// keeps this fast enough for exact beeps.
    private static func buffer(_ format: AVAudioFormat?, seconds: Double, sounds: [Double],
                               _ value: (_ index: Int, _ time: Double) -> Double) -> AVAudioPCMBuffer? {
        guard let format else { return nil }
        let count = Int(seconds * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        channel.update(repeating: 0, count: count)
        for (index, start) in sounds.enumerated() {
            let first = Int(start * format.sampleRate)
            for i in 0..<Int(0.15 * format.sampleRate) where first + i < count {
                channel[first + i] = Float(max(-1, min(1, value(index, Double(i) / format.sampleRate))))
            }
        }
        return buffer
    }
}
