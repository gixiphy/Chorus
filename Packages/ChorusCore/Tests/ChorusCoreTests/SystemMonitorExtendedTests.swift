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

        let legacy = """
        {"enabledMetrics":["cpu","gpu","memory","disk","network","battery","thermal"],"interval":2}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: legacy)
        #expect(!decoded.enabledMetrics.contains(.cpuCores))
        #expect(!decoded.enabledMetrics.contains(.diskIO))
        #expect(!decoded.enabledMetrics.contains(.batteryHealth))
        #expect(!decoded.enabledMetrics.contains(.processes))
        #expect(!decoded.enabledMetrics.contains(.wifiSignal))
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

    @Test func processTopSortsLimitsAndSkipsMissingOrNew() {
        let previous: [Int32: UInt64] = [
            1: 0,
            2: 0,
            3: 0,
            99: 0,
        ]
        let current: [Int32: (cpuNanos: UInt64, name: String)] = [
            1: (1_000_000_000, "a"),
            2: (500_000_000, "b"),
            3: (0, "c"),
            4: (9_000_000_000, "new"),
        ]
        let top = SystemMonitorDelta.processTop(
            previous: previous,
            current: current,
            elapsed: 2,
            limit: 2
        )
        #expect(top.map(\.pid) == [1, 2])
        #expect(top[0].cpuPercent == 50)
        #expect(top[1].cpuPercent == 25)
        #expect(top[0].name == "a")

        #expect(SystemMonitorDelta.processTop(
            previous: previous,
            current: current,
            elapsed: 0,
            limit: 5
        ).isEmpty)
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
        func plan(metrics: Set<SystemMonitorMetric>, interval: SystemMonitorInterval = .one)
            -> SystemMonitorSchedule?
        {
            let inputs = SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: true,
                sectionExpanded: true,
                configuration: SystemMonitorConfiguration(
                    enabledMetrics: metrics,
                    interval: interval
                )
            )
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                return nil
            }
            return schedule
        }

        let processes = plan(metrics: [.processes], interval: .one)
        #expect(processes?.sources == [.processes])
        #expect(processes?.period(of: .processes) == 3)

        let processesFive = plan(metrics: [.processes], interval: .five)
        #expect(processesFive?.period(of: .processes) == 5)

        let wifi = plan(metrics: [.wifiSignal])
        #expect(wifi?.sources == [.wifi])
        #expect(wifi?.period(of: .wifi) == 10)

        let health = plan(metrics: [.batteryHealth])
        #expect(health?.sources == [.batteryHealth])
        #expect(health?.period(of: .batteryHealth) == 60)
    }
}
