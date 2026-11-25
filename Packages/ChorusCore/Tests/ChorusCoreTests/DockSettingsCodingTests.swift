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
        #expect(settings.shortcutsEnabled == false)
        #expect(settings.shortcutModifiers == .controlOption)
        #expect(settings.includeRunningApps == true)
        #expect(settings.showHUD == true)
        #expect(settings.hardwareOverride == .automatic)
        #expect(settings.statusItemEnabled == true)
        #expect(settings.overlayEnabled == true)
        #expect(settings.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        #expect(settings.overlayCapturesMediaKeys == false)
        #expect(settings.shortcutsCanActivate == false)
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
        #expect(settings.overlayCapturesMediaKeys == false)
        #expect(settings.overlayKeyRoute == .carbonHotKeys)
    }

    @Test("overlayHotKeyRoundTrips")
    func overlayHotKeyRoundTrips() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift]) // J
        settings.overlayEnabled = false
        settings.overlayCapturesMediaKeys = true
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.overlayHotKey == settings.overlayHotKey)
        #expect(loaded.overlayEnabled == false)
        #expect(loaded.overlayCapturesMediaKeys == true)
        #expect(loaded.overlayKeyRoute == .carbonPlusMediaKeyTap)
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

    /// H3: after changing Dock backup modifiers to ⌘⇧, a recorded ⌃⌥F9 must survive reload.
    /// Load must validate against the *loaded* modifiers — not the Control-Option default.
    @Test("overlayHotKeySurvivesReloadWhenBackupModifiersAreCommandShift")
    func overlayHotKeySurvivesReloadWhenBackupModifiersAreCommandShift() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }

        let commandShift = DockShortcutModifiers(
            control: false, option: false, command: true, shift: true
        )
        #expect(commandShift.isValidPair)
        // ⌃⌥F9 — conflicts with default ⌃⌥ backup, but OK against ⌘⇧ backup.
        let chord = KeyChord(keyCode: 101, modifiers: [.control, .option]) // F9
        #expect(
            DockOverlayHotKeyPolicy.validate(chord, dockShortcutModifiers: .controlOption)
                == .conflictsWithChorus("dock-keyboard-backup")
        )
        #expect(
            DockOverlayHotKeyPolicy.validate(chord, dockShortcutModifiers: commandShift) == .ok
        )

        var settings = DockSettings.default
        settings.shortcutModifiers = commandShift
        settings.overlayHotKey = chord
        DockSettingsCoding.save(settings, to: defaults)

        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.shortcutModifiers == commandShift)
        #expect(loaded.overlayHotKey == chord)
        #expect(loaded.overlayHotKey != DockOverlayHotKeyPolicy.defaultChord)

        // A chord that truly conflicts with the loaded backup still falls back.
        var conflicting = settings
        conflicting.overlayHotKey = KeyChord(keyCode: 122, modifiers: [.command, .shift]) // ⌘⇧F1
        DockSettingsCoding.save(conflicting, to: defaults)
        let loadedConflict = DockSettingsCoding.load(from: defaults)
        #expect(loadedConflict.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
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
        settings.shortcutsEnabled = true
        settings.shortcutModifiers = DockShortcutModifiers(
            control: true, option: false, command: true, shift: false
        )
        settings.shortcutSnapshot = DockShortcutSnapshot(pinnedIdentities: [
            DockAppIdentity(
                bundleIdentifier: "com.apple.Safari",
                appURL: URL(fileURLWithPath: "/Applications/Safari.app")
            )
        ])
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded == settings)
        #expect(loaded.shortcutsCanActivate)
    }

    @Test("unknownSnapshotVersionDisablesActivation")
    func unknownSnapshotVersionDisablesActivation() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        settings.shortcutSnapshot = DockShortcutSnapshot(version: 99, pinnedIdentities: [])
        DockSettingsCoding.save(settings, to: defaults)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.shortcutSnapshot?.isSupported == false)
        #expect(loaded.shortcutsCanActivate == false)
    }

    @Test("invalidModifiersFallBackToControlOption")
    func invalidModifiersFallBackToControlOption() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let bad = DockShortcutModifiers(control: true, option: true, command: true, shift: false)
        defaults.set(try? JSONEncoder().encode(bad), forKey: DockSettingsCoding.shortcutModifiersKey)
        let loaded = DockSettingsCoding.load(from: defaults)
        #expect(loaded.shortcutModifiers == .controlOption)
    }

    @Test("dockKeysArePrefixed")
    func dockKeysArePrefixed() {
        for key in DockSettingsCoding.allKeys {
            #expect(key.hasPrefix("chorus.dock."))
        }
    }
}
