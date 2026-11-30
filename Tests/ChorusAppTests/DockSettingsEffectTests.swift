import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockSettingsEffect", .serialized)
@MainActor
struct DockSettingsEffectTests {
    private func sampleEntry(_ id: String, name: String, pinned: Bool = true) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: id,
                appURL: URL(fileURLWithPath: "/Applications/\(name).app")
            ),
            displayName: name,
            isPinned: pinned,
            isRunning: !pinned
        )
    }

    private func sampleSnapshot(pinned: Int = 3, running: Int = 2) -> DockSnapshot {
        var pins: [DockAppEntry] = []
        for i in 0..<pinned {
            pins.append(sampleEntry("com.example.pin\(i)", name: "Pin\(i)", pinned: true))
        }
        var runs: [DockAppEntry] = []
        for i in 0..<running {
            runs.append(sampleEntry("com.example.run\(i)", name: "Run\(i)", pinned: false))
        }
        return DockSnapshot(version: 1, pinned: pins, running: runs)
    }

    @Test("overlayEnabledRoundTripsThroughStore")
    func overlayEnabledRoundTripsThroughStore() {
        let suite = "dock-effect-overlay-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let coordinator = DockCoordinator()
        var dock = store.dock
        dock.overlayEnabled = false
        store.dock = dock
        coordinator.applySettings(dock)
        #expect(coordinator.settings.overlayEnabled == false)
        #expect(defaults.object(forKey: DockSettingsCoding.overlayEnabledKey) as? Bool == false)

        dock.overlayEnabled = true
        store.dock = dock
        coordinator.applySettings(dock)
        #expect(coordinator.settings.overlayEnabled == true)
    }

    @Test("reloadCatalogPublishesSummary")
    func reloadCatalogPublishesSummary() {
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 1, running: 1))
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.reloadCatalog()
        #expect(coordinator.lastReload != nil)
        #expect(coordinator.lastReload?.pinned == catalog.snapshot.pinned.count)
    }
}
