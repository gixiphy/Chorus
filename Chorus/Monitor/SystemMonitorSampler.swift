import ChorusCore
import Foundation

protocol SystemMonitorSampling: Sendable {
    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial
    func reset() async
    func stopSMC() async
}

actor SystemMonitorSampler: SystemMonitorSampling {
    private let now: @Sendable () -> Double
    private let cpuReader: SystemCPUReader
    private let networkReader: SystemNetworkReader
    private let gpuReader: SystemGPUReader
    private let memoryReader: SystemMemoryReader
    private let diskReader: SystemDiskReader
    private let batteryReader: BatteryDetailReader
    private let coreLoadReader: SystemCoreLoadReader
    private let diskIOReader: SystemDiskIOReader
    private let batteryHealthReader: BatteryHealthReader
    private let processReader: SystemProcessReader
    private let wifiReader: WiFiSignalReader

    private let cpuReadHook: (@Sendable () -> CPUTicks?)?
    private let networkReadHook: (@Sendable () -> [NetworkInterfaceCounters]?)?
    private let gpuReadHook: (@Sendable (_ previouslyUnsupported: Bool) -> SystemMonitorGPU?)?
    private let memoryReadHook: (@Sendable () -> MemoryUsage?)?
    private let diskReadHook: (@Sendable () -> DiskCapacity?)?
    private let batteryReadHook: (@Sendable () -> (hasInternalBattery: Bool, detail: BatteryDetail?))?
    private let thermalHook: (@Sendable () -> SystemMonitorThermal)?
    private let coreLoadReadHook: (@Sendable () -> [CPUTicks]?)?
    private let diskIOReadHook: (@Sendable () -> (read: UInt64, write: UInt64)?)?
    private let batteryHealthReadHook: (@Sendable () -> BatteryHealth?)?
    private let processReadHook: (@Sendable () -> [Int32: (cpuNanos: UInt64, name: String)]?)?
    private let wifiReadHook: (@Sendable () -> WiFiSignal?)?
    private let smcSampleHook: (@Sendable () async -> SystemMonitorSMCStatus?)?
    private let assertionsEnabled: Bool

    private var cpuBaseline: (ticks: CPUTicks, at: Double)?
    private var networkBaseline: (counters: [NetworkInterfaceCounters], at: Double)?
    private var coreBaseline: (ticks: [CPUTicks], at: Double)?
    private var diskIOBaseline: (read: UInt64, write: UInt64, at: Double)?
    private var processBaseline: (values: [Int32: UInt64], at: Double)?
    private var gpuUnsupported = false
    private let smcSession: SMCSensorSession

    init(now: @escaping @Sendable () -> Double = {
        ProcessInfo.processInfo.systemUptime
    }) {
        self.now = now
        self.cpuReader = SystemCPUReader()
        self.networkReader = SystemNetworkReader()
        self.gpuReader = SystemGPUReader()
        self.memoryReader = SystemMemoryReader()
        self.diskReader = SystemDiskReader()
        self.batteryReader = BatteryDetailReader()
        self.coreLoadReader = SystemCoreLoadReader()
        self.diskIOReader = SystemDiskIOReader()
        self.batteryHealthReader = BatteryHealthReader()
        self.processReader = SystemProcessReader()
        self.wifiReader = WiFiSignalReader()
        self.cpuReadHook = nil
        self.networkReadHook = nil
        self.gpuReadHook = nil
        self.memoryReadHook = nil
        self.diskReadHook = nil
        self.batteryReadHook = nil
        self.thermalHook = nil
        self.coreLoadReadHook = nil
        self.diskIOReadHook = nil
        self.batteryHealthReadHook = nil
        self.processReadHook = nil
        self.wifiReadHook = nil
        self.smcSampleHook = nil
        self.assertionsEnabled = true
        self.smcSession = SMCSensorSession()
    }

    init(
        now: @escaping @Sendable () -> Double,
        cpuReadHook: (@Sendable () -> CPUTicks?)? = nil,
        networkReadHook: (@Sendable () -> [NetworkInterfaceCounters]?)? = nil,
        gpuReadHook: (@Sendable (_ previouslyUnsupported: Bool) -> SystemMonitorGPU?)? = nil,
        memoryReadHook: (@Sendable () -> MemoryUsage?)? = nil,
        diskReadHook: (@Sendable () -> DiskCapacity?)? = nil,
        batteryReadHook: (@Sendable () -> (hasInternalBattery: Bool, detail: BatteryDetail?))? = nil,
        thermalHook: (@Sendable () -> SystemMonitorThermal)? = nil,
        coreLoadReadHook: (@Sendable () -> [CPUTicks]?)? = nil,
        diskIOReadHook: (@Sendable () -> (read: UInt64, write: UInt64)?)? = nil,
        batteryHealthReadHook: (@Sendable () -> BatteryHealth?)? = nil,
        processReadHook: (@Sendable () -> [Int32: (cpuNanos: UInt64, name: String)]?)? = nil,
        wifiReadHook: (@Sendable () -> WiFiSignal?)? = nil,
        smcSampleHook: (@Sendable () async -> SystemMonitorSMCStatus?)? = nil,
        smcSession: SMCSensorSession = SMCSensorSession(),
        assertionsEnabled: Bool = true
    ) {
        self.now = now
        self.cpuReader = SystemCPUReader()
        self.networkReader = SystemNetworkReader()
        self.gpuReader = SystemGPUReader()
        self.memoryReader = SystemMemoryReader()
        self.diskReader = SystemDiskReader()
        self.batteryReader = BatteryDetailReader()
        self.coreLoadReader = SystemCoreLoadReader()
        self.diskIOReader = SystemDiskIOReader()
        self.batteryHealthReader = BatteryHealthReader()
        self.processReader = SystemProcessReader()
        self.wifiReader = WiFiSignalReader()
        self.cpuReadHook = cpuReadHook
        self.networkReadHook = networkReadHook
        self.gpuReadHook = gpuReadHook
        self.memoryReadHook = memoryReadHook
        self.diskReadHook = diskReadHook
        self.batteryReadHook = batteryReadHook
        self.thermalHook = thermalHook
        self.coreLoadReadHook = coreLoadReadHook
        self.diskIOReadHook = diskIOReadHook
        self.batteryHealthReadHook = batteryHealthReadHook
        self.processReadHook = processReadHook
        self.wifiReadHook = wifiReadHook
        self.smcSampleHook = smcSampleHook
        self.assertionsEnabled = assertionsEnabled
        self.smcSession = smcSession
    }

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        if !request.metrics.contains(.cpu) {
            cpuBaseline = nil
        }
        if !request.metrics.contains(.network) {
            networkBaseline = nil
        }
        if !request.metrics.contains(.cpuCores) {
            coreBaseline = nil
        }
        if !request.metrics.contains(.diskIO) {
            diskIOBaseline = nil
        }
        if !request.metrics.contains(.processes) {
            processBaseline = nil
        }

        var partial = SystemMonitorPartial()
        let sampledAt = now()

        if request.sources.contains(.fast) {
            if request.metrics.contains(.cpu) {
                partial.cpu = .sampled(readCPU(request: request, sampledAt: sampledAt))
            }
            if request.metrics.contains(.network) {
                partial.network = .sampled(readNetwork(request: request, sampledAt: sampledAt))
            }
            if request.metrics.contains(.memory) {
                let memory: MemoryUsage? =
                    if let memoryReadHook { memoryReadHook() } else { memoryReader.read() }
                partial.memory = .sampled(memory)
            }
            if request.metrics.contains(.gpu) {
                partial.gpu = .sampled(readGPU())
            }
            if request.metrics.contains(.cpuCores) {
                partial.cpuCores = .sampled(readCoreLoads(request: request, sampledAt: sampledAt))
            }
            if request.metrics.contains(.diskIO) {
                partial.diskIO = .sampled(readDiskIO(request: request, sampledAt: sampledAt))
            }
        }

        if request.sources.contains(.power),
           request.metrics.contains(.battery) || request.metrics.contains(.thermal) {
            let battery =
                if let batteryReadHook { batteryReadHook() } else { batteryReader.read() }
            let thermal =
                if let thermalHook {
                    thermalHook()
                } else {
                    SystemMonitorThermal(
                        rawThermalState: ProcessInfo.processInfo.thermalState.rawValue
                    )
                }
            partial.power = .sampled(PowerReading(
                hasInternalBattery: battery.hasInternalBattery,
                battery: request.metrics.contains(.battery) ? battery.detail : nil,
                thermal: request.metrics.contains(.thermal) ? thermal : .unknown
            ))
        }

        if request.sources.contains(.disk), request.metrics.contains(.disk) {
            let disk: DiskCapacity? =
                if let diskReadHook { diskReadHook() } else { diskReader.read() }
            partial.disk = .sampled(disk)
        }

        if request.sources.contains(.batteryHealth), request.metrics.contains(.batteryHealth) {
            let health: BatteryHealth? =
                if let batteryHealthReadHook { batteryHealthReadHook() }
                else { batteryHealthReader.read() }
            partial.batteryHealth = .sampled(health)
        }

        if request.sources.contains(.processes), request.metrics.contains(.processes) {
            partial.processes = .sampled(readProcesses(request: request, sampledAt: sampledAt))
        }

        if request.sources.contains(.wifi), request.metrics.contains(.wifiSignal) {
            let wifi: WiFiSignal? =
                if let wifiReadHook { wifiReadHook() } else { wifiReader.read() }
            partial.wifi = .sampled(wifi)
        }

        if request.sources.contains(.smc),
           request.metrics.contains(.temperatures) || request.metrics.contains(.fans) {
            partial.smc = .sampled(await readSMC())
        }

        return partial
    }

    func reset() async {
        cpuBaseline = nil
        networkBaseline = nil
        coreBaseline = nil
        diskIOBaseline = nil
        processBaseline = nil
        gpuUnsupported = false
        // Intentionally leave SMC discovery keys intact for this process lifetime.
    }

    func stopSMC() async {
        await smcSession.stop()
    }

    private func readSMC() async -> SystemMonitorSMCStatus {
        if let smcSampleHook {
            return await smcSampleHook() ?? .unavailable(.openFailed)
        }
        let reading = await smcSession.sample(budget: SMCSensorPolicy.maxSampleKeysPerTick)
        let state = await smcSession.state
        switch state {
        case .unavailable(let reason):
            return .unavailable(reason)
        case .ready:
            return .reading(reading ?? .empty)
        case .discovering, .off:
            return .reading(reading ?? .empty)
        }
    }

    private func period(for source: SystemMonitorSource, request: SystemMonitorRequest) -> Double? {
        if let period = request.periods[source] {
            return period
        }
        if assertionsEnabled {
            assertionFailure("missing period for \(source)")
        }
        return nil
    }

    private func readCPU(request: SystemMonitorRequest, sampledAt: Double) -> Double? {
        let current: CPUTicks? = if let cpuReadHook { cpuReadHook() } else { cpuReader.read() }
        guard let current else {
            cpuBaseline = nil
            return nil
        }
        defer { cpuBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return nil
        }
        guard let baseline = cpuBaseline else { return nil }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return nil
        }
        return SystemLoadDelta.cpu(previous: baseline.ticks, current: current)
    }

    private func readNetwork(request: SystemMonitorRequest, sampledAt: Double) -> NetworkRate? {
        let current: [NetworkInterfaceCounters]? =
            if let networkReadHook { networkReadHook() } else { networkReader.read() }
        guard let current else {
            networkBaseline = nil
            return nil
        }
        defer { networkBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return nil
        }
        guard let baseline = networkBaseline else { return nil }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return nil
        }
        return SystemMonitorDelta.networkRate(
            previous: baseline.counters,
            current: current,
            elapsed: sampledAt - baseline.at
        )
    }

    private func readCoreLoads(request: SystemMonitorRequest, sampledAt: Double) -> CoreLoads? {
        let current: [CPUTicks]? =
            if let coreLoadReadHook { coreLoadReadHook() } else { coreLoadReader.read() }
        guard let current else {
            coreBaseline = nil
            return nil
        }
        if let baseline = coreBaseline, baseline.ticks.count != current.count {
            coreBaseline = nil
        }
        defer { coreBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return nil
        }
        guard let baseline = coreBaseline else { return nil }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return nil
        }
        return SystemMonitorDelta.coreLoads(previous: baseline.ticks, current: current)
    }

    private func readDiskIO(request: SystemMonitorRequest, sampledAt: Double) -> DiskIORate? {
        let current: (read: UInt64, write: UInt64)? =
            if let diskIOReadHook { diskIOReadHook() } else { diskIOReader.read() }
        guard let current else {
            diskIOBaseline = nil
            return nil
        }
        defer { diskIOBaseline = (current.read, current.write, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return nil
        }
        guard let baseline = diskIOBaseline else { return nil }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return nil
        }
        return SystemMonitorDelta.diskIORate(
            previousRead: baseline.read,
            previousWrite: baseline.write,
            currentRead: current.read,
            currentWrite: current.write,
            elapsed: sampledAt - baseline.at
        )
    }

    private func readProcesses(
        request: SystemMonitorRequest,
        sampledAt: Double
    ) -> [ProcessUsage]? {
        let current: [Int32: (cpuNanos: UInt64, name: String)]? =
            if let processReadHook { processReadHook() } else { processReader.read() }
        guard let current else {
            processBaseline = nil
            return nil
        }
        defer {
            processBaseline = (
                Dictionary(uniqueKeysWithValues: current.map { ($0.key, $0.value.cpuNanos) }),
                sampledAt
            )
        }

        guard let period = period(for: .processes, request: request) else {
            return nil
        }
        guard let baseline = processBaseline else { return nil }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return nil
        }
        return SystemMonitorDelta.processTop(
            previous: baseline.values,
            current: current,
            elapsed: sampledAt - baseline.at,
            limit: 5
        )
    }

    private func readGPU() -> SystemMonitorGPU? {
        if let hook = gpuReadHook {
            if gpuUnsupported {
                return .unsupported
            }
            let value = hook(gpuUnsupported)
            if value == .unsupported {
                gpuUnsupported = true
            }
            return value
        }
        if gpuUnsupported {
            return .unsupported
        }
        let result = gpuReader.read(forceProbe: false, previouslyUnsupported: false)
        switch result.reading {
        case .value(let percent):
            return .percent(percent)
        case .unsupported:
            gpuUnsupported = true
            return .unsupported
        case .unavailable:
            return nil
        }
    }
}
