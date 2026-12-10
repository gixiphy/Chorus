import AppKit
import ChorusCore
import Foundation
import SwiftUI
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
        #expect(!active.contains("網路比率"))
        #expect(!active.contains("視密排列"))
        #expect(active.contains("panelModuleOrder"))
        // Titles come from ChorusCore so settings and the panel share one naming table.
        #expect(active.contains("SystemMonitorPanelLayout.settingsTitle(for: metric)"))
        #expect(active.contains("settingsVisiblePanelModules") || active.contains("settingsVisibleModules"))
        let titles = SystemMonitorConfiguration.defaultPanelModuleOrder
            .map(SystemMonitorPanelLayout.settingsTitle(for:))
        #expect(titles.contains("網路速率"))
        #expect(titles.contains { $0.hasPrefix("分核心 CPU") })
        #expect(titles.contains { $0.hasPrefix("磁碟 I/O") })
        #expect(titles.contains { $0.hasPrefix("電池健康度與循環次數") })
        #expect(titles.contains { $0.contains("本使用者行程 Top") })
        #expect(titles.contains { $0.hasPrefix("Wi-Fi 訊號與頻道") })
        // Settings UI hides the cpuCores row; catalog title remains for A02 / prefs.
        let visible = SystemMonitorPanelLayout.settingsVisibleModules(
            SystemMonitorConfiguration.defaultPanelModuleOrder
        )
        #expect(!visible.contains(.cpuCores))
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

    @Test func detailViewFollowsProcessesPositionAndNestsWiFi() {
        let order: [SystemMonitorMetric] = [
            .processes, .wifiSignal, .network, .cpu, .gpu, .memory, .disk, .battery, .thermal,
        ]
        let modules = SystemMonitorDetailView.panelModules(
            metrics: Set(order),
            smcEnabled: false,
            order: order
        )
        #expect(modules == [.processes, .network, .cpu, .gpu, .memory, .disk, .battery, .thermal])
    }

    @Test func systemFollowsReorderableModulesAndPrecedesPeers() async throws {
        let suite = "test-panel-system-order-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(enabledMetrics: [.cpu, .memory])
        preferences.panelExpanded = []
        preferences.panelSystemExpanded = true
        preferences.showPeerSummaries = true
        let store = SystemMonitorStore(preferences: preferences, sampler: SystemMonitorSampler())
        store.replaceSnapshotForTesting(SystemMonitorStyleFixtures.snapshot())
        let root = SystemMonitorPopoverRoot(store: store, preferences: preferences, onOpenSettings: {})
        let hosting = NSHostingView(rootView: root.background(ChorusPanelChrome.fill))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting, size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 260)
        )
        defer { window.close() }
        for _ in 0..<20 {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(15))
        }
        func center(of identifier: String) throws -> CGFloat {
            let frame = try #require(AccessibilityRenderProbe.frame(forIdentifier: identifier, in: hosting))
            return hosting.isFlipped ? frame.midY : -frame.midY
        }
        let memory = try center(of: "monitor-label-memory")
        let system = try center(of: "monitor-label-system")
        let peers = try center(of: "monitor-label-peers")
        #expect(memory < system)
        #expect(system < peers)
        for field in ["model", "chip", "macos", "uptime"] {
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-system-\(field)", in: hosting
            )?.isEmpty == false)
        }

        let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
        let image = NSImage(size: hosting.bounds.size)
        image.addRepresentation(rep)
        try SystemMonitorStyleFixtures.writePNG(
            image, to: SystemMonitorStyleFixtures.evidenceDirectory().appendingPathComponent("slice5-system.png")
        )
    }
}
