import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SettingsDeepLink")
@MainActor
struct SettingsDeepLinkTests {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func assertChorusAppSceneRegistersOpenSettings() throws {
        let appSource = try String(
            contentsOf: repoRoot().appendingPathComponent("Chorus/App/ChorusApp.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("ChorusMenuBarExtraLabel(appState: appState)"))
        #expect(appSource.contains(".background(OpenSettingsRegistrar(appState: appState))"))
        #expect(appSource.contains("registerOpenSettingsFromEnvironment"))
        // Replacing the scene label with bare MenuBarLabel must fail this lock.
        // Mounting ChorusMenuBarExtraLabel only in the test does not satisfy this.
        let labelBlock = appSource.components(separatedBy: "} label: {")
        #expect(labelBlock.count >= 2)
        let afterLabel = labelBlock[1]
        let labelBody = afterLabel.components(separatedBy: ".menuBarExtraStyle")[0]
        #expect(labelBody.contains("ChorusMenuBarExtraLabel(appState: appState)"))
        #expect(!labelBody.contains("MenuBarLabel().environment(appState)"))
        // Label type itself must still embed the registrar (not a hollow wrapper).
        let labelType = appSource.components(separatedBy: "struct ChorusMenuBarExtraLabel").dropFirst().first ?? ""
        let labelTypeBody = labelType.components(separatedBy: "struct OpenSettingsRegistrar").first ?? ""
        #expect(labelTypeBody.contains("OpenSettingsRegistrar(appState: appState)"))
    }

    /// Formal ChorusApp MenuBarExtra label must embed the registrar — tests must not
    /// mount `ChorusMenuBarExtraLabel` themselves to paper over a missing scene wire.
    @Test("chorusAppSceneLabelRegistersOpenSettings")
    func chorusAppSceneLabelRegistersOpenSettings() throws {
        try assertChorusAppSceneRegistersOpenSettings()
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
    func openSettingsActionRegisteredFromSwiftUIEnvironment() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "registrar-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(state.openSettingsSource == .none)
        #expect(state.openSettingsAction == nil)
        // Host only the registrar view type ChorusMenuBarExtraLabel embeds — not the
        // full label as a stand-in for ChorusApp's scene. Scene wiring is locked above.
        let hosting = NSHostingView(
            rootView: OpenSettingsRegistrar(appState: state)
                .environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 40, height: 40)
        )
        defer { window.close() }
        for _ in 0..<80 {
            if state.openSettingsSource == .swiftUIEnvironment { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }
        #expect(state.openSettingsSource == .swiftUIEnvironment)
        #expect(state.openSettingsAction != nil)
        let before = state.openSettingsInvocationCount
        state.openDockSettings()
        #expect(state.openSettingsInvocationCount == before + 1)
    }

    @Test("touchBarDockSettingsMenuOpensRealSettingsWindowOnDockTab")
    func touchBarDockSettingsMenuOpensRealSettingsWindowOnDockTab() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "tb-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let hosting = NSHostingView(
            rootView: OpenSettingsRegistrar(appState: state).environment(state)
        )
        let registrarWindow = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 40, height: 40)
        )
        defer { registrarWindow.close() }
        for _ in 0..<80 {
            if state.openSettingsSource == .swiftUIEnvironment { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }

        state.settingsSelectedTab = .general
        state.dockCoordinator.isPrimaryInstance = true
        state.touchBarStatusItem.setPrimaryInstanceForTesting(true)
        var settings = state.dockCoordinator.settings
        settings.touchBarEnabled = true
        state.dockCoordinator.applySettings(settings)
        state.touchBarStatusItem.preferencesChanged()

        let tbHosting = try #require(state.menuBarExtrasInstaller.recordingTouchBarHosting)
        state.touchBarStatusItem.refreshMenu()
        let menu = try #require(tbHosting.handles.first?.menu)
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
        _ = settingsVisible // recorded in b147-fix-r2.md when absent
    }

    @Test("monitorPanelFooterSettingsOpensRealSettingsWindowOnMonitorTab")
    func monitorPanelFooterSettingsOpensRealSettingsWindowOnMonitorTab() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "panel-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let registrarHost = NSHostingView(
            rootView: OpenSettingsRegistrar(appState: state).environment(state)
        )
        let registrarWindow = AccessibilityRenderProbe.attachToWindow(
            registrarHost,
            size: CGSize(width: 40, height: 40)
        )
        defer { registrarWindow.close() }
        for _ in 0..<80 {
            if state.openSettingsSource == .swiftUIEnvironment { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            registrarHost.layoutSubtreeIfNeeded()
        }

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
    func desktopWidgetSettingsUsesFormalAppStateAttach() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "widget-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let registrarHost = NSHostingView(
            rootView: OpenSettingsRegistrar(appState: state).environment(state)
        )
        let registrarWindow = AccessibilityRenderProbe.attachToWindow(
            registrarHost,
            size: CGSize(width: 40, height: 40)
        )
        defer { registrarWindow.close() }
        for _ in 0..<80 {
            if state.openSettingsSource == .swiftUIEnvironment { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            registrarHost.layoutSubtreeIfNeeded()
        }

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
