import Foundation
import Testing
@testable import ChorusCore

@Suite("DockSettingsCoding")
struct DockSettingsCodingTests {
    private func suite() -> (UserDefaults, String) {
        let name = "dock-settings-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test("defaultsAreOptInFalse")
    func defaultsAreOptInFalse() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = DockSettingsCoding.load(from: defaults)
        #expect(settings.touchBarEnabled == false)
        #expect(settings.includeRunningApps == true)
        #expect(settings.hardwareOverride == .automatic)
        #expect(settings.statusItemEnabled == true)
        #expect(settings.overlayEnabled == true)
        #expect(settings.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
    }

    @Test("statusItemEnabledDefaultsTrueWhenMissing")
    func statusItemEnabledDefaultsTrueWhenMissing() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(defaults.object(forKey: DockSettingsCoding.statusItemEnabledKey) == nil)
        let settings = DockSettingsCoding.load(from: defaults)
        #expect(settings.statusItemEnabled == true)
    }

    @Test("overlayDefaultsWhenKeysMissing")
    func overlayDefaultsWhenKeysMissing() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = DockSettingsCoding.load(from: defaults)
        #expect(settings.overlayEnabled == true)
        #expect(settings.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
    }

    @Test("overlayHotKeyRoundTrips")
    func overlayHotKeyRoundTrips() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift]) // J
        settings.overlayEnabled = false
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == settings.overlayHotKey)
        #expect(loaded.overlayEnabled == false)
    }

    /// H3: 🌐D must survive restart — must not fall back to ⌃⌥⇧D.
    @Test("fnDOverlayHotKeySurvivesReload")
    func fnDOverlayHotKeySurvivesReload() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 2, modifiers: [.function])
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == KeyChord(keyCode: 2, modifiers: [.function]))
        #expect(loaded.overlayHotKey.displayString == "🌐D")
        #expect(loaded.overlayHotKey != KeyChord(keyCode: 2, modifiers: [.control, .option, .shift]))
    }

    @Test("fnControlHoldDefaultSurvivesReload")
    func fnControlHoldDefaultSurvivesReload() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        #expect(loaded.overlayHotKey.isFunctionControlHold)
        #expect(loaded.overlayHotKey.displayString == "🌐⌃")
    }

    @Test("invalidStoredOverlayHotKeyFallsBackToDefault")
    func invalidStoredOverlayHotKeyFallsBackToDefault() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let bad = KeyChord(keyCode: 2, modifiers: [.option]) // option-only
        defaults.set(try? JSONEncoder().encode(bad), forKey: DockSettingsCoding.overlayHotKeyKey)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
    }

    @Test("statusItemEnabledRoundTrips")
    func statusItemEnabledRoundTrips() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.statusItemEnabled = false
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.statusItemEnabled == false)
    }

    @Test("roundTrip")
    func roundTrip() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        settings.includeRunningApps = false
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded == settings)
    }

    @Test("legacyMediaKeysIgnoredAndCleared")
    func legacyMediaKeysIgnoredAndCleared() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: DockSettingsCoding.overlayCapturesMediaKeysKey)
        DockSettingsCoding.clearLegacyOverlayMediaKeys(from: defaults)
        #expect(defaults.object(forKey: DockSettingsCoding.overlayCapturesMediaKeysKey) == nil)
        #expect(defaults.bool(forKey: DockSettingsCoding.overlayMediaKeysRemovedKey) == true)
        let json = """
        {"touchBarEnabled":false,"includeRunningApps":true,"hardwareOverride":"automatic",\
        "statusItemEnabled":true,"overlayEnabled":true,"overlayHotKey":{"keyCode":65535,\
        "modifiers":3},"overlayCapturesMediaKeys":true}
        """.replacingOccurrences(of: "\\\n", with: "")
        let data = Data(json.utf8)
        let decoded = try? JSONDecoder().decode(DockSettings.self, from: data)
        #expect(decoded != nil)
    }

    @Test("legacyKeyboardFallbackKeysAreIgnoredAndCleared")
    func legacyKeyboardFallbackKeysAreIgnoredAndCleared() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: DockSettingsCoding.shortcutsEnabledKey)
        defaults.set(Data([1, 2, 3]), forKey: DockSettingsCoding.shortcutModifiersKey)
        defaults.set(Data([4, 5]), forKey: DockSettingsCoding.shortcutSnapshotKey)
        defaults.set(true, forKey: DockSettingsCoding.showHUDKey)

        DockSettingsCoding.clearLegacyKeyboardFallbackKeys(from: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.touchBarEnabled == false)
        #expect(defaults.object(forKey: DockSettingsCoding.shortcutsEnabledKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.shortcutModifiersKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.shortcutSnapshotKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.showHUDKey) == nil)
        #expect(defaults.bool(forKey: DockSettingsCoding.keyboardFallbackRemovedKey) == true)
    }

    @Test("dockKeysArePrefixed")
    func dockKeysArePrefixed() {
        for key in DockSettingsCoding.allKeys {
            #expect(key.hasPrefix("chorus.dock."))
        }
    }
}
