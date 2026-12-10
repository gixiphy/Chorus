import Foundation

public enum SystemMonitorMetric: String, CaseIterable, Codable, Sendable, Hashable {
    case cpu, gpu, memory, disk, network, battery, thermal
    case cpuCores, diskIO, batteryHealth, processes, wifiSignal
    case temperatures, fans
    /// Panel-demand only: Memory disclosure open → footprint Top-5 scan.
    case memoryTop
}

/// SMC sample payload for Partial merge (reading or permanent disable for this run).
public enum SystemMonitorSMCStatus: Sendable, Equatable {
    case reading(SMCReading)
    case unavailable(SMCUnavailableReason)
}

public struct SystemMonitorConfiguration: Sendable, Equatable {
    /// Seven primary panel modules — each renders as its own row in the monitor panel.
    public static let primaryPanelModules: [SystemMonitorMetric] = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]

    /// Former「進階指標」items, now listed (and draggable) in settings > 系統狀態 > 面板模組.
    /// The monitor panel still shows them nested inside CPU／磁碟／電池.
    public static let nestedPanelModules: [SystemMonitorMetric] = [
        .cpuCores, .diskIO, .batteryHealth,
    ]

    /// Former stand-alone switches (高佔用程序／Wi-Fi 訊號與頻道), now listed in the same
    /// settings list. 高佔用程序 is its own panel row at its configured position; Wi-Fi
    /// stays inside the 網路 row (see `SystemMonitorPanelLayout.placement(of:)`).
    public static let trailingPanelModules: [SystemMonitorMetric] = [
        .processes, .wifiSignal,
    ]

    /// Twelve-item settings list: seven primary modules, three nested ones, then the two trailing ones.
    public static let defaultPanelModuleOrder: [SystemMonitorMetric] =
        primaryPanelModules + nestedPanelModules + trailingPanelModules

    public var enabledMetrics: Set<SystemMonitorMetric>
    /// Display order for the twelve settings panel modules (see `defaultPanelModuleOrder`).
    public var panelModuleOrder: [SystemMonitorMetric]

    /// Primary modules in the configured order; nested and trailing modules are skipped.
    public var primaryPanelModuleOrder: [SystemMonitorMetric] {
        Self.primaryPanelModuleOrder(panelModuleOrder)
    }

    public static func primaryPanelModuleOrder(_ order: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        let primary = Set(primaryPanelModules)
        return sanitizePanelModuleOrder(order).filter { primary.contains($0) }
    }

    public static let `default` = SystemMonitorConfiguration(
        enabledMetrics: [.cpu, .gpu, .memory, .disk, .network, .battery, .thermal]
    )

    public init(
        enabledMetrics: Set<SystemMonitorMetric>,
        panelModuleOrder: [SystemMonitorMetric] = SystemMonitorConfiguration.defaultPanelModuleOrder
    ) {
        self.enabledMetrics = enabledMetrics
        self.panelModuleOrder = Self.sanitizePanelModuleOrder(panelModuleOrder)
    }

    public static func sanitizePanelModuleOrder(_ order: [SystemMonitorMetric]) -> [SystemMonitorMetric] {
        let allowed = Set(defaultPanelModuleOrder)
        var seen = Set<SystemMonitorMetric>()
        var result: [SystemMonitorMetric] = []
        for metric in order where allowed.contains(metric) {
            if seen.insert(metric).inserted {
                result.append(metric)
            }
        }
        for metric in defaultPanelModuleOrder where !seen.contains(metric) {
            result.append(metric)
        }
        return result
    }

    public mutating func movePanelModule(fromOffsets: IndexSet, toOffset: Int) {
        var order = panelModuleOrder
        let moving = fromOffsets.sorted().map { order[$0] }
        for index in fromOffsets.sorted(by: >) {
            order.remove(at: index)
        }
        var insertion = toOffset
        for index in fromOffsets where index < toOffset {
            insertion -= 1
        }
        insertion = max(0, min(insertion, order.count))
        order.insert(contentsOf: moving, at: insertion)
        panelModuleOrder = Self.sanitizePanelModuleOrder(order)
    }

    public mutating func restoreDefaultPanelModuleOrder() {
        panelModuleOrder = Self.defaultPanelModuleOrder
    }

    /// Enabled panel row modules in the configured order. 高佔用程序 keeps its configured
    /// position instead of being pinned to the end.
    public func orderedPanelModules(
        includingProcesses: Bool = true
    ) -> [SystemMonitorMetric] {
        SystemMonitorPanelLayout.rows(
            order: panelModuleOrder,
            enabledMetrics: enabledMetrics,
            smcEnabled: false
        )
        .compactMap(\.metric)
        .filter { includingProcesses || $0 != .processes }
    }
}

