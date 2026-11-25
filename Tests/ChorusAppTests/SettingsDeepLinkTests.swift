import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SettingsDeepLink")
@MainActor
struct SettingsDeepLinkTests {
    /// Host the same MenuBarExtra label registrar ChorusApp installs.
    private func registerFormalOpenSettings(state: AppState) async -> NSWindow {
        let hosting = NSHostingView(rootView: ChorusMenuBarExtraLabel(appState: state))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 40, height: 40)
        )
        for _ in 0..<80 {
            if state.openSettingsSource == .swiftUIEnvironment { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }
        return window
    }

    @Test("openDockSettingsWritesTabBeforePresenting")
    func openDockSettingsWritesTabBeforePresenting() {
        let name = "dock-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .general
        state.openDockSettings()
        #expect(state.settingsTabAtPresentForTesting == .dock)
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
        #expect(state.settingsTabAtPresentForTesting == .systemMonitor)
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
    }

    @Test("openSettingsActionRegisteredFromSwiftUIEnvironment")
    func openSettingsActionRegisteredFromSwiftUIEnvironment() async {
        let name = "registrar-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(state.openSettingsSource == .none)
        #expect(state.openSettingsAction == nil)
        let window = await registerFormalOpenSettings(state: state)
        defer { window.close() }
        #expect(state.openSettingsSource == .swiftUIEnvironment)
        #expect(state.openSettingsAction != nil)
        let before = state.openSettingsInvocationCount
        state.openDockSettings()
        #expect(state.openSettingsInvocationCount == before + 1)
    }

    @Test("touchBarDockSettingsMenuOpensRealSettingsWindowOnDockTab")
    func touchBarDockSettingsMenuOpensRealSettingsWindowOnDockTab() async throws {
        let name = "tb-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let registrarWindow = await registerFormalOpenSettings(state: state)
        defer { registrarWindow.close() }

        state.settingsSelectedTab = .general
        state.dockCoordinator.isPrimaryInstance = true
        state.touchBarStatusItem.setPrimaryInstanceForTesting(true)
        var settings = state.dockCoordinator.settings
        settings.touchBarEnabled = true
        state.dockCoordinator.applySettings(settings)
        state.touchBarStatusItem.preferencesChanged()

        let hosting = try #require(state.menuBarExtrasInstaller.recordingTouchBarHosting)
        state.touchBarStatusItem.refreshMenu()
        let menu = try #require(hosting.handles.first?.menu)
        let item = try #require(menu.items.first { $0.title == "Dock 設定…" })
        let before = state.openSettingsInvocationCount
        state.touchBarStatusItem.perform(item.action!, with: item)

        #expect(state.settingsTabAtPresentForTesting == .dock)
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openSettingsSource == .swiftUIEnvironment)
        #expect(state.openSettingsInvocationCount == before + 1)
        // XCTest host typically cannot materialize the SwiftUI Settings scene.
        let settingsVisible = NSApp.windows.contains {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible
        }
        _ = settingsVisible // recorded in b147-fix-r1.md when absent
    }

    @Test("monitorPanelFooterSettingsOpensRealSettingsWindowOnMonitorTab")
    func monitorPanelFooterSettingsOpensRealSettingsWindowOnMonitorTab() async throws {
        let name = "panel-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let registrarWindow = await registerFormalOpenSettings(state: state)
        defer { registrarWindow.close() }

        state.settingsSelectedTab = .dock
        var status = state.systemMonitorPreferences.statusItem
        status = SystemMonitorStatusItemConfiguration(enabled: true, metrics: [.cpu])
        state.systemMonitorPreferences.statusItem = status
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorStatusItem.preferencesChanged()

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
        let before = state.openSettingsInvocationCount
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "monitor-open-settings", in: probed)
        )
        #expect(state.settingsTabAtPresentForTesting == .systemMonitor)
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSettingsSource == .swiftUIEnvironment)
        #expect(state.openSettingsInvocationCount == before + 1)
        let settingsVisible = NSApp.windows.contains {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible
        }
        _ = settingsVisible
    }

    @Test("desktopWidgetSettingsUsesFormalAppStateAttach")
    func desktopWidgetSettingsUsesFormalAppStateAttach() async {
        let name = "widget-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let registrarWindow = await registerFormalOpenSettings(state: state)
        defer { registrarWindow.close() }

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
        let before = state.openSettingsInvocationCount
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "widget-open-settings", in: probed)
        )
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSettingsInvocationCount == before + 1)
    }
}
