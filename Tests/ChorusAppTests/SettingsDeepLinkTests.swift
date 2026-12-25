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

    @Test("startupIgnoresLegacyDesktopPreferences")
    func startupIgnoresLegacyDesktopPreferences() throws {
        let name = "legacy-desktop-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let defaults = instance.defaults
        let suiteName = "\(Bundle.main.bundleIdentifier ?? "com.hermes.Chorus").instance-\(name)"
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "chorus.monitor.directMenuBarApplied")
        defaults.set(true, forKey: "chorus.monitor.enabled")
        let disabledStatus = SystemMonitorStatusItemConfiguration(enabled: false, metrics: [.cpu])
        let statusData = try #require(try? JSONEncoder().encode(disabledStatus))
        defaults.set(statusData, forKey: "chorus.monitor.statusItem")

        let legacyWidgetPayload = Data(#"{"enabled":true,"metrics":["cpu"]}"#.utf8)
        let legacyFrame = NSStringFromRect(NSRect(x: 40, y: 80, width: 220, height: 96))
        defaults.set(legacyWidgetPayload, forKey: "chorus.monitor.desktopWidget")
        defaults.set(legacyFrame, forKey: "chorus.monitor.widgetFrame")

        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        let windowsBefore = Set(
            NSApp.windows
                .filter { $0.isVisible && $0.level == desktopLevel }
                .map { ObjectIdentifier($0) }
        )

        let state = AppState(instance: instance)

        let newDesktopPanels = NSApp.windows.filter {
            $0.isVisible && $0.level == desktopLevel && !windowsBefore.contains(ObjectIdentifier($0))
        }
        #expect(newDesktopPanels.isEmpty)
        #expect(state.systemMonitor.currentPlanForTesting == .idle)
        #expect(!state.systemMonitor.isSampling)
        #expect(defaults.data(forKey: "chorus.monitor.desktopWidget") == legacyWidgetPayload)
        #expect(defaults.string(forKey: "chorus.monitor.widgetFrame") == legacyFrame)
    }

    @Test("場景建立入口在場景分頁，選單沒有恢復建立列")
    func sceneCreationEntryStaysOnScenesTab() throws {
        let settings = try SourceText.load(repoRelative: "Chorus/UI/SettingsView.swift")
        let general = settings.components(separatedBy: "struct GeneralSettingsTab").dropFirst().first ?? ""
        let generalBody = general.components(separatedBy: "\nstruct ").first ?? general
        #expect(!generalBody.contains("SceneSettingsSection()"))
        let scenes = settings.components(separatedBy: "struct ScenesSettingsTab").dropFirst().first ?? ""
        let scenesBody = scenes.components(separatedBy: "\nstruct ").first ?? scenes
        #expect(scenesBody.contains("SceneSettingsSection()"))
        #expect(settings.contains("case .scenes: ScenesSettingsTab()"))

        let menu = try SourceText.load(repoRelative: "Chorus/UI/MenuBarView.swift")
        #expect(!menu.contains("ScenesRow"))
        #expect(!menu.contains("以目前狀態建立"))
        #expect(!menu.contains("SceneSettingsSection"))
    }
}
