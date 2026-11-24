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

    private let cpuReadHook: (@Sendable () -> CPUTicks?)?
    private let networkReadHook: (@Sendable () -> [NetworkInterfaceCounters]?)?
    private let gpuReadHook: (@Sendable (_ previouslyUnsupported: Bool) -> SystemMonitorGPU?)?
    private let memoryReadHook: (@Sendable () -> MemoryUsage?)?
    private let diskReadHook: (@Sendable () -> DiskCapacity?)?
    private let batteryReadHook: (@Sendable () -> (hasInternalBattery: Bool, detail: BatteryDetail?))?
    private let thermalHook: (@Sendable () -> SystemMonitorThermal)?
    private let assertionsEnabled: Bool

    private var cpuBaseline: (ticks: CPUTicks, at: Double)?
    private var networkBaseline: (counters: [NetworkInterfaceCounters], at: Double)?
    private var gpuUnsupported = false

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
        self.cpuReadHook = nil
        self.networkReadHook = nil
        self.gpuReadHook = nil
        self.memoryReadHook = nil
        self.diskReadHook = nil
        self.batteryReadHook = nil
        self.thermalHook = nil
        self.assertionsEnabled = true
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
        assertionsEnabled: Bool = true
    ) {
        self.now = now
        self.cpuReader = SystemCPUReader()
        self.networkReader = SystemNetworkReader()
        self.gpuReader = SystemGPUReader()
        self.memoryReader = SystemMemoryReader()
        self.diskReader = SystemDiskReader()
        self.batteryReader = BatteryDetailReader()
        self.cpuReadHook = cpuReadHook
        self.networkReadHook = networkReadHook
        self.gpuReadHook = gpuReadHook
        self.memoryReadHook = memoryReadHook
        self.diskReadHook = diskReadHook
        self.batteryReadHook = batteryReadHook
        self.thermalHook = thermalHook
        self.assertionsEnabled = assertionsEnabled
    }

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        if !request.metrics.contains(.cpu) {
            cpuBaseline = nil
        }
        if !request.metrics.contains(.network) {
            networkBaseline = nil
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

        return partial
    }

    func reset() async {
        cpuBaseline = nil
        networkBaseline = nil
        gpuUnsupported = false
    }

    func stopSMC() async {}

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
