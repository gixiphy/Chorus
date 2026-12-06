import Foundation

// MARK: - Presentation / display / layout

public enum SystemMonitorStatusPresentation: String, Sendable, Equatable, Codable, CaseIterable {
    case modules
    case combined
}

public enum SystemMonitorStatusDisplayMode: String, Sendable, Equatable, Codable, CaseIterable {
    case valueOnly
    case iconOnly
    case iconAndValue
}

public enum SystemMonitorStatusLayout: String, Sendable, Equatable, Codable, CaseIterable {
    case singleLine
    case twoLine
}

/// Core binary appearance for status-item glyphs (independent of AppKit).
public enum SystemMonitorStatusAppearance: String, Sendable, Equatable, Codable, CaseIterable {
    case light
    case dark
}

public enum SystemMonitorStatusGroup: String, Sendable, Equatable, Codable, CaseIterable, Hashable {
    case cpuGPU
    case memoryDisk
    case networkWiFi
    case batteryThermal

    public var metrics: Set<SystemMonitorMetric> {
        switch self {
        case .cpuGPU: return [.cpu, .gpu]
        case .memoryDisk: return [.memory, .disk]
        case .networkWiFi: return [.network, .wifiSignal]
        case .batteryThermal: return [.battery, .thermal]
        }
    }

    public var outerMetric: SystemMonitorMetric {
        switch self {
        case .cpuGPU: return .cpu
        case .memoryDisk: return .memory
        case .networkWiFi: return .network
        case .batteryThermal: return .battery
        }
    }

    public var innerMetric: SystemMonitorMetric {
        switch self {
        case .cpuGPU: return .gpu
        case .memoryDisk: return .disk
        case .networkWiFi: return .wifiSignal
        case .batteryThermal: return .thermal
        }
    }
}

public enum SystemMonitorRingThickness: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case thin
    case regular
    case bold

    public var points: Double {
        switch self {
        case .thin: return 1.5
        case .regular: return 2.0
        case .bold: return 2.5
        }
    }
}

public enum SystemMonitorRingSize: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case small
    case medium
    case large

    public var points: Double {
        switch self {
        case .small: return 14
        case .medium: return 16
        case .large: return 18
        }
    }
}

public enum SystemMonitorRingColorMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case monochrome
    case status
}

public struct SystemMonitorRingStyle: Sendable, Equatable, Hashable, Codable {
    public var thickness: SystemMonitorRingThickness
    public var size: SystemMonitorRingSize
    public var colorMode: SystemMonitorRingColorMode

    public static let `default` = SystemMonitorRingStyle(
        thickness: .regular,
        size: .medium,
        colorMode: .status
    )

    public init(
        thickness: SystemMonitorRingThickness = .regular,
        size: SystemMonitorRingSize = .medium,
        colorMode: SystemMonitorRingColorMode = .status
    ) {
        self.thickness = thickness
        self.size = size
        self.colorMode = colorMode
    }
}

// MARK: - Quantized gauges / rings

public enum SystemMonitorStatusGaugeKind: String, Sendable, Equatable, Codable {
    case percent
    case networkBars
    case wifi
    case thermal
    case battery
}

public struct SystemMonitorStatusGauge: Sendable, Equatable {
    public var kind: SystemMonitorStatusGaugeKind
    /// Quantized level (percent: 0…20, wifi: 0…4, thermal: 0…4, network bars: down/up 0…5).
    public var level: Int?
    public var secondaryLevel: Int?
    public var tint: SystemMonitorStatusItemTint
    public var secondaryTint: SystemMonitorStatusItemTint?
    public var isCharging: Bool
    public var isOnAC: Bool
    public var isUnavailable: Bool

    public init(
        kind: SystemMonitorStatusGaugeKind,
        level: Int? = nil,
        secondaryLevel: Int? = nil,
        tint: SystemMonitorStatusItemTint = .primary,
        secondaryTint: SystemMonitorStatusItemTint? = nil,
        isCharging: Bool = false,
        isOnAC: Bool = false,
        isUnavailable: Bool = false
    ) {
        self.kind = kind
        self.level = level
        self.secondaryLevel = secondaryLevel
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.isCharging = isCharging
        self.isOnAC = isOnAC
        self.isUnavailable = isUnavailable
    }
}

