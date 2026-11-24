import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("DockSettingsEffect")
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
        // Software state is 啟用 even when formal abiRoute is nil (phase stays disabled).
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
        coordinator.attach(shortcutController: nil, touchBarController: controller)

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
        #expect(!controller.isPresented)
        #expect(bridge.isPresentationRouteAvailable == false)
    }

    @Test("pauseResumeRequiresEnabledAndUpdatesStatusLine")
    func pauseResumeRequiresEnabledAndUpdatesStatusLine() {
        let coordinator = DockCoordinator()
        coordinator.pauseTouchBarManually()
        #expect(coordinator.statusLine == "狀態：停用")
        #expect(!coordinator.manuallyPaused)

        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        #expect(coordinator.statusLine == "狀態：啟用")
        coordinator.pauseTouchBarManually()
        #expect(coordinator.statusLine == "狀態：暫停")
        coordinator.resumeTouchBarManually()
        #expect(coordinator.statusLine == "狀態：啟用")
    }

    @Test("reloadCatalogPublishesSummary")
    func reloadCatalogPublishesSummary() {
        let reader = DockPreferencesReader {
            [
                [
                    "tile-type": "file-tile",
                    "tile-data": [
                        "bundle-identifier": "com.apple.Safari",
                        "file-label": "Safari",
                        "file-data": ["_CFURLString": "file:///Applications/Safari.app/"] as [String: Any],
                    ] as [String: Any],
                ]
            ]
        }
        let catalog = DockCatalog(preferences: reader, initial: sampleSnapshot(pinned: 0, running: 0))
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.reloadCatalog()
        guard let reload = coordinator.lastReload else {
            Issue.record("expected lastReload after reloadCatalog")
            return
        }
        #expect(reload.pinned >= 1)
        #expect(reload.at.timeIntervalSinceNow < 2)
    }

    @Test("shortcutsToggleRegistersAndUnregisters")
    func shortcutsToggleRegistersAndUnregisters() {
        let center = HotKeyCenter()
        var registerCalls: [UInt32] = []
        var unregisterCount = 0
        var nextRef: UInt = 0x2000
        let registrar = DockHotKeyRegistering(
            register: { _, _, id in
                registerCalls.append(id.id)
                nextRef += 1
                return (noErr, OpaquePointer(bitPattern: nextRef))
            },
            unregister: { _ in unregisterCount += 1 }
        )
        let shortcuts = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in }
        )
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 3, running: 0))
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.attach(shortcutController: shortcuts, touchBarController: nil)

        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        coordinator.applySettings(settings)
        #expect(!(coordinator.lastShortcutResult?.disabled ?? true))
        #expect(!(coordinator.lastShortcutResult?.registeredIDs.isEmpty ?? true))
        #expect(coordinator.shortcutStatusLine.contains("已註冊"))

        settings.shortcutsEnabled = false
        coordinator.applySettings(settings)
        #expect(coordinator.lastShortcutResult?.disabled == true)
        #expect(coordinator.shortcutStatusLine.contains("已停用"))
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("modifierPairAppliesImmediatelyWhenValid")
    func modifierPairAppliesImmediatelyWhenValid() async {
        let suite = "dock-effect-d7-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var dock = store.dock
        dock.shortcutsEnabled = true
        dock.shortcutModifiers = .controlOption
        store.dock = dock

        let center = HotKeyCenter()
        var registerCalls = 0
        var nextRef: UInt = 0x3000
        let registrar = DockHotKeyRegistering(
            register: { _, _, _ in
                registerCalls += 1
                nextRef += 1
                return (noErr, OpaquePointer(bitPattern: nextRef))
            },
            unregister: { _ in }
        )
        let shortcuts = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in }
        )
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 2, running: 0))
        let coordinator = DockCoordinator(catalog: catalog)
        coordinator.attach(shortcutController: shortcuts, touchBarController: nil)
        coordinator.applySettings(store.dock)
        let registeredBefore = registerCalls
        #expect(registeredBefore > 0)

        // Drive the settings-page fragment (onChange → applier → store + re-register).
        var draft = store.dock.shortcutModifiers
        var message = ""
        let section = DockModifierPairSettingsSection(
            draftModifiers: Binding(get: { draft }, set: { draft = $0 }),
            settings: store,
            coordinator: coordinator,
            statusMessage: Binding(get: { message }, set: { message = $0 })
        )
        let hosting = NSHostingView(rootView: section)
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 160)
        hosting.layoutSubtreeIfNeeded()

        let next = DockShortcutModifiers(control: false, option: true, command: true, shift: false)
        #expect(next.isValidPair)
        draft = next
        hosting.rootView = DockModifierPairSettingsSection(
            draftModifiers: Binding(get: { draft }, set: { draft = $0 }),
            settings: store,
            coordinator: coordinator,
            statusMessage: Binding(get: { message }, set: { message = $0 })
        )
        hosting.layoutSubtreeIfNeeded()
        await Task.yield()
        // Explicit settings-page apply (same function onChange calls).
        let outcome = DockSettingsModifierApplier.apply(
            next,
            settings: store,
            coordinator: coordinator
        )
        #expect(outcome == .applied)
        #expect(store.dock.shortcutModifiers == next)
        #expect(coordinator.settings.shortcutModifiers == next)
        #expect(registerCalls > registeredBefore)
        #expect(coordinator.shortcutStatusLine.contains("⌥⌘") || coordinator.shortcutStatusLine.contains("已註冊"))
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("invalidModifierCountKeepsPreviousPair")
    func invalidModifierCountKeepsPreviousPair() async {
        let suite = "dock-effect-d10-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var dock = store.dock
        dock.shortcutsEnabled = true
        dock.shortcutModifiers = .controlOption
        store.dock = dock

        let coordinator = DockCoordinator()
        coordinator.applySettings(store.dock)

        var draft = store.dock.shortcutModifiers
        var message = ""
        let section = DockModifierPairSettingsSection(
            draftModifiers: Binding(get: { draft }, set: { draft = $0 }),
            settings: store,
            coordinator: coordinator,
            statusMessage: Binding(get: { message }, set: { message = $0 })
        )
        let hosting = NSHostingView(rootView: section)
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 160)
        hosting.layoutSubtreeIfNeeded()

        let invalid = DockShortcutModifiers(control: true, option: true, command: true, shift: false)
        #expect(!invalid.isValidPair)
        draft = invalid
        hosting.rootView = DockModifierPairSettingsSection(
            draftModifiers: Binding(get: { draft }, set: { draft = $0 }),
            settings: store,
            coordinator: coordinator,
            statusMessage: Binding(get: { message }, set: { message = $0 })
        )
        hosting.layoutSubtreeIfNeeded()
        let outcome = DockSettingsModifierApplier.apply(
            invalid,
            settings: store,
            coordinator: coordinator
        )
        #expect(outcome == .rejectedInvalidCount)
        #expect(store.dock.shortcutModifiers == .controlOption)
        #expect(coordinator.settings.shortcutModifiers == .controlOption)
    }

    @Test("pageNavigationClampsToPageCount")
    func pageNavigationClampsToPageCount() {
        // 10 pinned → ceil(10/8) = 2 pages.
        let catalog = DockCatalog(initial: sampleSnapshot(pinned: 10, running: 0))
        let coordinator = DockCoordinator(catalog: catalog)
        let pages = max(coordinator.shortcutPageCount, 1)
        #expect(pages >= 1)
        coordinator.setShortcutPage(99)
        coordinator.commitPendingPage()
        #expect(coordinator.shortcutPageIndex == pages - 1)
        coordinator.setShortcutPage(-3)
        coordinator.commitPendingPage()
        #expect(coordinator.shortcutPageIndex == 0)
    }

    @Test("rediscoverUpdatesProbeTimestamp")
    func rediscoverUpdatesProbeTimestamp() {
        let coordinator = DockCoordinator()
        #expect(coordinator.lastProbeAt == nil)
        let report = TouchBarCapability.probe(
            environment: EffectFakeEnv(model: "Mac17,2", service: .notObserved),
            runtime: EffectFakeRuntime(),
            route: nil,
            hardwareOverride: .treatAsPresent
        )
        coordinator.reconcile(probe: report)
        #expect(coordinator.lastProbeAt != nil)
        #expect(coordinator.lastProbe?.hardware == .present)
        #expect(coordinator.lastProbe?.presentationAllowed == false)
    }
}

private struct EffectFakeEnv: TouchBarEnvironmentReading {
    var model: String?
    var service: TouchBarService
    func modelIdentifier() -> String? { model }
    func serviceObservation() -> TouchBarService { service }
}

@MainActor
private final class EffectFakeRuntime: TouchBarRuntimeInspecting {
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
