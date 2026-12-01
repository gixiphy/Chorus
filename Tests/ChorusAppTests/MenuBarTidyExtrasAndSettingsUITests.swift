import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarTidyExtrasAndSettingsUI", .serialized)
@MainActor
struct MenuBarTidyExtrasAndSettingsUITests {
    @Test func installerOrderDefaultAndWhenEnabled() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let dockHost = RecordingStatusHosting(label: "dock") { _ in }
        let tidyHost = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost,
            dockHosting: dockHost,
            menuBarTidyHosting: tidyHost
        )
        let suite = "test-mbt-extras-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let clockPreferences = MenuBarClockPreferences(defaults: defaults)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "extras-mbt-\(UUID().uuidString)", "--fake-taps"])
        )
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        #expect(installer.makeOrder == ["monitor", "clock"])

        state.settings.menuBarTidyEnabled = true
        state.settings.menuBarTidyStatusItemVisible = true
        installer.menuBarTidyController.attach(
            appState: state,
            settings: state.settings,
            controller: state.menuBarTidy,
            isPrimaryInstance: true
        )
        // Dedicated tidy status item removed; enabling the feature must not append it.
        #expect(!installer.makeOrder.contains("menuBarTidy"))
        #expect(installer.makeOrder == ["monitor", "clock"])
    }

    @Test func temporaryLiftDoesNotRecreateOtherStatusItems() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let dockHost = RecordingStatusHosting(label: "dock") { _ in }
        let tidyHost = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost,
            dockHosting: dockHost,
            menuBarTidyHosting: tidyHost
        )
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "lift-\(UUID().uuidString)", "--fake-taps"])
        )
        let suite = "test-mbt-lift-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let clockPreferences = MenuBarClockPreferences(defaults: defaults)
        let store = SystemMonitorStore(preferences: preferences, sampler: FakeSystemMonitorSampler())
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        let createdBefore = monitorHost.created + clockHost.created + windowHost.created + dockHost.created
        state.menuBarTidy.setTemporarilyRevealed(true)
        let createdAfter = monitorHost.created + clockHost.created + windowHost.created + dockHost.created
        #expect(createdAfter == createdBefore)
    }

    @Test func statusItemToggleRemovedFeatureStaysInDockSettings() throws {
        let source = try SourceText.load(repoRelative: "Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift")
        let active = SourceText.withoutComments(source)
        #expect(active.contains("啟用選單列整理"))
        #expect(active.contains("preferencesChanged()"))
        #expect(active.contains("暫時顯示全部圖示"))
        #expect(active.contains("恢復隱藏"))
        #expect(active.contains("menubar-tidy-temporary-reveal"))
        #expect(active.contains("isFamilyHidden"))
        #expect(!active.contains("menubar-tidy-status-item-toggle"))
        #expect(!active.contains("在選單列顯示『選單列整理』圖示"))
        #expect(!active.contains("MenuBarTidyStatusItemToggle"))
        let dock = try SourceText.load(repoRelative: "Chorus/UI/DockSettingsView.swift")
        #expect(SourceText.withoutComments(dock).contains("MenuBarTidySettingsSection()"))
    }

    @Test func setHiddenExpandsToFamilySatellites() {
        let suite = "test-mbt-family-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        // Injected names/paths — do not require Box (or any real app) on the machine.
        controller.familyMembersForTesting = [
            .init(
                bundleID: "com.example.foo",
                displayName: "Foo",
                bundlePath: "/Applications/Foo.app"
            ),
            .init(
                bundleID: "com.example.foo.ui",
                displayName: "Foo UI",
                bundlePath: "/Applications/Foo.app/Contents/Resources/Foo UI.app"
            ),
        ]
        settings.menuBarTidyKnownBundleIDs = ["com.example.foo", "com.example.foo.ui"]
        settings.menuBarTidyHiddenBundleIDs = ["com.example.foo.ui"]
        #expect(controller.isFamilyHidden("com.example.foo"))
        controller.setHidden("com.example.foo", hidden: false)
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo"))
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo.ui"))
        controller.setHidden("com.example.foo", hidden: true)
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo"))
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo.ui"))
    }

    @Test func settingsListShowsAppNameNotBundleIDAsTitle() throws {
        let source = try SourceText.load(repoRelative: "Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift")
        let active = SourceText.withoutComments(source)
        #expect(active.contains("Text(entry.name)"))
        #expect(active.contains("Image(nsImage: entry.icon)"))
        #expect(active.contains("輔助程式與背景項目"))
        #expect(active.contains("menubar-tidy-helpers-group"))
        #expect(!active.contains("Toggle(\n                            bundleID"))
        #expect(active.contains("isBackgroundHelper("))
        #expect(active.contains(".prohibited"))
        #expect(active.contains("/LoginItems/"))
        #expect(active.contains(#"\bHelper\b"#) || active.contains("nameLooksLikeHelper"))
        #expect(!active.contains("activationPolicy != .regular"))
    }

    @Test func menuBarAccessoryStaysPrimaryHelpersGoSecondary() {
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .regular,
            bundlePath: "/Applications/Safari.app",
            displayName: "Safari"
        ))
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/Stats.app",
            displayName: "Stats"
        ))
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Applications/Bartender 5.app",
            displayName: "Bartender 5"
        ))

        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .prohibited,
            bundlePath: "/Applications/Bg.app",
            displayName: "Bg"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/Big.app/Contents/Library/LoginItems/Helper.app",
            displayName: "Launch Agent"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Library/LoginItems/Something.app",
            displayName: "Something"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/X.app",
            displayName: "X Helper"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .regular,
            bundlePath: "/Applications/Y.app",
            displayName: "Helper"
        ))
    }
}
