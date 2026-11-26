import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("TouchBarStatusItemController")
struct TouchBarStatusItemControllerTests {
    @Test func createsAndRemovesWithSettings() {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        var rediscoverCount = 0
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)

        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: { rediscoverCount += 1 }
        )
        #expect(hosting.created == 1)
        #expect(hosting.handles.first?.autosaveName == TouchBarStatusItemController.autosaveName)
        #expect(hosting.handles.first?.menu != nil)

        settings.touchBarEnabled = false
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.removed == 1)
        #expect(hosting.handles.isEmpty)
    }

    @Test func nonPrimaryDoesNotCreate() {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: false,
            onOpenSettings: {},
            onRediscover: {}
        )
        #expect(hosting.created == 0)
    }

    @Test func menuNeedsUpdatePicksUpExternalCoordinatorChangesWithoutRefreshMenu() throws {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )

        let menu = try #require(hosting.handles.first?.menu)
        #expect(menu.delegate === controller)
        let enableBefore = menu.items.first { $0.title == "啟用 Touch Bar Dock" }
        #expect(enableBefore?.state == .on)
        #expect(menu.items.contains { $0.title == "暫停 Touch Bar" })

        // External entries (Dock settings / Chorus menu) mutate the coordinator only.
        coordinator.pauseTouchBarManually()

        // Must NOT call refreshMenu — menuNeedsUpdate itself has to rebuild.
        controller.menuNeedsUpdate(menu)

        let refreshed = try #require(hosting.handles.first?.menu)
        let enableAfter = refreshed.items.first { $0.title == "啟用 Touch Bar Dock" }
        #expect(enableAfter?.state == .on)
        #expect(refreshed.items.contains { $0.title == "恢復 Touch Bar" })
        #expect(refreshed.items.contains { $0.title == "狀態：暫停" })
        #expect(refreshed.items.contains { $0.title == "已手動暫停 Touch Bar" })
        #expect(!refreshed.items.contains { $0.title == "Touch Bar Dock 未啟用" })
    }

    @Test func menuWillOpenDoesNotChangeMenuStructure() throws {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )

        let menu = try #require(hosting.handles.first?.menu)
        let titlesBefore = menu.items.map(\.title)
        let countBefore = menu.items.count

        coordinator.pauseTouchBarManually()

        controller.menuWillOpen(menu)

        #expect(menu.items.count == countBefore)
        #expect(menu.items.map(\.title) == titlesBefore)
    }

    @Test func menuReflectsEnabledAndBlockReasonsAndRediscover() {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        var rediscoverCount = 0
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: { rediscoverCount += 1 }
        )

        coordinator.reconcile(
            probe: TouchBarCapability.probe(
                environment: FakeTBEnv(model: "Mac17,2", service: .notObserved),
                runtime: FakeTBRuntime(),
                route: nil
            )
        )
        controller.refreshMenu()

        let menu = hosting.handles.first?.menu
        #expect(menu != nil)
        let titles = menu?.items.map(\.title) ?? []
        #expect(titles.contains(where: { $0.contains("啟用 Touch Bar Dock") }))
        #expect(titles.contains("Dock 設定…"))
        #expect(!titles.contains(where: { $0.contains("Dock 與 Touch Bar") }))
        #expect(titles.contains(where: { $0.contains("硬體未知") || $0.contains("ABI") }))
        let enableItem = menu?.items.first { $0.title == "啟用 Touch Bar Dock" }
        #expect(enableItem?.state == .on)

        let rediscover = menu?.items.first { $0.title == "重新探測" }
        #expect(rediscover?.action == #selector(TouchBarStatusItemController.rediscover))
        controller.rediscover()
        #expect(rediscoverCount == 1)
    }
}

@MainActor
@Suite("MenuBarExtrasInstaller")
struct MenuBarExtrasInstallerTests {
    @Test func createsMonitorBeforeTouchBar() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let touchBarHost = RecordingStatusHosting(label: "touchBar") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            touchBarHosting: touchBarHost,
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
        let coordinator = DockCoordinator()
        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        let name = "extras-order-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // Window arrangement stays off — makeOrder records only the three creates.
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            dockCoordinator: coordinator,
            isPrimaryInstance: true,
            onOpenDockSettings: {},
            onRediscover: {},
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        #expect(installer.makeOrder == ["monitor", "touchBar", "clock"])
    }
}

private struct FakeTBEnv: TouchBarEnvironmentReading {
    var model: String?
    var service: TouchBarService
    func modelIdentifier() -> String? { model }
    func serviceObservation() -> TouchBarService { service }
}

@MainActor
private final class FakeTBRuntime: TouchBarRuntimeInspecting {
    func frameworkState() -> TouchBarProbeState { .present }
    func inspectSymbols() -> [TouchBarSymbolObservation] {
        [
            .init(
                name: "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:",
                required: true,
                state: .present,
                typeEncoding: "v@:@@"
            ),
            .init(
                name: "dismissSystemModalTouchBar:",
                required: true,
                state: .present,
                typeEncoding: "v@:@"
            ),
        ]
    }
    func shutdown() {}
}