public enum SystemMonitorStatusRingShape: String, Sendable, Equatable, Hashable {
    case continuous
    case segmented
    case networkHalves
    case dashedTrack
}

public struct SystemMonitorStatusRingValue: Sendable, Equatable {
    public var shape: SystemMonitorStatusRingShape
    /// Quantized fill: percent/temp 0…20, wifi/thermal segments 0…4, network halves use level+secondary.
    public var level: Int?
    public var secondaryLevel: Int?
    public var tint: SystemMonitorStatusItemTint
    public var secondaryTint: SystemMonitorStatusItemTint?
    public var isCharging: Bool
    public var isOnAC: Bool
    public var centerFilled: Bool?

    public init(
        shape: SystemMonitorStatusRingShape,
        level: Int? = nil,
        secondaryLevel: Int? = nil,
        tint: SystemMonitorStatusItemTint = .primary,
        secondaryTint: SystemMonitorStatusItemTint? = nil,
        isCharging: Bool = false,
        isOnAC: Bool = false,
        centerFilled: Bool? = nil
    ) {
        self.shape = shape
        self.level = level
        self.secondaryLevel = secondaryLevel
        self.tint = tint
        self.secondaryTint = secondaryTint
        self.isCharging = isCharging
        self.isOnAC = isOnAC
        self.centerFilled = centerFilled
    }
}

public struct SystemMonitorStatusRings: Sendable, Equatable {
    public var outer: SystemMonitorStatusRingValue
    public var inner: SystemMonitorStatusRingValue

    public init(outer: SystemMonitorStatusRingValue, inner: SystemMonitorStatusRingValue) {
        self.outer = outer
        self.inner = inner
    }
}

// MARK: - Quantization helpers

public enum SystemMonitorStatusQuantization {
    /// Percent → 0…20 (5% buckets). NaN / non-finite → nil.
    public static func percentBucket(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        let clamped = min(100, max(0, value))
        return min(20, Int(clamped / 5.0))
    }

    /// SMC °C mapped 30…100 → 0…20.
    public static func temperatureBucket(_ celsius: Double) -> Int? {
        guard celsius.isFinite else { return nil }
        let clamped = min(100, max(30, celsius))
        let normalized = (clamped - 30) / 70.0 * 20.0
        return min(20, max(0, Int(normalized)))
    }

    public static func thermalSegment(_ thermal: SystemMonitorThermal) -> Int {
        switch thermal {
        case .unknown: return 0
        case .nominal: return 1
        case .fair: return 2
        case .serious: return 3
        case .critical: return 4
        }
    }
}

// MARK: - Network level (6-step table)

public enum SystemMonitorNetworkLevel {
    /// 0…5 from bytes/s thresholds (inclusive lower, exclusive upper).
    public static func from(bytesPerSecond: Double) -> Int {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return 0 }
        if bytesPerSecond < 1_000 { return 0 }
        if bytesPerSecond < 10_000 { return 1 }
        if bytesPerSecond < 100_000 { return 2 }
        if bytesPerSecond < 1_000_000 { return 3 }
        if bytesPerSecond < 10_000_000 { return 4 }
        return 5
    }
}

// MARK: - Wi-Fi level

public enum SystemMonitorWiFiLevel {
    /// Connected level 0…4, or nil when unconnected (rssi nil or 0).
    public static func from(rssi: Int?) -> Int? {
        guard let rssi, rssi != 0 else { return nil }
        if rssi >= -55 { return 4 }
        if rssi >= -67 { return 3 }
        if rssi >= -75 { return 2 }
        if rssi >= -85 { return 1 }
        return 0
    }
}

/// Combined network-group center icon (Status Trio middle symbol).
public enum SystemMonitorNetworkCenterIcon: Equatable, Sendable {
    case wifi(variable: Double)
    case wifiSlash
    case ethernet

    public static let ethernetSymbolName = "network"
    public static let disconnectedSymbolName = "wifi.slash"
    public static let wifiSymbolName = "wifi"

