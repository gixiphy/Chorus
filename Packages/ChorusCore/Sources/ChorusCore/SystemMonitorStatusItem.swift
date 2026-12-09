import Foundation

public struct SystemMonitorStatusItemConfiguration: Sendable, Equatable {
    public static let allowedMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal, .wifiSignal,
    ]

    /// Default display order for allowed status-item metrics.
    /// Leads with the b144 enabled set so `metrics` keeps [.cpu, .thermal, .gpu, .battery].
    public static let defaultOrder: [SystemMonitorMetric] = [
        .cpu, .thermal, .gpu, .battery, .memory, .disk, .network, .wifiSignal,
    ]

    public static let defaultGroupOrder: [SystemMonitorStatusGroup] = [
        .cpuGPU, .memoryDisk, .networkWiFi, .batteryThermal,
    ]

    public var enabled: Bool
    /// Full permutation of `allowedMetrics`; unchecked metrics keep their place.
    public var order: [SystemMonitorMetric]
    /// Enabled subset; must never be empty while the status item itself is on.
    public var enabledMetrics: Set<SystemMonitorMetric>

    public var presentation: SystemMonitorStatusPresentation
    public var layout: SystemMonitorStatusLayout
    public var displayModes: [SystemMonitorMetric: SystemMonitorStatusDisplayMode]
    public var groupDisplayModes: [SystemMonitorStatusGroup: SystemMonitorStatusDisplayMode]
    public var groupOrder: [SystemMonitorStatusGroup]
    public var enabledGroups: Set<SystemMonitorStatusGroup>
    public var ring: SystemMonitorRingStyle
    public var schemaVersion: Int

    /// Ordered enabled metrics for Cadence / stack columns.
    public var metrics: [SystemMonitorMetric] {
        order.filter { enabledMetrics.contains($0) }
    }

    /// Ordered enabled groups for combined presentation.
    public var groups: [SystemMonitorStatusGroup] {
        groupOrder.filter { enabledGroups.contains($0) }
    }

    /// Metrics the status item actually needs to sample.
    public var requiredMetrics: Set<SystemMonitorMetric> {
        switch presentation {
        case .modules:
            return Set(metrics)
        case .combined:
            return enabledGroups.reduce(into: Set<SystemMonitorMetric>()) { $0.formUnion($1.metrics) }
        }
    }

    /// Upgrade / decode-failure default: individual modules (b151 look).
    public static let legacyDefault = SystemMonitorStatusItemConfiguration(
        enabled: true,
        order: defaultOrder,
        enabledMetrics: [.cpu, .thermal, .gpu, .battery],
        presentation: .modules,
        layout: .twoLine,
        displayModes: Self.legacyDisplayModes,
        groupDisplayModes: Self.defaultGroupDisplayModes,
        groupOrder: defaultGroupOrder,
        enabledGroups: Set(defaultGroupOrder),
        ring: .default,
        schemaVersion: 2
    )

    /// Alias kept for existing call sites; equals `.legacyDefault`.
    public static let `default` = legacyDefault

    /// Fresh install (key never written): combined rings, icon+value groups.
    public static let newInstall = SystemMonitorStatusItemConfiguration(
        enabled: true,
        order: defaultOrder,
        enabledMetrics: [.cpu, .thermal, .gpu, .battery],
        presentation: .combined,
        layout: .twoLine,
        displayModes: Self.legacyDisplayModes,
        groupDisplayModes: Self.defaultGroupDisplayModes,
        groupOrder: defaultGroupOrder,
        enabledGroups: Set(defaultGroupOrder),
        ring: .default,
        schemaVersion: 2
    )

    /// Menu peer-summary strip: always combined icon+value, default group order.
    public static let peerSummaryCombined = SystemMonitorStatusItemConfiguration(
        enabled: true,
        order: defaultOrder,
        enabledMetrics: Set(defaultOrder),
        presentation: .combined,
        layout: .twoLine,
        displayModes: Self.legacyDisplayModes,
        groupDisplayModes: Self.defaultGroupDisplayModes,
        groupOrder: defaultGroupOrder,
        enabledGroups: Set(defaultGroupOrder),
        ring: .default,
        schemaVersion: 2
    )

    public static let legacyDisplayModes: [SystemMonitorMetric: SystemMonitorStatusDisplayMode] = [
        .cpu: .valueOnly,
        .gpu: .valueOnly,
        .memory: .valueOnly,
        .disk: .valueOnly,
        .network: .valueOnly,
        .battery: .iconAndValue,
        .thermal: .valueOnly,
        .wifiSignal: .valueOnly,
    ]

    public static let defaultGroupDisplayModes: [SystemMonitorStatusGroup: SystemMonitorStatusDisplayMode] = [
        .cpuGPU: .iconAndValue,
        .memoryDisk: .iconAndValue,
        .networkWiFi: .iconAndValue,
        .batteryThermal: .iconAndValue,
    ]

    public static func defaultDisplayMode(for metric: SystemMonitorMetric) -> SystemMonitorStatusDisplayMode {
        legacyDisplayModes[metric] ?? .valueOnly
    }

    public init(enabled: Bool, metrics: [SystemMonitorMetric]) {
        self.enabled = enabled
        let sanitized = Self.sanitize(metrics)
        let enabledSet: Set<SystemMonitorMetric> =
            sanitized.isEmpty ? Self.legacyDefault.enabledMetrics : Set(sanitized)
        self.order = Self.order(fromLegacyMetrics: sanitized)
        self.enabledMetrics = enabledSet
        self.presentation = .modules
        self.layout = .twoLine
        self.displayModes = Self.legacyDisplayModes
        self.groupDisplayModes = Self.defaultGroupDisplayModes
        self.groupOrder = Self.defaultGroupOrder
        self.enabledGroups = Set(Self.defaultGroupOrder)
        self.ring = .default
        self.schemaVersion = 2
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
            self.enabledMetrics = Set(Self.legacyDefault.metrics)
        } else {
            self.enabledMetrics = intersection
        }
        self.presentation = .modules
        self.layout = .twoLine
        self.displayModes = Self.legacyDisplayModes
        self.groupDisplayModes = Self.defaultGroupDisplayModes
        self.groupOrder = Self.defaultGroupOrder
        self.enabledGroups = Set(Self.defaultGroupOrder)
        self.ring = .default
        self.schemaVersion = 2
    }

    public init(
        enabled: Bool,
        order: [SystemMonitorMetric],
        enabledMetrics: Set<SystemMonitorMetric>,
        presentation: SystemMonitorStatusPresentation,
        layout: SystemMonitorStatusLayout,
        displayModes: [SystemMonitorMetric: SystemMonitorStatusDisplayMode],
        groupDisplayModes: [SystemMonitorStatusGroup: SystemMonitorStatusDisplayMode],
        groupOrder: [SystemMonitorStatusGroup],
        enabledGroups: Set<SystemMonitorStatusGroup>,
        ring: SystemMonitorRingStyle,
        schemaVersion: Int = 2
    ) {
        self.enabled = enabled
        self.order = Self.sanitizeOrder(order)
        let intersection = enabledMetrics.intersection(Self.allowedMetrics)
        self.enabledMetrics = intersection.isEmpty ? Set(Self.legacyDefault.metrics) : intersection
        self.presentation = presentation
        self.layout = layout
        self.displayModes = displayModes
        self.groupDisplayModes = groupDisplayModes
        self.groupOrder = Self.sanitizeGroupOrder(groupOrder)
        let groupIntersection = enabledGroups.intersection(Set(Self.defaultGroupOrder))
        self.enabledGroups = groupIntersection.isEmpty ? Set(Self.defaultGroupOrder) : groupIntersection
        self.ring = ring
        self.schemaVersion = schemaVersion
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

    public mutating func moveGroup(fromOffsets: IndexSet, toOffset: Int) {
        var next = groupOrder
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
        groupOrder = Self.sanitizeGroupOrder(next)
    }

    @discardableResult
    public mutating func setGroupEnabled(_ group: SystemMonitorStatusGroup, _ isOn: Bool) -> Bool {
        if isOn {
            enabledGroups.insert(group)
            return true
        }
        guard enabledGroups.contains(group) else { return true }
        if enabledGroups.count <= 1 { return false }
        enabledGroups.remove(group)
        return true
    }

    public var canDisableGroup: (SystemMonitorStatusGroup) -> Bool {
        { group in
            !(enabledGroups.count == 1 && enabledGroups.contains(group))
        }
    }

    public mutating func restoreDefaultGroupOrder() {
        groupOrder = Self.defaultGroupOrder
    }

    public func displayMode(for metric: SystemMonitorMetric) -> SystemMonitorStatusDisplayMode {
        displayModes[metric] ?? Self.defaultDisplayMode(for: metric)
    }

    public mutating func setDisplayMode(_ mode: SystemMonitorStatusDisplayMode, for metric: SystemMonitorMetric) {
        guard Self.allowedMetrics.contains(metric) else { return }
        displayModes[metric] = mode
    }

    public func displayMode(for group: SystemMonitorStatusGroup) -> SystemMonitorStatusDisplayMode {
        groupDisplayModes[group] ?? .iconAndValue
    }

    public mutating func setDisplayMode(_ mode: SystemMonitorStatusDisplayMode, for group: SystemMonitorStatusGroup) {
        groupDisplayModes[group] = mode
    }

    /// Move metric by ±1 within `order`. Returns false at boundary / missing.
    @discardableResult
    public mutating func moveMetric(_ metric: SystemMonitorMetric, by delta: Int) -> Bool {
        guard delta == 1 || delta == -1 else { return false }
        guard let index = order.firstIndex(of: metric) else { return false }
        let target = index + delta
        guard order.indices.contains(target) else { return false }
        order.swapAt(index, target)
        return true
    }

    /// Move group by ±1 within `groupOrder`. Returns false at boundary / missing.
    @discardableResult
    public mutating func moveGroup(_ group: SystemMonitorStatusGroup, by delta: Int) -> Bool {
        guard delta == 1 || delta == -1 else { return false }
        guard let index = groupOrder.firstIndex(of: group) else { return false }
        let target = index + delta
        guard groupOrder.indices.contains(target) else { return false }
        groupOrder.swapAt(index, target)
        return true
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

    public static func sanitizeGroupOrder(_ order: [SystemMonitorStatusGroup]) -> [SystemMonitorStatusGroup] {
        var seen = Set<SystemMonitorStatusGroup>()
        var result: [SystemMonitorStatusGroup] = []
        for group in order {
            guard !seen.contains(group) else { continue }
            seen.insert(group)
            result.append(group)
        }
        for group in defaultGroupOrder where !seen.contains(group) {
            result.append(group)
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
        case presentation, layout, displayModes, groupDisplayModes
        case groupOrder, enabledGroups, ring, schemaVersion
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
            enabledMetrics = parsedEnabled.isEmpty ? Set(Self.legacyDefault.metrics) : parsedEnabled
        } else {
            let raw = try container.decodeIfPresent([String].self, forKey: .metrics)
                ?? ["cpu", "thermal", "gpu", "battery"]
            let parsed = Self.sanitize(raw.compactMap(SystemMonitorMetric.init(rawValue:)))
            let effective = parsed.isEmpty ? Self.legacyDefault.metrics : parsed
            order = Self.order(fromLegacyMetrics: effective)
            enabledMetrics = Set(effective)
        }

        // Missing presentation → pre-v2 / b151 data → legacy field defaults.
        if let rawPresentation = try container.decodeIfPresent(String.self, forKey: .presentation),
           let parsed = SystemMonitorStatusPresentation(rawValue: rawPresentation) {
            presentation = parsed
        } else {
            presentation = .modules
        }

        if let rawLayout = try container.decodeIfPresent(String.self, forKey: .layout),
           let parsed = SystemMonitorStatusLayout(rawValue: rawLayout) {
            layout = parsed
        } else {
            layout = .twoLine
        }

        if let rawModes = try container.decodeIfPresent([String: String].self, forKey: .displayModes) {
            var modes: [SystemMonitorMetric: SystemMonitorStatusDisplayMode] = Self.legacyDisplayModes
            for (key, value) in rawModes {
                guard let metric = SystemMonitorMetric(rawValue: key),
                      Self.allowedMetrics.contains(metric),
                      let mode = SystemMonitorStatusDisplayMode(rawValue: value)
                else { continue }
                modes[metric] = mode
            }
            displayModes = modes
        } else {
            displayModes = Self.legacyDisplayModes
        }

        if let rawGroupModes = try container.decodeIfPresent([String: String].self, forKey: .groupDisplayModes) {
            var modes = Self.defaultGroupDisplayModes
            for (key, value) in rawGroupModes {
                guard let group = SystemMonitorStatusGroup(rawValue: key),
                      let mode = SystemMonitorStatusDisplayMode(rawValue: value)
                else { continue }
                modes[group] = mode
            }
            groupDisplayModes = modes
        } else {
            groupDisplayModes = Self.defaultGroupDisplayModes
        }

        if let rawGroups = try container.decodeIfPresent([String].self, forKey: .groupOrder) {
            let parsed = rawGroups.compactMap(SystemMonitorStatusGroup.init(rawValue:))
            groupOrder = Self.sanitizeGroupOrder(parsed)
        } else {
            groupOrder = Self.defaultGroupOrder
        }

        if let rawEnabledGroups = try container.decodeIfPresent([String].self, forKey: .enabledGroups) {
            let parsed = Set(rawEnabledGroups.compactMap(SystemMonitorStatusGroup.init(rawValue:)))
            enabledGroups = parsed.isEmpty ? Set(Self.defaultGroupOrder) : parsed
        } else {
            enabledGroups = Set(Self.defaultGroupOrder)
        }

        ring = try container.decodeIfPresent(SystemMonitorRingStyle.self, forKey: .ring) ?? .default
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(metrics.map(\.rawValue), forKey: .metrics)
        try container.encode(presentation.rawValue, forKey: .presentation)
        try container.encode(layout.rawValue, forKey: .layout)
        let modeMap = Dictionary(uniqueKeysWithValues: displayModes.map { ($0.key.rawValue, $0.value.rawValue) })
        try container.encode(modeMap, forKey: .displayModes)
        let groupModeMap = Dictionary(
            uniqueKeysWithValues: groupDisplayModes.map { ($0.key.rawValue, $0.value.rawValue) }
        )
        try container.encode(groupModeMap, forKey: .groupDisplayModes)
        try container.encode(groupOrder.map(\.rawValue), forKey: .groupOrder)
        try container.encode(enabledGroups.map(\.rawValue).sorted(), forKey: .enabledGroups)
        try container.encode(ring, forKey: .ring)
        try container.encode(schemaVersion, forKey: .schemaVersion)
    }
}

public enum SystemMonitorStatusItemTint: String, Sendable, Equatable, Hashable {
    case primary
    case secondary
    case warning
    case critical
    case unavailable
    /// Green — CPU / GPU / memory / disk in the normal band.
    case normal
    /// Yellow — CPU / GPU / memory / disk in the caution band (not `.warning` orange).
    case caution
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

    public var metric: SystemMonitorMetric?
    public var group: SystemMonitorStatusGroup?
    public var mode: SystemMonitorStatusDisplayMode
    public var gauge: SystemMonitorStatusGauge?
    public var rings: SystemMonitorStatusRings?
    public var secondaryHeader: String?
    public var secondaryValue: String?
    /// Tint for secondary value text (e.g. thermal). Survives valueOnly when rings are nil.
    public var secondaryTint: SystemMonitorStatusItemTint

    public init(
        header: String,
        value: String,
        tint: SystemMonitorStatusItemTint = .primary,
        isBatteryCapsule: Bool = false,
        pair: SystemMonitorStatusPair? = nil,
        metric: SystemMonitorMetric? = nil,
        group: SystemMonitorStatusGroup? = nil,
        mode: SystemMonitorStatusDisplayMode = .valueOnly,
        gauge: SystemMonitorStatusGauge? = nil,
        rings: SystemMonitorStatusRings? = nil,
        secondaryHeader: String? = nil,
        secondaryValue: String? = nil,
        secondaryTint: SystemMonitorStatusItemTint = .primary
    ) {
        self.header = header
        self.value = value
        self.tint = tint
        self.isBatteryCapsule = isBatteryCapsule
        self.pair = pair
        self.metric = metric
        self.group = group
        self.mode = mode
        self.gauge = gauge
        self.rings = rings
        self.secondaryHeader = secondaryHeader
        self.secondaryValue = secondaryValue
        self.secondaryTint = secondaryTint
    }
}

public struct SystemMonitorStatusRender: Sendable, Equatable {
    public var columns: [SystemMonitorStatusColumn]
    public var layout: SystemMonitorStatusLayout
    public var ring: SystemMonitorRingStyle
    public var appearance: SystemMonitorStatusAppearance

    public init(
        columns: [SystemMonitorStatusColumn],
        layout: SystemMonitorStatusLayout,
        ring: SystemMonitorRingStyle,
        appearance: SystemMonitorStatusAppearance
    ) {
        self.columns = columns
        self.layout = layout
        self.ring = ring
        self.appearance = appearance
    }
}

public enum SystemMonitorStatusItemFormatting {
    public static func statusTitle(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double? = nil
    ) -> String {
        var textConfig = configuration
        var modes = textConfig.displayModes
        for metric in SystemMonitorStatusItemConfiguration.allowedMetrics {
            modes[metric] = .valueOnly
        }
        textConfig.displayModes = modes
        var groupModes = textConfig.groupDisplayModes
        for group in SystemMonitorStatusGroup.allCases {
            groupModes[group] = .valueOnly
        }
        textConfig.groupDisplayModes = groupModes

        return stackColumns(snapshot: snapshot, configuration: textConfig, smcCelsius: smcCelsius)
            .map { column in
                if let secondaryHeader = column.secondaryHeader,
                   let secondaryValue = column.secondaryValue {
                    return "\(column.header) \(column.value) / \(secondaryHeader) \(secondaryValue)"
                }
                return "\(column.header) \(column.value)"
            }
            .joined(separator: " · ")
    }

    public static func statusRender(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double? = nil,
        appearance: SystemMonitorStatusAppearance,
        levels: SystemMonitorStatusLevels? = nil
    ) -> SystemMonitorStatusRender {
        SystemMonitorStatusRender(
            columns: stackColumns(
                snapshot: snapshot,
                configuration: configuration,
                smcCelsius: smcCelsius,
                levels: levels
            ),
            layout: configuration.layout,
            ring: configuration.ring,
            appearance: appearance
        )
    }

    /// Combined status-trio columns for a peer `SystemSummary` (menu「其他裝置」).
    /// Uses the same rings / values as the local status item; does not change local config.
    public static func peerSummaryColumns(from summary: SystemSummary) -> [SystemMonitorStatusColumn] {
        stackColumns(
            snapshot: summary.asStatusSnapshot(),
            configuration: .peerSummaryCombined,
            smcCelsius: nil
        )
    }

    /// Stacked menu-bar columns (b144 AirStats-style + combined rings).
    public static func stackColumns(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double? = nil,
        levels: SystemMonitorStatusLevels? = nil
    ) -> [SystemMonitorStatusColumn] {
        let resolved = levels ?? .stateless(snapshot)
        switch configuration.presentation {
        case .modules:
            return moduleColumns(
                snapshot: snapshot,
                configuration: configuration,
                smcCelsius: smcCelsius,
                levels: resolved
            )
        case .combined:
            return combinedColumns(
                snapshot: snapshot,
                configuration: configuration,
                smcCelsius: smcCelsius,
                levels: resolved
            )
        }
    }

    // MARK: - Modules path

    private static func moduleColumns(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double?,
        levels: SystemMonitorStatusLevels
    ) -> [SystemMonitorStatusColumn] {
        configuration.metrics.compactMap { metric -> SystemMonitorStatusColumn? in
            let mode = configuration.displayMode(for: metric)
            switch metric {
            case .cpu:
                let raw = snapshot?.cpu ?? .nan
                let text = SystemMonitorFormatting.percent(raw)
                let tint = levels.cpu
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .percent,
                        level: SystemMonitorStatusQuantization.percentBucket(raw),
                        tint: tint,
                        isUnavailable: !raw.isFinite
                    )
                return SystemMonitorStatusColumn(
                    header: "CPU",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .cpu,
                    mode: mode,
                    gauge: gauge
                )
            case .gpu:
                let (text, raw): (String, Double) = {
                    switch snapshot?.gpu {
                    case .percent(let v): return (SystemMonitorFormatting.percent(v), v)
                    // Unreadable GPU: show 0%, not N/A. History still skips .unsupported.
                    case .unsupported: return (SystemMonitorFormatting.percent(0), 0)
                    case nil: return ("—", .nan)
                    }
                }()
                // Unreadable GPU is shown as 0%; tint follows the 0% band, not .unavailable.
                let tint: SystemMonitorStatusItemTint = {
                    if case .unsupported = snapshot?.gpu {
                        return SystemMonitorStatusThresholds.cpuGPU(percent: 0)
                    }
                    return levels.gpu
                }()
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .percent,
                        level: raw.isFinite ? SystemMonitorStatusQuantization.percentBucket(raw) : nil,
                        tint: tint,
                        isUnavailable: !raw.isFinite
                    )
                return SystemMonitorStatusColumn(
                    header: "GPU",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .gpu,
                    mode: mode,
                    gauge: gauge
                )
            case .memory:
                let (text, percent): (String, Double) = {
                    if let memory = snapshot?.memory, memory.totalBytes > 0 {
                        let p = 100.0 * Double(memory.usedBytes) / Double(memory.totalBytes)
                        return (SystemMonitorFormatting.percent(p), p)
                    }
                    return ("—", .nan)
                }()
                let tint = levels.memory
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .percent,
                        level: SystemMonitorStatusQuantization.percentBucket(percent),
                        tint: tint,
                        isUnavailable: !percent.isFinite
                    )
                return SystemMonitorStatusColumn(
                    header: "MEM",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .memory,
                    mode: mode,
                    gauge: gauge
                )
            case .disk:
                let (text, usedPercent): (String, Double) = {
                    if let disk = snapshot?.disk {
                        let used = SystemMonitorStatusLevels.diskUsedPercent(disk)
                        // Used percent (same integer+% shape as battery), not free capacity.
                        return (SystemMonitorFormatting.percent(used), used)
                    }
                    return ("—", .nan)
                }()
                let tint = levels.disk
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .percent,
                        level: SystemMonitorStatusQuantization.percentBucket(usedPercent),
                        tint: tint,
                        isUnavailable: !usedPercent.isFinite
                    )
                return SystemMonitorStatusColumn(
                    header: "DISK",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .disk,
                    mode: mode,
                    gauge: gauge
                )
            case .network:
                return networkModuleColumn(snapshot: snapshot, mode: mode)
            case .battery:
                guard let battery = snapshot?.power?.battery,
                      let percent = battery.percent
                else { return nil }
                let isUPS = snapshot?.power?.hasInternalBattery == false
                let tint = SystemMonitorStatusThresholds.batteryModules(percent: percent)
                let isCharging = battery.isCharging == true
                let isOnAC = battery.onAC == true
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .battery,
                        level: SystemMonitorStatusQuantization.percentBucket(Double(percent)),
                        tint: tint,
                        isCharging: isCharging,
                        isOnAC: isOnAC
                    )
                return SystemMonitorStatusColumn(
                    header: isUPS ? "UPS" : "BAT",
                    value: mode == .iconOnly ? "" : "\(percent)%",
                    tint: tint,
                    isBatteryCapsule: mode != .valueOnly,
                    metric: .battery,
                    mode: mode,
                    gauge: gauge
                )
            case .thermal:
                let text: String
                let tint: SystemMonitorStatusItemTint
                let level: Int?
                if let celsius = smcCelsius {
                    text = String(format: "%.0f°C", celsius)
                    tint = SystemMonitorStatusThresholds.smcCelsius(celsius)
                    level = SystemMonitorStatusQuantization.temperatureBucket(celsius)
                } else {
                    let thermal = snapshot?.power?.thermal
                    switch thermal {
                    case .nominal: text = "正常"
                    case .fair: text = "偏高"
                    case .serious: text = "高"
                    case .critical: text = "過熱"
                    case .unknown, nil: text = "—"
                    }
                    tint = thermal.map(SystemMonitorStatusThresholds.thermal) ?? .primary
                    level = thermal.map(SystemMonitorStatusQuantization.thermalSegment)
                }
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(kind: .thermal, level: level, tint: tint)
                return SystemMonitorStatusColumn(
                    header: "TEMP",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .thermal,
                    mode: mode,
                    gauge: gauge
                )
            case .wifiSignal:
                let rssi = snapshot?.wifi?.rssi
                let level = SystemMonitorWiFiLevel.from(rssi: rssi)
                let text: String = {
                    guard let rssi, rssi != 0 else { return "—" }
                    return "\(rssi) dBm"
                }()
                let tint = SystemMonitorStatusThresholds.wifiLevel(level)
                let gauge = mode == .valueOnly
                    ? nil
                    : SystemMonitorStatusGauge(
                        kind: .wifi,
                        level: level,
                        tint: tint,
                        isUnavailable: level == nil
                    )
                return SystemMonitorStatusColumn(
                    header: "WIFI",
                    value: mode == .iconOnly ? "" : text,
                    tint: tint,
                    metric: .wifiSignal,
                    mode: mode,
                    gauge: gauge
                )
            default:
                return nil
            }
        }
    }

    private static func networkModuleColumn(
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode
    ) -> SystemMonitorStatusColumn {
        if let network = snapshot?.network {
            let down = SystemMonitorFormatting.menuBarRate(network.downBytesPerSecond)
            let up = SystemMonitorFormatting.menuBarRate(network.upBytesPerSecond)
            let downLevel = SystemMonitorNetworkLevel.from(bytesPerSecond: network.downBytesPerSecond)
            let upLevel = SystemMonitorNetworkLevel.from(bytesPerSecond: network.upBytesPerSecond)
            let gauge = mode == .valueOnly
                ? nil
                : SystemMonitorStatusGauge(
                    kind: .networkBars,
                    level: downLevel,
                    secondaryLevel: upLevel,
                    tint: .primary,
                    secondaryTint: .primary
                )
            let pair: SystemMonitorStatusPair? = mode == .iconOnly
                ? nil
                : SystemMonitorStatusPair(down: down, up: up)
            return SystemMonitorStatusColumn(
                header: "NET",
                value: mode == .iconOnly ? "" : "↓\(down) ↑\(up)",
                pair: pair,
                metric: .network,
                mode: mode,
                gauge: gauge
            )
        }
        let gauge = mode == .valueOnly
            ? nil
            : SystemMonitorStatusGauge(
                kind: .networkBars,
                level: 0,
                secondaryLevel: 0,
                tint: .unavailable,
                isUnavailable: true
            )
        return SystemMonitorStatusColumn(
            header: "NET",
            value: mode == .iconOnly ? "" : "—",
            metric: .network,
            mode: mode,
            gauge: gauge
        )
    }

    // MARK: - Combined path

    private static func combinedColumns(
        snapshot: SystemMonitorSnapshot?,
        configuration: SystemMonitorStatusItemConfiguration,
        smcCelsius: Double?,
        levels: SystemMonitorStatusLevels
    ) -> [SystemMonitorStatusColumn] {
        configuration.groups.map { group in
            combinedColumn(
                for: group,
                snapshot: snapshot,
                mode: configuration.displayMode(for: group),
                smcCelsius: smcCelsius,
                levels: levels
            )
        }
    }

    private static func combinedColumn(
        for group: SystemMonitorStatusGroup,
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode,
        smcCelsius: Double?,
        levels: SystemMonitorStatusLevels
    ) -> SystemMonitorStatusColumn {
        switch group {
        case .cpuGPU:
            return cpuGPUColumn(snapshot: snapshot, mode: mode, levels: levels)
        case .memoryDisk:
            return memoryDiskColumn(snapshot: snapshot, mode: mode, levels: levels)
        case .networkWiFi:
            return networkWiFiColumn(snapshot: snapshot, mode: mode)
        case .batteryThermal:
            return batteryThermalColumn(snapshot: snapshot, mode: mode, smcCelsius: smcCelsius)
        }
    }

    private static func cpuGPUColumn(
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode,
        levels: SystemMonitorStatusLevels
    ) -> SystemMonitorStatusColumn {
        let cpuRaw = snapshot?.cpu ?? .nan
        let cpuText = SystemMonitorFormatting.percent(cpuRaw)
        let cpuTint = levels.cpu
        let cpuLevel = SystemMonitorStatusQuantization.percentBucket(cpuRaw)

        let (gpuText, gpuRaw): (String, Double) = {
            switch snapshot?.gpu {
            case .percent(let v): return (SystemMonitorFormatting.percent(v), v)
            // Unreadable GPU: show 0%, not N/A. History still skips .unsupported.
            case .unsupported: return (SystemMonitorFormatting.percent(0), 0)
            case nil: return ("—", .nan)
            }
        }()
        let gpuTint: SystemMonitorStatusItemTint = {
            if case .unsupported = snapshot?.gpu {
                return SystemMonitorStatusThresholds.cpuGPU(percent: 0)
            }
            return levels.gpu
        }()
        let gpuLevel = gpuRaw.isFinite ? SystemMonitorStatusQuantization.percentBucket(gpuRaw) : nil

        let rings: SystemMonitorStatusRings? = mode == .valueOnly
            ? nil
            : SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: cpuLevel,
                    tint: cpuTint
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: gpuLevel,
                    tint: gpuTint
                )
            )

        return SystemMonitorStatusColumn(
            header: "CPU",
            value: mode == .iconOnly ? "" : cpuText,
            tint: cpuTint,
            group: .cpuGPU,
            mode: mode,
            rings: rings,
            secondaryHeader: "GPU",
            secondaryValue: mode == .iconOnly ? nil : gpuText,
            secondaryTint: gpuTint
        )
    }

    private static func memoryDiskColumn(
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode,
        levels: SystemMonitorStatusLevels
    ) -> SystemMonitorStatusColumn {
        let (memText, memPercent): (String, Double) = {
            if let memory = snapshot?.memory, memory.totalBytes > 0 {
                let p = 100.0 * Double(memory.usedBytes) / Double(memory.totalBytes)
                return (SystemMonitorFormatting.percent(p), p)
            }
            return ("—", .nan)
        }()
        let memTint = levels.memory
        let memLevel = SystemMonitorStatusQuantization.percentBucket(memPercent)

        let (diskText, diskUsed): (String, Double) = {
            if let disk = snapshot?.disk {
                let used = SystemMonitorStatusLevels.diskUsedPercent(disk)
                // Used percent (same integer+% shape as battery 82%), not free capacity.
                return (SystemMonitorFormatting.percent(used), used)
            }
            return ("—", .nan)
        }()
        let diskTint = levels.disk
        let diskLevel = SystemMonitorStatusQuantization.percentBucket(diskUsed)

        let rings: SystemMonitorStatusRings? = mode == .valueOnly
            ? nil
            : SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: memLevel,
                    tint: memTint
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: diskLevel,
                    tint: diskTint
                )
            )

        return SystemMonitorStatusColumn(
            header: "MEM",
            value: mode == .iconOnly ? "" : memText,
            tint: memTint,
            group: .memoryDisk,
            mode: mode,
            rings: rings,
            secondaryHeader: "DISK",
            secondaryValue: mode == .iconOnly ? nil : diskText,
            secondaryTint: diskTint
        )
    }

    private static func networkWiFiColumn(
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode
    ) -> SystemMonitorStatusColumn {
        let downRate = snapshot?.network?.downBytesPerSecond ?? .nan
        let upRate = snapshot?.network?.upBytesPerSecond ?? .nan
        let down = snapshot?.network.map {
            SystemMonitorFormatting.menuBarRate($0.downBytesPerSecond)
        } ?? "—"
        let up = snapshot?.network.map {
            SystemMonitorFormatting.menuBarRate($0.upBytesPerSecond)
        } ?? "—"
        let downLevel = SystemMonitorNetworkLevel.from(bytesPerSecond: downRate.isFinite ? downRate : 0)
        let upLevel = SystemMonitorNetworkLevel.from(bytesPerSecond: upRate.isFinite ? upRate : 0)

        let isEthernet = snapshot?.primaryInterfaceIsEthernet == true
        let wifiLevel = isEthernet
            ? nil
            : SystemMonitorWiFiLevel.from(rssi: snapshot?.wifi?.rssi)
        let wifiTint = SystemMonitorStatusThresholds.wifiLevel(wifiLevel)

        // Status Trio combined glyph: main arc = down, bottom arc = up,
        // center = Wi-Fi / wifi.slash / network (Ethernet via outer.centerFilled).
        let rings: SystemMonitorStatusRings? = mode == .valueOnly
            ? nil
            : SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: downLevel,
                    secondaryLevel: wifiLevel,
                    tint: .primary,
                    secondaryTint: wifiTint,
                    centerFilled: isEthernet ? true : nil
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .continuous,
                    level: upLevel,
                    tint: .primary
                )
            )

        let pair: SystemMonitorStatusPair? = mode == .iconOnly
            ? nil
            : SystemMonitorStatusPair(down: down, up: up)

        return SystemMonitorStatusColumn(
            header: "下行",
            value: mode == .iconOnly ? "" : down,
            pair: pair,
            group: .networkWiFi,
            mode: mode,
            rings: rings,
            secondaryHeader: "上行",
            secondaryValue: mode == .iconOnly ? nil : up
        )
    }

    private static func batteryThermalColumn(
        snapshot: SystemMonitorSnapshot?,
        mode: SystemMonitorStatusDisplayMode,
        smcCelsius: Double?
    ) -> SystemMonitorStatusColumn {
        let battery = snapshot?.power?.battery
        let isUPS = snapshot?.power?.hasInternalBattery == false && battery != nil
        let percent = battery?.percent
        let isCharging = battery?.isCharging == true
        let isOnAC = battery?.onAC == true
        let batText: String
        let batTint: SystemMonitorStatusItemTint
        let batLevel: Int?
        if let percent {
            batText = "\(percent)%"
            batTint = SystemMonitorStatusThresholds.batteryCombined(
                percent: percent,
                isCharging: isCharging
            )
            batLevel = SystemMonitorStatusQuantization.percentBucket(Double(percent))
        } else {
            batText = "—"
            batTint = .unavailable
            batLevel = nil
        }

        let thermal = snapshot?.power?.thermal ?? .unknown
        let thermalText: String
        let thermalTint: SystemMonitorStatusItemTint
        let inner: SystemMonitorStatusRingValue
        if let celsius = smcCelsius {
            thermalText = String(format: "%.0f°C", celsius)
            thermalTint = SystemMonitorStatusThresholds.smcCelsius(celsius)
            inner = SystemMonitorStatusRingValue(
                shape: .continuous,
                level: SystemMonitorStatusQuantization.temperatureBucket(celsius),
                tint: thermalTint
            )
        } else {
            switch thermal {
            case .nominal: thermalText = "正常"
            case .fair: thermalText = "偏高"
            case .serious: thermalText = "高"
            case .critical: thermalText = "過熱"
            case .unknown: thermalText = "—"
            }
            thermalTint = SystemMonitorStatusThresholds.thermal(thermal)
            inner = SystemMonitorStatusRingValue(
                shape: .segmented,
                level: SystemMonitorStatusQuantization.thermalSegment(thermal),
                tint: thermalTint
            )
        }

        let rings: SystemMonitorStatusRings? = mode == .valueOnly
            ? nil
            : SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: percent != nil ? .continuous : .dashedTrack,
                    level: batLevel,
                    tint: batTint,
                    isCharging: isCharging && percent != nil,
                    isOnAC: isOnAC && percent != nil
                ),
                inner: inner
            )

        return SystemMonitorStatusColumn(
            header: isUPS ? "UPS" : "BAT",
            value: mode == .iconOnly ? "" : batText,
            tint: batTint,
            group: .batteryThermal,
            mode: mode,
            rings: rings,
            secondaryHeader: "TEMP",
            secondaryValue: mode == .iconOnly ? nil : thermalText,
            secondaryTint: thermalTint
        )
    }
}
