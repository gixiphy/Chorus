import Foundation

/// Where a settings panel module shows up in the system-monitor panel.
public enum SystemMonitorPanelPlacement: Sendable, Equatable {
    /// Its own row in the panel (header with label, trend slot and value).
    case row
    /// Rendered inside the expanded detail of another row.
    case nested(in: SystemMonitorMetric)
}

/// One visible header row in the system-monitor panel.
public enum SystemMonitorPanelRow: Sendable, Hashable {
    case module(SystemMonitorMetric)

    /// Suffix used by accessibility identifiers (`monitor-module-<id>` and friends).
    public var identifier: String {
        switch self {
        case .module(let metric): return metric.rawValue
        }
    }

    public var metric: SystemMonitorMetric? {
        if case .module(let metric) = self { return metric }
        return nil
    }
}

/// Single source of truth for the panel row order and for the names shown in
/// settings > 系統狀態 > 面板模組 and in the panel itself.
public enum SystemMonitorPanelLayout {
    /// Settings list hides expand-to-sample demand metrics; prefs may still encode them.
    public static func settingsVisibleModules(_ order: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        SystemMonitorConfiguration.sanitizePanelModuleOrder(order)
            .filter { $0 != .cpuCores && $0 != .memoryTop }
    }

    public static func placement(of metric: SystemMonitorMetric) -> SystemMonitorPanelPlacement {
        switch metric {
        case .cpu, .gpu, .memory, .disk, .network, .battery, .thermal, .processes:
            return .row
        case .cpuCores: return .nested(in: .cpu)
        case .memoryTop: return .nested(in: .memory)
        case .diskIO: return .nested(in: .disk)
        case .batteryHealth: return .nested(in: .battery)
        case .wifiSignal: return .nested(in: .network)
        case .temperatures, .fans: return .nested(in: .thermal)
        }
    }

    /// Visible header rows, in the settings order (including user drags).
    ///
    /// - Row modules appear where they sit in `order` when enabled.
    /// - Nested modules never add a row; their parent row shows them when expanded.
    /// - With SMC on, 熱狀態 is always shown (as 溫度); SMC sensors／fans live inside it.
    public static func rows(
        order: [SystemMonitorMetric],
        enabledMetrics: Set<SystemMonitorMetric>,
        smcEnabled: Bool
    ) -> [SystemMonitorPanelRow] {
        var result: [SystemMonitorPanelRow] = []
        for metric in SystemMonitorConfiguration.sanitizePanelModuleOrder(order)
        where placement(of: metric) == .row {
            let forcedBySMC = metric == .thermal && smcEnabled
            guard enabledMetrics.contains(metric) || forcedBySMC else { continue }
            result.append(.module(metric))
        }
        return result
    }

    /// Label drawn at the start of a panel row (or as the heading of a nested block).
    public static func panelLabel(
        for metric: SystemMonitorMetric,
        smcEnabled: Bool = false,
        upsOnly: Bool = false
    ) -> String {
        switch metric {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "記憶體"
        case .disk: return "磁碟"
        case .network: return "網路"
        case .battery: return upsOnly ? "UPS" : "電池"
        case .thermal: return smcEnabled ? "溫度" : "熱狀態"
        case .cpuCores: return "分核心 CPU"
        case .diskIO: return "磁碟 I/O"
        case .batteryHealth: return "電池健康"
        case .processes: return "高佔用程序"
        case .wifiSignal: return "Wi-Fi"
        case .temperatures: return "溫度"
        case .fans: return "風扇"
        case .memoryTop: return "記憶體佔用前五名"
        }
    }

    /// Title in settings > 系統狀態 > 面板模組. It starts with the panel label so the
    /// two read as the same thing; nested modules name the row that holds them.
    public static func settingsTitle(for metric: SystemMonitorMetric) -> String {
        switch metric {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "記憶體"
        case .disk: return "磁碟可用空間"
        case .network: return "網路速率"
        case .battery: return "電池"
        case .thermal: return "熱狀態、溫度與 SMC"
        case .cpuCores: return "分核心 CPU（在 CPU 內）"
        case .diskIO: return "磁碟 I/O（在磁碟內）"
        case .batteryHealth: return "電池健康度與循環次數（在電池內）"
        case .processes: return "高佔用程序（本使用者行程 Top）"
        case .wifiSignal: return "Wi-Fi 訊號與頻道（在網路內）"
        case .temperatures: return "溫度"
        case .fans: return "風扇"
        case .memoryTop: return "記憶體佔用前五名（在記憶體內）"
        }
    }
}
