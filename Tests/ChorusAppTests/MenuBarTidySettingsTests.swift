import Foundation
import Testing
@testable import Chorus

@Suite("MenuBarTidySettings")
@MainActor
struct MenuBarTidySettingsTests {
    @Test func defaultsAndPersistence() {
        let suite = "test-mbt-settings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        #expect(store.menuBarTidyEnabled == false)
        #expect(store.menuBarTidyStatusItemVisible == true)

        store.menuBarTidyStatusItemVisible = false
        let again = SettingsStore(defaults: defaults)
        #expect(again.menuBarTidyStatusItemVisible == false)
    }

    @Test func hiddenListSanitizes() {
        let own = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
        var raw = [own, "com.apple.controlcenter", "com.example.a", "com.example.a", "com.example.b"]
        raw += (0..<600).map { "com.pad.\($0)" }
        let cleaned = SettingsStore.sanitizedMenuBarTidyBundleIDs(raw, ownBundleID: own)
        #expect(!cleaned.contains(own))
        #expect(!cleaned.contains(where: { $0.hasPrefix("com.apple.") }))
        #expect(cleaned.filter { $0 == "com.example.a" }.count == 1)
        #expect(cleaned.count <= 500)
    }
}
