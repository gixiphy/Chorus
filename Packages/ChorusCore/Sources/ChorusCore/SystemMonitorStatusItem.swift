import Foundation

public struct SystemMonitorStatusItemConfiguration: Sendable, Equatable {
    public static let allowedMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]

    public var enabled: Bool
    public var metrics: [SystemMonitorMetric]

    public static let `default` = SystemMonitorStatusItemConfiguration(
        enabled: true,
        metrics: [.cpu, .memory]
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
        let raw = try container.decodeIfPresent([String].self, forKey: .metrics) ?? ["cpu", "memory"]
        let parsed = raw.compactMap(SystemMonitorMetric.init(rawValue:))
        metrics = Self.sanitize(parsed)
        if metrics.isEmpty {
            metrics = [.cpu, .memory]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(metrics.map(\.rawValue), forKey: .metrics)
    }
}

public enum SystemMonitorStatusItemFormatting {
    public static func statusTitle(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration
    ) -> String {
        let parts = configuration.metrics.map { metric -> String in
            switch metric {
            case .cpu:
                return "CPU \(SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan))"
            case .gpu:
                switch snapshot?.gpu {
                case .percent(let value):
                    return "GPU \(SystemMonitorFormatting.percent(value))"
                case .unsupported:
                    return "GPU 不支援"
                case nil:
                    return "GPU —"
                }
            case .memory:
                if let memory = snapshot?.memory, memory.totalBytes > 0 {
                    let percent = 100.0 * Double(memory.usedBytes) / Double(memory.totalBytes)
                    return "記 \(SystemMonitorFormatting.percent(percent))"
                }
                return "記 —"
            case .disk:
                if let disk = snapshot?.disk {
                    return "碟 \(SystemMonitorFormatting.bytes(disk.availableBytes))"
                }
                return "碟 —"
            case .network:
                if let network = snapshot?.network {
                    return "網 \(SystemMonitorFormatting.rate(network.downBytesPerSecond))"
                }
                return "網 —"
            case .battery:
                if let percent = snapshot?.power?.battery?.percent {
                    return "電 \(percent)%"
                }
                return "電 —"
            case .thermal:
                switch snapshot?.power?.thermal {
                case .nominal: return "熱 正常"
                case .fair: return "熱 偏高"
                case .serious: return "熱 高"
                case .critical: return "熱 過熱"
                case .unknown, nil: return "熱 —"
                }
            default:
                return "—"
            }
        }
        return parts.joined(separator: " · ")
    }
}
