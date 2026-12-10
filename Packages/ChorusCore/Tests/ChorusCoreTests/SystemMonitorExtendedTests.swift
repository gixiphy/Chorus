import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorExtended")
struct SystemMonitorExtendedTests {
    @Test func newMetricsNotInDefaultAndStayOffForLegacyJSON() throws {
        let defaults = SystemMonitorConfiguration.default.enabledMetrics
        #expect(!defaults.contains(.cpuCores))
        #expect(!defaults.contains(.diskIO))
        #expect(!defaults.contains(.batteryHealth))
        #expect(!defaults.contains(.processes))
        #expect(!defaults.contains(.wifiSignal))
        #expect(!defaults.contains(.temperatures))
        #expect(!defaults.contains(.fans))
        #expect(!defaults.contains(.memoryTop))

        let legacy = """
        {"enabledMetrics":["cpu","gpu","memory","disk","network","battery","thermal"],"interval":2}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: legacy)
        #expect(!decoded.enabledMetrics.contains(.cpuCores))
        #expect(!decoded.enabledMetrics.contains(.diskIO))
        #expect(!decoded.enabledMetrics.contains(.batteryHealth))
        #expect(!decoded.enabledMetrics.contains(.processes))
        #expect(!decoded.enabledMetrics.contains(.wifiSignal))
        #expect(!decoded.enabledMetrics.contains(.temperatures))
        #expect(!decoded.enabledMetrics.contains(.fans))
        #expect(!decoded.enabledMetrics.contains(.memoryTop))
    }

    @Test func savedMemoryTopMetricStillDecodes() throws {
        let data = Data(#"{"enabledMetrics":["memory","memoryTop"]}"#.utf8)
        let legacy = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: data)
        #expect(legacy.enabledMetrics == [.memory, .memoryTop])
        let plan = SystemMonitorCadence.plan(.init(
            enabled: true, menuOpen: false, sectionExpanded: true, configuration: legacy,
            statusItemDetailOpen: true, detailExpanded: [.memory, .memoryTop]
        ))
        guard case .active(let schedule) = plan else {
            Issue.record("expected memory sampling")
            return
        }
        #expect(schedule.metrics == [.memory])
        #expect(schedule.sources == [.fast])
    }

    @Test func coreLoadsPerCoreAndHandlesMismatchOrRegression() {
        let previous = [
            CPUTicks(user: 10, system: 0, nice: 0, idle: 10),
            CPUTicks(user: 5, system: 0, nice: 0, idle: 15),
        ]
        let current = [
            CPUTicks(user: 20, system: 0, nice: 0, idle: 20),
            CPUTicks(user: 10, system: 0, nice: 0, idle: 20),
        ]
        let loads = SystemMonitorDelta.coreLoads(previous: previous, current: current)
        #expect(loads?.values.count == 2)
        #expect(loads?.values[0] == 50)
        #expect(loads?.values[1] == 50)
        #expect(loads?.kinds == [.unknown, .unknown])

        #expect(SystemMonitorDelta.coreLoads(
            previous: previous,
            current: [current[0]]
        ) == nil)

        let regressed = [
            CPUTicks(user: 5, system: 0, nice: 0, idle: 10),
            CPUTicks(user: 10, system: 0, nice: 0, idle: 20),
        ]
        let withNil = SystemMonitorDelta.coreLoads(previous: previous, current: regressed)
        #expect(withNil?.values[0] == nil)
        #expect(withNil?.values[1] == 50)
    }

    @Test func coreLoadsKindsAverageAndLengthGuard() {
        let matched = CoreLoads(
            values: [10, 20, nil, 40, 50],
            kinds: [.efficiency, .efficiency, .efficiency, .performance, .performance]
        )
        #expect(matched.average(for: .efficiency) == 15)
        #expect(matched.average(for: .performance) == 45)
        #expect(matched.average(for: .super) == nil)
        #expect(matched.indices(for: .efficiency) == [0, 1, 2])

        let mismatched = CoreLoads(values: [1, 2, 3], kinds: [.efficiency])
        #expect(mismatched.kinds == [.unknown, .unknown, .unknown])

        let legacy = CoreLoads([7, 8])
        #expect(legacy.kinds == [.unknown, .unknown])
    }

    @Test func cadenceAddsCPUCoresOnlyWhenCPUExpanded() {
        func plan(
            metrics: Set<SystemMonitorMetric>,
            expanded: Set<SystemMonitorMetric>
        ) -> SystemMonitorSchedule? {
            let inputs = SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: SystemMonitorConfiguration(enabledMetrics: metrics),
                statusItemDetailOpen: true,
                detailExpanded: expanded
            )
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                return nil
            }
            return schedule
        }

        // Legacy cpuCores prefs alone must not schedule cores.
        let legacyOn = plan(metrics: [.cpu, .cpuCores], expanded: [])
        #expect(legacyOn?.metrics.contains(.cpuCores) != true)
        #expect(legacyOn?.metrics.contains(.cpu) == true)

        let collapsed = plan(metrics: [.cpu], expanded: [.memory])
        #expect(collapsed?.metrics.contains(.cpuCores) != true)

        let expanded = plan(metrics: [.cpu], expanded: [.cpu])
        #expect(expanded?.metrics.contains(.cpuCores) == true)
        #expect(expanded?.sources.contains(.fast) == true)

        let noCPU = plan(metrics: [.memory, .cpuCores], expanded: [.cpu])
        #expect(noCPU?.metrics.contains(.cpuCores) != true)
    }

    @Test func cadenceScansProcessesOnlyWhenProcessesExpanded() {
        func plan(
            metrics: Set<SystemMonitorMetric>,
            expanded: Set<SystemMonitorMetric>
        ) -> SystemMonitorSchedule? {
            let inputs = SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: SystemMonitorConfiguration(enabledMetrics: metrics),
                statusItemDetailOpen: true,
                detailExpanded: expanded
            )
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                return nil
            }
            return schedule
        }

        let memoryOnlyCollapsed = plan(metrics: [.memory], expanded: [])
        #expect(memoryOnlyCollapsed?.sources.contains(.processes) != true)
        #expect(memoryOnlyCollapsed?.metrics.contains(.memoryTop) != true)

        let memoryOnlyExpanded = plan(metrics: [.memory], expanded: [.memory])
        #expect(memoryOnlyExpanded?.sources.contains(.processes) != true)
        #expect(memoryOnlyExpanded?.metrics.contains(.memoryTop) != true)
        #expect(memoryOnlyExpanded?.metrics.contains(.processes) != true)

        // Collapsed processes still need the task-count summary.
        #expect(plan(metrics: [.processes], expanded: [])?.sources == [.fast])

        let processesExpanded = plan(metrics: [.processes], expanded: [.processes])
        #expect(processesExpanded?.sources.contains(.processes) == true)
        #expect(processesExpanded?.metrics.contains(.processes) == true)

        // With another fast metric, collapsed processes keeps the metric but not the PID source.
        let processesCollapsedWithMemory = plan(metrics: [.memory, .processes], expanded: [])
        #expect(processesCollapsedWithMemory?.sources.contains(.processes) != true)
        #expect(processesCollapsedWithMemory?.metrics.contains(.processes) == true)
        #expect(processesCollapsedWithMemory?.sources.contains(.fast) == true)

        let both = plan(
            metrics: [.memory, .processes],
            expanded: [.memory, .processes]
        )
        #expect(both?.sources.contains(.processes) == true)
        #expect(both?.metrics.contains(.memoryTop) != true)
        #expect(both?.metrics.contains(.processes) == true)
    }

    @Test func processMemoryTopRanksFootprintIncludingIdleCPU() {
        let current: [Int32: ProcessSample] = [
            10: ProcessSample(cpuNanos: 0, name: "idle-big", memoryBytes: 5_000, startIdentity: 100),
            11: ProcessSample(cpuNanos: 9_000_000_000, name: "busy-small", memoryBytes: 100, startIdentity: 100),
            12: ProcessSample(cpuNanos: 0, name: "idle-mid", memoryBytes: 2_000, startIdentity: 100),
            13: ProcessSample(cpuNanos: 1, name: "no-mem", startIdentity: 100),
            14: ProcessSample(cpuNanos: 0, name: "tie-a", memoryBytes: 1_000, startIdentity: 100),
            15: ProcessSample(cpuNanos: 0, name: "tie-b", memoryBytes: 1_000, startIdentity: 100),
        ]
        let top = SystemMonitorDelta.processRankings(current: current).memory.rows
        #expect(top.map(\.pid) == [10, 12, 14, 15, 11])
        #expect(top.map(\.memoryBytes) == [5_000, 2_000, 1_000, 1_000, 100])
        #expect(top.contains(where: { $0.memoryBytes == nil }) == false)
    }

    @Test func memoryCompositionFractionsExcludeCachedFromUsed() {
        let usage = MemoryUsage(
            totalBytes: 100,
            usedBytes: 60,
            compressedBytes: 20,
            swapUsedBytes: 5,
            appBytes: 30,
            wiredBytes: 10,
            cachedBytes: 40
        )
        let composition = usage.compositionFractions()
        #expect(abs(composition.app - 0.30) < 1e-9)
        #expect(abs(composition.wired - 0.10) < 1e-9)
        #expect(abs(composition.compressed - 0.20) < 1e-9)
        #expect(abs(composition.remainder - 0.40) < 1e-9)
        #expect(abs(composition.cached - 0.40) < 1e-9)
        #expect(abs((composition.app + composition.wired + composition.compressed + composition.remainder) - 1) < 1e-9)

        let zero = MemoryUsage(
            totalBytes: 0,
            usedBytes: 0,
            compressedBytes: 1,
            swapUsedBytes: 0,
            appBytes: 1,
            wiredBytes: 1,
            cachedBytes: 1
        )
        let empty = zero.compositionFractions()
        #expect(empty.app == 0)
        #expect(empty.wired == 0)
        #expect(empty.compressed == 0)
        #expect(empty.remainder == 0)
        #expect(empty.cached == 0)
    }

    @Test func processTopSortsLimitsAndSkipsMissingOrNew() {
        let previous = Dictionary(uniqueKeysWithValues: [Int32(1), 2, 3, 99].map {
            ($0, ProcessSample(cpuNanos: 0, name: nil, startIdentity: 100))
        })
        let current: [Int32: ProcessSample] = [
            1: ProcessSample(cpuNanos: 1_000_000_000, name: "a", memoryBytes: 2048, startIdentity: 100),
            2: ProcessSample(cpuNanos: 500_000_000, name: "b", startIdentity: 100),
            3: ProcessSample(cpuNanos: 0, name: "c", startIdentity: 100),
            4: ProcessSample(cpuNanos: 9_000_000_000, name: "new", startIdentity: 100),
        ]
        let top = SystemMonitorDelta.processRankings(
            previous: previous,
            current: current,
            elapsed: 2,
            limit: 2
        ).cpu.rows
        #expect(top.map(\.pid) == [1, 2])
        #expect(top[0].cpuPercent == 50)
        #expect(top[1].cpuPercent == 25)
        #expect(top[0].name == "a")
        #expect(top[0].memoryBytes == 2048)
        #expect(top[1].memoryBytes == nil)

        #expect(SystemMonitorDelta.processRankings(
            previous: previous,
            current: current,
            elapsed: 0,
            limit: 5
        ).cpu == .warmingUp)
    }

    @Test func processRankingsMatchIdentityAndValidateEachCounter() {
        func sample(
            _ cpu: UInt64, start: UInt64 = 10, read: UInt64? = 500, write: UInt64? = 100,
            energy: UInt64? = 1_000_000_000
        ) -> ProcessSample {
            ProcessSample(
                cpuNanos: cpu, name: nil, startIdentity: start,
                diskBytesRead: read, diskBytesWritten: write, energyNanojoules: energy
            )
        }

        let previous: [Int32: ProcessSample] = (1...5).reduce(into: [:]) { $0[$1] = sample(100) }
        let current: [Int32: ProcessSample] = [
            1: sample(3_000_000_100, read: 1_100, energy: 2_000_000_000),
            2: sample(200, read: 1_000, write: 200, energy: 2_000_000_000),
            3: sample(9_000_000_000, start: 11, read: 9_000, energy: 18_000_000_000),
            4: sample(99, read: 499, write: 2_000, energy: 999_999_999),
            5: sample(100, read: nil, energy: nil),
            6: sample(9_000_000_000, read: 9_000, energy: 18_000_000_000),
        ]
        let ranks = SystemMonitorDelta.processRankings(previous: previous, current: current, elapsed: 2)
        #expect(ranks.cpu.rows.map(\.pid) == [1, 2])
        #expect(ranks.cpu.rows.first?.cpuPercent == 150)
        #expect(ranks.disk.rows.map(\.pid) == [1, 2])
        #expect(ranks.disk.rows.first?.diskBytesPerSecond == 300)
        #expect(ranks.energy.rows.map(\.pid) == [1, 2])
        #expect(ranks.energy.rows.first?.powerWatts.map { $0 * 1000 } == 500)

        let idle = SystemMonitorDelta.processRankings(previous: previous, current: [1: sample(100)], elapsed: 2)
        #expect(idle.cpu == .noActivity)
        #expect(idle.disk == .noActivity)
        #expect(idle.energy == .noActivity)
        #expect(idle.memory == .unavailable)

        let lost = SystemMonitorDelta.processRankings(
            previous: previous, current: [4: sample(99, read: 499, write: 2_000, energy: 999_999_999)],
            elapsed: 2
        )
        #expect(lost.cpu == .unavailable)
        #expect(lost.disk == .unavailable)
        #expect(lost.energy == .unavailable)
    }

    @Test func batteryHealthPercentAndDiskIORate() {
        #expect(SystemMonitorDelta.batteryHealthPercent(max: 4500, design: 5000) == 90)
        #expect(SystemMonitorDelta.batteryHealthPercent(max: 4500, design: 0) == nil)

        #expect(SystemMonitorDelta.diskIORate(
            previousRead: 100,
            previousWrite: 50,
            currentRead: 200,
            currentWrite: 150,
            elapsed: 1
        ) == DiskIORate(readBytesPerSecond: 100, writeBytesPerSecond: 100))

        #expect(SystemMonitorDelta.diskIORate(
            previousRead: 200,
            previousWrite: 50,
            currentRead: 100,
            currentWrite: 150,
            elapsed: 1
        ) == nil)
    }

    @Test func cadenceSchedulesExtendedSources() {
        func plan(
            metrics: Set<SystemMonitorMetric>,
            expanded: Set<SystemMonitorMetric> = []
        ) -> SystemMonitorSchedule? {
            let inputs = SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: SystemMonitorConfiguration(
                    enabledMetrics: metrics
                ),
                statusItemDetailOpen: true,
                detailExpanded: expanded
            )
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                return nil
            }
            return schedule
        }

        // The fast source can read task counts with the PID scan off.
        #expect(plan(metrics: [.processes])?.sources == [.fast])
        let processes = plan(metrics: [.processes], expanded: [.processes])
        #expect(processes?.sources == [.processes])
        #expect(processes?.period(of: .processes) == 3)

        let wifi = plan(metrics: [.wifiSignal])
        #expect(wifi?.sources == [.wifi])
        #expect(wifi?.period(of: .wifi) == 10)

        let health = plan(metrics: [.batteryHealth])
        #expect(health?.sources == [.batteryHealth])
        #expect(health?.period(of: .batteryHealth) == 60)
    }

    @Test func cadenceSchedulesSMCOnlyWhenEnabledAndNotBlocked() {
        func plan(
            smcEnabled: Bool,
            smcBlocked: Bool = false,
            statusItem: Bool = false,
            metrics: Set<SystemMonitorMetric> = [.cpu]
        ) -> SystemMonitorSchedule? {
            let inputs = SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: SystemMonitorConfiguration(
                    enabledMetrics: metrics
                ),
                statusItemEnabled: statusItem,
                statusItemVisible: statusItem,
                smcEnabled: smcEnabled,
                smcBlocked: smcBlocked,
                statusItemDetailOpen: !statusItem
            )
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                return nil
            }
            return schedule
        }

        let off = plan(smcEnabled: false)
        #expect(off?.sources.contains(.smc) != true)

        let on = plan(smcEnabled: true)
        #expect(on?.sources.contains(.smc) == true)
        #expect(on?.metrics.contains(.temperatures) == true)
        #expect(on?.metrics.contains(.fans) == true)
        #expect(on?.period(of: .smc) == 5)

        let blocked = plan(smcEnabled: true, smcBlocked: true)
        #expect(blocked?.sources.contains(.smc) != true)

        // Status-item TEMP column with SMC on keeps sampling after the panel closes.
        let statusOnlyWithTemp = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.cpu]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.cpu, .thermal],
            smcEnabled: true,
            statusItemDetailOpen: false
        )
        guard case .active(let statusPlan) = SystemMonitorCadence.plan(statusOnlyWithTemp) else {
            Issue.record("expected active status-item plan")
            return
        }
        #expect(statusPlan.sources.contains(.smc))
        #expect(statusPlan.metrics.contains(.temperatures))

        // Status item without TEMP must not schedule SMC.
        let statusOnlyNoTemp = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.cpu]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.cpu, .gpu],
            smcEnabled: true,
            statusItemDetailOpen: false
        )
        guard case .active(let noTempPlan) = SystemMonitorCadence.plan(statusOnlyNoTemp) else {
            Issue.record("expected active status-item plan without TEMP")
            return
        }
        #expect(!noTempPlan.sources.contains(.smc))
    }

    @Test("Top-process label falls back app → process → pid, never pid-xxxx")
    func processDisplayNameFallback() {
        #expect(ProcessDisplayName.resolve(appName: "Xcode", processName: "Xcode", pid: 9) == .app("Xcode"))
        #expect(ProcessDisplayName.resolve(appName: nil, processName: "node", pid: 9) == .process("node"))
        #expect(ProcessDisplayName.resolve(appName: "  ", processName: "node", pid: 9) == .process("node"))
        let pid = ProcessDisplayName.resolve(appName: nil, processName: "", pid: 14978)
        #expect(pid == .pid(14978))
        #expect(pid.text == "pid 14978")
        #expect(!pid.text.contains("pid-"))
    }

    @Test("CPU and memory emphasis thresholds: 50/100 % and 1/4 GB")
    func processUsageLevels() {
        #expect(ProcessUsageLevel.cpu(49.9) == .normal)
        #expect(ProcessUsageLevel.cpu(50) == .warn)
        #expect(ProcessUsageLevel.cpu(99.9) == .warn)
        #expect(ProcessUsageLevel.cpu(100) == .hot)
        #expect(ProcessUsageLevel.cpu(.nan) == .normal)
        let gib: UInt64 = 1 << 30
        #expect(ProcessUsageLevel.memory(nil) == .normal)
        #expect(ProcessUsageLevel.memory(gib - 1) == .normal)
        #expect(ProcessUsageLevel.memory(gib) == .warn)
        #expect(ProcessUsageLevel.memory(4 * gib - 1) == .warn)
        #expect(ProcessUsageLevel.memory(4 * gib) == .hot)
    }

    @Test("Per-process memory uses binary units like Activity Monitor")
    func processMemoryFormatting() {
        #expect(SystemMonitorFormatting.memory(512) == "512 B")
        #expect(SystemMonitorFormatting.memory(12 * 1024) == "12 KB")
        #expect(SystemMonitorFormatting.memory(412 * 1024 * 1024) == "412 MB")
        #expect(SystemMonitorFormatting.memory(1_535_500_000) == "1.43 GB")
        #expect(SystemMonitorFormatting.memory(1023 * 1024 * 1024 + 900 * 1024) == "1.00 GB")
        #expect(SystemMonitorFormatting.memory(12 << 30) == "12.0 GB")
    }

    @Test func wifiSignalBarClampsMinus90ToMinus30() {
        #expect(WiFiSignal.signalBarFraction(rssi: -90) == 0)
        #expect(WiFiSignal.signalBarFraction(rssi: -30) == 1)
        #expect(abs((WiFiSignal.signalBarFraction(rssi: -60) ?? -1) - 0.5) < 0.0001)
        #expect(WiFiSignal.signalBarFraction(rssi: -100) == 0)
        #expect(WiFiSignal.signalBarFraction(rssi: -10) == 1)
        #expect(WiFiSignal.signalBarFraction(rssi: nil) == nil)
    }

    @Test func orderedDiskVolumesRootFirstAndDedupes() {
        let root = DiskVolumeInfo(
            id: "root-id",
            path: "/",
            capacity: DiskCapacity(availableBytes: 50, totalBytes: 100, volumeName: "Macintosh HD"),
            isRoot: true,
            isExternal: false
        )
        let alias = DiskVolumeInfo(
            id: "root-id",
            path: "/System/Volumes/Data",
            capacity: DiskCapacity(availableBytes: 50, totalBytes: 100, volumeName: "Data"),
            isRoot: false,
            isExternal: false
        )
        let external = DiskVolumeInfo(
            id: "ext-1",
            path: "/Volumes/Backup",
            capacity: DiskCapacity(availableBytes: 10, totalBytes: 200, volumeName: "Backup"),
            isRoot: false,
            isExternal: true
        )
        let secondExternal = DiskVolumeInfo(
            id: "ext-2",
            path: "/Volumes/Archive",
            capacity: external.capacity,
            isRoot: false,
            isExternal: true
        )
        let ordered = SystemMonitorDelta.orderedDiskVolumes([secondExternal, external, alias, root, external])
        #expect(ordered == [root, secondExternal, external])
        let reordered = SystemMonitorDelta.orderedDiskVolumes([external, alias, secondExternal, root])
        #expect(reordered == [root, external, secondExternal])
        #expect(ordered.contains(where: { $0.isExternal }))
    }
}
