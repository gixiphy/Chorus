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
}
