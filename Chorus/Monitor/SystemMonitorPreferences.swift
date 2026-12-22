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
        static let panelExpanded = "chorus.monitor.panelExpanded"
        static let panelSystemExpanded = "chorus.monitor.panelSystemExpanded"
        static let processSortMode = "chorus.monitor.processSortMode"
        static let fanTakeoverEnabled = "chorus.monitor.fanTakeover.enabled"
        static let fanHotCelsius = "chorus.monitor.fanTakeover.hotCelsius"
        static let fanHotSeconds = "chorus.monitor.fanTakeover.hotSeconds"
        static let fanLoadPercent = "chorus.monitor.fanTakeover.loadPercent"
        static let fanLoadSeconds = "chorus.monitor.fanTakeover.loadSeconds"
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

    /// Auto cooling. Off until the user turns it on. Not part of iCloud backup or peer sync.
    var fanTakeoverEnabled: Bool {
        didSet { defaults.set(fanTakeoverEnabled, forKey: Keys.fanTakeoverEnabled) }
    }

    var fanHotCelsius: Int {
        didSet { persistFanThresholds() }
    }

    var fanHotSeconds: Int {
        didSet { persistFanThresholds() }
    }

    var fanLoadPercent: Int {
        didSet { persistFanThresholds() }
    }

    var fanLoadSeconds: Int {
        didSet { persistFanThresholds() }
    }

    /// Last capability read this launch. Not persisted: a failure must be read again.
    var fanTakeoverCapability: FanMachineCapability?

    /// Status line published by the fan takeover controller for the settings page and panel.
    var fanTakeoverStatusLine: String?

    /// True only while the helper reports that this app holds stage 1 or 2.
    var fanTakeoverShowsHandBack = false

    @ObservationIgnored var fanTakeoverHandBackAction: (() -> Void)?

    var fanTakeoverSettings: FanTakeoverSettings {
        FanTakeoverSettings(
            hotCelsius: Double(fanHotCelsius),
            hotSeconds: Double(fanHotSeconds),
            loadPercent: Double(fanLoadPercent),
            loadSeconds: Double(fanLoadSeconds)
        ).resolved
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
        fanTakeoverEnabled = defaults.object(forKey: Keys.fanTakeoverEnabled) == nil
            ? false
            : defaults.bool(forKey: Keys.fanTakeoverEnabled)
        let stored = FanTakeoverSettings(
            hotCelsius: Self.storedFan(defaults, Keys.fanHotCelsius, fallback: 85),
            hotSeconds: Self.storedFan(defaults, Keys.fanHotSeconds, fallback: 30),
            loadPercent: Self.storedFan(defaults, Keys.fanLoadPercent, fallback: 80),
            loadSeconds: Self.storedFan(defaults, Keys.fanLoadSeconds, fallback: 60)
        ).resolved
        fanHotCelsius = Int(stored.hotCelsius)
        fanHotSeconds = Int(stored.hotSeconds)
        fanLoadPercent = Int(stored.loadPercent)
        fanLoadSeconds = Int(stored.loadSeconds)
        fanTakeoverCapability = nil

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

    private func savePanelExpanded() {
        defaults.set(panelExpanded.map(\.rawValue).sorted(), forKey: Keys.panelExpanded)
    }

    /// One-shot read. A successful answer stays until quit; a failure is not kept.
    func refreshFanTakeoverCapabilityIfNeeded() async {
        switch fanTakeoverCapability {
        case .supported, .noFans, .unsupported:
            return
        case nil, .readFailed:
            break
        }
        let (model, observation) = await Task.detached(priority: .utility) {
            FanControlSensorReader().readCapability()
        }.value
        fanTakeoverCapability = FanMachineCapability.interpret(
            modelIdentifier: model,
            supportedModels: FanTakeoverSupport.models,
            observation: observation
        )
    }

    func retryFanTakeoverCapability() async {
        fanTakeoverCapability = nil
        await refreshFanTakeoverCapabilityIfNeeded()
    }

    private func persistFanThresholds() {
        let resolved = fanTakeoverSettings
        let hot = Int(resolved.hotCelsius)
        let hotSeconds = Int(resolved.hotSeconds)
        let load = Int(resolved.loadPercent)
        let loadSeconds = Int(resolved.loadSeconds)
        if fanHotCelsius != hot || fanHotSeconds != hotSeconds || fanLoadPercent != load || fanLoadSeconds != loadSeconds {
            fanHotCelsius = hot
            self.fanHotSeconds = hotSeconds
            fanLoadPercent = load
            self.fanLoadSeconds = loadSeconds
            return
        }
        defaults.set(hot, forKey: Keys.fanHotCelsius)
        defaults.set(hotSeconds, forKey: Keys.fanHotSeconds)
        defaults.set(load, forKey: Keys.fanLoadPercent)
        defaults.set(loadSeconds, forKey: Keys.fanLoadSeconds)
    }

    private static func storedFan(_ defaults: UserDefaults, _ key: String, fallback: Double) -> Double {
        defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
    }
}

