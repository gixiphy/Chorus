import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class SystemMonitorPreferences {
    private enum Keys {
        static let enabled = "chorus.monitor.enabled"
        static let configuration = "chorus.monitor.configuration"
        static let sectionExpanded = "chorus.monitor.sectionExpanded"
    }

    private let defaults: UserDefaults

    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }

    var sectionExpanded: Bool {
        didSet { defaults.set(sectionExpanded, forKey: Keys.sectionExpanded) }
    }

    var configuration: SystemMonitorConfiguration {
        didSet { saveConfiguration() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.enabled) == nil {
            enabled = false
        } else {
            enabled = defaults.bool(forKey: Keys.enabled)
        }
        if defaults.object(forKey: Keys.sectionExpanded) == nil {
            sectionExpanded = true
        } else {
            sectionExpanded = defaults.bool(forKey: Keys.sectionExpanded)
        }
        if let data = defaults.data(forKey: Keys.configuration),
           let decoded = try? JSONDecoder().decode(SystemMonitorConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .default
        }
    }

    private func saveConfiguration() {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Keys.configuration)
        }
    }
}
