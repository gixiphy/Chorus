import Foundation

public enum SystemMonitorMetric: String, CaseIterable, Codable, Sendable, Hashable {
    case cpu, gpu, memory, disk, network, battery, thermal
    case cpuCores, diskIO, batteryHealth, processes, wifiSignal
    case temperatures, fans
}

/// SMC sample payload for Partial merge (reading or permanent disable for this run).
public enum SystemMonitorSMCStatus: Sendable, Equatable {
    case reading(SMCReading)
    case unavailable(SMCUnavailableReason)
}

public enum SystemMonitorInterval: Int, Codable, Sendable, Equatable, Hashable {
    case one = 1
    case two = 2
    case five = 5

    public var seconds: Double { Double(rawValue) }
}

public struct SystemMonitorConfiguration: Sendable, Equatable {
    public var enabledMetrics: Set<SystemMonitorMetric>
    public var interval: SystemMonitorInterval

    public static let `default` = SystemMonitorConfiguration(
        enabledMetrics: [.cpu, .gpu, .memory, .disk, .network, .battery, .thermal],
        interval: .two
    )

    public init(enabledMetrics: Set<SystemMonitorMetric>, interval: SystemMonitorInterval) {
        self.enabledMetrics = enabledMetrics
        self.interval = interval
    }
}

extension SystemMonitorConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabledMetrics, interval
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawMetrics = try container.decode([String].self, forKey: .enabledMetrics)
        enabledMetrics = Set(rawMetrics.compactMap(SystemMonitorMetric.init(rawValue:)))
        if let rawInterval = try container.decodeIfPresent(Int.self, forKey: .interval),
           let parsed = SystemMonitorInterval(rawValue: rawInterval) {
            interval = parsed
        } else {
            interval = .two
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabledMetrics.map(\.rawValue).sorted(), forKey: .enabledMetrics)
        try container.encode(interval.rawValue, forKey: .interval)
    }
}

public enum SystemMonitorThermal: String, Sendable, Equatable, Codable {
    case nominal, fair, serious, critical, unknown

    public init(rawThermalState: Int) {
        switch rawThermalState {
        case 0: self = .nominal
        case 1: self = .fair
        case 2: self = .serious
        case 3: self = .critical
        default: self = .unknown
        }
    }
}

public enum MemoryPressureLevel: String, Sendable, Equatable, Codable {
    case normal, warning, critical

    public var percentEstimate: Double {
        switch self {
        case .normal: return 10
        case .warning: return 60
        case .critical: return 90
        }
    }
}

public struct MemoryUsage: Sendable, Equatable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var compressedBytes: UInt64
    public var swapUsedBytes: UInt64
    /// App / active pages when the reader provides a breakdown.
    public var appBytes: UInt64?
    public var wiredBytes: UInt64?
    public var cachedBytes: UInt64?
    /// From Dispatch memory-pressure events (no sysctl percent in-tree).
    public var pressure: MemoryPressureLevel?

    public var pressurePercent: Double? {
        pressure?.percentEstimate
    }

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        compressedBytes: UInt64,
        swapUsedBytes: UInt64,
        appBytes: UInt64? = nil,
        wiredBytes: UInt64? = nil,
        cachedBytes: UInt64? = nil,
        pressure: MemoryPressureLevel? = nil
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.compressedBytes = compressedBytes
        self.swapUsedBytes = swapUsedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.cachedBytes = cachedBytes
        self.pressure = pressure
    }
}

public struct DiskCapacity: Sendable, Equatable {
    public var availableBytes: UInt64
    public var totalBytes: UInt64

    public init(availableBytes: UInt64, totalBytes: UInt64) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }
}

public struct BatteryDetail: Sendable, Equatable {
    public var percent: Int?
    public var isCharging: Bool?
    public var onAC: Bool?
    public var minutesToEmpty: Int?
    public var minutesToFull: Int?

