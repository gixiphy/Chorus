import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("MenuBarExtrasInstaller")
struct MenuBarExtrasInstallerTests {
    @Test func createsMonitorBeforeClock() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost
        )
        let suite = "test-extras-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let clockPreferences = MenuBarClockPreferences(defaults: defaults)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let name = "extras-order-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // Window arrangement stays off — makeOrder records only created items.
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        #expect(installer.makeOrder == ["monitor", "clock"])
        #expect(windowHost.created == 0)
    }
}
