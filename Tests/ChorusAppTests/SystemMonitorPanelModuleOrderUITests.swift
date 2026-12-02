import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemMonitorPanelModuleOrderUI")
@MainActor
struct SystemMonitorPanelModuleOrderUITests {
    @Test func settingsSectionHasReorderRestoreAndTitles() throws {
        let source = try SourceText.load(repoRelative: "Chorus/UI/SystemMonitorSettingsView.swift")
        let active = SourceText.withoutComments(source)
        #expect(active.contains("恢復預設排序"))
        #expect(active.contains("panel-module-restore-default-order"))
        #expect(active.contains("formalPanelModuleMove"))
        #expect(active.contains("line.3.horizontal"))
        #expect(active.contains("網路速率"))
        #expect(!active.contains("網路比率"))
        #expect(!active.contains("視密排列"))
        #expect(active.contains("panelModuleOrder"))
        #expect(active.contains("分核心 CPU"))
        #expect(active.contains("磁碟 I/O"))
        #expect(active.contains("電池健康度與循環次數"))
        #expect(active.contains("本使用者行程 Top"))
        #expect(active.contains("Wi-Fi 訊號與頻道"))
        #expect(!active.contains("metricToggle("))
        #expect(!active.contains("Section(\"進階指標\")"))
        #expect(!active.contains("不讀取網路名稱，不需要定位權限"))
    }

    @Test func detailViewHonorsCustomPanelOrder() {
        let order: [SystemMonitorMetric] = [
            .network, .cpu, .gpu, .memory, .disk, .battery, .thermal,
        ]
        let modules = SystemMonitorDetailView.panelModules(
            metrics: Set(order),
            smcEnabled: false,
            order: order
        )
        #expect(modules == order)
    }

    @Test func detailViewKeepsNestedModulesOutOfRows() {
        let order: [SystemMonitorMetric] = [
            .batteryHealth, .network, .cpuCores, .cpu, .gpu, .memory, .diskIO, .disk, .battery, .thermal,
        ]
        let modules = SystemMonitorDetailView.panelModules(
            metrics: Set(order),
            smcEnabled: false,
            order: order
        )
        #expect(modules == [.network, .cpu, .gpu, .memory, .disk, .battery, .thermal])
    }

    @Test func detailViewKeepsTrailingModulesInFixedSpots() {
        let order: [SystemMonitorMetric] = [
            .processes, .wifiSignal, .network, .cpu, .gpu, .memory, .disk, .battery, .thermal,
        ]
        let modules = SystemMonitorDetailView.panelModules(
            metrics: Set(order),
            smcEnabled: false,
            order: order
        )
        #expect(modules == [.network, .cpu, .gpu, .memory, .disk, .battery, .thermal, .processes])
    }
}
