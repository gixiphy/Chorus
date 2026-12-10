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
        static let sharePeerSummary = "chorus.monitor.sharePeerSummary"
        static let showPeerSummaries = "chorus.monitor.showPeerSummaries"
        static let directMenuBarApplied = "chorus.monitor.directMenuBarApplied"
        static let desktopWidget = "chorus.monitor.desktopWidget"
        static let panelExpanded = "chorus.monitor.panelExpanded"
        static let panelSystemExpanded = "chorus.monitor.panelSystemExpanded"
        static let widgetFrame = "chorus.monitor.widgetFrame"
        static let processSortMode = "chorus.monitor.processSortMode"
    }

    enum ProcessSortMode: String, Sendable, CaseIterable {
        case cpu
        case memory
        case disk
        case energy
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

    var sharePeerSummary: Bool {
        didSet { defaults.set(sharePeerSummary, forKey: Keys.sharePeerSummary) }
    }

    var showPeerSummaries: Bool {
        didSet { defaults.set(showPeerSummaries, forKey: Keys.showPeerSummaries) }
    }

    var desktopWidget: SystemMonitorDesktopWidgetConfiguration {
        didSet { saveDesktopWidget() }
    }

    /// Metrics whose panel rows start expanded (CPU + memory by default).
    var panelExpanded: Set<SystemMonitorMetric> {
        didSet { savePanelExpanded() }
    }

    var panelSystemExpanded: Bool {
        didSet { defaults.set(panelSystemExpanded, forKey: Keys.panelSystemExpanded) }
    }

    /// Selected ranking tab in the high-usage process module.
    var processSortMode: ProcessSortMode {
        didSet { defaults.set(processSortMode.rawValue, forKey: Keys.processSortMode) }
    }

    var widgetFrame: String? {
        didSet {
            if let widgetFrame {
                defaults.set(widgetFrame, forKey: Keys.widgetFrame)
            } else {
                defaults.removeObject(forKey: Keys.widgetFrame)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.enabled) == nil {
            enabled = true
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
        if defaults.object(forKey: Keys.statusItem) == nil {
            // Key never written → fresh install uses combined rings.
            statusItem = .newInstall
        } else if let data = defaults.data(forKey: Keys.statusItem),
                  let decoded = try? JSONDecoder().decode(
                    SystemMonitorStatusItemConfiguration.self,
                    from: data
                  ) {
            statusItem = decoded
        } else {
            // Key exists but is non-Data or decode failed → keep modules look.
            statusItem = .legacyDefault
        }
        if defaults.object(forKey: Keys.smcEnabled) == nil {
            smcEnabled = false
        } else {
            smcEnabled = defaults.bool(forKey: Keys.smcEnabled)
        }
        if defaults.object(forKey: Keys.sharePeerSummary) == nil {
            sharePeerSummary = false
        } else {
            sharePeerSummary = defaults.bool(forKey: Keys.sharePeerSummary)
        }
        if defaults.object(forKey: Keys.showPeerSummaries) == nil {
            showPeerSummaries = false
        } else {
            showPeerSummaries = defaults.bool(forKey: Keys.showPeerSummaries)
        }
        if let data = defaults.data(forKey: Keys.desktopWidget),
           let decoded = try? JSONDecoder().decode(SystemMonitorDesktopWidgetConfiguration.self, from: data) {
            desktopWidget = decoded
        } else {
            desktopWidget = .default
        }
        if let raw = defaults.array(forKey: Keys.panelExpanded) as? [String] {
            panelExpanded = Set(raw.compactMap(SystemMonitorMetric.init(rawValue:)))
        } else {
            panelExpanded = [.cpu, .memory]
        }
        panelSystemExpanded = defaults.bool(forKey: Keys.panelSystemExpanded)
        if let raw = defaults.string(forKey: Keys.processSortMode),
           let mode = ProcessSortMode(rawValue: raw) {
            processSortMode = mode
        } else {
            processSortMode = .cpu
        }
        widgetFrame = defaults.string(forKey: Keys.widgetFrame)

        // One-shot migration: first launch after b143 forces module + status item on,
        // preserving stored metrics / experimental toggles. Subsequent launches respect saves.
        // Property observers do not run during init — persist explicitly.
        if defaults.object(forKey: Keys.directMenuBarApplied) == nil {
            enabled = true
            var migrated = statusItem
            migrated.enabled = true
            statusItem = migrated
            defaults.set(true, forKey: Keys.enabled)
            if let data = try? JSONEncoder().encode(statusItem) {
                defaults.set(data, forKey: Keys.statusItem)
            }
            defaults.set(true, forKey: Keys.directMenuBarApplied)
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

    private func saveDesktopWidget() {
        if let data = try? JSONEncoder().encode(desktopWidget) {
            defaults.set(data, forKey: Keys.desktopWidget)
        }
    }

    private func savePanelExpanded() {
        defaults.set(panelExpanded.map(\.rawValue).sorted(), forKey: Keys.panelExpanded)
    }
}