    public init(
        percent: Int?,
        isCharging: Bool?,
        onAC: Bool?,
        minutesToEmpty: Int?,
        minutesToFull: Int?
    ) {
        self.percent = percent
        self.isCharging = isCharging
        self.onAC = onAC
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
    }
}

public struct PowerReading: Sendable, Equatable {
    public var hasInternalBattery: Bool
    public var battery: BatteryDetail?
    public var thermal: SystemMonitorThermal

    public init(
        hasInternalBattery: Bool,
        battery: BatteryDetail?,
        thermal: SystemMonitorThermal
    ) {
        self.hasInternalBattery = hasInternalBattery
        self.battery = battery
        self.thermal = thermal
    }
}

public struct NetworkRate: Sendable, Equatable {
    public var downBytesPerSecond: Double
    public var upBytesPerSecond: Double

    public init(downBytesPerSecond: Double, upBytesPerSecond: Double) {
        self.downBytesPerSecond = downBytesPerSecond
        self.upBytesPerSecond = upBytesPerSecond
    }
}

public enum SystemMonitorGPU: Sendable, Equatable {
    case percent(Double)
    case unsupported
}

public enum SystemMonitorSource: String, Sendable, Equatable, Hashable {
    case fast, power, disk
    case batteryHealth, processes, wifi
    case smc
}

public struct SystemMonitorRequest: Sendable, Equatable {
    public var sources: Set<SystemMonitorSource>
    public var metrics: Set<SystemMonitorMetric>
    public var interval: SystemMonitorInterval
    public var periods: [SystemMonitorSource: Double]

    public init(
        sources: Set<SystemMonitorSource>,
        metrics: Set<SystemMonitorMetric>,
        interval: SystemMonitorInterval,
        periods: [SystemMonitorSource: Double]
    ) {
        self.sources = sources
        self.metrics = metrics
        self.interval = interval
        self.periods = periods
    }
}

public enum SystemMonitorField<Value: Sendable & Equatable>: Sendable, Equatable {
    case notSampled
    case sampled(Value?)
}

public struct SystemMonitorPartial: Sendable, Equatable {
    public var cpu: SystemMonitorField<Double> = .notSampled
    public var gpu: SystemMonitorField<SystemMonitorGPU> = .notSampled
    public var memory: SystemMonitorField<MemoryUsage> = .notSampled
    public var network: SystemMonitorField<NetworkRate> = .notSampled
    public var power: SystemMonitorField<PowerReading> = .notSampled
    public var disk: SystemMonitorField<DiskCapacity> = .notSampled
    public var cpuCores: SystemMonitorField<CoreLoads> = .notSampled
    public var diskIO: SystemMonitorField<DiskIORate> = .notSampled
    public var batteryHealth: SystemMonitorField<BatteryHealth> = .notSampled
    public var processes: SystemMonitorField<[ProcessUsage]> = .notSampled
    public var wifi: SystemMonitorField<WiFiSignal> = .notSampled
    public var smc: SystemMonitorField<SystemMonitorSMCStatus> = .notSampled

    public init(
        cpu: SystemMonitorField<Double> = .notSampled,
        gpu: SystemMonitorField<SystemMonitorGPU> = .notSampled,
        memory: SystemMonitorField<MemoryUsage> = .notSampled,
        network: SystemMonitorField<NetworkRate> = .notSampled,
        power: SystemMonitorField<PowerReading> = .notSampled,
        disk: SystemMonitorField<DiskCapacity> = .notSampled,
        cpuCores: SystemMonitorField<CoreLoads> = .notSampled,
        diskIO: SystemMonitorField<DiskIORate> = .notSampled,
        batteryHealth: SystemMonitorField<BatteryHealth> = .notSampled,
        processes: SystemMonitorField<[ProcessUsage]> = .notSampled,
        wifi: SystemMonitorField<WiFiSignal> = .notSampled,
        smc: SystemMonitorField<SystemMonitorSMCStatus> = .notSampled
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.network = network
        self.power = power
        self.disk = disk
        self.cpuCores = cpuCores
        self.diskIO = diskIO
        self.batteryHealth = batteryHealth
        self.processes = processes
        self.wifi = wifi
        self.smc = smc
    }
}

