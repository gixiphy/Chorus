import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorStatusItem")
struct SystemMonitorStatusItemTests {
    @Test func defaultsKeepSevenMetricsWithoutTruncation() throws {
        #expect(SystemMonitorStatusItemConfiguration.default.enabled == true)
        #expect(SystemMonitorStatusItemConfiguration.default.metrics == [.cpu, .thermal, .gpu, .battery])

        let json = """
        {"enabled":true,"metrics":["cpu","memory","network","gpu","disk","battery","thermal","cpu"]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: json)
        #expect(decoded.enabled)
        #expect(decoded.metrics == [.cpu, .memory, .network, .gpu, .disk, .battery, .thermal])

        let filtered = SystemMonitorStatusItemConfiguration.sanitize([
            .cpu, .processes, .disk, .cpuCores, .thermal,
        ])
        #expect(filtered == [.cpu, .disk, .thermal])
    }

    @Test func statusTitleUsesDashWhenMissing() {
        let title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: nil,
            configuration: .init(enabled: true, metrics: [.cpu, .memory, .disk, .thermal])
        )
        #expect(title.contains("CPU —"))
        #expect(title.contains("MEM —"))
        #expect(title.contains("DISK —"))
        #expect(title.contains("TEMP —"))

        let withCPU = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: SystemMonitorSnapshot(cpu: 23.4),
            configuration: .init(enabled: true, metrics: [.cpu, .memory])
        )
        #expect(withCPU.hasPrefix("CPU 23%"))
        #expect(withCPU.contains("MEM —"))
    }

    @Test func stackColumnsFollowSelection() {
        let snap = SystemMonitorSnapshot(
            cpu: 34,
            gpu: .percent(18),
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 8, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .nominal
            )
        )
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.cpu, .thermal, .gpu, .battery]),
            smcCelsius: nil
        )
        #expect(columns.map(\.header) == ["CPU", "TEMP", "GPU", "BAT"])
        #expect(columns.last?.tint == .critical)
        #expect(columns.last?.isBatteryCapsule == true)

        let withSMC = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.thermal]),
            smcCelsius: 52
        )
        #expect(withSMC.first?.value == "52°C")
    }

    @Test func cadenceStatusItemConsumerAndOcclusion() {
        let base = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(
                enabledMetrics: [.cpu, .memory, .disk]
            ),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemOccluded: false,
            statusItemMetrics: [.cpu, .memory]
        )
        guard case .active(let visible) = SystemMonitorCadence.plan(base) else {
            Issue.record("expected active"); return
        }
        #expect(visible.sources == [.fast])
        #expect(visible.period(of: .fast) == 5)
        #expect(visible.periods[.fast] == 5)

        var occluded = base
        occluded.statusItemOccluded = true
        guard case .active(let slow) = SystemMonitorCadence.plan(occluded) else {
            Issue.record("expected active"); return
        }
        #expect(slow.period(of: .fast) == 20)
        #expect(slow.periods[.fast] == 20)

        var off = base
        off.statusItemEnabled = false
        #expect(SystemMonitorCadence.plan(off) == .idle)

        var both = base
        both.statusItemDetailOpen = true
        both.statusItemOccluded = true
        guard case .active(let union) = SystemMonitorCadence.plan(both) else {
            Issue.record("expected union"); return
        }
        #expect(union.sources.contains(.fast))
        #expect(union.sources.contains(.disk))
        #expect(union.period(of: .fast) == 2)
    }

    @Test func decodesLegacyMetricsIntoOrder() throws {
        let json = """
        {"enabled":true,"metrics":["gpu","cpu","thermal"]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: json)
        #expect(decoded.metrics == [.gpu, .cpu, .thermal])
        #expect(Array(decoded.order.prefix(3)) == [.gpu, .cpu, .thermal])
        #expect(Set(decoded.order) == SystemMonitorStatusItemConfiguration.allowedMetrics)
    }

    @Test func moveReordersAndPersists() throws {
        var config = SystemMonitorStatusItemConfiguration.default
        // Move thermal (index 6 in defaultOrder) toward the front.
        let thermalIndex = config.order.firstIndex(of: .thermal)!
        config.move(fromOffsets: IndexSet(integer: thermalIndex), toOffset: 0)
        #expect(config.order.first == .thermal)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: data)
        #expect(decoded.order.first == .thermal)
        #expect(decoded.metrics == config.metrics)
    }

    @Test func cannotDisableLastMetric() {
        var config = SystemMonitorStatusItemConfiguration(
            enabled: true,
            order: SystemMonitorStatusItemConfiguration.defaultOrder,
            enabledMetrics: [.cpu]
        )
        let blocked = config.setEnabled(.cpu, false)
        #expect(blocked == false)
        #expect(config.enabledMetrics == [.cpu])
        let added = config.setEnabled(.gpu, true)
        #expect(added == true)
        let removed = config.setEnabled(.cpu, false)
        #expect(removed == true)
        #expect(config.enabledMetrics == [.gpu])
    }

