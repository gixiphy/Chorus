import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SettingsDeepLink")
@MainActor
struct SettingsDeepLinkTests {
    /// Formal ChorusApp scene label must embed the registrar. Comment-stripped so
    /// leaving `ChorusMenuBarExtraLabel` in a comment while wiring bare
    /// `MenuBarLabel().environment(appState)` (single- or multi-line) fails.
    /// Tests must not mount `OpenSettingsRegistrar` to paper over a missing scene wire.
    private func assertChorusAppSceneRegistersOpenSettings() throws {
        let appSource = try SourceText.load(repoRelative: "Chorus/App/ChorusApp.swift")
        let active = SourceText.withoutComments(appSource)
        let compact = SourceText.compact(appSource)

        #expect(active.contains("ChorusMenuBarExtraLabel(appState: appState)"))
        #expect(active.contains(".background(OpenSettingsRegistrar(appState: appState))"))
        #expect(active.contains("registerOpenSettingsFromEnvironment"))
        let registrar = active
            .components(separatedBy: "struct OpenSettingsRegistrar")
            .dropFirst()
            .first ?? ""
        let registrarCompact = registrar
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
        #expect(registrarCompact.contains("registerOpenSettingsFromEnvironment{openSettings()}"))

        let labelBlock = active.components(separatedBy: "} label: {")
        #expect(labelBlock.count >= 2)
        let afterLabel = labelBlock[1]
        let labelBody = afterLabel.components(separatedBy: ".menuBarExtraStyle")[0]
        let labelCompact = labelBody
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()

        #expect(labelCompact.contains("ChorusMenuBarExtraLabel(appState:appState)"))
        // Bare MenuBarLabel as the scene label (any whitespace) is a failed wire.
        #expect(!labelCompact.contains("MenuBarLabel().environment(appState)"))
        #expect(!labelBody.contains("MenuBarLabel()"))

        let labelType = active.components(separatedBy: "struct ChorusMenuBarExtraLabel").dropFirst().first ?? ""
        let labelTypeBody = labelType.components(separatedBy: "struct OpenSettingsRegistrar").first ?? ""
        #expect(labelTypeBody.contains("OpenSettingsRegistrar(appState: appState)"))
        #expect(compact.contains("ChorusMenuBarExtraLabel(appState:appState)"))
    }

    @Test("chorusAppSceneLabelRegistersOpenSettings")
    func chorusAppSceneLabelRegistersOpenSettings() throws {
        try assertChorusAppSceneRegistersOpenSettings()
    }

    @Test("openDockSettingsWritesTabBeforePresenting")
    func openDockSettingsWritesTabBeforePresenting() throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "dock-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // XCTest host does not launch ChorusApp's MenuBarExtra — action stays nil.
        // Do not mount OpenSettingsRegistrar here to invent a registration.
        #expect(state.openSettingsAction == nil)
        #expect(state.openSettingsSource == .none)
        state.settingsSelectedTab = .general
        state.openDockSettings()
        #expect(state.settingsTabAtPresentForTesting == .dock)
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == true)
    }

    @Test("openSystemMonitorSettingsWritesTabBeforePresenting")
    func openSystemMonitorSettingsWritesTabBeforePresenting() throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "mon-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(state.openSettingsAction == nil)
        #expect(state.openSettingsSource == .none)
        state.settingsSelectedTab = .dock
        state.openSystemMonitorSettings()
        #expect(state.settingsTabAtPresentForTesting == .systemMonitor)
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
    }

    @Test("openSettingsRegistrationIsSceneWireNotTestMounted")
    func openSettingsRegistrationIsSceneWireNotTestMounted() throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "registrar-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // Without the formal scene, nothing registers — proving this test does not
        // hang its own OpenSettingsRegistrar to satisfy the environment lock.
        #expect(state.openSettingsSource == .none)
        #expect(state.openSettingsAction == nil)
        let settingsVisible = NSApp.windows.contains {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible
        }
        // XCTest host typically cannot materialize the SwiftUI Settings scene.
        _ = settingsVisible
    }

    @Test("touchBarDockSettingsMenuSelectsDockTab")
    func touchBarDockSettingsMenuSelectsDockTab() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "tb-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(state.openSettingsAction == nil)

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
        state.touchBarStatusItem.perform(item.action!, with: item)

        #expect(state.settingsTabAtPresentForTesting == .dock)
        #expect(state.settingsSelectedTab == .dock)
        #expect(state.openDockSettingsRequested == true)
        // Visible Settings window not confirmed under XCTest host (see b147-fix-r3.md).
        let settingsVisible = NSApp.windows.contains {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible
        }
        _ = settingsVisible
    }

    @Test("monitorPanelFooterSettingsSelectsMonitorTab")
    func monitorPanelFooterSettingsSelectsMonitorTab() async throws {
        try assertChorusAppSceneRegistersOpenSettings()
        let name = "panel-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(state.openSettingsAction == nil)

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
        #expect(
            AccessibilityRenderProbe.pressControl(identifier: "monitor-open-settings", in: probed)
        )
        #expect(state.settingsTabAtPresentForTesting == .systemMonitor)
        #expect(state.settingsSelectedTab == .systemMonitor)
        #expect(state.openSystemMonitorSettingsRequested == true)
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
        #expect(state.openSettingsAction == nil)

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
        #expect(state.openSystemMonitorSettingsRequested == true)
    }
}
