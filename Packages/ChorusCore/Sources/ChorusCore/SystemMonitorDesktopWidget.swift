import Foundation

public struct SystemMonitorDesktopWidgetConfiguration: Sendable, Equatable, Codable {
    public var enabled: Bool
    public var metrics: [SystemMonitorMetric]

    public static let allowed: Set<SystemMonitorMetric> = [.cpu, .memory, .network]

    public static let `default` = SystemMonitorDesktopWidgetConfiguration(
        enabled: false,
        metrics: [.cpu, .memory, .network]
    )

    public init(enabled: Bool, metrics: [SystemMonitorMetric]) {
        self.enabled = enabled
        self.metrics = Self.sanitize(metrics)
    }

    public static func sanitize(_ metrics: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        var seen = Set<SystemMonitorMetric>()
        var result: [SystemMonitorMetric] = []
        for metric in metrics where allowed.contains(metric) {
            guard !seen.contains(metric) else { continue }
            seen.insert(metric)
            result.append(metric)
        }
        return result.isEmpty ? [.cpu, .memory, .network] : result
    }

    private enum CodingKeys: String, CodingKey { case enabled, metrics }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let raw = try container.decodeIfPresent([String].self, forKey: .metrics) ?? ["cpu", "memory", "network"]
        metrics = Self.sanitize(raw.compactMap(SystemMonitorMetric.init(rawValue:)))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(metrics.map(\.rawValue), forKey: .metrics)
    }
}