    @Test func menuBarRateTable() {
        #expect(SystemMonitorFormatting.menuBarRate(.nan) == "—")
        #expect(SystemMonitorFormatting.menuBarRate(-1) == "—")
        #expect(SystemMonitorFormatting.menuBarRate(0) == "0 B/s")
        #expect(SystemMonitorFormatting.menuBarRate(512) == "512 B/s")
        #expect(SystemMonitorFormatting.menuBarRate(999) == "999 B/s")
        #expect(SystemMonitorFormatting.menuBarRate(1_000) == "1 KB/s")
        #expect(SystemMonitorFormatting.menuBarRate(4_800) == "5 KB/s")
        #expect(SystemMonitorFormatting.menuBarRate(999_000) == "999 KB/s")
        #expect(SystemMonitorFormatting.menuBarRate(999_600) == "1.0 MB/s")
        #expect(SystemMonitorFormatting.menuBarRate(1_300_000) == "1.3 MB/s")
        #expect(SystemMonitorFormatting.menuBarRate(99_900_000) == "99.9 MB/s")
        #expect(SystemMonitorFormatting.menuBarRate(99_960_000) == "100 MB/s")
        #expect(SystemMonitorFormatting.menuBarRate(250_000_000) == "250 MB/s")
        #expect(SystemMonitorFormatting.menuBarRate(1_200_000_000) == "1.2 GB/s")
        #expect(SystemMonitorFormatting.menuBarRate(1e12) == "1.0 TB/s")
    }

    @Test func networkColumnCarriesPair() {
        let snap = SystemMonitorSnapshot(
            network: NetworkRate(downBytesPerSecond: 4_800, upBytesPerSecond: 35_000)
        )
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.network])
        )
        #expect(columns.count == 1)
        #expect(columns[0].header == "NET")
        #expect(columns[0].pair?.down == "5 KB/s")
        #expect(columns[0].pair?.up == "35 KB/s")
        #expect(columns[0].value == "↓5 KB/s ↑35 KB/s")
        #expect(!columns[0].value.contains("\n"))
    }

    @Test func peerSummaryColumnsMatchCombinedStatusTrio() {
        let summary = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            cpu: 26,
            gpu: 31,
            memoryUsedPercent: 80,
            diskUsedPercent: 76,
            networkDown: 51_000,
            networkUp: 16_000,
            batteryPercent: 91,
            isCharging: false,
            thermal: .nominal
        )
        let columns = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
        #expect(columns.map(\.group) == [
            .cpuGPU, .memoryDisk, .networkWiFi, .batteryThermal,
        ])
        #expect(columns.map(\.mode) == Array(repeating: .iconAndValue, count: 4))
        #expect(columns[0].value == "26%")
        #expect(columns[0].secondaryValue == "31%")
        #expect(columns[0].rings?.outer.level != nil)
        #expect(columns[0].rings?.inner.level != nil)
        #expect(columns[1].value == "80%")
        #expect(columns[1].secondaryValue == "76%")
        #expect(columns[2].value == "51 KB/s")
        #expect(columns[2].secondaryValue == "16 KB/s")
        #expect(columns[2].pair?.down == "51 KB/s")
        #expect(columns[2].pair?.up == "16 KB/s")
        // Peer rates use the network center glyph (no Wi-Fi RSSI on the wire).
        #expect(columns[2].rings?.outer.centerFilled == true)
        #expect(columns[3].value == "91%")
        #expect(columns[3].secondaryValue == "正常")
        #expect(columns[3].rings?.outer.level != nil)
        #expect(columns[3].rings?.inner.shape == .segmented)
    }

    @Test func peerSummaryColumnsOmitMissingMetrics() {
        let summary = SystemSummary(sampledAt: Date(), cpu: 12)
        let columns = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
        #expect(columns[0].value == "12%")
        #expect(columns[0].secondaryValue == "—")
        #expect(columns[1].value == "—")
        #expect(columns[1].secondaryValue == "—")
        #expect(columns[2].value == "—")
        #expect(columns[2].secondaryValue == "—")
        #expect(columns[3].value == "—")
        #expect(columns[3].secondaryValue == "—")
    }

    @Test func statusItemDetailOpenSchedulesFullSources() {
        let inputs = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(
                enabledMetrics: [.cpu, .disk, .battery]
            ),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemDetailOpen: true
        )
        guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
            Issue.record("expected active"); return
        }
        #expect(schedule.sources.contains(.fast))
        #expect(schedule.sources.contains(.disk))
        #expect(schedule.sources.contains(.power))
    }

    @Test func unsupportedGPUFormatsAsZeroPercent() {
        let snap = SystemMonitorSnapshot(gpu: .unsupported)
        var moduleConfig = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.gpu]
        )
        moduleConfig.setDisplayMode(.iconAndValue, for: .gpu)
        let module = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: moduleConfig,
            smcCelsius: nil
        )
        #expect(module.count == 1)
        #expect(module[0].value == SystemMonitorFormatting.percent(0))
        #expect(module[0].value != "N/A")
        #expect(module[0].gauge?.isUnavailable == false)
        #expect(module[0].gauge?.level == SystemMonitorStatusQuantization.percentBucket(0))

        let combined = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: SystemMonitorStatusItemConfiguration(
                enabled: true,
                order: SystemMonitorStatusItemConfiguration.defaultOrder,
                enabledMetrics: [.cpu, .gpu],
                presentation: .combined,
                layout: .twoLine,
                displayModes: SystemMonitorStatusItemConfiguration.legacyDisplayModes,
                groupDisplayModes: [.cpuGPU: .iconAndValue],
                groupOrder: [.cpuGPU],
                enabledGroups: [.cpuGPU],
                ring: .default
            ),
            smcCelsius: nil
        )
        #expect(combined.count == 1)
        #expect(combined[0].secondaryValue == SystemMonitorFormatting.percent(0))
        #expect(combined[0].rings?.inner.shape == .continuous)
        #expect(combined[0].rings?.inner.level == SystemMonitorStatusQuantization.percentBucket(0))
    }
}
