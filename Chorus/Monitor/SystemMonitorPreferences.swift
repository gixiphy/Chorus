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
        static let statusItem = "chorus.monitor.statusItem"
        static let smcEnabled = "chorus.monitor.smcEnabled"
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

    var statusItem: SystemMonitorStatusItemConfiguration {
        didSet { saveStatusItem() }
    }

    var smcEnabled: Bool {
        didSet { defaults.set(smcEnabled, forKey: Keys.smcEnabled) }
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
        if let data = defaults.data(forKey: Keys.statusItem),
           let decoded = try? JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: data) {
            statusItem = decoded
        } else {
            statusItem = .default
        }
        if defaults.object(forKey: Keys.smcEnabled) == nil {
            smcEnabled = false
        } else {
            smcEnabled = defaults.bool(forKey: Keys.smcEnabled)
        }
    }

    private func saveConfiguration() {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Keys.configuration)
        }
    }

    private func saveStatusItem() {
        if let data = try? JSONEncoder().encode(statusItem) {
            defaults.set(data, forKey: Keys.statusItem)
        }
    }
}
