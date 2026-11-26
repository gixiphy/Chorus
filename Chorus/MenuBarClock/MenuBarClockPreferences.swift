import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class MenuBarClockPreferences {
    private enum Keys {
        static let settings = "chorus.menuBarClock"
    }

    private let defaults: UserDefaults

    var settings: MenuBarClockSettings {
        didSet { save() }
    }

    var enabled: Bool {
        get { settings.enabled }
        set { settings.enabled = newValue }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.settings),
           let decoded = try? JSONDecoder().decode(MenuBarClockSettings.self, from: data) {
            settings = decoded
            // Re-save so legacy keys (e.g. showNextEventInMenuBar) are scrubbed from the blob.
            save()
        } else {
            settings = .default
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Keys.settings)
    }
}