/// Settings and panel copy. Only a helper report of stage 1 or 2 held by this app says Chorus is cooling.
enum FanTakeoverStatusText {
    static let notCooling = "加強散熱尚未提供，風扇仍由 macOS 管理"
    static let coolingPrefix = "Chorus 正在加強散熱"

    static func line(for display: FanTakeoverDisplay) -> String {
        switch display {
        case .checking:
            return "正在檢查這台 Mac"
        case .noFans:
            return "這台 Mac 沒有風扇"
        case .unsupported:
            return "尚未支援這台 Mac"
        case .readFailed:
            return "暫時讀不到風扇資訊 · 重試"
        case .off:
            return "風扇由 macOS 管理"
        case .needsPermission:
            return "風扇由 macOS 管理 · 需要允許輔助程序才能加強散熱"
        case .monitoring:
            return "風扇由 macOS 管理 · 監測中"
        case .timing(let signal, let elapsed, let required):
            let subject = signal == .hot ? "溫度偏高" : "負載偏高"
            return "\(subject)，已持續 \(elapsed)／\(required) 秒"
        case .preparing:
            return "正在準備加強散熱"
        case .cooling(_, let reason, let rpm):
            if let rpm {
                return "\(coolingPrefix) · \(reason) · \(rpm.formatted()) rpm"
            }
            return "\(coolingPrefix) · \(reason)"
        case .otherProgram:
            return "其他程式正在控制風扇，暫不接管"
        case .systemAlreadyCooling:
            return "系統已在加強散熱"
        case .stopped(let reason):
            return "已停止控制風扇 · \(reason) · 重試"
        case .handingBack:
            return "正在交還 macOS"
        case .handbackUnconfirmed:
            return "尚未確認風扇已交還 macOS · 正在重試"
        case .unconfirmed:
            return "上次的風扇設定尚未確認還原，暫停自動接管 · 重新檢查"
        case .thermalReturned:
            return "系統過熱，風扇已交還 macOS"
        case .userReturned:
            return "已交還 macOS，高溫與負載都解除後才會再接管"
        }
    }

    static func line(enabled: Bool, capability: FanMachineCapability?, checking: Bool) -> String {
        if checking { return "正在檢查這台 Mac" }
        switch capability {
        case .noFans:
            return "這台 Mac 沒有風扇"
        case .unsupported:
            return "尚未支援這台 Mac"
        case .readFailed:
            return "暫時讀不到風扇資訊 · 重試"
        case .supported where enabled:
            return notCooling
        case .supported, nil:
            return enabled ? notCooling : "風扇由 macOS 管理"
        }
    }

    static func canTurnOn(_ capability: FanMachineCapability?) -> Bool {
        if case .supported = capability { return true }
        return false
    }

    /// Only a supported Mac shows the four fields. Checking, no-fan, unsupported, and failed do not.
    static func showsFields(_ capability: FanMachineCapability?) -> Bool {
        if case .supported = capability { return true }
        return false
    }

    static func panelLine(enabled: Bool, capability: FanMachineCapability?) -> String {
        line(enabled: enabled, capability: capability, checking: enabled && capability == nil)
    }
}
