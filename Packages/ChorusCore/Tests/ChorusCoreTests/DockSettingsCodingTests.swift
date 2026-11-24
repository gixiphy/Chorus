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
        #expect(settings.shortcutsCanActivate == false)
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