public struct SystemMonitorSnapshot: Sendable, Equatable {
    public var cpu: Double?
    public var gpu: SystemMonitorGPU?
    public var memory: MemoryUsage?
    public var network: NetworkRate?
    public var power: PowerReading?
    public var disk: DiskCapacity?
    public var cpuCores: CoreLoads?
    public var diskIO: DiskIORate?
    public var batteryHealth: BatteryHealth?
    public var processes: [ProcessUsage]?
    public var wifi: WiFiSignal?
    public var smc: SMCReading?
    public var smcUnavailable: SMCUnavailableReason?

    public static let empty = SystemMonitorSnapshot()

    public init(
        cpu: Double? = nil,
        gpu: SystemMonitorGPU? = nil,
        memory: MemoryUsage? = nil,
        network: NetworkRate? = nil,
        power: PowerReading? = nil,
        disk: DiskCapacity? = nil,
        cpuCores: CoreLoads? = nil,
        diskIO: DiskIORate? = nil,
        batteryHealth: BatteryHealth? = nil,
        processes: [ProcessUsage]? = nil,
        wifi: WiFiSignal? = nil,
        smc: SMCReading? = nil,
        smcUnavailable: SMCUnavailableReason? = nil
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.network = network
        self.power = power
        self.disk = disk
        self.cpuCores = cpuCores
        self.diskIO = diskIO
        self.batteryHealth = batteryHealth
        self.processes = processes
        self.wifi = wifi
        self.smc = smc
        self.smcUnavailable = smcUnavailable
    }

    public func merging(_ partial: SystemMonitorPartial) -> SystemMonitorSnapshot {
        var next = self
        if case .sampled(let value) = partial.cpu { next.cpu = value }
        if case .sampled(let value) = partial.gpu { next.gpu = value }
        if case .sampled(let value) = partial.memory { next.memory = value }
        if case .sampled(let value) = partial.network { next.network = value }
        if case .sampled(let value) = partial.power { next.power = value }
        if case .sampled(let value) = partial.disk { next.disk = value }
        if case .sampled(let value) = partial.cpuCores { next.cpuCores = value }
        if case .sampled(let value) = partial.diskIO { next.diskIO = value }
        if case .sampled(let value) = partial.batteryHealth { next.batteryHealth = value }
        if case .sampled(let value) = partial.processes { next.processes = value }
        if case .sampled(let value) = partial.wifi { next.wifi = value }
        if case .sampled(let status) = partial.smc {
            switch status {
            case .reading(let reading):
                next.smc = reading
                next.smcUnavailable = nil
            case .unavailable(let reason):
                next.smc = nil
                next.smcUnavailable = reason
            case nil:
                next.smc = nil
                next.smcUnavailable = nil
            }
        }
        return next
    }

    public func retaining(_ metrics: Set<SystemMonitorMetric>) -> SystemMonitorSnapshot {
        let keepSMC = metrics.contains(.temperatures) || metrics.contains(.fans)
        return SystemMonitorSnapshot(
            cpu: metrics.contains(.cpu) ? cpu : nil,
            gpu: metrics.contains(.gpu) ? gpu : nil,
            memory: metrics.contains(.memory) ? memory : nil,
            network: metrics.contains(.network) ? network : nil,
            power: (metrics.contains(.battery) || metrics.contains(.thermal)) ? power : nil,
            disk: metrics.contains(.disk) ? disk : nil,
            cpuCores: metrics.contains(.cpuCores) ? cpuCores : nil,
            diskIO: metrics.contains(.diskIO) ? diskIO : nil,
            batteryHealth: metrics.contains(.batteryHealth) ? batteryHealth : nil,
            processes: metrics.contains(.processes) ? processes : nil,
            wifi: metrics.contains(.wifiSignal) ? wifi : nil,
            smc: keepSMC ? smc : nil,
            smcUnavailable: keepSMC ? smcUnavailable : nil
        )
    }
}
