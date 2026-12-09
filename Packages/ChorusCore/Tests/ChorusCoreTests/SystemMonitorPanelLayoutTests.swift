import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorPanelLayout")
struct SystemMonitorPanelLayoutTests {
    private let allRows: Set<SystemMonitorMetric> = Set(SystemMonitorConfiguration.defaultPanelModuleOrder)

    @Test("Default order gives CPU…熱狀態 then 高佔用程序")
    func defaultRows() {
        let rows = SystemMonitorPanelLayout.rows(
            order: SystemMonitorConfiguration.defaultPanelModuleOrder,
            enabledMetrics: allRows,
            smcEnabled: false
        )
        #expect(rows.map(\.identifier) == [
            "cpu", "gpu", "memory", "disk", "network", "battery", "thermal", "processes",
        ])
    }

    @Test("Non-default drag order is followed row for row, 高佔用程序 included")
    func draggedOrder() {
        var config = SystemMonitorConfiguration.default
        config.enabledMetrics = allRows
        // Drag 高佔用程序 to the top, then 網路 to second place.
        let processes = config.panelModuleOrder.firstIndex(of: .processes)!
        config.movePanelModule(fromOffsets: IndexSet(integer: processes), toOffset: 0)
        let network = config.panelModuleOrder.firstIndex(of: .network)!
        config.movePanelModule(fromOffsets: IndexSet(integer: network), toOffset: 1)
        #expect(Array(config.panelModuleOrder.prefix(3)) == [.processes, .network, .cpu])

        let rows = SystemMonitorPanelLayout.rows(
            order: config.panelModuleOrder,
            enabledMetrics: config.enabledMetrics,
            smcEnabled: false
        )
        #expect(rows.map(\.identifier) == [
            "processes", "network", "cpu", "gpu", "memory", "disk", "battery", "thermal",
        ])
        // Row order equals the settings order filtered to row modules.
        let settingsRows = config.panelModuleOrder.filter {
            SystemMonitorPanelLayout.placement(of: $0) == .row
        }
        #expect(rows.compactMap(\.metric) == settingsRows)
        #expect(config.orderedPanelModules() == settingsRows)
    }

    @Test("Fi's screenshot order: 高佔用程序 sits between GPU and 記憶體, 溫度 holds SMC")
    func fiScreenshotOrder() {
        let order: [SystemMonitorMetric] = [
            .cpu, .cpuCores, .gpu, .processes, .memory, .disk, .diskIO, .network, .wifiSignal,
            .battery, .batteryHealth, .thermal,
        ]
        let rows = SystemMonitorPanelLayout.rows(order: order, enabledMetrics: allRows, smcEnabled: true)
        #expect(rows.map(\.identifier) == [
            "cpu", "gpu", "processes", "memory", "disk", "network", "battery", "thermal",
        ])
    }

    @Test("Restore default puts the rows back")
    func restoreDefault() {
        var config = SystemMonitorConfiguration.default
        config.enabledMetrics = allRows
        config.panelModuleOrder = [
            .thermal, .processes, .battery, .network, .disk, .memory, .gpu, .cpu,
            .wifiSignal, .batteryHealth, .diskIO, .cpuCores,
        ]
        #expect(config.orderedPanelModules().first == .thermal)
        config.restoreDefaultPanelModuleOrder()
        #expect(SystemMonitorPanelLayout.rows(
            order: config.panelModuleOrder,
            enabledMetrics: config.enabledMetrics,
            smcEnabled: true
        ).map(\.identifier) == [
            "cpu", "gpu", "memory", "disk", "network", "battery", "thermal", "processes",
        ])
    }

    @Test("SMC forces the 溫度 row wherever 熱狀態 is dragged")
    func smcForcesThermalRow() {
        let order: [SystemMonitorMetric] = [.thermal, .cpu, .processes, .memory]
        let rows = SystemMonitorPanelLayout.rows(
            order: order,
            enabledMetrics: [.cpu, .memory, .processes],
            smcEnabled: true
        )
        // 熱狀態 is forced on by SMC; SMC data lives inside that row.
        #expect(rows == [.module(.thermal), .module(.cpu), .module(.processes), .module(.memory)])
        let off = SystemMonitorPanelLayout.rows(
            order: order,
            enabledMetrics: [.cpu, .memory, .processes],
            smcEnabled: false
        )
        #expect(!off.contains(.module(.thermal)))
        // No input ever yields an "smc" row identifier.
        for smcEnabled in [true, false] {
            let anyRows = SystemMonitorPanelLayout.rows(
                order: order,
                enabledMetrics: [.cpu, .memory, .processes],
                smcEnabled: smcEnabled
            )
            #expect(!anyRows.map(\.identifier).contains("smc"))
            let allRows2 = SystemMonitorPanelLayout.rows(
                order: SystemMonitorConfiguration.defaultPanelModuleOrder,
                enabledMetrics: allRows,
                smcEnabled: smcEnabled
            )
            #expect(!allRows2.map(\.identifier).contains("smc"))
        }
    }

    @Test("Disabled and nested modules never add rows")
    func nestedAndDisabled() {
        let rows = SystemMonitorPanelLayout.rows(
            order: SystemMonitorConfiguration.defaultPanelModuleOrder,
            enabledMetrics: [.cpuCores, .diskIO, .batteryHealth, .wifiSignal, .gpu],
            smcEnabled: false
        )
        #expect(rows == [.module(.gpu)])
        #expect(SystemMonitorPanelLayout.placement(of: .cpuCores) == .nested(in: .cpu))
        let visible = SystemMonitorPanelLayout.settingsVisibleModules(
            SystemMonitorConfiguration.defaultPanelModuleOrder
        )
        #expect(!visible.contains(.cpuCores))
        #expect(visible.count == SystemMonitorConfiguration.defaultPanelModuleOrder.count - 1)
        #expect(SystemMonitorPanelLayout.placement(of: .diskIO) == .nested(in: .disk))
        #expect(SystemMonitorPanelLayout.placement(of: .batteryHealth) == .nested(in: .battery))
        #expect(SystemMonitorPanelLayout.placement(of: .wifiSignal) == .nested(in: .network))
    }

    @Test("Settings titles start with the panel label they map to")
    func namesMatch() {
        for metric in SystemMonitorConfiguration.defaultPanelModuleOrder {
            let title = SystemMonitorPanelLayout.settingsTitle(for: metric)
            let label = SystemMonitorPanelLayout.panelLabel(for: metric)
            #expect(title.hasPrefix(label), "\(metric): \(title) vs \(label)")
            if case .nested(let parent) = SystemMonitorPanelLayout.placement(of: metric) {
                // Nested titles name the row that holds them.
                let parentLabel = SystemMonitorPanelLayout.panelLabel(for: parent)
                let hint = title.drop(while: { $0 != "（" })
                #expect(hint.contains("在") && hint.contains(parentLabel) && hint.hasSuffix("內）"), "\(title)")
            }
        }
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .processes) == "高佔用程序（本使用者行程 Top）")
        #expect(SystemMonitorPanelLayout.panelLabel(for: .processes) == "高佔用程序")
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .disk).hasPrefix("磁碟"))
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .disk).contains("可用空間"))
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .network) == "網路速率")
        let thermal = SystemMonitorPanelLayout.settingsTitle(for: .thermal)
        #expect(thermal.contains(SystemMonitorPanelLayout.panelLabel(for: .thermal, smcEnabled: false)))
        #expect(thermal.contains(SystemMonitorPanelLayout.panelLabel(for: .thermal, smcEnabled: true)))
        #expect(thermal.contains("SMC"))
    }
}
