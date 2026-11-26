import Foundation

public struct SystemMonitorStatusItemConfiguration: Sendable, Equatable {
    public static let allowedMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]

    /// Default display order for allowed status-item metrics.
    /// Leads with the b144 enabled set so `metrics` keeps [.cpu, .thermal, .gpu, .battery].
    public static let defaultOrder: [SystemMonitorMetric] = [
        .cpu, .thermal, .gpu, .battery, .memory, .disk, .network,
    ]

    public var enabled: Bool
    /// Full permutation of `allowedMetrics`; unchecked metrics keep their place.
    public var order: [SystemMonitorMetric]
    /// Enabled subset; must never be empty while the status item itself is on.
    public var enabledMetrics: Set<SystemMonitorMetric>

    /// Ordered enabled metrics for Cadence / stack columns.
    public var metrics: [SystemMonitorMetric] {
        order.filter { enabledMetrics.contains($0) }
    }

    /// b144 default for users who never saved `chorus.monitor.statusItem`.
    public static let `default` = SystemMonitorStatusItemConfiguration(
        enabled: true,
        order: defaultOrder,
        enabledMetrics: [.cpu, .thermal, .gpu, .battery]
    )

    public init(enabled: Bool, metrics: [SystemMonitorMetric]) {
        self.enabled = enabled
        let sanitized = Self.sanitize(metrics)
        let enabledSet: Set<SystemMonitorMetric> =
            sanitized.isEmpty ? Self.default.enabledMetrics : Set(sanitized)
        self.order = Self.order(fromLegacyMetrics: sanitized)
        self.enabledMetrics = enabledSet
    }

    public init(
        enabled: Bool,
        order: [SystemMonitorMetric],
        enabledMetrics: Set<SystemMonitorMetric>
    ) {
        self.enabled = enabled
        self.order = Self.sanitizeOrder(order)
        let intersection = enabledMetrics.intersection(Self.allowedMetrics)
        if intersection.isEmpty {
            self.enabledMetrics = Set(Self.default.metrics)
        } else {
            self.enabledMetrics = intersection
        }
    }

    /// Move a metric within `order` (source indices from SwiftUI `onMove`).
    public mutating func move(fromOffsets: IndexSet, toOffset: Int) {
        var next = order
        let moving = fromOffsets.sorted().map { next[$0] }
        for index in fromOffsets.sorted(by: >) {
            next.remove(at: index)
        }
        var insertion = toOffset
        for index in fromOffsets where index < toOffset {
            insertion -= 1
        }
        insertion = max(0, min(insertion, next.count))
        next.insert(contentsOf: moving, at: insertion)
        order = Self.sanitizeOrder(next)
    }

    /// Disable a metric unless it is the last remaining one.
    @discardableResult
    public mutating func setEnabled(_ metric: SystemMonitorMetric, _ isOn: Bool) -> Bool {
        guard Self.allowedMetrics.contains(metric) else { return false }
        if isOn {
            enabledMetrics.insert(metric)
            return true
        }
        guard enabledMetrics.contains(metric) else { return true }
        if enabledMetrics.count <= 1 { return false }
        enabledMetrics.remove(metric)
        return true
    }

    public var canDisable: (SystemMonitorMetric) -> Bool {
        { metric in
            !(enabledMetrics.count == 1 && enabledMetrics.contains(metric))
        }
    }

    public mutating func restoreDefaultOrder() {
        order = Self.defaultOrder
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

    public static func sanitizeOrder(_ order: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        var seen = Set<SystemMonitorMetric>()
        var result: [SystemMonitorMetric] = []
        for metric in order where Self.allowedMetrics.contains(metric) {
            guard !seen.contains(metric) else { continue }
            seen.insert(metric)
            result.append(metric)
        }
        for metric in defaultOrder where !seen.contains(metric) {
            result.append(metric)
        }
        return result
    }

    public static func order(fromLegacyMetrics metrics: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        let head = sanitize(metrics)
        var seen = Set(head)
        var result = head
        for metric in defaultOrder where !seen.contains(metric) {
            seen.insert(metric)
            result.append(metric)
        }
        return result
    }
}

extension SystemMonitorStatusItemConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, metrics, order
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true

        if let rawOrder = try container.decodeIfPresent([String].self, forKey: .order) {
            let parsedOrder = rawOrder.compactMap(SystemMonitorMetric.init(rawValue:))
            order = Self.sanitizeOrder(parsedOrder)
            let rawEnabled = try container.decodeIfPresent([String].self, forKey: .metrics)
                ?? order.map(\.rawValue)
            let parsedEnabled = Set(rawEnabled.compactMap(SystemMonitorMetric.init(rawValue:)))
                .intersection(Self.allowedMetrics)
            enabledMetrics = parsedEnabled.isEmpty ? Set(Self.default.metrics) : parsedEnabled
        } else {
            let raw = try container.decodeIfPresent([String].self, forKey: .metrics)
                ?? ["cpu", "thermal", "gpu", "battery"]
            let parsed = Self.sanitize(raw.compactMap(SystemMonitorMetric.init(rawValue:)))
            let effective = parsed.isEmpty ? Self.default.metrics : parsed
            order = Self.order(fromLegacyMetrics: effective)
            enabledMetrics = Set(effective)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(metrics.map(\.rawValue), forKey: .metrics)
    }
}

public enum SystemMonitorStatusItemTint: String, Sendable, Equatable {
    case primary
    case secondary
    case warning
    case critical
}

public struct SystemMonitorStatusPair: Sendable, Equatable {
    public var down: String
    public var up: String

    public init(down: String, up: String) {
        self.down = down
        self.up = up
    }
}

public struct SystemMonitorStatusColumn: Sendable, Equatable {
    public var header: String
    public var value: String
    public var tint: SystemMonitorStatusItemTint
    public var isBatteryCapsule: Bool
    public var pair: SystemMonitorStatusPair?

    public init(
        header: String,
        value: String,
        tint: SystemMonitorStatusItemTint = .primary,
        isBatteryCapsule: Bool = false,
        pair: SystemMonitorStatusPair? = nil
    ) {
        self.header = header
        self.value = value
        self.tint = tint
        self.isBatteryCapsule = isBatteryCapsule
        self.pair = pair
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
                    let down = SystemMonitorFormatting.menuBarRate(network.downBytesPerSecond)
                    let up = SystemMonitorFormatting.menuBarRate(network.upBytesPerSecond)
                    return SystemMonitorStatusColumn(
                        header: "NET",
                        value: "↓\(down) ↑\(up)",
                        pair: SystemMonitorStatusPair(down: down, up: up)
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
