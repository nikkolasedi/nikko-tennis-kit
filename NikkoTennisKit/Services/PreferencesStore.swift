import Foundation
import Observation

@MainActor @Observable
final class PreferencesStore {
    private static let key = "preferences.v1"
    @ObservationIgnored private let defaults: UserDefaults

    var value: Preferences {
        didSet { save() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
    }
}
