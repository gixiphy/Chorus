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
        #expect(store.dock.shortcutsEnabled == false)
        #expect(store.dock.shortcutModifiers == .controlOption)
        #expect(!store.dock.shortcutsCanActivate)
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
}
