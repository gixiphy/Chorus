import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorPanelOrder")
struct SystemMonitorPanelOrderTests {
    @Test("defaultOrderMatchesSettingsSeven")
    func defaultOrderMatchesSettingsSeven() {
        #expect(SystemMonitorConfiguration.defaultPanelModuleOrder == [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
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
        #expect(order.count == 7)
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
        config.panelModuleOrder = [.thermal, .battery, .network, .disk, .memory, .gpu, .cpu]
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
}
