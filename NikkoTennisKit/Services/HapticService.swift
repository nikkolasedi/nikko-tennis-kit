import CoreHaptics
import Foundation

enum HapticCue: String, CaseIterable, Identifiable {
    case ballHit, trainingStarted, correctPhase, warning, swingCompleted, trainingCompleted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ballHit: return "Ball hit"
        case .trainingStarted: return "Training started"
        case .correctPhase: return "Step done"
        case .warning: return "Warning"
        case .swingCompleted: return "Swing completed"
        case .trainingCompleted: return "Training completed"
        }
    }

    /// Time in seconds and relative strength of each pulse.
    var pulses: [(time: Double, strength: Double)] {
        switch self {
        case .ballHit: return [(0, 1), (0.03, 1), (0.06, 1)]
        case .trainingStarted: return [(0, 0.5)]
        case .correctPhase: return [(0, 0.7), (0.12, 0.7)]
        case .warning: return [(0, 0.45), (0.15, 0.45), (0.3, 0.45)]
        case .swingCompleted: return [(0, 0.8)]
        case .trainingCompleted: return [(0, 0.4), (0.18, 0.7), (0.36, 1)]
        }
    }
}

/// Plays cues. The ball hit is the strongest pattern the phone can give; it signals the
/// hit but is much weaker than a real one.
@MainActor
final class HapticService {
    let isSupported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private let preferences: PreferencesStore
    private var engine: CHHapticEngine?

    init(preferences: PreferencesStore) { self.preferences = preferences }

    /// Starts the engine ahead of time, so the first hit isn't late.
    func prepare() {
        guard isSupported, preferences.value.hapticsEnabled else { return }
        do { try readyEngine().start() } catch { engine = nil }
    }

    func play(_ cue: HapticCue) {
        guard isSupported, preferences.value.hapticsEnabled else { return }
        do {
            let engine = try readyEngine()
            // Starting a running engine does nothing; after an interruption it revives it.
            try engine.start()
            let player = try engine.makePlayer(with: CHHapticPattern(events: events(cue), parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // A missed cue must never disturb a recording. Try a new engine next time.
            engine = nil
        }
    }

    private func events(_ cue: HapticCue) -> [CHHapticEvent] {
        // The hit always uses full power; the setting applies to the other cues.
        let intensity = cue == .ballHit ? 1 : preferences.value.hapticIntensity
        var events = cue.pulses.map { pulse in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(pulse.strength * intensity)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: cue == .ballHit ? 0.7 : 0.5)
            ], relativeTime: pulse.time)
        }
        if cue == .ballHit {
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)
            ], relativeTime: 0, duration: 0.18))
        }
        return events
    }

    private func readyEngine() throws -> CHHapticEngine {
        if let engine { return engine }
        let new = try CHHapticEngine()
        new.playsHapticsOnly = true
        engine = new
        return new
    }
}