extension SystemMonitorConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabledMetrics, panelModuleOrder
        // Legacy key kept so decodeIfPresent can discard old 1/2/5 values.
        case interval
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawMetrics = try container.decode([String].self, forKey: .enabledMetrics)
        enabledMetrics = Set(rawMetrics.compactMap(SystemMonitorMetric.init(rawValue:)))
        // Ignore legacy interval (1/2/5, unknown, missing, or malformed).
        _ = try? container.decodeIfPresent(Int.self, forKey: .interval)
        if let rawOrder = try container.decodeIfPresent([String].self, forKey: .panelModuleOrder) {
            panelModuleOrder = Self.sanitizePanelModuleOrder(
                rawOrder.compactMap(SystemMonitorMetric.init(rawValue:))
            )
        } else {
            panelModuleOrder = Self.defaultPanelModuleOrder
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabledMetrics.map(\.rawValue).sorted(), forKey: .enabledMetrics)
        try container.encode(panelModuleOrder.map(\.rawValue), forKey: .panelModuleOrder)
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
    /// App memory: (internal − purgeable) × page, Activity Monitor formula.
    public var appBytes: UInt64?
    public var wiredBytes: UInt64?
    public var cachedBytes: UInt64?
    /// From Dispatch events and/or kern.memorystatus_vm_pressure_level.
    public var pressure: MemoryPressureLevel?
    /// kern.memorystatus_level — available-memory percent; UI says「可用約」.
    public var availablePercent: Int?

    public var pressurePercent: Double? {
        pressure?.percentEstimate
    }

    /// Used percent of physical total; nil when total is 0.
    public var usedPercent: Double? {
        guard totalBytes > 0 else { return nil }
        return Double(usedBytes) / Double(totalBytes) * 100
    }

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        compressedBytes: UInt64,
        swapUsedBytes: UInt64,
        appBytes: UInt64? = nil,
        wiredBytes: UInt64? = nil,
        cachedBytes: UInt64? = nil,
        pressure: MemoryPressureLevel? = nil,
        availablePercent: Int? = nil
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.compressedBytes = compressedBytes
        self.swapUsedBytes = swapUsedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.cachedBytes = cachedBytes
        self.pressure = pressure
        self.availablePercent = availablePercent
    }

    /// App／Wired／Compressed against physical total; remainder is neutral.
    /// Cached is reported separately (reclaimable) and is not part of the used stack.
    public func compositionFractions() -> MemoryCompositionFractions {
        guard totalBytes > 0 else {
            return MemoryCompositionFractions(
                app: 0, wired: 0, compressed: 0, remainder: 0, cached: 0
            )
        }
        let total = Double(totalBytes)
        func clampFraction(_ bytes: UInt64) -> Double {
            min(1, max(0, Double(bytes) / total))
        }
        let app = clampFraction(appBytes ?? 0)
        let wired = clampFraction(wiredBytes ?? 0)
        let compressed = clampFraction(compressedBytes)
        let usedStack = min(1, app + wired + compressed)
        let remainder = max(0, 1 - usedStack)
        return MemoryCompositionFractions(
            app: app,
            wired: wired,
            compressed: compressed,
            remainder: remainder,
            cached: clampFraction(cachedBytes ?? 0)
        )
    }
}

public struct MemoryCompositionFractions: Sendable, Equatable {
    public var app: Double
    public var wired: Double
    public var compressed: Double
    /// Neutral fill to 100% of physical total after App／Wired／Compressed.
    public var remainder: Double
    /// Cached／purgeable share of total; not part of the used composition stack.
    public var cached: Double

    public init(
        app: Double,
        wired: Double,
        compressed: Double,
        remainder: Double,
        cached: Double
    ) {
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.remainder = remainder
        self.cached = cached
    }
}