    /// Map Wi-Fi 0…4 onto three visible SF Symbol bars. Avoid 0.34 / 0.67 —
    /// this SDK draws both as the same mid tier.
    public static func wifiVariableValue(for level: Int) -> Double {
        switch level {
        case ...1: return 0.25
        case 2: return 0.50
        default: return 1.0
        }
    }

    /// Ethernet wins over Wi-Fi. Unconnected (nil level) uses `wifi.slash`.
    public static func resolve(wifiLevel: Int?, isEthernet: Bool) -> SystemMonitorNetworkCenterIcon {
        if isEthernet { return .ethernet }
        guard let wifiLevel else { return .wifiSlash }
        return .wifi(variable: wifiVariableValue(for: wifiLevel))
    }

    public var symbolName: String {
        switch self {
        case .wifi: return Self.wifiSymbolName
        case .wifiSlash: return Self.disconnectedSymbolName
        case .ethernet: return Self.ethernetSymbolName
        }
    }

    public var variableValue: Double? {
        switch self {
        case .wifi(let variable): return variable
        case .wifiSlash, .ethernet: return nil
        }
    }
}

// MARK: - Status color thresholds (§3.1)

public enum SystemMonitorStatusThresholds {
    public static func cpuGPU(percent: Double) -> SystemMonitorStatusItemTint {
        SystemMonitorStatusThresholdSet.default.cpu.classify(percent)?.tint ?? .unavailable
    }

    public static func diskUsed(percent: Double) -> SystemMonitorStatusItemTint {
        SystemMonitorStatusThresholdSet.default.disk.classify(percent)?.tint ?? .unavailable
    }

    /// Memory color follows macOS pressure; nil → neutral `.primary` (not green).
    public static func memoryPressure(_ level: MemoryPressureLevel?) -> SystemMonitorStatusItemTint {
        switch level {
        case .normal: return .normal
        case .warning: return .caution
        case .critical: return .critical
        case nil: return .primary
        }
    }

    /// Combined / icon modes: uncharging battery ≤30 warning, ≤15 critical.
    public static func batteryCombined(percent: Int, isCharging: Bool) -> SystemMonitorStatusItemTint {
        if isCharging { return .primary }
        if percent <= 15 { return .critical }
        if percent <= 30 { return .warning }
        return .primary
    }

    /// b151 modules battery: red only below 20.
    public static func batteryModules(percent: Int) -> SystemMonitorStatusItemTint {
        percent < 20 ? .critical : .primary
    }

    public static func thermal(_ thermal: SystemMonitorThermal) -> SystemMonitorStatusItemTint {
        switch thermal {
        case .nominal, .unknown: return .primary
        case .fair, .serious: return .warning
        case .critical: return .critical
        }
    }

    public static func smcCelsius(_ celsius: Double) -> SystemMonitorStatusItemTint {
        guard celsius.isFinite else { return .unavailable }
        if celsius >= 95 { return .critical }
        if celsius >= 80 { return .warning }
        return .primary
    }

    public static func wifiLevel(_ level: Int?) -> SystemMonitorStatusItemTint {
        guard let level else { return .unavailable }
        if level == 0 { return .critical }
        if level == 1 { return .warning }
        return .primary
    }
}

// MARK: - Preview sample snapshot

public enum SystemMonitorStatusPreviewSample {
    /// Fixed snapshot for settings preview when live samples are unavailable.
    public static let snapshot = SystemMonitorSnapshot(
        cpu: 23,
        gpu: .percent(41),
        memory: MemoryUsage(
            totalBytes: 16_000_000_000,
            usedBytes: 9_920_000_000,
            compressedBytes: 0,
            swapUsedBytes: 0
        ),
        network: NetworkRate(downBytesPerSecond: 1_200_000, upBytesPerSecond: 80_000),
        power: PowerReading(
            hasInternalBattery: true,
            battery: BatteryDetail(
                percent: 82,
                isCharging: false,
                onAC: false,
                minutesToEmpty: nil,
                minutesToFull: nil
            ),
            thermal: .fair
        ),
        disk: DiskCapacity(availableBytes: 118_000_000_000, totalBytes: 500_000_000_000),
        wifi: WiFiSignal(rssi: -60, noise: nil, channel: 36, band: "5 GHz", txRateMbps: 600)
    )
}
