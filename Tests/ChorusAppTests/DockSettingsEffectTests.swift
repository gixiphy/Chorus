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

    @Test("touchBarEnabledUpdatesPhaseReasonsAndDefaults")
    func touchBarEnabledUpdatesPhaseReasonsAndDefaults() {
        let suite = "dock-effect-d1-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let coordinator = DockCoordinator()
        var dock = store.dock
        dock.touchBarEnabled = true
        store.dock = dock
        coordinator.applySettings(dock)
        #expect(coordinator.settings.touchBarEnabled)
        #expect(coordinator.statusLine == "狀態：啟用")
        #expect(coordinator.touchBarPhase == .disabled)
        #expect(!coordinator.blockReasons.contains(.touchBarDisabled))
        #expect(defaults.object(forKey: DockSettingsCoding.touchBarEnabledKey) as? Bool == true)

        dock.touchBarEnabled = false
        store.dock = dock
        coordinator.applySettings(dock)
        #expect(coordinator.blockReasons.contains(.touchBarDisabled))
        #expect(coordinator.statusLine == "狀態：停用")
    }

    @Test("includeRunningAppsChangesEntryCountWithoutPresenting")
    func includeRunningAppsChangesEntryCountWithoutPresenting() {
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 2, running: 3))
        let bridge = TouchBarPrivateBridge(abiRoute: nil)
        let controller = DockTouchBarController(bridge: bridge) { _ in }
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.attach(touchBarController: controller)

        var settings = DockSettings.default
        settings.touchBarEnabled = true
        settings.includeRunningApps = false
        coordinator.applySettings(settings)
        #expect(controller.entryCount == 2)
        #expect(coordinator.touchBarEntrySummary.running == 0)
        #expect(!controller.isPresented)

        settings.includeRunningApps = true
        coordinator.applySettings(settings)
        #expect(controller.entryCount == 5)
        #expect(coordinator.touchBarEntrySummary.running == 3)
    }

    @Test("pauseResumeRequiresEnabledAndUpdatesStatusLine")
    func pauseResumeRequiresEnabledAndUpdatesStatusLine() {
        let coordinator = DockCoordinator()
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        coordinator.pauseTouchBarManually()
        #expect(coordinator.statusLine == "狀態：暫停")
        coordinator.resumeTouchBarManually()
        #expect(coordinator.statusLine == "狀態：啟用")
    }

    @Test("reloadCatalogPublishesSummary")
    func reloadCatalogPublishesSummary() {
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 1, running: 1))
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.reloadCatalog()
        #expect(coordinator.lastReload != nil)
        #expect(coordinator.lastReload?.pinned == catalog.snapshot.pinned.count)
    }

    @Test("rediscoverUpdatesProbeTimestamp")
    func rediscoverUpdatesProbeTimestamp() {
        let coordinator = DockCoordinator()
        #expect(coordinator.lastProbeAt == nil)
        coordinator.reconcile(probe: TouchBarCapability.probe(
            environment: FakeEffectEnvironment(),
            runtime: FakeEffectRuntime(),
            route: nil
        ))
        #expect(coordinator.lastProbeAt != nil)
    }
}

private struct FakeEffectEnvironment: TouchBarEnvironmentReading {
    func modelIdentifier() -> String? { "Mac17,2" }
    func serviceObservation() -> TouchBarService { .notObserved }
}

@MainActor
private final class FakeEffectRuntime: TouchBarRuntimeInspecting {
    func frameworkState() -> TouchBarProbeState { .missing }
    func inspectSymbols() -> [TouchBarSymbolObservation] { [] }
    func shutdown() {}
}
