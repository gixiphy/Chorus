import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorPanelOrder")
struct SystemMonitorPanelOrderTests {
    @Test("defaultOrderMatchesSettingsTen")
    func defaultOrderMatchesSettingsTen() {
        #expect(SystemMonitorConfiguration.defaultPanelModuleOrder == [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
            .cpuCores, .diskIO, .batteryHealth,
        ])
        #expect(SystemMonitorConfiguration.default.panelModuleOrder
            == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("sanitizeFillsMissingAndDropsUnknown")
    func sanitizeFillsMissingAndDropsUnknown() {
        let order = SystemMonitorConfiguration.sanitizePanelModuleOrder([
            .network, .cpu, .wifiSignal, .network,
        ])
        #expect(order.first == .network)
        #expect(order[1] == .cpu)
        #expect(!order.contains(.wifiSignal))
        #expect(Set(order) == Set(SystemMonitorConfiguration.defaultPanelModuleOrder))
        #expect(order.count == 10)
    }

    @Test("moveAndRestoreRoundTrip")
    func moveAndRestoreRoundTrip() throws {
        var config = SystemMonitorConfiguration.default
        let from = try #require(config.panelModuleOrder.firstIndex(of: .network))
        config.movePanelModule(fromOffsets: IndexSet(integer: from), toOffset: 0)
        #expect(config.panelModuleOrder.first == .network)
        config.restoreDefaultPanelModuleOrder()
        #expect(config.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("orderedPanelModulesFiltersEnabled")
    func orderedPanelModulesFiltersEnabled() {
        var config = SystemMonitorConfiguration(
            enabledMetrics: [.network, .cpu, .cpuCores],
            interval: .two,
            panelModuleOrder: [.network, .gpu, .cpu, .memory, .disk, .battery, .thermal]
        )
        #expect(config.orderedPanelModules(includingProcesses: false) == [.network, .cpu])
        config.enabledMetrics.insert(.processes)
        #expect(config.orderedPanelModules().last == .processes)
    }

    @Test("panelModuleOrderSurvivesCoding")
    func panelModuleOrderSurvivesCoding() throws {
        var config = SystemMonitorConfiguration.default
        config.panelModuleOrder = [
            .batteryHealth, .thermal, .battery, .network, .diskIO, .disk, .memory, .gpu, .cpuCores, .cpu,
        ]
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: data)
        #expect(decoded.panelModuleOrder == config.panelModuleOrder)
    }

    @Test("missingOrderKeyFallsBackToDefault")
    func missingOrderKeyFallsBackToDefault() throws {
        let json = Data(#"{"enabledMetrics":["cpu"],"interval":2}"#.utf8)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: json)
        #expect(decoded.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("nestedModulesMoveAndRestoreLikePrimary")
    func nestedModulesMoveAndRestoreLikePrimary() throws {
        var config = SystemMonitorConfiguration.default
        let from = try #require(config.panelModuleOrder.firstIndex(of: .batteryHealth))
        config.movePanelModule(fromOffsets: IndexSet(integer: from), toOffset: 0)
        #expect(config.panelModuleOrder.first == .batteryHealth)
        let diskIO = try #require(config.panelModuleOrder.firstIndex(of: .diskIO))
        config.movePanelModule(fromOffsets: IndexSet(integer: diskIO), toOffset: 2)
        #expect(config.panelModuleOrder.prefix(3) == [.batteryHealth, .cpu, .diskIO])
        #expect(config.panelModuleOrder.count == 10)
        config.restoreDefaultPanelModuleOrder()
        #expect(config.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("legacySevenItemSettingsKeepOrderAndSwitches")
    func legacySevenItemSettingsKeepOrderAndSwitches() throws {
        // Saved by builds that only listed seven modules; diskIO on, cpuCores/batteryHealth off.
        let json = Data(#"""
        {"enabledMetrics":["cpu","diskIO","memory","network","processes","thermal"],"interval":5,
         "panelModuleOrder":["thermal","network","cpu","gpu","memory","disk","battery"]}
        """#.utf8)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: json)
        #expect(decoded.panelModuleOrder == [
            .thermal, .network, .cpu, .gpu, .memory, .disk, .battery,
            .cpuCores, .diskIO, .batteryHealth,
        ])
        #expect(decoded.enabledMetrics == [.cpu, .diskIO, .memory, .network, .processes, .thermal])
        #expect(decoded.interval == .five)
        #expect(decoded.primaryPanelModuleOrder == [
            .thermal, .network, .cpu, .gpu, .memory, .disk, .battery,
        ])
    }

    @Test("panelRowsSkipNestedModules")
    func panelRowsSkipNestedModules() {
        let config = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .cpuCores, .diskIO, .batteryHealth, .battery],
            interval: .two,
            panelModuleOrder: [.batteryHealth, .battery, .cpuCores, .diskIO, .cpu]
        )
        #expect(config.orderedPanelModules(includingProcesses: false) == [.battery, .cpu])
    }
}
