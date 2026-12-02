import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorPanelOrder")
struct SystemMonitorPanelOrderTests {
    @Test("defaultOrderMatchesSettingsTwelve")
    func defaultOrderMatchesSettingsTwelve() {
        #expect(SystemMonitorConfiguration.defaultPanelModuleOrder == [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
            .cpuCores, .diskIO, .batteryHealth,
            .processes, .wifiSignal,
        ])
        #expect(SystemMonitorConfiguration.default.panelModuleOrder
            == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("sanitizeFillsMissingAndDropsUnknown")
    func sanitizeFillsMissingAndDropsUnknown() {
        let order = SystemMonitorConfiguration.sanitizePanelModuleOrder([
            .network, .cpu, .temperatures, .wifiSignal, .network, .fans,
        ])
        #expect(order.prefix(3) == [.network, .cpu, .wifiSignal])
        #expect(!order.contains(.temperatures))
        #expect(!order.contains(.fans))
        #expect(Set(order) == Set(SystemMonitorConfiguration.defaultPanelModuleOrder))
        #expect(order.count == 12)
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
            .wifiSignal, .batteryHealth, .thermal, .battery, .network, .diskIO, .disk, .memory, .gpu,
            .processes, .cpuCores, .cpu,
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
        #expect(config.panelModuleOrder.count == 12)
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
            .cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal,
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

    @Test("tenItemSettingsGainProcessesAndWiFiAtEndWithSwitchesKept")
    func tenItemSettingsGainProcessesAndWiFiAtEndWithSwitchesKept() throws {
        // Saved by 2a22e99 (ten-item list): custom order, processes on, wifiSignal off.
        let json = Data(#"""
        {"enabledMetrics":["cpu","gpu","processes"],"interval":1,
         "panelModuleOrder":["diskIO","cpu","gpu","memory","disk","network","battery","thermal","cpuCores","batteryHealth"]}
        """#.utf8)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: json)
        #expect(decoded.panelModuleOrder == [
            .diskIO, .cpu, .gpu, .memory, .disk, .network, .battery, .thermal, .cpuCores, .batteryHealth,
            .processes, .wifiSignal,
        ])
        #expect(decoded.enabledMetrics == [.cpu, .gpu, .processes])
        #expect(decoded.enabledMetrics.contains(.processes))
        #expect(!decoded.enabledMetrics.contains(.wifiSignal))

        // And the opposite switch state survives too.
        let other = Data(#"""
        {"enabledMetrics":["cpu","wifiSignal"],"interval":2,
         "panelModuleOrder":["cpu","gpu","memory","disk","network","battery","thermal","cpuCores","diskIO","batteryHealth"]}
        """#.utf8)
        let decodedOther = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: other)
        #expect(decodedOther.enabledMetrics == [.cpu, .wifiSignal])
        #expect(decodedOther.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)
    }

    @Test("trailingModulesMoveAndRestoreLikeOthers")
    func trailingModulesMoveAndRestoreLikeOthers() throws {
        var config = SystemMonitorConfiguration.default
        let wifi = try #require(config.panelModuleOrder.firstIndex(of: .wifiSignal))
        config.movePanelModule(fromOffsets: IndexSet(integer: wifi), toOffset: 0)
        let processes = try #require(config.panelModuleOrder.firstIndex(of: .processes))
        config.movePanelModule(fromOffsets: IndexSet(integer: processes), toOffset: 2)
        #expect(config.panelModuleOrder.prefix(3) == [.wifiSignal, .cpu, .processes])
        #expect(config.panelModuleOrder.count == 12)
        config.restoreDefaultPanelModuleOrder()
        #expect(config.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)
        #expect(config.panelModuleOrder.suffix(2) == [.processes, .wifiSignal])
    }

    @Test("panelRowsFollowProcessesPosition")
    func panelRowsFollowProcessesPosition() {
        let config = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .network, .processes, .wifiSignal],
            interval: .two,
            panelModuleOrder: [.processes, .wifiSignal, .network, .cpu]
        )
        #expect(config.primaryPanelModuleOrder.first == .network)
        #expect(config.orderedPanelModules(includingProcesses: false) == [.network, .cpu])
        // 高佔用程序 keeps its dragged position; Wi-Fi stays nested in 網路.
        #expect(config.orderedPanelModules() == [.processes, .network, .cpu])
    }
}
