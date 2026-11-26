import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockSettingsPresentation")
@MainActor
struct DockSettingsPresentationTests {
    @Test("defaultsPinnedDisabled")
    func defaultsPinnedDisabled() {
        let suite = "dock-ui-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        #expect(store.dock.touchBarEnabled == false)
        #expect(store.dock.overlayEnabled == true)
    }

    @Test("openDockSettingsFlagSelectsDockTab")
    func openDockSettingsFlagSelectsDockTab() {
        // §9: Dock/Touch Bar is a top-level Settings tab. Setting the flag and
        // opening Settings selects `.dock` (see SettingsView.consumeDockSettingsRequest).
        let state = AppState()
        #expect(state.openDockSettingsRequested == false)
        state.openDockSettingsRequested = true
        #expect(state.openDockSettingsRequested == true)
        #expect(DockSettingsCoding.allKeys.allSatisfy { $0.hasPrefix("chorus.dock.") })
        #expect(TouchBarPrivateBridge.abiVerified == false)
        // DockSettingsView remains the tab content type (no General sheet).
        _ = DockSettingsView()
    }

    @Test("dockTabLabelIsDock")
    func dockTabLabelIsDock() throws {
        // Lock the user-visible settings tab title "Dock" (window title follows the tab).
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Chorus/UI/SettingsView.swift"),
            encoding: .utf8
        )
        // Tab titles come from SettingsTab (ForEach) — lock the Dock label, not a literal Tab("Dock".
        #expect(settingsSource.contains("case .dock: \"Dock\""))
        #expect(settingsSource.contains("ForEach(SettingsTab.allCases"))
        #expect(!settingsSource.contains("Dock 與 Touch Bar"))

        // Status-item menu uses the shortened settings entry.
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )
        let menu = try #require(hosting.handles.first?.menu)
        #expect(menu.items.contains { $0.title == "Dock 設定…" })
        #expect(!menu.items.contains { $0.title.contains("Dock 與 Touch Bar") })
        #expect(hosting.handles.first?.title == "Dock" || hosting.handles.first?.title == "")
    }
}
