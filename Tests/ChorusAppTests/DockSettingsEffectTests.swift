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
    func modifierPairAppliesImmediatelyWhenValid() async throws {
        let state = AppState()
        var dock = state.settings.dock
        dock.shortcutsEnabled = true
        dock.shortcutModifiers = .controlOption
        state.settings.dock = dock

        let center = HotKeyCenter()
        var registeredModifiers: [UInt32] = []
        var nextRef: UInt = 0x3000
        let registrar = DockHotKeyRegistering(
            register: { _, modifiers, _ in
                registeredModifiers.append(modifiers)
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
        state.dockCoordinator.attach(shortcutController: shortcuts, touchBarController: nil)
        state.dockCoordinator.applySettings(state.settings.dock)
        let registeredBefore = registeredModifiers.count
        #expect(registeredBefore > 0)
        let expectedControlOption = DockShortcutController.carbonModifiers(.controlOption)
        #expect(registeredModifiers.allSatisfy { $0 == expectedControlOption })

        // Drive the formal DockSettingsView controls (not a parallel section host).
        let host = DockModifierDraftHost(draft: state.settings.dock.shortcutModifiers)
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(host: host, sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 720)
        )
        defer { window.close() }

        let next = DockShortcutModifiers(control: false, option: true, command: true, shift: false)
        #expect(next.isValidPair)
        host.draft = next
        for _ in 0..<80 {
            if state.settings.dock.shortcutModifiers == next,
               sink.tokens.contains("dock-modifier-status:已套用")
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }

        #expect(state.settings.dock.shortcutModifiers == next)
        #expect(state.dockCoordinator.settings.shortcutModifiers == next)
        #expect(sink.tokens.contains("dock-modifier-section-present"))
        #expect(host.message == "已套用")
        #expect(sink.tokens.contains("dock-modifier-status:已套用"))
        let expectedNext = DockShortcutController.carbonModifiers(next)
        #expect(registeredModifiers.contains(expectedNext))
        #expect(registeredModifiers.last == expectedNext)
        #expect(registeredModifiers.count > registeredBefore)
        #expect(
            state.dockCoordinator.shortcutStatusLine.contains("⌥⌘")
                || state.dockCoordinator.shortcutStatusLine.contains("已註冊")
        )
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("invalidModifierCountKeepsPreviousPair")
    func invalidModifierCountKeepsPreviousPair() async throws {
        let state = AppState()
        var dock = state.settings.dock
        dock.shortcutsEnabled = true
        dock.shortcutModifiers = .controlOption
        state.settings.dock = dock

        let center = HotKeyCenter()
        var registeredModifiers: [UInt32] = []
        var unregisterCount = 0
        var nextRef: UInt = 0x3100
        let registrar = DockHotKeyRegistering(
            register: { _, modifiers, _ in
                registeredModifiers.append(modifiers)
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
        state.dockCoordinator.attach(shortcutController: shortcuts, touchBarController: nil)
        state.dockCoordinator.applySettings(state.settings.dock)
        let registeredBefore = registeredModifiers.count
        let unregisterBefore = unregisterCount
        #expect(registeredBefore > 0)

        let host = DockModifierDraftHost(draft: state.settings.dock.shortcutModifiers)
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(host: host, sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 720)
        )
        defer { window.close() }

        let invalid = DockShortcutModifiers(control: true, option: true, command: true, shift: false)
        #expect(!invalid.isValidPair)
        host.draft = invalid
        for _ in 0..<80 {
            if sink.tokens.contains("dock-modifier-status:需要恰好兩個") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }

        // Message must appear on the formal page render — parallel host.message alone fails.
        #expect(sink.tokens.contains("dock-modifier-section-present"))
        #expect(host.message == "需要恰好兩個")
        #expect(sink.tokens.contains("dock-modifier-status:需要恰好兩個"))
        #expect(state.settings.dock.shortcutModifiers == .controlOption)
        #expect(state.dockCoordinator.settings.shortcutModifiers == .controlOption)
        #expect(registeredModifiers.count == registeredBefore)
        #expect(unregisterCount == unregisterBefore)
        center.unregisterClient(signature: DockShortcutController.signature)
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

@MainActor
@Observable
private final class DockModifierDraftHost {
    var draft: DockShortcutModifiers
    var message: String = ""
    init(draft: DockShortcutModifiers) { self.draft = draft }
}

/// Hosts the formal `DockSettingsView` with observable draft bindings.
private struct FormalDockSettingsProbeHost: View {
    @Bindable var host: DockModifierDraftHost
    var sink: ChorusRenderProbeSink
    var state: AppState

    var body: some View {
        ChorusRenderProbeHost(
            sink: sink,
            content: DockSettingsView(
                draftModifiers: $host.draft,
                statusMessage: $host.message
            )
            .environment(state)
        )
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
