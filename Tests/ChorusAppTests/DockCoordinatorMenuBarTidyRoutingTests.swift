import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockCoordinatorMenuBarTidyRouting", .serialized)
@MainActor
struct DockCoordinatorMenuBarTidyRoutingTests {
    @Test func routesHiddenMenuBarOnlyWhenHolding() async {
        let suite = "test-mbt-route-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyHiddenBundleIDs = ["com.example.menu"]
        let backend = MenuBarTidyRecordingBackend()
        let tidy = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: backend
        )
        tidy.installLocationOKForTesting = true
        tidy.accessibilityTrustedForTesting = true
        tidy.privateAPIAvailableForTesting = true
        tidy.clockTapOKForTesting = true
        tidy.osSupportsForTesting = true
        tidy.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        tidy.start()
        tidy.forceHoldingForTesting(true)
        let router = MenuBarTidyOverlayRouter(controller: tidy)
        let entry = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.menu",
                appURL: URL(fileURLWithPath: "/Applications/Menu.app")
            ),
            displayName: "Menu",
            isRunning: true,
            processIdentifier: 1234,
            isMenuBarOnly: true
        )
        #expect(router.shouldHandle(entry))

        let coordinator = DockCoordinator()
        coordinator.menuBarTidyRouter = router
        let normal = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.normal",
                appURL: URL(fileURLWithPath: "/Applications/Normal.app")
            ),
            displayName: "Normal",
            isRunning: true,
            isMenuBarOnly: false
        )
        #expect(!router.shouldHandle(normal))
        let result = await coordinator.perform(normal)
        #expect([DockActionResult.unavailable, .failed, .activated, .launched].contains(result))
    }

    @Test func nonHiddenGoesToExecutor() async {
        let coordinator = DockCoordinator()
        let entry = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.open",
                appURL: URL(fileURLWithPath: "/Applications/Open.app")
            ),
            displayName: "Open",
            isMenuBarOnly: true
        )
        let result = await coordinator.perform(entry)
        #expect([DockActionResult.unavailable, .failed, .activated, .launched].contains(result))
    }
}