public struct DiskCapacity: Sendable, Equatable {
    /// Important-usage available (Finder「可用」).
    public var availableBytes: UInt64
    public var totalBytes: UInt64
    public var volumeName: String?
    /// volumeAvailableCapacity — may be lower than important usage.
    public var rawAvailableBytes: UInt64?

    /// Purgeable / clearable = important − raw, when positive.
    public var clearableBytes: UInt64? {
        guard let rawAvailableBytes else { return nil }
        guard availableBytes > rawAvailableBytes else { return nil }
        return availableBytes - rawAvailableBytes
    }

    /// Occupied bytes from important-usage available, clamped to total.
    public var occupiedBytes: UInt64 {
        guard totalBytes > 0 else { return 0 }
        let available = min(availableBytes, totalBytes)
        return totalBytes - available
    }

    public init(
        availableBytes: UInt64,
        totalBytes: UInt64,
        volumeName: String? = nil,
        rawAvailableBytes: UInt64? = nil
    ) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
        self.volumeName = volumeName
        self.rawAvailableBytes = rawAvailableBytes
    }
}

/// One mounted local volume for the disk detail list (root first; includes externals).
public struct DiskVolumeInfo: Sendable, Equatable, Identifiable {
    public var id: String
    public var path: String
    public var capacity: DiskCapacity
    public var isRoot: Bool
    public var isExternal: Bool

    public init(
        id: String,
        path: String,
        capacity: DiskCapacity,
        isRoot: Bool,
        isExternal: Bool
    ) {
        self.id = id
        self.path = path
        self.capacity = capacity
        self.isRoot = isRoot
        self.isExternal = isExternal
    }
}

public struct SystemTaskCounts: Sendable, Equatable {
    public var threads: Int
    public var tasks: Int

    public init(threads: Int, tasks: Int) {
        self.threads = threads
        self.tasks = tasks
    }
}

public enum SystemMonitorUnavailable: String, Sendable, Equatable {
    case readerFailed
    case noPhysicalInterface
    case noInternalBattery
    case gpuNotExposed
    case metricOff
}

public enum SystemMonitorReadState: Sendable, Equatable {
    case warmingUp
    case unavailable(SystemMonitorUnavailable)
}

public struct SystemMonitorGPUDetail: Sendable, Equatable {
    public var rendererPercent: Double?
    public var tilerPercent: Double?
    public var inUseSystemMemoryBytes: UInt64?
    public var allocSystemMemoryBytes: UInt64?

    public init(
        rendererPercent: Double? = nil,
        tilerPercent: Double? = nil,
        inUseSystemMemoryBytes: UInt64? = nil,
        allocSystemMemoryBytes: UInt64? = nil
    ) {
        self.rendererPercent = rendererPercent
        self.tilerPercent = tilerPercent
        self.inUseSystemMemoryBytes = inUseSystemMemoryBytes
        self.allocSystemMemoryBytes = allocSystemMemoryBytes
    }
}

public struct PowerAdapterDetail: Sendable, Equatable {
    public var watts: Int?
    public var name: String?

    public init(watts: Int?, name: String?) {
        self.watts = watts
        self.name = name
    }
}

public struct BatteryDetail: Sendable, Equatable {
    public var percent: Int?
    public var isCharging: Bool?
    public var onAC: Bool?
    public var minutesToEmpty: Int?
    public var minutesToFull: Int?
    public var adapter: PowerAdapterDetail?

