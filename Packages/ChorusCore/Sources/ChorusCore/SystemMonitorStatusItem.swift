import Foundation

public struct SystemMonitorStatusItemConfiguration: Sendable, Equatable {
    public static let allowedMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]

    public var enabled: Bool
    public var metrics: [SystemMonitorMetric]

    /// b144 default for users who never saved `chorus.monitor.statusItem`.
    public static let `default` = SystemMonitorStatusItemConfiguration(
        enabled: true,
        metrics: [.cpu, .thermal, .gpu, .battery]
    )

    public init(enabled: Bool, metrics: [SystemMonitorMetric]) {
        self.enabled = enabled
        self.metrics = Self.sanitize(metrics)
    }

    public static func sanitize(_ metrics: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        var seen = Set<SystemMonitorMetric>()
        var result: [SystemMonitorMetric] = []
        for metric in metrics where Self.allowedMetrics.contains(metric) {
            guard !seen.contains(metric) else { continue }
            seen.insert(metric)
            result.append(metric)
        }
        return result
    }
}

extension SystemMonitorStatusItemConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, metrics
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let raw = try container.decodeIfPresent([String].self, forKey: .metrics)
            ?? ["cpu", "thermal", "gpu", "battery"]
        let parsed = raw.compactMap(SystemMonitorMetric.init(rawValue:))
        metrics = Self.sanitize(parsed)
        if metrics.isEmpty {
            metrics = Self.default.metrics
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(metrics.map(\.rawValue), forKey: .metrics)
    }
}

public enum SystemMonitorStatusItemTint: String, Sendable, Equatable {
    case primary
    case secondary
    case warning
    case critical
}

public struct SystemMonitorStatusColumn: Sendable, Equatable {
    public var header: String
    public var value: String
    public var tint: SystemMonitorStatusItemTint
    public var isBatteryCapsule: Bool

    public init(
        header: String,
        value: String,
        tint: SystemMonitorStatusItemTint = .primary,
        isBatteryCapsule: Bool = false
    ) {
        self.header = header
        self.value = value
        self.tint = tint
        self.isBatteryCapsule = isBatteryCapsule
    }
}

public enum SystemMonitorStatusItemFormatting {
    public static func statusTitle(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration
    ) -> String {
        stackColumns(snapshot: snapshot, configuration: configuration, smcCelsius: nil)
            .map { "\($0.header) \($0.value)" }
            .joined(separator: " · ")
    }

    /// Stacked menu-bar columns (b144 AirStats-style).
    public static func stackColumns(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double? = nil
    ) -> [SystemMonitorStatusColumn] {
        configuration.metrics.compactMap { metric -> SystemMonitorStatusColumn? in
            switch metric {
            case .cpu:
                return SystemMonitorStatusColumn(
                    header: "CPU",
                    value: SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan)
                )
            case .gpu:
                let value: String
                switch snapshot?.gpu {
                case .percent(let v): value = SystemMonitorFormatting.percent(v)
                case .unsupported: value = "N/A"
                case nil: value = "—"
                }
                return SystemMonitorStatusColumn(header: "GPU", value: value)
            case .memory:
                if let memory = snapshot?.memory, memory.totalBytes > 0 {
                    let percent = 100.0 * Double(memory.usedBytes) / Double(memory.totalBytes)
                    return SystemMonitorStatusColumn(
                        header: "MEM",
                        value: SystemMonitorFormatting.percent(percent)
                    )
                }
                return SystemMonitorStatusColumn(header: "MEM", value: "—")
            case .disk:
                if let disk = snapshot?.disk {
                    return SystemMonitorStatusColumn(
                        header: "DISK",
                        value: SystemMonitorFormatting.bytes(disk.availableBytes)
                    )
                }
                return SystemMonitorStatusColumn(header: "DISK", value: "—")
            case .network:
                if let network = snapshot?.network {
                    return SystemMonitorStatusColumn(
                        header: "NET",
                        value: SystemMonitorFormatting.rate(network.downBytesPerSecond)
                    )
                }
                return SystemMonitorStatusColumn(header: "NET", value: "—")
            case .battery:
                guard snapshot?.power?.hasInternalBattery == true,
                      let percent = snapshot?.power?.battery?.percent
                else { return nil }
                return SystemMonitorStatusColumn(
                    header: "BAT",
                    value: "\(percent)",
                    tint: percent < 20 ? .critical : .primary,
                    isBatteryCapsule: true
                )
            case .thermal:
                if let celsius = smcCelsius {
                    return SystemMonitorStatusColumn(
                        header: "TEMP",
                        value: String(format: "%.0f°C", celsius)
                    )
                }
                let value: String
                switch snapshot?.power?.thermal {
                case .nominal: value = "正常"
                case .fair: value = "偏高"
                case .serious: value = "高"
                case .critical: value = "過熱"
                case .unknown, nil: value = "—"
                }
                return SystemMonitorStatusColumn(header: "TEMP", value: value)
            default:
                return nil
            }
        }
    }
}
