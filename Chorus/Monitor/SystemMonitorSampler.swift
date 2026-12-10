import ChorusCore
import Foundation

protocol SystemMonitorSampling: Sendable {
    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial
    /// Clear all baselines (idle→active, module restart, SMC stop).
    func reset() async
    func stopSMC() async
}

actor SystemMonitorSampler: SystemMonitorSampling {
    private enum RateOutcome<Value: Sendable>: Sendable {
        case warmingUp
        case value(Value?)
        case unavailable(SystemMonitorUnavailable)
    }

    private let now: @Sendable () -> Double
    private let cpuReader: SystemCPUReader
    private let networkReader: SystemNetworkReader
    private let gpuReader: SystemGPUReader
    private let memoryReader: SystemMemoryReader
    private let diskReader: SystemDiskReader
    private let batteryReader: BatteryDetailReader
    private let coreLoadReader: SystemCoreLoadReader
    private let topologyReader: SystemCPUCoreTopologyReader
    private let diskIOReader: SystemDiskIOReader
    private let batteryHealthReader: BatteryHealthReader
    private let processReader: SystemProcessReader
    private let wifiReader: WiFiSignalReader
    private let threadCountReader: SystemThreadCountReader
    private let memoryPressureReader: SystemMemoryPressureReader

    private let cpuReadHook: (@Sendable () -> CPUTicks?)?
    private let networkReadHook: (@Sendable () -> [NetworkInterfaceCounters]?)?
    private let gpuReadHook: (@Sendable (_ previouslyUnsupported: Bool) -> SystemMonitorGPU?)?
    /// When set (and `gpuReadHook` is nil), replaces `gpuReader.read` so tests can
    /// exercise `interpretGPUResult` — including `.unavailable` latch clearing.
    private let gpuResultHook: (@Sendable (
        _ forceProbe: Bool,
        _ previouslyUnsupported: Bool
    ) -> SystemGPUReadResult)?
    private let memoryReadHook: (@Sendable () -> MemoryUsage?)?
    private let diskReadHook: (@Sendable () -> DiskCapacity?)?
    private let diskVolumesReadHook: (@Sendable () -> [DiskVolumeInfo])?
    private let batteryReadHook: (@Sendable () -> (hasInternalBattery: Bool, detail: BatteryDetail?))?
    private let powerAdapterReadHook: (@Sendable () -> PowerAdapterDetail?)?
    private let thermalHook: (@Sendable () -> SystemMonitorThermal)?
    private let coreLoadReadHook: (@Sendable () -> [CPUTicks]?)?
    private let topologyReadHook: (@Sendable (_ expectedCount: Int) -> [CoreKind])?
    private let loadAverageReadHook: (@Sendable () -> CPULoadAverage?)?
    private let diskIOReadHook: (@Sendable () -> (read: UInt64, write: UInt64)?)?
    private let batteryHealthReadHook: (@Sendable () -> BatteryHealth?)?
    private let processReadHook: (@Sendable () -> [Int32: ProcessSample]?)?
    private let wifiReadHook: (@Sendable () -> WiFiSignal?)?
    private let smcSampleHook: (@Sendable () async -> SystemMonitorSMCStatus?)?
    private let taskCountsReadHook: (@Sendable () -> SystemTaskCounts?)?
    private let assertionsEnabled: Bool

    private var cpuBaseline: (ticks: CPUTicks, at: Double)?
    private var networkBaseline: (counters: [NetworkInterfaceCounters], at: Double)?
    private var coreBaseline: (ticks: [CPUTicks], at: Double)?
    private var cachedCoreKinds: (count: Int, kinds: [CoreKind])?
    private var diskIOBaseline: (read: UInt64, write: UInt64, at: Double)?
    private var processBaseline: (values: [Int32: UInt64], at: Double)?
    private var gpuUnsupported = false
    private var consecutiveGPUUnsupported = 0
    private var lastGPUUnsupportedProbeAt: Double?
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
        self.topologyReader = SystemCPUCoreTopologyReader()
        self.diskIOReader = SystemDiskIOReader()
        self.batteryHealthReader = BatteryHealthReader()
        self.processReader = SystemProcessReader()
        self.wifiReader = WiFiSignalReader()
        self.threadCountReader = SystemThreadCountReader()
        self.memoryPressureReader = SystemMemoryPressureReader()
        self.cpuReadHook = nil
        self.networkReadHook = nil
        self.gpuReadHook = nil
        self.gpuResultHook = nil
        self.memoryReadHook = nil
        self.diskReadHook = nil
        self.diskVolumesReadHook = nil
        self.batteryReadHook = nil
        self.powerAdapterReadHook = nil
        self.thermalHook = nil
        self.coreLoadReadHook = nil
        self.topologyReadHook = nil
        self.loadAverageReadHook = nil
        self.diskIOReadHook = nil
        self.batteryHealthReadHook = nil
        self.processReadHook = nil
        self.wifiReadHook = nil
        self.smcSampleHook = nil
        self.taskCountsReadHook = nil
        self.assertionsEnabled = true
        self.smcSession = SMCSensorSession()
    }

    init(
        now: @escaping @Sendable () -> Double,
        cpuReadHook: (@Sendable () -> CPUTicks?)? = nil,
        networkReadHook: (@Sendable () -> [NetworkInterfaceCounters]?)? = nil,
        gpuReadHook: (@Sendable (_ previouslyUnsupported: Bool) -> SystemMonitorGPU?)? = nil,
        gpuResultHook: (@Sendable (
            _ forceProbe: Bool,
            _ previouslyUnsupported: Bool
        ) -> SystemGPUReadResult)? = nil,
        memoryReadHook: (@Sendable () -> MemoryUsage?)? = nil,
        diskReadHook: (@Sendable () -> DiskCapacity?)? = nil,
        diskVolumesReadHook: (@Sendable () -> [DiskVolumeInfo])? = nil,
        batteryReadHook: (@Sendable () -> (hasInternalBattery: Bool, detail: BatteryDetail?))? = nil,
        powerAdapterReadHook: (@Sendable () -> PowerAdapterDetail?)? = nil,
        thermalHook: (@Sendable () -> SystemMonitorThermal)? = nil,
        coreLoadReadHook: (@Sendable () -> [CPUTicks]?)? = nil,
        topologyReadHook: (@Sendable (_ expectedCount: Int) -> [CoreKind])? = nil,
        loadAverageReadHook: (@Sendable () -> CPULoadAverage?)? = nil,
        diskIOReadHook: (@Sendable () -> (read: UInt64, write: UInt64)?)? = nil,
        batteryHealthReadHook: (@Sendable () -> BatteryHealth?)? = nil,
        processReadHook: (@Sendable () -> [Int32: ProcessSample]?)? = nil,
        wifiReadHook: (@Sendable () -> WiFiSignal?)? = nil,
        smcSampleHook: (@Sendable () async -> SystemMonitorSMCStatus?)? = nil,
        taskCountsReadHook: (@Sendable () -> SystemTaskCounts?)? = nil,
        threadCountReader: SystemThreadCountReader = SystemThreadCountReader(),
        memoryReader: SystemMemoryReader = SystemMemoryReader(),
        memoryPressureReader: SystemMemoryPressureReader = SystemMemoryPressureReader(),
        smcSession: SMCSensorSession = SMCSensorSession(),
        assertionsEnabled: Bool = true
    ) {
        self.now = now
        self.cpuReader = SystemCPUReader()
        self.networkReader = SystemNetworkReader()
        self.gpuReader = SystemGPUReader()
        self.memoryReader = memoryReader
        self.diskReader = SystemDiskReader()
        self.batteryReader = BatteryDetailReader()
        self.coreLoadReader = SystemCoreLoadReader()
        self.topologyReader = SystemCPUCoreTopologyReader()
        self.diskIOReader = SystemDiskIOReader()
        self.batteryHealthReader = BatteryHealthReader()
        self.processReader = SystemProcessReader()
        self.wifiReader = WiFiSignalReader()
        self.threadCountReader = threadCountReader
        self.memoryPressureReader = memoryPressureReader
        self.cpuReadHook = cpuReadHook
        self.networkReadHook = networkReadHook
        self.gpuReadHook = gpuReadHook
        self.gpuResultHook = gpuResultHook
        self.memoryReadHook = memoryReadHook
        self.diskReadHook = diskReadHook
        self.diskVolumesReadHook = diskVolumesReadHook
        self.batteryReadHook = batteryReadHook
        self.powerAdapterReadHook = powerAdapterReadHook
        self.thermalHook = thermalHook
        self.coreLoadReadHook = coreLoadReadHook
        self.topologyReadHook = topologyReadHook
        self.loadAverageReadHook = loadAverageReadHook
        self.diskIOReadHook = diskIOReadHook
        self.batteryHealthReadHook = batteryHealthReadHook
        self.processReadHook = processReadHook
        self.wifiReadHook = wifiReadHook
        self.smcSampleHook = smcSampleHook
        self.taskCountsReadHook = taskCountsReadHook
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
            cachedCoreKinds = nil
        }
        if !request.metrics.contains(.diskIO) {
            diskIOBaseline = nil
        }
        if !request.metrics.contains(.processes), !request.metrics.contains(.memoryTop) {
            processBaseline = nil
        }

        var partial = SystemMonitorPartial()
        let sampledAt = now()

        if request.sources.contains(.fast) {
            if request.metrics.contains(.cpu) {
                switch readCPU(request: request, sampledAt: sampledAt) {
                case .warmingUp:
                    partial.states[.cpu] = .warmingUp
                case .unavailable(let reason):
                    partial.cpu = .sampled(nil)
                    partial.states[.cpu] = .unavailable(reason)
                case .value(let value):
                    partial.cpu = .sampled(value)
                }
            }
            if request.metrics.contains(.network) {
                switch readNetwork(request: request, sampledAt: sampledAt) {
                case .warmingUp:
                    partial.states[.network] = .warmingUp
                case .unavailable(let reason):
                    partial.network = .sampled(nil)
                    partial.states[.network] = .unavailable(reason)
                case .value(let value):
                    let primary = SystemNetworkReader.primaryInterfaceName()
                    let address = SystemNetworkReader.localAddress(on: primary)
                    if let value {
                        partial.network = .sampled(
                            NetworkRate(
                                downBytesPerSecond: value.downBytesPerSecond,
                                upBytesPerSecond: value.upBytesPerSecond,
                                localAddress: address
                            )
                        )
                    } else {
                        partial.network = .sampled(nil)
                    }
                    partial.primaryInterface = .sampled(primary)
                    let isEthernet = primary.map(SystemNetworkReader.isEthernetInterface) ?? false
                    partial.primaryInterfaceIsEthernet = .sampled(isEthernet)
                }
            }
            if request.metrics.contains(.memory) {
                var memory: MemoryUsage? =
                    if let memoryReadHook { memoryReadHook() } else { memoryReader.read() }
                if var mem = memory, mem.pressure == nil {
                    if let pressure = memoryPressureReader.read() {
                        mem.pressure = pressure.level
                        mem.availablePercent = pressure.availablePercent
                        memory = mem
                    }
                }
                partial.memory = .sampled(memory)
                if memory == nil {
                    partial.states[.memory] = .unavailable(.readerFailed)
                }
            }
            if request.metrics.contains(.gpu) {
                let (gpu, detail, state) = readGPU()
                if let state {
                    partial.states[.gpu] = state
                    if case .unavailable = state {
                        partial.gpu = .sampled(gpu)
                    }
                } else if let gpu {
                    partial.gpu = .sampled(gpu)
                    partial.gpuDetail = .sampled(detail)
                } else {
                    partial.states[.gpu] = .warmingUp
                }
            }
            if request.metrics.contains(.cpuCores) {
                switch readCoreLoads(request: request, sampledAt: sampledAt) {
                case .warmingUp:
                    // Clear retained loads so merging/UI cannot show stale cores as live.
                    partial.cpuCores = .sampled(nil)
                    partial.states[.cpuCores] = .warmingUp
                case .unavailable(let reason):
                    partial.cpuCores = .sampled(nil)
                    partial.states[.cpuCores] = .unavailable(reason)
                case .value(let value):
                    partial.cpuCores = .sampled(value)
                }
                // Load average is independent of tick deltas; failure clears only this field.
                partial.cpuLoadAverage = .sampled(readLoadAverage())
            }
            if request.metrics.contains(.diskIO) {
                switch readDiskIO(request: request, sampledAt: sampledAt) {
                case .warmingUp:
                    partial.states[.diskIO] = .warmingUp
                case .unavailable(let reason):
                    partial.diskIO = .sampled(nil)
                    partial.states[.diskIO] = .unavailable(reason)
                case .value(let value):
                    partial.diskIO = .sampled(value)
                }
            }
        }

        // Task counts come from PROCESSOR_SET_LOAD_INFO. Read on .fast (cpu/processes)
        // or when only the processes source is due (no other fast consumer).
        let wantsTaskCounts =
            request.metrics.contains(.cpu)
            || request.metrics.contains(.processes)
            || request.metrics.contains(.memoryTop)
        let canReadTaskCounts =
            request.sources.contains(.fast) || request.sources.contains(.processes)
        if wantsTaskCounts, canReadTaskCounts {
            let counts: SystemTaskCounts? =
                if let taskCountsReadHook { taskCountsReadHook() }
                else { threadCountReader.read() }
            partial.taskCounts = .sampled(counts)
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
            // No internal and no UPS: leave battery state unset — panel hides the row.
            // UPS-only fills `battery.detail` with hasInternalBattery == false.
            var detail = request.metrics.contains(.battery) ? battery.detail : nil
            if request.readsPowerAdapter, detail?.onAC == true {
                detail?.adapter = if let powerAdapterReadHook {
                    powerAdapterReadHook()
                } else {
                    batteryReader.readAdapter()
                }
            }
            partial.power = .sampled(PowerReading(
                hasInternalBattery: battery.hasInternalBattery,
                battery: detail,
                thermal: request.metrics.contains(.thermal) ? thermal : .unknown
            ))
        }

        if request.sources.contains(.disk), request.metrics.contains(.disk) {
            let disk: DiskCapacity? =
                if let diskReadHook { diskReadHook() } else { diskReader.read() }
            partial.disk = .sampled(disk)
            let volumes = diskVolumesReadHook?() ?? diskReader.readVolumes()
            partial.diskVolumes = .sampled(volumes.isEmpty ? nil : volumes)
        }

        if request.sources.contains(.batteryHealth), request.metrics.contains(.batteryHealth) {
            let health: BatteryHealth? =
                if let batteryHealthReadHook { batteryHealthReadHook() }
                else { batteryHealthReader.read() }
            partial.batteryHealth = .sampled(health)
        }

        let wantsCPUProcessTop = request.metrics.contains(.processes)
        let wantsMemoryProcessTop = request.metrics.contains(.memoryTop)
        if request.sources.contains(.processes), wantsCPUProcessTop || wantsMemoryProcessTop {
            switch readProcessScan(
                request: request,
                sampledAt: sampledAt,
                wantsCPUTop: wantsCPUProcessTop,
                wantsMemoryTop: wantsMemoryProcessTop
            ) {
            case .unavailable(let reason):
                if wantsCPUProcessTop {
                    partial.processes = .sampled(nil)
                    partial.states[.processes] = .unavailable(reason)
                }
                if wantsMemoryProcessTop || wantsCPUProcessTop {
                    // Process failure must not poison memory bars; only clear the Top-5 column.
                    partial.memoryTopProcesses = .sampled(nil)
                    if wantsMemoryProcessTop {
                        partial.states[.memoryTop] = .unavailable(reason)
                    }
                }
            case .scanned(let scan):
                if wantsCPUProcessTop {
                    switch scan.cpu {
                    case .warmingUp:
                        partial.states[.processes] = .warmingUp
                    case .unavailable(let reason):
                        partial.processes = .sampled(nil)
                        partial.states[.processes] = .unavailable(reason)
                    case .value(let value):
                        partial.processes = .sampled(value)
                    }
                }
                if wantsMemoryProcessTop || wantsCPUProcessTop {
                    partial.memoryTopProcesses = .sampled(scan.memoryTop)
                }
            }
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
        cachedCoreKinds = nil
        diskIOBaseline = nil
        processBaseline = nil
        gpuUnsupported = false
        consecutiveGPUUnsupported = 0
        lastGPUUnsupportedProbeAt = nil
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

    private func readCPU(request: SystemMonitorRequest, sampledAt: Double) -> RateOutcome<Double> {
        let current: CPUTicks? = if let cpuReadHook { cpuReadHook() } else { cpuReader.read() }
        guard let current else {
            cpuBaseline = nil
            return .unavailable(.readerFailed)
        }
        defer { cpuBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return .warmingUp
        }
        guard let baseline = cpuBaseline else { return .warmingUp }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return .warmingUp
        }
        return .value(SystemLoadDelta.cpu(previous: baseline.ticks, current: current))
    }

    private func readNetwork(
        request: SystemMonitorRequest,
        sampledAt: Double
    ) -> RateOutcome<NetworkRate> {
        let current: [NetworkInterfaceCounters]? =
            if let networkReadHook { networkReadHook() } else { networkReader.read() }
        guard let current else {
            networkBaseline = nil
            return .unavailable(.readerFailed)
        }
        if current.isEmpty {
            defer { networkBaseline = (current, sampledAt) }
            return .unavailable(.noPhysicalInterface)
        }
        defer { networkBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return .warmingUp
        }
        guard let baseline = networkBaseline else { return .warmingUp }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return .warmingUp
        }
        // Zero elapsed (same-tick re-sample after plan expand) or no comparable
        // interfaces: keep the prior rate via warmingUp instead of sampled(nil).
        guard let rate = SystemMonitorDelta.networkRate(
            previous: baseline.counters,
            current: current,
            elapsed: sampledAt - baseline.at
        ) else {
            return .warmingUp
        }
        return .value(rate)
    }

    private func readCoreLoads(
        request: SystemMonitorRequest,
        sampledAt: Double
    ) -> RateOutcome<CoreLoads> {
        let current: [CPUTicks]? =
            if let coreLoadReadHook { coreLoadReadHook() } else { coreLoadReader.read() }
        guard let current else {
            coreBaseline = nil
            cachedCoreKinds = nil
            return .unavailable(.readerFailed)
        }
        if let baseline = coreBaseline, baseline.ticks.count != current.count {
            coreBaseline = nil
            cachedCoreKinds = nil
        }
        let kinds = resolveCoreKinds(expectedCount: current.count)
        defer { coreBaseline = (current, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return .warmingUp
        }
        guard let baseline = coreBaseline else { return .warmingUp }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            // Stale baseline: re-warm and re-validate topology on the next sample.
            cachedCoreKinds = nil
            return .warmingUp
        }
        guard let delta = SystemMonitorDelta.coreLoads(previous: baseline.ticks, current: current)
        else {
            return .value(nil)
        }
        return .value(CoreLoads(values: delta.values, kinds: kinds))
    }

    private func resolveCoreKinds(expectedCount: Int) -> [CoreKind] {
        if let cached = cachedCoreKinds, cached.count == expectedCount {
            return cached.kinds
        }
        let kinds: [CoreKind]
        if let topologyReadHook {
            kinds = topologyReadHook(expectedCount)
        } else {
            kinds = topologyReader.read(expectedCount: expectedCount)
        }
        let normalized: [CoreKind]
        if kinds.count == expectedCount {
            normalized = kinds
        } else {
            normalized = Array(repeating: .unknown, count: expectedCount)
        }
        cachedCoreKinds = (expectedCount, normalized)
        return normalized
    }

    private func readLoadAverage() -> CPULoadAverage? {
        if let loadAverageReadHook { return loadAverageReadHook() }
        var samples = [Double](repeating: 0, count: 3)
        let count = getloadavg(&samples, 3)
        guard count == 3 else { return nil }
        return CPULoadAverage(one: samples[0], five: samples[1], fifteen: samples[2])
    }

    private func readDiskIO(
        request: SystemMonitorRequest,
        sampledAt: Double
    ) -> RateOutcome<DiskIORate> {
        let current: (read: UInt64, write: UInt64)? =
            if let diskIOReadHook { diskIOReadHook() } else { diskIOReader.read() }
        guard let current else {
            diskIOBaseline = nil
            return .unavailable(.readerFailed)
        }
        defer { diskIOBaseline = (current.read, current.write, sampledAt) }

        guard let period = period(for: .fast, request: request) else {
            return .warmingUp
        }
        guard let baseline = diskIOBaseline else { return .warmingUp }
        if SystemMonitorCadence.shouldRebuildBaseline(
            gap: sampledAt - baseline.at,
            period: period
        ) {
            return .warmingUp
        }
        return .value(SystemMonitorDelta.diskIORate(
            previousRead: baseline.read,
            previousWrite: baseline.write,
            currentRead: current.read,
            currentWrite: current.write,
            elapsed: sampledAt - baseline.at
        ))
    }

    private struct ProcessScan {
        var cpu: RateOutcome<[ProcessUsage]>
        var memoryTop: [ProcessUsage]
    }

    private enum ProcessScanOutcome {
        case unavailable(SystemMonitorUnavailable)
        case scanned(ProcessScan)
    }

    /// One PID list walk shared by CPU Top-5 and memory footprint Top-5.
    private func readProcessScan(
        request: SystemMonitorRequest,
        sampledAt: Double,
        wantsCPUTop: Bool,
        wantsMemoryTop: Bool
    ) -> ProcessScanOutcome {
        let current: [Int32: ProcessSample]? =
            if let processReadHook { processReadHook() } else { processReader.read() }
        guard let current else {
            processBaseline = nil
            return .unavailable(.readerFailed)
        }
        // Always compute footprint Top-5 on a process scan so the processes
        // disclosure can switch CPU｜記憶體 without a second PID walk (F7).
        _ = wantsMemoryTop
        let memoryTop = SystemMonitorDelta.processMemoryTop(current: current, limit: 5)

        let previousBaseline = processBaseline
        defer {
            processBaseline = (
                Dictionary(uniqueKeysWithValues: current.map { ($0.key, $0.value.cpuNanos) }),
                sampledAt
            )
        }

        let cpuOutcome: RateOutcome<[ProcessUsage]>
        if wantsCPUTop {
            guard let period = period(for: .processes, request: request) else {
                cpuOutcome = .warmingUp
                return .scanned(ProcessScan(cpu: cpuOutcome, memoryTop: memoryTop))
            }
            guard let baseline = previousBaseline else {
                cpuOutcome = .warmingUp
                return .scanned(ProcessScan(cpu: cpuOutcome, memoryTop: memoryTop))
            }
            if SystemMonitorCadence.shouldRebuildBaseline(
                gap: sampledAt - baseline.at,
                period: period
            ) {
                cpuOutcome = .warmingUp
            } else {
                cpuOutcome = .value(SystemMonitorDelta.processTop(
                    previous: baseline.values,
                    current: current,
                    elapsed: sampledAt - baseline.at,
                    limit: 5
                ))
            }
        } else {
            cpuOutcome = .warmingUp
        }
        return .scanned(ProcessScan(cpu: cpuOutcome, memoryTop: memoryTop))
    }

    private func readGPU() -> (
        SystemMonitorGPU?,
        SystemMonitorGPUDetail?,
        SystemMonitorReadState?
    ) {
        let sampledAt = now()
        if let hook = gpuReadHook {
            if gpuUnsupported {
                if shouldForceGPUProbe(at: sampledAt) {
                    lastGPUUnsupportedProbeAt = sampledAt
                    return interpretGPUReading(hook(true), detail: nil, sampledAt: sampledAt)
                }
                return (.unsupported, nil, .unavailable(.gpuNotExposed))
            }
            return interpretGPUReading(hook(false), detail: nil, sampledAt: sampledAt)
        }
        if gpuUnsupported {
            if shouldForceGPUProbe(at: sampledAt) {
                lastGPUUnsupportedProbeAt = sampledAt
                let result = gpuResultHook?(true, true)
                    ?? gpuReader.read(forceProbe: true, previouslyUnsupported: true)
                return interpretGPUResult(result, sampledAt: sampledAt)
            }
            return (.unsupported, nil, .unavailable(.gpuNotExposed))
        }
        let result = gpuResultHook?(false, false)
            ?? gpuReader.read(forceProbe: false, previouslyUnsupported: false)
        return interpretGPUResult(result, sampledAt: sampledAt)
    }

    private func shouldForceGPUProbe(at sampledAt: Double) -> Bool {
        guard let last = lastGPUUnsupportedProbeAt else { return true }
        return sampledAt - last >= 60
    }

    private func interpretGPUResult(
        _ result: SystemGPUReadResult,
        sampledAt: Double
    ) -> (SystemMonitorGPU?, SystemMonitorGPUDetail?, SystemMonitorReadState?) {
        switch result.reading {
        case .value(let percent):
            consecutiveGPUUnsupported = 0
            gpuUnsupported = false
            lastGPUUnsupportedProbeAt = nil
            return (.percent(percent), result.detail, nil)
        case .unsupported:
            return noteGPUUnsupported(sampledAt: sampledAt)
        case .unavailable:
            // Device present but stats briefly unreadable — never sticky-lock.
            clearGPUUnsupportedLatch()
            return (nil, nil, .unavailable(.readerFailed))
        }
    }

    private func interpretGPUReading(
        _ value: SystemMonitorGPU?,
        detail: SystemMonitorGPUDetail?,
        sampledAt: Double
    ) -> (SystemMonitorGPU?, SystemMonitorGPUDetail?, SystemMonitorReadState?) {
        switch value {
        case .percent(let percent):
            consecutiveGPUUnsupported = 0
            gpuUnsupported = false
            lastGPUUnsupportedProbeAt = nil
            return (.percent(percent), detail, nil)
        case .unsupported:
            return noteGPUUnsupported(sampledAt: sampledAt)
        case nil:
            // Hook nil == device-present unavailable (same as SystemGPUReader).
            clearGPUUnsupportedLatch()
            return (nil, nil, .unavailable(.readerFailed))
        }
    }

    private func clearGPUUnsupportedLatch() {
        consecutiveGPUUnsupported = 0
        gpuUnsupported = false
        lastGPUUnsupportedProbeAt = nil
    }

    private func noteGPUUnsupported(
        sampledAt: Double
    ) -> (SystemMonitorGPU?, SystemMonitorGPUDetail?, SystemMonitorReadState?) {
        consecutiveGPUUnsupported += 1
        if consecutiveGPUUnsupported >= 3 {
            gpuUnsupported = true
            lastGPUUnsupportedProbeAt = sampledAt
            return (.unsupported, nil, .unavailable(.gpuNotExposed))
        }
        return (nil, nil, .warmingUp)
    }
}
