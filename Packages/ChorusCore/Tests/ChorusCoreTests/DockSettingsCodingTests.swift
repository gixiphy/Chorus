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
        #expect(settings.overlayEnabled == true)
        #expect(settings.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        #expect(settings.menuBarIconEnabled == true)
        #expect(settings.overlayDismissSeconds == 3)
        #expect(DockSettings.default.menuBarIconEnabled == true)
        #expect(DockSettings.default.overlayDismissSeconds == 3)
    }

    @Test("overlayDismissSecondsRoundTripsAndSanitizes")
    func overlayDismissSecondsRoundTripsAndSanitizes() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayDismissSeconds = 8
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayDismissSeconds == 8)
        #expect(DockSettings.sanitizeDismissSeconds(7) == 3)
        #expect(DockSettings.allowedDismissSeconds == [3, 5, 8, 10])
    }

    @Test("overlayDefaultsWhenKeysMissing")
    func overlayDefaultsWhenKeysMissing() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = DockSettingsCoding.load(from: defaults)
        #expect(settings.overlayEnabled == true)
        #expect(settings.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        #expect(settings.menuBarIconEnabled == true)
    }

    @Test("overlayHotKeyRoundTrips")
    func overlayHotKeyRoundTrips() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift]) // J
        settings.overlayEnabled = false
        settings.menuBarIconEnabled = false
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == settings.overlayHotKey)
        #expect(loaded.overlayEnabled == false)
        #expect(loaded.menuBarIconEnabled == false)
    }

    @Test("explicitMenuBarIconOffSurvivesMissingDefaultTrue")
    func explicitMenuBarIconOffSurvivesMissingDefaultTrue() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(defaults.object(forKey: DockSettingsCoding.menuBarIconEnabledKey) == nil)
        #expect(DockSettingsCoding.load(from: defaults).menuBarIconEnabled == true)
        defaults.set(false, forKey: DockSettingsCoding.menuBarIconEnabledKey)
        #expect(DockSettingsCoding.load(from: defaults).menuBarIconEnabled == false)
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

    @Test("roundTrip")
    func roundTrip() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayEnabled = false
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded == settings)
    }

    @Test("legacyTouchBarJSONDecodesWithoutThrowing")
    func legacyTouchBarJSONDecodesWithoutThrowing() throws {
        let json = """
        {"touchBarEnabled":true,"includeRunningApps":false,"hardwareOverride":"treatAsPresent",\
        "statusItemEnabled":false,"overlayEnabled":false,"overlayHotKey":{"keyCode":38,\
        "modifiers":7}}
        """.replacingOccurrences(of: "\\\n", with: "")
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(DockSettings.self, from: data)
        #expect(decoded.overlayEnabled == false)
        #expect(decoded.overlayHotKey == KeyChord(keyCode: 38, modifiers: [.control, .option, .shift]))
    }

    @Test("clearLegacyTouchBarKeysRemovesFourKeysAndIsIdempotent")
    func clearLegacyTouchBarKeysRemovesFourKeysAndIsIdempotent() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: DockSettingsCoding.touchBarEnabledKey)
        defaults.set(false, forKey: DockSettingsCoding.includeRunningAppsKey)
        defaults.set("treatAsPresent", forKey: DockSettingsCoding.hardwareOverrideKey)
        defaults.set(false, forKey: DockSettingsCoding.statusItemEnabledKey)

        DockSettingsCoding.clearLegacyTouchBarKeys(from: defaults)
        #expect(defaults.object(forKey: DockSettingsCoding.touchBarEnabledKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.includeRunningAppsKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.hardwareOverrideKey) == nil)
        #expect(defaults.object(forKey: DockSettingsCoding.statusItemEnabledKey) == nil)
        #expect(defaults.bool(forKey: DockSettingsCoding.touchBarRemovedKey) == true)

        defaults.set(true, forKey: DockSettingsCoding.touchBarEnabledKey)
        DockSettingsCoding.clearLegacyTouchBarKeys(from: defaults)
        #expect(defaults.object(forKey: DockSettingsCoding.touchBarEnabledKey) as? Bool == true)
    }

    @Test("encodeOmitsLegacyTouchBarKeys")
    func encodeOmitsLegacyTouchBarKeys() throws {
        let settings = DockSettings.default
        let data = try JSONEncoder().encode(settings)
        let json = String(data: data, encoding: .utf8) ?? ""
        #expect(!json.contains("touchBarEnabled"))
        #expect(!json.contains("includeRunningApps"))
        #expect(!json.contains("hardwareOverride"))
        #expect(!json.contains("statusItemEnabled"))
        #expect(json.contains("overlayEnabled"))
        #expect(json.contains("menuBarIconEnabled"))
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
        #expect(loaded.overlayEnabled == true)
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
        #expect(DockSettingsCoding.allKeys == [
            DockSettingsCoding.overlayEnabledKey,
            DockSettingsCoding.overlayHotKeyKey,
            DockSettingsCoding.menuBarIconEnabledKey,
            DockSettingsCoding.overlayDismissSecondsKey,
        ])
        #expect(DockSettingsCoding.menuBarIconEnabledKey != DockSettingsCoding.statusItemEnabledKey)
    }
}
