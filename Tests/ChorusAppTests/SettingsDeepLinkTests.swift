import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SettingsDeepLink")
@MainActor
struct SettingsDeepLinkTests {
    @Test("openDockSettingsSelectsDockTab")
    func openDockSettingsSelectsDockTab() async {
        let name = "dock-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .general
        let host = NSHostingView(rootView: SettingsView().environment(state))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: CGSize(width: 720, height: 480))
        defer { window.close() }

        // Formal AppState API used by Touch Bar "Dock 設定…" / extras installer.
        state.openDockSettings()
        for _ in 0..<40 {
            if state.settingsSelectedTab == .dock, !state.openDockSettingsRequested { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == false)
    }

    @Test("openSystemMonitorSettingsSelectsMonitorTab")
    func openSystemMonitorSettingsSelectsMonitorTab() async {
        let name = "mon-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        let host = NSHostingView(rootView: SettingsView().environment(state))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: CGSize(width: 720, height: 480))
        defer { window.close() }

        state.openSystemMonitorSettings()
        for _ in 0..<40 {
            if state.settingsSelectedTab == .systemMonitor,
               !state.openSystemMonitorSettingsRequested { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == false)
    }

    @Test("monitorStatusItemSettingsUsesFormalDeepLink")
    func monitorStatusItemSettingsUsesFormalDeepLink() {
        let name = "mon-item-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .audio
        // Re-bind status item to formal AppState deep link (same path as MenuBarExtrasInstaller).
        state.systemMonitorStatusItem.attach(
            store: state.systemMonitor,
            preferences: state.systemMonitorPreferences,
            onOpenSettings: { state.openSystemMonitorSettings() }
        )
        state.systemMonitorStatusItem.openSettingsForTesting()
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
    }

    @Test("touchBarDockSettingsMenuUsesFormalDeepLink")
    func touchBarDockSettingsMenuUsesFormalDeepLink() throws {
        let name = "tb-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .general
        var settings = state.dockCoordinator.settings
        settings.touchBarEnabled = true
        state.dockCoordinator.applySettings(settings)

        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        controller.attach(
            coordinator: state.dockCoordinator,
            isPrimaryInstance: true,
            onOpenSettings: { state.openDockSettings() },
            onRediscover: {}
        )
        controller.refreshMenu()
        let menu = try #require(hosting.handles.first?.menu)
        let item = try #require(menu.items.first { $0.title == "Dock 設定…" })
        // Invoke the same selector the menu wires — must not be a no-op.
        controller.perform(item.action!, with: item)
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == true)
    }

    @Test("desktopWidgetSettingsButtonSelectsMonitorTab")
    func desktopWidgetSettingsButtonSelectsMonitorTab() async {
        let name = "widget-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        var widget = state.systemMonitorPreferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu]
        state.systemMonitorPreferences.desktopWidget = widget

        let controller = SystemMonitorDesktopWidgetController()
        controller.attach(
            store: state.systemMonitor,
            preferences: state.systemMonitorPreferences,
            onOpenSettings: { state.openSystemMonitorSettings() }
        )
        #expect(controller.isPanelVisibleForTesting)
        #expect(controller.hostedOpenSettingsForTesting != nil)

        let sink = ChorusRenderProbeSink()
        guard let panel = controller.panel,
              let hosting = panel.contentView as? NSHostingView<SystemMonitorDesktopWidgetView>
        else {
            Issue.record("widget panel missing hosted view")
            return
        }
        let probed = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: hosting.rootView)
        )
        panel.contentView = probed
        probed.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if sink.tokens.contains("widget-open-settings") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            probed.layoutSubtreeIfNeeded()
        }
        #expect(sink.tokens.contains("widget-open-settings"))
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "widget-open-settings", in: probed)
        )
        #expect(state.settingsSelectedTab == .systemMonitor)
    }

    @Test("monitorPanelFooterSettingsSelectsMonitorTab")
    func monitorPanelFooterSettingsSelectsMonitorTab() async {
        let name = "panel-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        let sink = ChorusRenderProbeSink()
        let root = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.cpu, .memory],
            snapshot: nil,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: { state.openSystemMonitorSettings() },
            showsFooter: true
        )
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: root)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 360, height: 480)
        )
        defer { window.close() }
        for _ in 0..<40 {
            if sink.tokens.contains("monitor-open-settings") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(sink.tokens.contains("monitor-open-settings"))
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "monitor-open-settings", in: host)
        )
        #expect(state.settingsSelectedTab == .systemMonitor)
    }
}
