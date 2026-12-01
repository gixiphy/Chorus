import Foundation
import MenuBarTidyKit
import Testing
@testable import Chorus

@Suite("MenuBarTidyStatusItemController", .serialized)
@MainActor
struct MenuBarTidyStatusItemControllerTests {
    @Test func disabledNeverCreatesRegardlessOfVisible() {
        let hosting = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let status = MenuBarTidyStatusItemController(hosting: hosting)
        let suite = "test-mbt-status-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let backend = MenuBarTidyRecordingBackend()
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: backend
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true

        settings.menuBarTidyEnabled = false
        settings.menuBarTidyStatusItemVisible = true
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "mbt-\(UUID().uuidString)", "--fake-taps"])
        )
        status.attach(
            appState: state,
            settings: settings,
            controller: controller,
            isPrimaryInstance: true
        )
        #expect(hosting.created == 0)

        settings.menuBarTidyStatusItemVisible = false
        status.preferencesChanged()
        #expect(hosting.created == 0)
    }

    @Test func createRemoveCreateAndAssertionUnchangedWhenHidingIcon() {
        let hosting = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let status = MenuBarTidyStatusItemController(hosting: hosting)
        let suite = "test-mbt-status2-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let backend = MenuBarTidyRecordingBackend()
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: backend
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyStatusItemVisible = true
        settings.menuBarTidyHiddenBundleIDs = ["com.example.hidden"]
        controller.start()

        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "mbt2-\(UUID().uuidString)", "--fake-taps"])
        )
        status.attach(
            appState: state,
            settings: settings,
            controller: controller,
            isPrimaryInstance: true
        )
        #expect(hosting.created == 1)
        let holdingBefore = controller.isHoldingAssertion

        settings.menuBarTidyStatusItemVisible = false
        status.preferencesChanged()
        #expect(hosting.removed == 1)
        #expect(controller.isHoldingAssertion == holdingBefore)

        settings.menuBarTidyStatusItemVisible = true
        status.preferencesChanged()
        #expect(hosting.created == 2)
        #expect(hosting.handles.count == 1)
    }

    @Test func nonPrimaryNeverCreates() {
        let hosting = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let status = MenuBarTidyStatusItemController(hosting: hosting)
        let suite = "test-mbt-status3-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = true
        settings.menuBarTidyStatusItemVisible = true
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: false,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "mbt3-\(UUID().uuidString)", "--fake-taps"])
        )
        status.attach(
            appState: state,
            settings: settings,
            controller: controller,
            isPrimaryInstance: false
        )
        #expect(hosting.created == 0)
    }
}

@MainActor
final class MenuBarTidyRecordingBackend: AssertionBackend {
    var isAvailable = true
    private(set) var activations = 0
    func activate(allowing bundleIDs: [String], reply: @escaping @Sendable (String?) -> Void) -> AnyObject? {
        activations += 1
        let token = NSObject()
        reply(nil)
        return token
    }
    func invalidate(_ assertion: AnyObject?) {}
}