    public init(
        percent: Int?,
        isCharging: Bool?,
        onAC: Bool?,
        minutesToEmpty: Int?,
        minutesToFull: Int?,
        adapter: PowerAdapterDetail? = nil
    ) {
        self.percent = percent
        self.isCharging = isCharging
        self.onAC = onAC
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
        self.adapter = adapter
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
    /// Active non-loopback address on the primary interface (IPv4 preferred).
    public var localAddress: String?

    public init(
        downBytesPerSecond: Double,
        upBytesPerSecond: Double,
        localAddress: String? = nil
    ) {
        self.downBytesPerSecond = downBytesPerSecond
        self.upBytesPerSecond = upBytesPerSecond
        self.localAddress = localAddress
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
    public var periods: [SystemMonitorSource: Double]
    public var readsPowerAdapter: Bool

    public init(
        sources: Set<SystemMonitorSource>,
        metrics: Set<SystemMonitorMetric>,
        periods: [SystemMonitorSource: Double],
        readsPowerAdapter: Bool = false
    ) {
        self.sources = sources
        self.metrics = metrics
        self.periods = periods
        self.readsPowerAdapter = readsPowerAdapter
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
    public var diskVolumes: SystemMonitorField<[DiskVolumeInfo]> = .notSampled
    public var cpuCores: SystemMonitorField<CoreLoads> = .notSampled
    public var cpuLoadAverage: SystemMonitorField<CPULoadAverage> = .notSampled
    public var diskIO: SystemMonitorField<DiskIORate> = .notSampled
    public var batteryHealth: SystemMonitorField<BatteryHealth> = .notSampled
    public var processes: SystemMonitorField<[ProcessUsage]> = .notSampled
    /// Footprint Top-5 for the Memory disclosure (independent of CPU Top-5).
    public var memoryTopProcesses: SystemMonitorField<[ProcessUsage]> = .notSampled
    public var wifi: SystemMonitorField<WiFiSignal> = .notSampled
    public var smc: SystemMonitorField<SystemMonitorSMCStatus> = .notSampled
    public var taskCounts: SystemMonitorField<SystemTaskCounts> = .notSampled
    public var gpuDetail: SystemMonitorField<SystemMonitorGPUDetail> = .notSampled
    public var primaryInterface: SystemMonitorField<String> = .notSampled
    public var primaryInterfaceIsEthernet: SystemMonitorField<Bool> = .notSampled
    public var states: [SystemMonitorMetric: SystemMonitorReadState] = [:]

    public init(
        cpu: SystemMonitorField<Double> = .notSampled,
        gpu: SystemMonitorField<SystemMonitorGPU> = .notSampled,
        memory: SystemMonitorField<MemoryUsage> = .notSampled,
        network: SystemMonitorField<NetworkRate> = .notSampled,
        power: SystemMonitorField<PowerReading> = .notSampled,
        disk: SystemMonitorField<DiskCapacity> = .notSampled,
        diskVolumes: SystemMonitorField<[DiskVolumeInfo]> = .notSampled,
        cpuCores: SystemMonitorField<CoreLoads> = .notSampled,
        cpuLoadAverage: SystemMonitorField<CPULoadAverage> = .notSampled,
        diskIO: SystemMonitorField<DiskIORate> = .notSampled,
        batteryHealth: SystemMonitorField<BatteryHealth> = .notSampled,
        processes: SystemMonitorField<[ProcessUsage]> = .notSampled,
        memoryTopProcesses: SystemMonitorField<[ProcessUsage]> = .notSampled,
        wifi: SystemMonitorField<WiFiSignal> = .notSampled,
        smc: SystemMonitorField<SystemMonitorSMCStatus> = .notSampled,
        taskCounts: SystemMonitorField<SystemTaskCounts> = .notSampled,
        gpuDetail: SystemMonitorField<SystemMonitorGPUDetail> = .notSampled,
        primaryInterface: SystemMonitorField<String> = .notSampled,
        primaryInterfaceIsEthernet: SystemMonitorField<Bool> = .notSampled,
        states: [SystemMonitorMetric: SystemMonitorReadState] = [:]
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.network = network
        self.power = power
        self.disk = disk
        self.diskVolumes = diskVolumes
        self.cpuCores = cpuCores
        self.cpuLoadAverage = cpuLoadAverage
        self.diskIO = diskIO
        self.batteryHealth = batteryHealth
        self.processes = processes
        self.memoryTopProcesses = memoryTopProcesses
        self.wifi = wifi
        self.smc = smc
        self.taskCounts = taskCounts
        self.gpuDetail = gpuDetail
        self.primaryInterface = primaryInterface
        self.primaryInterfaceIsEthernet = primaryInterfaceIsEthernet
        self.states = states
    }
}

public struct SystemMonitorSnapshot: Sendable, Equatable {
    public var cpu: Double?
    public var gpu: SystemMonitorGPU?
    public var memory: MemoryUsage?
    public var network: NetworkRate?
    public var power: PowerReading?
    public var disk: DiskCapacity?
    /// Local mounted volumes (root first); includes external physical volumes.
    public var diskVolumes: [DiskVolumeInfo]?
    public var cpuCores: CoreLoads?
    public var cpuLoadAverage: CPULoadAverage?
    public var diskIO: DiskIORate?
    public var batteryHealth: BatteryHealth?
    public var processes: [ProcessUsage]?
    /// Footprint Top-5 under Memory (separate from CPU-ranked `processes`).
    public var memoryTopProcesses: [ProcessUsage]?
    public var wifi: WiFiSignal?
    public var smc: SMCReading?
    public var smcUnavailable: SMCUnavailableReason?
    public var taskCounts: SystemTaskCounts?
    public var gpuDetail: SystemMonitorGPUDetail?
    public var primaryInterface: String?
    /// True when the default-route BSD interface is Ethernet (not Wi-Fi / hotspot).
    public var primaryInterfaceIsEthernet: Bool?
    public var states: [SystemMonitorMetric: SystemMonitorReadState]

    public static let empty = SystemMonitorSnapshot()

    public init(
        cpu: Double? = nil,
        gpu: SystemMonitorGPU? = nil,
        memory: MemoryUsage? = nil,
        network: NetworkRate? = nil,
        power: PowerReading? = nil,
        disk: DiskCapacity? = nil,
        diskVolumes: [DiskVolumeInfo]? = nil,
        cpuCores: CoreLoads? = nil,
        cpuLoadAverage: CPULoadAverage? = nil,
        diskIO: DiskIORate? = nil,
        batteryHealth: BatteryHealth? = nil,
        processes: [ProcessUsage]? = nil,
        memoryTopProcesses: [ProcessUsage]? = nil,
        wifi: WiFiSignal? = nil,
        smc: SMCReading? = nil,
        smcUnavailable: SMCUnavailableReason? = nil,
        taskCounts: SystemTaskCounts? = nil,
        gpuDetail: SystemMonitorGPUDetail? = nil,
        primaryInterface: String? = nil,
        primaryInterfaceIsEthernet: Bool? = nil,
        states: [SystemMonitorMetric: SystemMonitorReadState] = [:]
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.network = network
        self.power = power
        self.disk = disk
        self.diskVolumes = diskVolumes
        self.cpuCores = cpuCores
        self.cpuLoadAverage = cpuLoadAverage
        self.diskIO = diskIO
        self.batteryHealth = batteryHealth
        self.processes = processes
        self.memoryTopProcesses = memoryTopProcesses
        self.wifi = wifi
        self.smc = smc
        self.smcUnavailable = smcUnavailable
        self.taskCounts = taskCounts
        self.gpuDetail = gpuDetail
        self.primaryInterface = primaryInterface
        self.primaryInterfaceIsEthernet = primaryInterfaceIsEthernet
        self.states = states
    }

    public func merging(_ partial: SystemMonitorPartial) -> SystemMonitorSnapshot {
        var next = self
        if case .sampled(let value) = partial.cpu { next.cpu = value }
        if case .sampled(let value) = partial.gpu { next.gpu = value }
        if case .sampled(let value) = partial.memory { next.memory = value }
        if case .sampled(let value) = partial.network { next.network = value }
        if case .sampled(let value) = partial.power { next.power = value }
        if case .sampled(let value) = partial.disk { next.disk = value }
        if case .sampled(let value) = partial.diskVolumes { next.diskVolumes = value }
        if case .sampled(let value) = partial.cpuCores { next.cpuCores = value }
        // ready→warmingUp must not keep stale per-core loads (detail must not lie).
        if case .warmingUp = partial.states[.cpuCores] {
            next.cpuCores = nil
        }
        if case .sampled(let value) = partial.cpuLoadAverage { next.cpuLoadAverage = value }
        if case .sampled(let value) = partial.diskIO { next.diskIO = value }
        if case .sampled(let value) = partial.batteryHealth { next.batteryHealth = value }
        if case .sampled(let value) = partial.processes { next.processes = value }
        if case .sampled(let value) = partial.memoryTopProcesses {
            next.memoryTopProcesses = value
        }
        if case .sampled(let value) = partial.wifi { next.wifi = value }
        if case .sampled(let value) = partial.taskCounts { next.taskCounts = value }
        if case .sampled(let value) = partial.gpuDetail { next.gpuDetail = value }
        if case .sampled(let value) = partial.primaryInterface { next.primaryInterface = value }
        if case .sampled(let value) = partial.primaryInterfaceIsEthernet {
            next.primaryInterfaceIsEthernet = value
        }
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

        var states = next.states
        for (metric, state) in partial.states {
            states[metric] = state
        }
        // A non-nil sample clears any prior warming/unavailable for that metric.
        Self.clearResolvedState(&states, for: .cpu, field: partial.cpu)
        Self.clearResolvedState(&states, for: .gpu, field: partial.gpu)
        Self.clearResolvedState(&states, for: .memory, field: partial.memory)
        Self.clearResolvedState(&states, for: .network, field: partial.network)
        Self.clearResolvedState(&states, for: .battery, field: partial.power)
        Self.clearResolvedState(&states, for: .disk, field: partial.disk)
        Self.clearResolvedState(&states, for: .cpuCores, field: partial.cpuCores)
        Self.clearResolvedState(&states, for: .diskIO, field: partial.diskIO)
        Self.clearResolvedState(&states, for: .batteryHealth, field: partial.batteryHealth)
        Self.clearResolvedState(&states, for: .processes, field: partial.processes)
        Self.clearResolvedState(&states, for: .memoryTop, field: partial.memoryTopProcesses)
        Self.clearResolvedState(&states, for: .wifiSignal, field: partial.wifi)
        // Sticky unavailables coexist with sentinel samples (.unsupported / no battery).
        for (metric, state) in partial.states {
            if case .unavailable(let reason) = state,
               reason == .gpuNotExposed || reason == .noInternalBattery {
                states[metric] = state
            }
        }
        next.states = states
        return next
    }

    private static func clearResolvedState<Value>(
        _ states: inout [SystemMonitorMetric: SystemMonitorReadState],
        for metric: SystemMonitorMetric,
        field: SystemMonitorField<Value>
    ) {
        if case .sampled(let value?) = field {
            _ = value
            states.removeValue(forKey: metric)
        }
    }

    public func retaining(_ metrics: Set<SystemMonitorMetric>) -> SystemMonitorSnapshot {
        let keepSMC = metrics.contains(.temperatures) || metrics.contains(.fans)
        let keepTasks =
            metrics.contains(.cpu) || metrics.contains(.processes) || metrics.contains(.memoryTop)
        var keptStates: [SystemMonitorMetric: SystemMonitorReadState] = [:]
        for (metric, state) in states where metrics.contains(metric) {
            keptStates[metric] = state
        }
        return SystemMonitorSnapshot(
            cpu: metrics.contains(.cpu) ? cpu : nil,
            gpu: metrics.contains(.gpu) ? gpu : nil,
            memory: metrics.contains(.memory) ? memory : nil,
            network: metrics.contains(.network) ? network : nil,
            power: (metrics.contains(.battery) || metrics.contains(.thermal)) ? power : nil,
            disk: metrics.contains(.disk) ? disk : nil,
            diskVolumes: metrics.contains(.disk) ? diskVolumes : nil,
            cpuCores: metrics.contains(.cpuCores) ? cpuCores : nil,
            // Load average rides with cpuCores demand (CPU expanded in detail).
            cpuLoadAverage: metrics.contains(.cpuCores) ? cpuLoadAverage : nil,
            diskIO: metrics.contains(.diskIO) ? diskIO : nil,
            batteryHealth: metrics.contains(.batteryHealth) ? batteryHealth : nil,
            processes: metrics.contains(.processes) ? processes : nil,
            // Keep footprint Top-5 when processes disclosure needs memory sort (F7).
            memoryTopProcesses: (metrics.contains(.memoryTop) || metrics.contains(.processes))
                ? memoryTopProcesses : nil,
            wifi: metrics.contains(.wifiSignal) ? wifi : nil,
            smc: keepSMC ? smc : nil,
            smcUnavailable: keepSMC ? smcUnavailable : nil,
            taskCounts: keepTasks ? taskCounts : nil,
            gpuDetail: metrics.contains(.gpu) ? gpuDetail : nil,
            primaryInterface: metrics.contains(.network) ? primaryInterface : nil,
            primaryInterfaceIsEthernet: metrics.contains(.network) ? primaryInterfaceIsEthernet : nil,
            states: keptStates
        )
    }
}
