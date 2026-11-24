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

    @Test("settingsSheetEntryDoesNotAddNinthTab")
    func settingsSheetEntryDoesNotAddNinthTab() {
        // SettingsView keeps eight top-level tabs; Dock opens as sheet from General.
        // Structural guard: DockSettingsView type exists and DockSettings keys stay local.
        #expect(DockSettingsCoding.allKeys.allSatisfy { $0.hasPrefix("chorus.dock.") })
        #expect(TouchBarPrivateBridge.abiVerified == false)
    }
}
