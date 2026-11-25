import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import SwiftUI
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
    func shortcutsToggleRegistersAndUnregisters() async throws {
        let name = "b145-r22-shortcuts-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.dockCoordinator.isPrimaryInstance = true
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
        state.dockCoordinator.catalog.freezeSnapshotForTesting(sampleSnapshot(pinned: 3, running: 0))
        state.dockCoordinator.attach(shortcutController: shortcuts, touchBarController: nil)

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 1400)
        )
        defer { window.close() }

        for _ in 0..<80 {
            if DockShortcutsToggleTesting.set != nil,
               sink.tokens.contains("dock-shortcuts-fn-note-present"),
               AccessibilityRenderProbe.textFieldStringValue(
                   forIdentifier: "dock-shortcuts-fn-note",
                   in: hosting
               ) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        // Formal control labels — removing symbols fails these probes.
        #expect(sink.tokens.contains("dock-modifier-symbol-control:⌃ Control"))
        #expect(sink.tokens.contains("dock-modifier-symbol-option:⌥ Option"))
        #expect(sink.tokens.contains("dock-modifier-symbol-command:⌘ Command"))
        #expect(sink.tokens.contains("dock-modifier-symbol-shift:⇧ Shift"))
        // Formal NSTextField must be visible — clear textColor / isHidden must fail.
        let drawnFnNote = try #require(
            AccessibilityRenderProbe.textField(
                forIdentifier: "dock-shortcuts-fn-note",
                in: hosting
            )
        )
        #expect(drawnFnNote.stringValue.contains("🌐 fn"))
        let fnNoteColor = try #require(drawnFnNote.textColor)
        #expect(fnNoteColor != NSColor.clear)
        #expect(drawnFnNote.isHidden == false)
        #expect(sink.tokens.contains("dock-shortcuts-fn-note-present"))
        #expect(state.settings.dock.shortcutsEnabled == false)

        let setToggle = try #require(DockShortcutsToggleTesting.set)
        setToggle(true)
        for _ in 0..<80 {
            if state.settings.dock.shortcutsEnabled,
               sink.tokens.contains("dock-shortcuts-toggle:on")
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        #expect(state.settings.dock.shortcutsEnabled == true)
        #expect(!(state.dockCoordinator.lastShortcutResult?.disabled ?? true))
        #expect(!(state.dockCoordinator.lastShortcutResult?.registeredIDs.isEmpty ?? true))
        #expect(state.dockCoordinator.shortcutStatusLine.contains("已註冊"))
        #expect(sink.tokens.contains("dock-shortcuts-toggle:on"))

        setToggle(false)
        for _ in 0..<80 {
            if !state.settings.dock.shortcutsEnabled,
               sink.tokens.contains("dock-shortcuts-toggle:off")
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        #expect(state.settings.dock.shortcutsEnabled == false)
        #expect(state.dockCoordinator.lastShortcutResult?.disabled == true)
        #expect(state.dockCoordinator.shortcutStatusLine.contains("已停用"))
        #expect(unregisterCount > 0)
        #expect(sink.tokens.contains("dock-shortcuts-toggle:off"))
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

        // Formal DockSettingsView only — operate drawn toggles, never assign draft.
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 720)
        )
        defer { window.close() }

        let next = DockShortcutModifiers(control: false, option: true, command: true, shift: false)
        #expect(next.isValidPair)
        for _ in 0..<40 {
            if AccessibilityRenderProbe.containsIdentifier("dock-modifier-status", in: hosting)
                || sink.tokens.contains("dock-modifier-section-present")
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }
        // Formal picker must be mounted; write through its Binding (not host.draft).
        for _ in 0..<40 {
            if sink.tokens.contains("dock-modifier-section-present"),
               DockModifierPickerTesting.set != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        #expect(sink.tokens.contains("dock-modifier-section-present"))
        // Each modifier Toggle must keep its own Binding — flipping Control alone must not
        // rewrite Option/Command/Shift. Wiring Control's Binding to Option fails this.
        for _ in 0..<40 where DockModifierToggleTesting.setControl == nil
            || DockModifierToggleTesting.readDraft == nil
        {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let readDraft = try #require(DockModifierToggleTesting.readDraft)
        let before = readDraft()
        #expect(before.control == true)
        #expect(before.option == true)
        #expect(before.command == false)
        #expect(before.shift == false)
        let setControl = try #require(DockModifierToggleTesting.setControl)
        setControl(false)
        for _ in 0..<40 {
            if readDraft().control == false { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let afterControl = readDraft()
        #expect(afterControl.control == false)
        // Only Control's own Binding was written — Option must stay as before.
        #expect(afterControl.option == before.option)
        #expect(afterControl.command == before.command)
        #expect(afterControl.shift == before.shift)

        let setModifiers = try #require(DockModifierPickerTesting.set)
        setModifiers(next)
        for _ in 0..<100 {
            if state.settings.dock.shortcutModifiers == next,
               sink.tokens.contains("dock-modifier-status:已套用")
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }

        #expect(state.settings.dock.shortcutModifiers == next)
        #expect(state.dockCoordinator.settings.shortcutModifiers == next)
        // Probe is attached to Text(statusMessage) — removing that Text drops this token.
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

    @Test(
        "singleModifierToggleOnlyFlipsOwnBinding",
        arguments: [
            DockModifierPickerKey.option,
            DockModifierPickerKey.command,
            DockModifierPickerKey.shift,
        ]
    )
    func singleModifierToggleOnlyFlipsOwnBinding(_ key: DockModifierPickerKey) async throws {
        // Option / Command / Shift each have their own Toggle Binding — wiring Command to
        // Option must fail the Command case. Control is covered in modifierPairAppliesImmediatelyWhenValid.
        let state = AppState()
        var dock = state.settings.dock
        dock.shortcutsEnabled = true
        dock.shortcutModifiers = .controlOption
        state.settings.dock = dock

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 720)
        )
        defer { window.close() }

        for _ in 0..<40 where DockModifierToggleTesting.readDraft == nil
            || DockModifierToggleTesting.setOption == nil
            || DockModifierToggleTesting.setCommand == nil
            || DockModifierToggleTesting.setShift == nil
        {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let readDraft = try #require(DockModifierToggleTesting.readDraft)
        let before = readDraft()
        #expect(before.control == true)
        #expect(before.option == true)
        #expect(before.command == false)
        #expect(before.shift == false)

        let set: (Bool) -> Void
        let target: Bool
        switch key {
        case .control:
            set = try #require(DockModifierToggleTesting.setControl)
            target = false
        case .option:
            set = try #require(DockModifierToggleTesting.setOption)
            target = false
        case .command:
            set = try #require(DockModifierToggleTesting.setCommand)
            target = true
        case .shift:
            set = try #require(DockModifierToggleTesting.setShift)
            target = true
        }
        set(target)
        for _ in 0..<40 {
            let draft = readDraft()
            let matched: Bool = switch key {
            case .control: draft.control == target
            case .option: draft.option == target
            case .command: draft.command == target
            case .shift: draft.shift == target
            }
            if matched { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let after = readDraft()
        switch key {
        case .control:
            #expect(after.control == target)
            #expect(after.option == before.option)
            #expect(after.command == before.command)
            #expect(after.shift == before.shift)
        case .option:
            #expect(after.option == target)
            #expect(after.control == before.control)
            #expect(after.command == before.command)
            #expect(after.shift == before.shift)
        case .command:
            #expect(after.command == target)
            #expect(after.control == before.control)
            #expect(after.option == before.option)
            #expect(after.shift == before.shift)
        case .shift:
            #expect(after.shift == target)
            #expect(after.control == before.control)
            #expect(after.option == before.option)
            #expect(after.command == before.command)
        }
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

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockSettingsProbeHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 720)
        )
        defer { window.close() }

        let invalid = DockShortcutModifiers(control: true, option: true, command: true, shift: false)
        #expect(!invalid.isValidPair)
        for _ in 0..<40 {
            if sink.tokens.contains("dock-modifier-section-present") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }
        for _ in 0..<40 {
            if sink.tokens.contains("dock-modifier-section-present"),
               DockModifierPickerTesting.set != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let setModifiers = try #require(DockModifierPickerTesting.set)
        setModifiers(invalid)
        for _ in 0..<100 {
            if sink.tokens.contains("dock-modifier-status:需要恰好兩個") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }

        // Both hints are Text-mounted probes — removing those Texts drops the tokens.
        #expect(sink.tokens.contains("dock-modifier-section-present"))
        #expect(
            sink.tokens.contains("dock-modifier-status:需要恰好兩個")
                || sink.tokens.contains("dock-modifier-pair-hint:需要恰好兩個")
        )
        #expect(sink.tokens.contains("dock-modifier-pair-hint:需要恰好兩個"))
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

/// Hosts the formal `DockSettingsView` (no injected draft — tests must drive UI controls).
private struct FormalDockSettingsProbeHost: View {
    var sink: ChorusRenderProbeSink
    var state: AppState

    var body: some View {
        ChorusRenderProbeHost(
            sink: sink,
            content: DockSettingsView()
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
