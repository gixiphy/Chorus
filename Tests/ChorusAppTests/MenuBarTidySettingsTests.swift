import Foundation
import MenuBarTidyKit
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

    @Test func unhiddenMenuBarOnlyRowStaysListed() {
        let suite = "test-mbt-unhide-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyHiddenBundleIDs = ["com.example.menu"]
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        controller.familyMembersForTesting = [
            .init(
                bundleID: "com.example.menu", displayName: "Menu",
                bundlePath: "/Applications/Menu.app", kind: .accessory
            )
        ]
        controller.setHidden("com.example.menu", hidden: false)
        #expect(settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.menu"))
        let entries = MenuBarTidyListPreparation.entriesFromFamilyMembers(controller.familyMembersForTesting!)
        let snapshot = MenuBarTidyListPreparation.makeSnapshot(
            entries: entries,
            iconIDs: Set(settings.menuBarTidyMenuBarIconBundleIDs),
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs),
            controller: controller
        )
        #expect((snapshot.zoned[.menuBarOnly] ?? []).contains { $0.bundleID == "com.example.menu" })
    }

    @Test func legacyPressHandlerDefaultsOwnerToRoot() async {
        let suite = "test-mbt-legacy-owner-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyHiddenBundleIDs = ["com.example.hidden.icon"]
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        controller.runningBundleIDsForTesting = [
            "com.example.hidden.icon", "com.hermes.Chorus", "com.apple.controlcenter",
        ]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        // Leave roomForSettleForTesting nil: legacy press-handler mode must not need it.
        var pressed: [MenuBarItem] = []
        controller.pressHandlerForTesting = { item, _ in
            pressed.append(item)
            return pressed.count == 1 ? .notDrawn : .finished(.accessibility)
        }
        let result = await controller.revealAndPress(bundleID: "com.example.hidden.icon", pid: 4242)
        #expect(result == .activated)
        #expect(pressed.count == 2)
        #expect(pressed.allSatisfy { $0.bundleID == "com.example.hidden.icon" && $0.pid == 4242 })

        // Resolver wins over press-handler legacy root rule.
        pressed = []
        controller.menuBarOwnerResolverForTesting = { _, _ in
            MenuBarTidyController.Owner(bundleID: "com.example.other", pid: 99, source: .axItems)
        }
        controller.pressHandlerForTesting = { item, _ in
            pressed.append(item)
            return .finished(.accessibility)
        }
        _ = await controller.revealAndPress(bundleID: "com.example.hidden.icon", pid: 4242)
        #expect(pressed.first?.bundleID == "com.example.other")
        #expect(pressed.first?.pid == 99)
    }
}
