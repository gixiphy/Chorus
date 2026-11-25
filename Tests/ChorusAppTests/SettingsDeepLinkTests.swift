import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SettingsDeepLink")
@MainActor
struct SettingsDeepLinkTests {
    @Test("openDockSettingsWritesTabBeforePresenting")
    func openDockSettingsWritesTabBeforePresenting() {
        let name = "dock-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .general
        // No SettingsView mounted — onChange cannot rescue a missing pre-write.
        state.openDockSettings()
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == true)
    }

    @Test("openSystemMonitorSettingsWritesTabBeforePresenting")
    func openSystemMonitorSettingsWritesTabBeforePresenting() {
        let name = "mon-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        state.openSystemMonitorSettings()
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
    }

    @Test("monitorStatusItemSettingsUsesFormalInstallerCallback")
    func monitorStatusItemSettingsUsesFormalInstallerCallback() {
        let name = "mon-item-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .audio
        // Formal MenuBarExtrasInstaller.install already wired onOpenSystemMonitorSettings.
        // Re-attach with a handmade callback must not be required for this to pass.
        state.systemMonitorStatusItem.openSettingsForTesting()
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
    }

    @Test("touchBarDockSettingsMenuUsesFormalInstallerCallback")
    func touchBarDockSettingsMenuUsesFormalInstallerCallback() throws {
        let name = "tb-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .general
        // --instance makes AppState pass isPrimaryInstance:false; re-install through
        // the formal MenuBarExtrasInstaller as primary. Callbacks are AppState deep
        // links — if install() drops onOpenDockSettings, the menu action is a no-op.
        state.menuBarExtrasInstaller.install(
            store: state.systemMonitor,
            preferences: state.systemMonitorPreferences,
            peerProvider: nil,
            dockCoordinator: state.dockCoordinator,
            isPrimaryInstance: true,
            onOpenDockSettings: { state.openDockSettings() },
            onOpenSystemMonitorSettings: { state.openSystemMonitorSettings() },
            onRediscover: {},
            clockPreferences: state.menuBarClockPreferences,
            onOpenGeneralSettings: { state.openGeneralSettings() }
        )
        var settings = state.dockCoordinator.settings
        settings.touchBarEnabled = true
        state.dockCoordinator.applySettings(settings)
        state.touchBarStatusItem.preferencesChanged()

        let hosting = try #require(state.menuBarExtrasInstaller.recordingTouchBarHosting)
        state.touchBarStatusItem.refreshMenu()
        let menu = try #require(hosting.handles.first?.menu)
        let item = try #require(menu.items.first { $0.title == "Dock 設定…" })
        state.touchBarStatusItem.perform(item.action!, with: item)
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == true)
    }

    @Test("desktopWidgetSettingsUsesFormalAppStateAttach")
    func desktopWidgetSettingsUsesFormalAppStateAttach() async {
        let name = "widget-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        var widget = state.systemMonitorPreferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu]
        state.systemMonitorPreferences.desktopWidget = widget
        state.systemMonitorDesktopWidget.preferencesChanged()

        let controller = state.systemMonitorDesktopWidget
        #expect(controller.isPanelVisibleForTesting)
        #expect(controller.hostedOpenSettingsForTesting != nil)

        let sink = ChorusRenderProbeSink()
        guard let panel = controller.panel,
              let hosting = panel.contentView as? NSHostingView<SystemMonitorDesktopWidgetView>
        else {
            Issue.record("formal widget panel missing hosted view")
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

    @Test("monitorPanelFooterSettingsUsesFormalPopoverRoot")
    func monitorPanelFooterSettingsUsesFormalPopoverRoot() async throws {
        let name = "panel-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        var status = state.systemMonitorPreferences.statusItem
        status.enabled = true
        status.metrics = [.cpu]
        state.systemMonitorPreferences.statusItem = status
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorStatusItem.preferencesChanged()

        // Formal popover root from the status-item controller — not a handmade detail view.
        state.systemMonitorStatusItem.performClickForTesting()
        let content = try #require(state.systemMonitorStatusItem.popoverContentViewForTesting())
        let sink = ChorusRenderProbeSink()
        guard let hosting = content as? NSHostingView<SystemMonitorPopoverRoot> else {
            Issue.record("popover must host SystemMonitorPopoverRoot")
            return
        }
        let probed = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: hosting.rootView)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            probed,
            size: CGSize(width: 360, height: 480)
        )
        defer { window.close() }
        for _ in 0..<40 {
            if sink.tokens.contains("monitor-open-settings") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            probed.layoutSubtreeIfNeeded()
        }
        #expect(sink.tokens.contains("monitor-open-settings"))
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "monitor-open-settings", in: probed)
        )
        #expect(state.settingsSelectedTab == .systemMonitor)
    }
}
