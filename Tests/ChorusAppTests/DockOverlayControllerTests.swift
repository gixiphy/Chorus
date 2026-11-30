import AppKit
import Carbon.HIToolbox
import ChorusCore
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("DockOverlayController")
@MainActor
struct DockOverlayControllerTests {
    private func makeHarness(
        entries: [DockAppEntry] = DockOverlayFixtures.manyEntries(5),
        version: UInt64 = 1,
        trusted: Bool = true,
        failTrigger: Bool = false,
        failFnTrigger: Bool = false
    ) -> (
        controller: DockOverlayController,
        center: HotKeyCenter,
        registrar: RecordingDockHotKeyRegistrar,
        presenter: FakeDockOverlayPresenter,
        clock: ManualOverlayClock,
        permissions: FakePermissionChecking,
        fnTrigger: FakeFnTriggerInstalling,
        launched: Box<[URL]>,
        activated: Box<[DockAppIdentity]>,
        notices: Box<[String]>
    ) {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        if failTrigger {
            registrar.failSignatures = [HotKeyCenter.dockOverlayTriggerSignature]
        }
        let presenter = FakeDockOverlayPresenter()
        let clock = ManualOverlayClock()
        let permissions = FakePermissionChecking(trusted: trusted)
        let fnTrigger = FakeFnTriggerInstalling()
        fnTrigger.failInstall = failFnTrigger
        let launched = Box<[URL]>([])
        let activated = Box<[DockAppIdentity]>([])
        let notices = Box<[String]>([])
        let runningIDs = Set(entries.filter(\.isRunning).compactMap(\.identity.bundleIdentifier))
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                launched.value.append(url)
                return NSRunningApplication()
            },
            runningApplications: {
                NSWorkspace.shared.runningApplications.filter { app in
                    guard let id = app.bundleIdentifier else { return false }
                    return runningIDs.contains(id)
                }
            },
            activate: { app in
                guard let bundle = app.bundleIdentifier,
                      let url = app.bundleURL?.standardizedFileURL
                else { return }
                activated.value.append(DockAppIdentity(bundleIdentifier: bundle, appURL: url))
            }
        )
        let executor = DockActionExecutor(launcher: launcher)
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            clock: clock,
            permissions: permissions,
            fnTriggerInstaller: fnTrigger,
            entriesProvider: { (entries, version) },
            perform: { entry in
                await executor.perform(entry.identity, availability: entry.availability)
            },
            notice: { notices.value.append($0) },
            resultLabel: { result in
                switch result {
                case .unavailable: return "無法開啟"
                case .failed: return "失敗"
                default: return ""
                }
            }
        )
        return (controller, center, registrar, presenter, clock, permissions, fnTrigger, launched, activated, notices)
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func dispatchFnTrigger(_ fn: FakeFnTriggerInstalling) {
        fn.emit()
    }

    private func dispatchCarbonTrigger(_ center: HotKeyCenter) {
        _ = center.dispatch(
            HotKeyCenterID(
                signature: HotKeyCenter.dockOverlayTriggerSignature,
                id: 1,
                eventKind: UInt32(kEventHotKeyPressed)
            )
        )
    }

    private func dispatchSession(_ center: HotKeyCenter, id: UInt32) {
        _ = center.dispatch(
            HotKeyCenterID(
                signature: HotKeyCenter.dockOverlaySessionSignature,
                id: id,
                eventKind: UInt32(kEventHotKeyPressed)
            )
        )
    }

    @Test("triggerRegistersDefaultChordFnControlHold")
    func triggerRegistersDefaultChordFnControlHold() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
        #expect(DockOverlayHotKeyPolicy.defaultChord.isFunctionControlHold)
        #expect(DockOverlayHotKeyPolicy.defaultChord.modifiers == [.function, .control])
        #expect(DockOverlayHotKeyPolicy.defaultChord.displayString == "🌐⌃")
        #expect(h.fnTrigger.isInstalled)
        #expect(h.fnTrigger.lastHoldModifiers == [.function, .control])
        #expect(h.fnTrigger.lastKeyCode == nil)
        #expect(h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlayTriggerSignature
        }.isEmpty)
    }

    @Test("triggerOpensOverlayWithLabeledApps")
    func triggerOpensOverlayWithLabeledApps() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.count == 1)
        #expect(h.presenter.shown[0].labeled.count == 5)
        #expect(h.presenter.isVisible)
        guard case .open = h.controller.state else {
            Issue.record("expected open")
            return
        }
    }

    @Test("overflowAppsShownWithoutFunctionKeyAndCount")
    func overflowAppsShownWithoutFunctionKeyAndCount() {
        // maxLabeled = 36; beyond that stays unlabeled.
        let h = makeHarness(entries: DockOverlayFixtures.manyEntries(40))
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let layout = h.presenter.shown[0]
        #expect(layout.labeled.count == 36)
        #expect(layout.overflowCount == 4)
        #expect(layout.overflow.allSatisfy { $0.shortcut == nil })
        #expect(layout.labeled[10].shortcut?.label == "q")
        #expect(layout.labeled[35].shortcut?.label == "m")
    }

    /// H4: F-key launch must use AppState's formal entriesProvider / perform closures.
    private func makeAppStateOverlayHarness(
        entries: [DockAppEntry]
    ) -> (
        state: AppState,
        launched: Box<[URL]>,
        activated: Box<[DockAppIdentity]>
    ) {
        let name = "b145-h4-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.dockCoordinator.isPrimaryInstance = true
        let launched = Box<[URL]>([])
        let activated = Box<[DockAppIdentity]>([])
        let runningIDs = Set(entries.filter(\.isRunning).compactMap(\.identity.bundleIdentifier))
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                launched.value.append(url)
                return NSRunningApplication()
            },
            runningApplications: {
                NSWorkspace.shared.runningApplications.filter { app in
                    guard let id = app.bundleIdentifier else { return false }
                    return runningIDs.contains(id)
                }
            },
            activate: { app in
                guard let bundle = app.bundleIdentifier,
                      let url = app.bundleURL?.standardizedFileURL
                else { return }
                activated.value.append(DockAppIdentity(bundleIdentifier: bundle, appURL: url))
            }
        )
        state.dockCoordinator.actionExecutor.replaceLauncherForTesting(launcher)
        state.dockCoordinator.catalog.freezeSnapshotForTesting(
            DockSnapshot(version: 1, pinned: entries, running: [])
        )
        // Carbon chord avoids AX for open; still uses AppState formal closures.
        var dock = state.settings.dock
        dock.overlayEnabled = true
        dock.overlayHotKey = KeyChord(keyCode: 2, modifiers: [.control, .option, .shift])
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        return (state, launched, activated)
    }

    private func dispatchAppStateSession(_ state: AppState, id: UInt32) {
        _ = state.hotKeyCenter.dispatch(
            HotKeyCenterID(
                signature: HotKeyCenter.dockOverlaySessionSignature,
                id: id,
                eventKind: UInt32(kEventHotKeyPressed)
            )
        )
    }

    @Test("keyActivatesRunningApp")
    func keyActivatesRunningApp() async throws {
        let finder = try #require(
            NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == "com.apple.finder"
            }
        )
        let finderURL = try #require(finder.bundleURL).standardizedFileURL
        var entries = DockOverlayFixtures.manyEntries(3)
        entries[0] = DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: "com.apple.finder", appURL: finderURL),
            displayName: "Finder",
            isPinned: true,
            isRunning: true,
            availability: .available
        )
        let h = makeAppStateOverlayHarness(entries: entries)
        defer { h.state.dockOverlayController.shutdown() }
        h.state.dockOverlayController.previewOverlay()
        #expect({
            if case .open = h.state.dockOverlayController.state { return true }
            return false
        }())
        dispatchAppStateSession(h.state, id: 1)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.activated.value.count == 1)
        #expect(h.activated.value.first?.bundleIdentifier == "com.apple.finder")
        #expect(h.launched.value.isEmpty)
    }

    @Test("keyLaunchesNotRunningApp")
    func keyLaunchesNotRunningApp() async {
        let h = makeAppStateOverlayHarness(entries: DockOverlayFixtures.manyEntries(5))
        defer { h.state.dockOverlayController.shutdown() }
        h.state.dockOverlayController.previewOverlay()
        dispatchAppStateSession(h.state, id: 2)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.launched.value == [URL(fileURLWithPath: "/Applications/A2.app")])
        #expect(h.activated.value.isEmpty)
    }

    @Test("keyMapsToCorrectAppInDockOrder")
    func keyMapsToCorrectAppInDockOrder() async {
        let h = makeAppStateOverlayHarness(entries: DockOverlayFixtures.manyEntries(5))
        defer { h.state.dockOverlayController.shutdown() }
        h.state.dockOverlayController.previewOverlay()
        dispatchAppStateSession(h.state, id: 3)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.launched.value.first?.lastPathComponent == "A3.app")
    }

    @Test("unmappedKeyIsIgnored")
    func unmappedKeyIsIgnored() {
        let h = makeHarness(entries: DockOverlayFixtures.manyEntries(2))
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        dispatchSession(h.center, id: 9)
        #expect(h.presenter.isVisible)
        #expect(h.launched.value.isEmpty)
        guard case .open = h.controller.state else {
            Issue.record("expected still open")
            return
        }
    }

    @Test("selectionClosesBeforeLaunching")
    func selectionClosesBeforeLaunching() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let hideBefore = h.presenter.hideCount
        dispatchSession(h.center, id: 1)
        #expect(h.presenter.hideCount == hideBefore + 1)
        #expect(!h.controller.sessionIsActive)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!h.launched.value.isEmpty)
    }

    @Test("escapeClosesAndStopsIntercepting")
    func escapeClosesAndStopsIntercepting() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.controller.sessionIsActive)
        let sessionRefs = Array(h.registrar.registeredRefs)
        dispatchSession(h.center, id: 100) // Esc ID; keyCode 53 asserted in KeySession tests
        #expect(!h.controller.sessionIsActive)
        #expect(!h.presenter.isVisible)
        #expect(h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }.count == 6)
        #expect(Set(sessionRefs).isSubset(of: Set(h.registrar.unregisteredRefs)))
        #expect(h.registrar.unregisteredRefs.count == 6)
    }

    @Test("timeoutAfterEightSecondsClosesAndStopsIntercepting")
    func timeoutAfterEightSecondsClosesAndStopsIntercepting() async {
        #expect(DockOverlayHotKeyPolicy.timeout == .seconds(8))
        #expect(DockOverlayHotKeyPolicy.timeout != .milliseconds(8050))
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let sessionRefs = Array(h.registrar.registeredRefs)
        for _ in 0..<50 where !h.clock.hasWaiters {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(h.clock.hasWaiters)
        #expect(h.clock.lastSleepDuration == .seconds(8))
        h.clock.advance(by: .milliseconds(7990))
        await Task.yield()
        #expect(h.presenter.isVisible)
        h.clock.advance(by: .milliseconds(20))
        for _ in 0..<50 where h.presenter.isVisible {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(!h.presenter.isVisible)
        #expect(!h.controller.sessionIsActive)
        #expect(Set(sessionRefs).isSubset(of: Set(h.registrar.unregisteredRefs)))
        #expect(h.registrar.unregisteredRefs.count == sessionRefs.count)
        let launchedBefore = h.launched.value.count
        dispatchSession(h.center, id: 1)
        await Task.yield()
        #expect(h.launched.value.count == launchedBefore)
    }

    @Test("noLaunchAfterCloseEvenIfStaleKeyEventArrives")
    func noLaunchAfterCloseEvenIfStaleKeyEventArrives() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        dispatchSession(h.center, id: 100)
        dispatchSession(h.center, id: 1)
        await Task.yield()
        #expect(h.launched.value.isEmpty)
    }

    @Test("retriggerWhileOpenCloses")
    func retriggerWhileOpenCloses() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.count == 1)
        dispatchFnTrigger(h.fnTrigger)
        #expect(!h.presenter.isVisible)
        guard case .closed = h.controller.state else {
            Issue.record("expected closed")
            return
        }
    }

    @Test("carbonChordOpensWithoutAccessibility")
    func carbonChordOpensWithoutAccessibility() {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 2, modifiers: [.control, .option, .shift])
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .registered(settings.overlayHotKey))
        #expect(!h.fnTrigger.isInstalled)
        dispatchCarbonTrigger(h.center)
        #expect(h.presenter.shown.count == 1)
    }

    @Test("fnTriggerRequiresAccessibilityAndDoesNotOpenWithoutIt")
    func fnTriggerRequiresAccessibilityAndDoesNotOpenWithoutIt() {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        guard case .failed(let chord, _) = h.controller.triggerStatus else {
            Issue.record("expected failed fn trigger without Accessibility")
            return
        }
        #expect(chord == DockOverlayHotKeyPolicy.defaultChord)
        #expect(!h.fnTrigger.isInstalled)
        #expect(h.controller.missingPermissions.contains(.accessibility))
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.isEmpty)
    }

    @Test("triggerRegistrationFailureReportsStatus")
    func triggerRegistrationFailureReportsStatus() {
        let h = makeHarness(failFnTrigger: true)
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        guard case .failed(let chord, _) = h.controller.triggerStatus else {
            Issue.record("expected failed status")
            return
        }
        #expect(chord == DockOverlayHotKeyPolicy.defaultChord)
    }

    @Test("disablingOverlayUnregistersTriggerAndCloses")
    func disablingOverlayUnregistersTriggerAndCloses() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        var settings = DockSettings.default
        settings.overlayEnabled = false
        let fnRemoveBefore = h.fnTrigger.removeCount
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .disabled)
        #expect(!h.presenter.isVisible)
        #expect(!h.fnTrigger.isInstalled)
        #expect(h.fnTrigger.removeCount > fnRemoveBefore)
    }

    @Test("nonPrimaryInstanceDoesNotRegister")
    func nonPrimaryInstanceDoesNotRegister() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: false)
        #expect(h.controller.triggerStatus == .notPrimaryInstance)
        #expect(h.registrar.registerCalls.isEmpty)
    }

    @Test("chordChangeReRegistersTrigger")
    func chordChangeReRegistersTrigger() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        #expect(h.fnTrigger.isInstalled)
        let fnInstalls = h.fnTrigger.installCount
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(!h.fnTrigger.isInstalled)
        #expect(h.fnTrigger.removeCount == fnInstalls)
        #expect(h.registrar.registerCalls.last?.keyCode == 38)
        guard case .registered(let chord) = h.controller.triggerStatus else {
            Issue.record("expected registered")
            return
        }
        #expect(chord.keyCode == 38)
        #expect(!chord.isFunctionOnly)
    }

    @Test("hidingDockIconKeepsOverlayHotKey")
    func hidingDockIconKeepsOverlayHotKey() async throws {
        // Drive the formal status-item Binding — do not stuff settings into the controller alone.
        let name = "b145-h1-hotkey-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.dockCoordinator.isPrimaryInstance = true
        state.touchBarStatusItem.attach(
            coordinator: state.dockCoordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )
        let h = makeHarness()
        defer {
            h.controller.shutdown()
            state.dockOverlayController.shutdown()
        }
        state.dockCoordinator.attach(
            touchBarController: nil,
            overlayController: h.controller
        )
        var dock = DockSettings.default
        dock.touchBarEnabled = true
        dock.statusItemEnabled = true
        dock.overlayEnabled = true
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
        let unregisterBefore = h.registrar.unregisterCount
        let fnInstalls = h.fnTrigger.installCount

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: DockSettingsView().environment(state)
            )
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 900)
        )
        defer { window.close() }
        for _ in 0..<80 where DockStatusItemToggleTesting.set == nil {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        let setToggle = try #require(DockStatusItemToggleTesting.set)
        setToggle(false)
        for _ in 0..<40 where state.settings.dock.statusItemEnabled {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.settings.dock.statusItemEnabled == false)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
        #expect(h.registrar.unregisterCount == unregisterBefore)
        #expect(h.fnTrigger.isInstalled)
        #expect(h.fnTrigger.installCount == fnInstalls)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.count == 1)
        dispatchSession(h.center, id: 1)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.launched.value.first?.lastPathComponent == "A1.app")
    }

    @Test("formalFnMonitorSwallowsOnlyFnPlusTriggerKey")
    func formalFnMonitorSwallowsOnlyFnPlusTriggerKey() {
        let installer = CarbonDockOverlayFnTriggerInstaller()
        var fired = 0
        // Avoid real CGEventTap (needs AX); still exercise the formal filter path.
        installer.configureFilterForTesting(keyCode: 2) { fired += 1 }

        // keyDown + only .function + trigger key → swallow.
        #expect(
            installer.processEventForTesting(
                type: .keyDown,
                keyCode: 2,
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)

        // Caps Lock + fn + D must pass through.
        #expect(
            !installer.processEventForTesting(
                type: .keyDown,
                keyCode: 2,
                flags: CGEventFlags(rawValue: CGEventFlags.maskSecondaryFn.rawValue
                    | CGEventFlags.maskAlphaShift.rawValue)
            )
        )
        #expect(fired == 1)

        // fn＋Option／Shift／Command／Control＋D must all pass through.
        let extras: [CGEventFlags] = [
            .maskAlternate, .maskShift, .maskCommand, .maskControl,
        ]
        for extra in extras {
            #expect(
                !installer.processEventForTesting(
                    type: .keyDown,
                    keyCode: 2,
                    flags: CGEventFlags(
                        rawValue: CGEventFlags.maskSecondaryFn.rawValue | extra.rawValue
                    )
                )
            )
            #expect(fired == 1)
        }

        // fn＋J must pass through.
        #expect(
            !installer.processEventForTesting(
                type: .keyDown,
                keyCode: 38,
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)

        // keyDown without fn must pass through.
        #expect(
            !installer.processEventForTesting(
                type: .keyDown,
                keyCode: 2,
                flags: []
            )
        )
        #expect(fired == 1)

        // Lone fn is flagsChanged with the trigger keyCode — do not fake the type via another key.
        #expect(
            !installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 2,
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)
    }

    @Test("formalHoldMonitorFiresOnFnControlWithoutSwallowingLoneKeysOrControlF")
    func formalHoldMonitorFiresOnFnControlWithoutSwallowingLoneKeysOrControlF() {
        let installer = CarbonDockOverlayFnTriggerInstaller()
        var fired = 0
        installer.configureHoldFilterForTesting(modifiers: [.function, .control]) {
            fired += 1
        }

        let fnControl = CGEventFlags(
            rawValue: CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskControl.rawValue
        )
        // Hold 🌐⌃ → fire and swallow (suppress system 🌐 / dictation).
        #expect(
            installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 63, // fn keyCode on Apple keyboards
                flags: fnControl
            )
        )
        #expect(fired == 1)
        // Holding still engaged — swallow again, no re-fire until release.
        #expect(
            installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControl
            )
        )
        #expect(fired == 1)

        // Release → reset engagement; do not swallow empty flags.
        #expect(
            !installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: []
            )
        )
        #expect(fired == 1)

        // Lone fn — pass through, do not fire.
        #expect(
            !installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)

        // Lone control — pass through, do not fire.
        #expect(
            !installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 59,
                flags: .maskControl
            )
        )
        #expect(fired == 1)

        // ⌃F3 is keyDown — hold mask is flagsChanged-only, never swallow.
        #expect(
            !installer.processEventForTesting(
                type: .keyDown,
                keyCode: 99, // F3
                flags: .maskControl
            )
        )
        #expect(fired == 1)

        // fn media (brightness) keyDown — never swallow.
        #expect(
            !installer.processEventForTesting(
                type: .keyDown,
                keyCode: 145, // NX_KEYTYPE_BRIGHTNESS_UP-ish synthetic
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)

        // Re-engage after release — swallow + fire again.
        #expect(
            installer.processEventForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControl
            )
        )
        #expect(fired == 2)
    }

    @Test("workspaceScreenSleepClosesOverlayAndUnregistersSession")
    func workspaceScreenSleepClosesOverlayAndUnregistersSession() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let sessionRefs = Array(h.registrar.registeredRefs)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        for _ in 0..<50 where h.presenter.isVisible {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!h.presenter.isVisible)
        #expect(!h.controller.sessionIsActive)
        #expect(Set(sessionRefs).isSubset(of: Set(h.registrar.unregisteredRefs)))
    }

    @Test("workspaceSessionResignClosesOverlayAndUnregistersSession")
    func workspaceSessionResignClosesOverlayAndUnregistersSession() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let sessionRefs = Array(h.registrar.registeredRefs)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        for _ in 0..<50 where h.presenter.isVisible {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!h.presenter.isVisible)
        #expect(!h.controller.sessionIsActive)
        #expect(Set(sessionRefs).isSubset(of: Set(h.registrar.unregisteredRefs)))
    }

    @Test("realFlagsChangedEventThroughTapCallback")
    func realFlagsChangedEventThroughTapCallback() {
        let installer = CarbonDockOverlayFnTriggerInstaller()
        var fired = 0
        installer.configureHoldFilterForTesting(modifiers: [.function, .control]) {
            fired += 1
        }
        let fnControl = CGEventFlags(
            rawValue: CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskControl.rawValue
        )
        // Must go through the formal tap callback with a real flagsChanged CGEvent.
        #expect(
            installer.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControl
            )
        )
        #expect(fired == 1)
        #expect(
            !installer.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: .maskSecondaryFn
            )
        )
        #expect(fired == 1)
        #expect(
            !installer.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: .maskControl
            )
        )
        #expect(fired == 1)
        let withShift = CGEventFlags(
            rawValue: fnControl.rawValue | CGEventFlags.maskShift.rawValue
        )
        #expect(
            !installer.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: withShift
            )
        )
        #expect(fired == 1)
        #expect(
            !installer.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: 99, // F3
                flags: .maskControl
            )
        )
        #expect(fired == 1)
    }

    @Test("holdTriggerOpensFormalPanelWhenAXTrusted")
    func holdTriggerOpensFormalPanelWhenAXTrusted() {
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        defer { DockOverlaySettingsTesting.accessibilityTrustedOverride = nil }

        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let presenter = DockOverlayPanelPresenter()
        let carbon = CarbonDockOverlayFnTriggerInstaller()
        let permissions = SystemDockOverlayPermissionChecking()
        let entries = DockOverlayFixtures.manyEntries(5)
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            clock: ManualOverlayClock(),
            permissions: permissions,
            fnTriggerInstaller: carbon,
            entriesProvider: { (entries, 1) },
            perform: { _ in .launched },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        controller.apply(settings: settings, isPrimaryInstance: true)
        // apply() already installed the controller's onTrigger on the Carbon filter
        // (even when tapCreate fails). Do not reinstall a test callback.
        #expect(carbon.installCount >= 1 || !carbon.isInstalled)
        let fnControl = CGEventFlags(
            rawValue: CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskControl.rawValue
        )
        #expect(
            carbon.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControl
            )
        )
        #expect(presenter.panelForTesting?.isVisible == true)
    }

    /// Formal flagsChanged → formal panel, and while visible the real Carbon
    /// registrar must already hold all 36 QWERTY keys + Esc. Skipping
    /// `session.begin` in `open(layout:)` leaves those free and fails here.
    /// Does not use a recording registrar as a stand-in for RegisterEventHotKey.
    @Test("formalFlagsChangedRegistersCarbon36AndEscWhilePanelVisible")
    func formalFlagsChangedRegistersCarbon36AndEscWhilePanelVisible() throws {
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        defer { DockOverlaySettingsTesting.accessibilityTrustedOverride = nil }

        let center = HotKeyCenter()
        let presenter = DockOverlayPanelPresenter()
        let carbon = CarbonDockOverlayFnTriggerInstaller()
        let permissions = SystemDockOverlayPermissionChecking()
        let entries = DockOverlayFixtures.manyEntries(36)
        let controller = DockOverlayController(
            center: center,
            registrar: .carbon,
            presenter: presenter,
            clock: ManualOverlayClock(),
            permissions: permissions,
            fnTriggerInstaller: carbon,
            entriesProvider: { (entries, 1) },
            perform: { _ in .launched },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        controller.apply(settings: settings, isPrimaryInstance: true)

        let fnControl = CGEventFlags(
            rawValue: CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskControl.rawValue
        )
        #expect(
            carbon.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControl
            )
        )
        #expect(presenter.panelForTesting?.isVisible == true)
        #expect(controller.sessionIsActive)

        // Probe occupancy with a foreign signature: session.begin must have
        // claimed every keyCode+modifiers=0 slot already.
        var leaked: [EventHotKeyRef] = []
        defer {
            for ref in leaked { UnregisterEventHotKey(ref) }
        }
        for key in DockOverlayKeyboardOrder.keys {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5445_5354, id: UInt32(key.slot + 1))
            let status = RegisterEventHotKey(
                key.keyCode,
                0,
                id,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                leaked.append(ref)
            }
            #expect(
                status == OSStatus(eventHotKeyExistsErr),
                "key \(key.label) must be held by formal session; status=\(status)"
            )
        }
        var escRef: EventHotKeyRef?
        let escID = EventHotKeyID(signature: 0x5445_5354, id: DockOverlayKeySession.escapeID)
        let escStatus = RegisterEventHotKey(
            DockOverlayKeySession.escapeKeyCode,
            0,
            escID,
            GetEventDispatcherTarget(),
            0,
            &escRef
        )
        if escStatus == noErr, let escRef {
            leaked.append(escRef)
        }
        #expect(
            escStatus == OSStatus(eventHotKeyExistsErr),
            "Esc must be held by formal session; status=\(escStatus)"
        )
    }

    @Test("axGrantedAfterLaunchRetriesRegistration")
    func axGrantedAfterLaunchRetriesRegistration() async {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        guard case .failed = h.controller.triggerStatus else {
            Issue.record("expected failed trigger without AX")
            return
        }
        #expect(!h.fnTrigger.isInstalled)

        h.permissions.isAccessibilityTrusted = true
        NotificationCenter.default.post(
            name: NSApplication.didBecomeActiveNotification,
            object: NSApp
        )
        for _ in 0..<50 {
            if h.fnTrigger.isInstalled { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.fnTrigger.isInstalled)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
    }

    @Test("qwertyKeyActivatesThirteenthEntry")
    func qwertyKeyActivatesThirteenthEntry() async {
        let entries = DockOverlayFixtures.manyEntries(15)
        let h = makeHarness(entries: entries)
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.controller.sessionIsActive)

        let thirteenth = DockOverlayKeyboardOrder.keys[12]
        #expect(thirteenth.label == "e")
        let keyCalls = h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && $0.keyCode == thirteenth.keyCode
        }
        #expect(keyCalls.count == 1)
        #expect(keyCalls[0].id == 13)

        dispatchSession(h.center, id: 13)
        for _ in 0..<50 {
            if !h.activated.value.isEmpty || !h.launched.value.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let target = entries[12]
        let activatedMatch = h.activated.value.contains(target.identity)
        let launchedMatch = h.launched.value.contains(target.identity.appURL)
        #expect(activatedMatch || launchedMatch)
    }

    // MARK: - L: hold fn＋control session keys

    private final class TapFactoryRecorder: @unchecked Sendable {
        var callCount = 0
        var lastMask: CGEventMask = 0
        var lastCallback: CGEventTapCallBack?
    }

    /// Fake tap factory that records the mask/callback and returns a real
    /// `CFMachPort` so install can finish without Accessibility TCC.
    private func installFakeTapFactory(recorder: TapFactoryRecorder) {
        CarbonDockOverlayFnTriggerInstaller.tapFactory = { _, _, _, mask, callback, _ in
            recorder.callCount += 1
            recorder.lastMask = mask
            recorder.lastCallback = callback
            return CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, nil, nil)
        }
    }

    private func makeCarbonHoldHarness(
        entries: [DockAppEntry] = DockOverlayFixtures.manyEntries(36),
        recorder: TapFactoryRecorder = TapFactoryRecorder()
    ) -> (
        controller: DockOverlayController,
        carbon: CarbonDockOverlayFnTriggerInstaller,
        performed: Box<[DockAppEntry]>,
        presenter: DockOverlayPanelPresenter,
        recorder: TapFactoryRecorder
    ) {
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        installFakeTapFactory(recorder: recorder)
        let center = HotKeyCenter()
        let presenter = DockOverlayPanelPresenter()
        let carbon = CarbonDockOverlayFnTriggerInstaller()
        let performed = Box<[DockAppEntry]>([])
        let controller = DockOverlayController(
            center: center,
            registrar: .carbon,
            presenter: presenter,
            clock: ManualOverlayClock(),
            permissions: SystemDockOverlayPermissionChecking(),
            fnTriggerInstaller: carbon,
            entriesProvider: { (entries, 1) },
            perform: { entry in
                performed.value.append(entry)
                return .activated
            },
            notice: { _ in }
        )
        var settings = DockSettings.default
        settings.overlayEnabled = true
        controller.apply(settings: settings, isPrimaryInstance: true)
        return (controller, carbon, performed, presenter, recorder)
    }

    private func restoreTapFactory() {
        CarbonDockOverlayFnTriggerInstaller.tapFactory =
            CGEvent.tapCreate(tap:place:options:eventsOfInterest:callback:userInfo:)
    }

    private var fnControlFlags: CGEventFlags {
        CGEventFlags(
            rawValue: CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskControl.rawValue
        )
    }

    private func openOverlayViaHold(_ carbon: CarbonDockOverlayFnTriggerInstaller) {
        #expect(
            carbon.processThroughFormalTapCallbackForTesting(
                type: .flagsChanged,
                keyCode: 63,
                flags: fnControlFlags
            )
        )
    }

    @Test(arguments: Array(0..<36))
    func chordStillHeldSelectsSlot(slot: Int) async {
        let entries = DockOverlayFixtures.manyEntries(36)
        let h = makeCarbonHoldHarness(entries: entries)
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        #expect(h.presenter.panelForTesting?.isVisible == true)
        #expect(h.carbon.sessionKeysActive)

        let key = DockOverlayKeyboardOrder.keys[slot]
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(key.keyCode),
                flags: fnControlFlags
            )
        )
        for _ in 0..<40 where h.performed.value.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.performed.value.count == 1)
        #expect(h.performed.value.first?.identity == entries[slot].identity)
        #expect(!h.controller.sessionIsActive)
    }

    @Test("chordHeldVariantsAndModifiers")
    func chordHeldVariantsAndModifiers() async {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        let q = DockOverlayKeyboardOrder.keys[10]
        for flags in [
            CGEventFlags([]),
            .maskControl,
            .maskSecondaryFn,
        ] as [CGEventFlags] {
            #expect(
                h.carbon.processThroughFormalTapCallbackForTesting(
                    type: .keyDown,
                    keyCode: Int64(q.keyCode),
                    flags: flags
                )
            )
        }
        for _ in 0..<40 where h.performed.value.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.performed.value.count == 1)

        // Clear swallow + hold before re-opening session keys.
        _ = h.carbon.processThroughFormalTapCallbackForTesting(
            type: .keyUp,
            keyCode: Int64(q.keyCode),
            flags: fnControlFlags
        )
        _ = h.carbon.processThroughFormalTapCallbackForTesting(
            type: .flagsChanged,
            keyCode: 63,
            flags: []
        )

        // Re-open for modifier pass-through checks.
        openOverlayViaHold(h.carbon)
        #expect(h.carbon.sessionKeysActive)
        let before = h.performed.value.count
        for extra in [CGEventFlags.maskCommand, .maskAlternate, .maskShift] {
            let flags = CGEventFlags(rawValue: fnControlFlags.rawValue | extra.rawValue)
            #expect(
                !h.carbon.processThroughFormalTapCallbackForTesting(
                    type: .keyDown,
                    keyCode: Int64(q.keyCode),
                    flags: flags
                )
            )
        }
        #expect(h.performed.value.count == before)
        #expect(h.carbon.sessionKeysActive)
    }

    @Test("autorepeatAndKeyUpSwallowedAfterSelect")
    func autorepeatAndKeyUpSwallowedAfterSelect() async {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        let q = DockOverlayKeyboardOrder.keys[10]
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(q.keyCode),
                flags: fnControlFlags
            )
        )
        for _ in 0..<40 where h.performed.value.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let count = h.performed.value.count
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(q.keyCode),
                flags: fnControlFlags,
                autorepeat: true
            )
        )
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyUp,
                keyCode: Int64(q.keyCode),
                flags: fnControlFlags
            )
        )
        #expect(h.performed.value.count == count)
        #expect(
            !h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(q.keyCode),
                flags: .maskControl
            )
        )
    }

    @Test("symbolKeysPassThroughWhileOpen")
    func symbolKeysPassThroughWhileOpen() {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        #expect(h.carbon.sessionKeysActive)
        let symbols: [Int64] = [27, 24, 33, 30, 42, 41, 39, 43, 47, 44]
        for code in symbols {
            #expect(
                !h.carbon.processThroughFormalTapCallbackForTesting(
                    type: .keyDown,
                    keyCode: code,
                    flags: fnControlFlags
                )
            )
        }
        #expect(h.carbon.sessionKeysActive)
        #expect(h.performed.value.isEmpty)
    }

    @Test("unassignedSlotPassesThrough")
    func unassignedSlotPassesThrough() {
        let h = makeCarbonHoldHarness(entries: DockOverlayFixtures.manyEntries(5))
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        let y = DockOverlayKeyboardOrder.keys[5] // slot 5, only 5 apps → unassigned
        #expect(y.slot == 5)
        #expect(
            !h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(y.keyCode),
                flags: fnControlFlags
            )
        )
        #expect(h.performed.value.isEmpty)
        #expect(h.carbon.sessionKeysActive)
    }

    @Test("escapeWhileHeldCloses")
    func escapeWhileHeldCloses() {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: 53,
                flags: fnControlFlags
            )
        )
        #expect(!h.controller.sessionIsActive)
    }

    @Test("noKeyDownSwallowedWhenClosed")
    func noKeyDownSwallowedWhenClosed() {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        #expect(!h.carbon.sessionKeysActive)
        for key in DockOverlayKeyboardOrder.keys {
            #expect(
                !h.carbon.processThroughFormalTapCallbackForTesting(
                    type: .keyDown,
                    keyCode: Int64(key.keyCode),
                    flags: fnControlFlags
                )
            )
        }
        #expect(
            !h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: 53,
                flags: fnControlFlags
            )
        )
    }

    @Test("mediaAndFunctionKeysPassThrough")
    func mediaAndFunctionKeysPassThrough() {
        let h = makeCarbonHoldHarness()
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        #expect(
            !h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: 122, // F1
                flags: .maskSecondaryFn
            )
        )
        #expect(h.carbon.sessionKeysActive)
    }

    @Test("installHoldMaskIncludesKeyDownUp")
    func installHoldMaskIncludesKeyDownUp() throws {
        let recorder = TapFactoryRecorder()
        installFakeTapFactory(recorder: recorder)
        defer { restoreTapFactory() }
        let installer = CarbonDockOverlayFnTriggerInstaller()
        let installed = installer.installHold(modifiers: [.function, .control]) {}
        defer { installer.remove() }
        #expect(installed)
        #expect(recorder.callCount == 1)
        let mask = recorder.lastMask
        #expect(mask == installer.lastEventsOfInterestForTesting)
        #expect(mask & CGEventMask(1 << CGEventType.flagsChanged.rawValue) != 0)
        #expect(mask & CGEventMask(1 << CGEventType.keyDown.rawValue) != 0)
        #expect(mask & CGEventMask(1 << CGEventType.keyUp.rawValue) != 0)
        let expectedBitPattern = unsafeBitCast(
            dockOverlayFnTriggerTapCallbackRef,
            to: UInt.self
        )
        let actualBitPattern = unsafeBitCast(
            try #require(recorder.lastCallback),
            to: UInt.self
        )
        #expect(actualBitPattern == expectedBitPattern)
    }

    @Test("openSessionMapIncludesAll36KeysIncludingSlot1")
    func openSessionMapIncludesAll36KeysIncludingSlot1() async throws {
        let entries = DockOverlayFixtures.manyEntries(36)
        let h = makeCarbonHoldHarness(entries: entries)
        defer {
            h.controller.shutdown()
            restoreTapFactory()
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        openOverlayViaHold(h.carbon)
        #expect(h.carbon.sessionKeysActive)
        // Overlay-open subscription must include keyDown/keyUp — calling the
        // callback alone is not enough if the system mask omitted them.
        let installedMask = h.recorder.lastMask
        #expect(installedMask == h.carbon.lastEventsOfInterestForTesting)
        #expect(installedMask & CGEventMask(1 << CGEventType.keyDown.rawValue) != 0)
        #expect(installedMask & CGEventMask(1 << CGEventType.keyUp.rawValue) != 0)
        let map = try #require(h.carbon.sessionSlotsForTesting)
        #expect(map.count == 36)
        for key in DockOverlayKeyboardOrder.keys {
            #expect(map[UInt16(key.keyCode)] == key.slot)
        }
        let slot1 = DockOverlayKeyboardOrder.keys[1]
        #expect(map[UInt16(slot1.keyCode)] == 1)
        // While open with fn＋control still held, slot-1 keyDown must go through
        // the formal tap callback (not only a closed-overlay pass-through loop).
        #expect(
            h.carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(slot1.keyCode),
                flags: fnControlFlags
            )
        )
        for _ in 0..<40 where h.performed.value.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.performed.value.count == 1)
        #expect(h.performed.value.first?.identity == entries[1].identity)
    }

    @Test("tapFactoryIsSoleCGEventTapCreateCallSite")
    func tapFactoryIsSoleCGEventTapCreateCallSite() throws {
        let source = try SourceText.load(
            repoRelative: "Chorus/Dock/DockOverlayFnTriggerMonitor.swift"
        )
        let active = SourceText.withoutComments(source)
        let needle = "CGEvent.tapCreate("
        let count = active.components(separatedBy: needle).count - 1
        #expect(count == 1)
        #expect(active.contains("static var tapFactory"))
    }

    @Test("formalAppStateProviderSelectsMenuBarOnlyFixture")
    func formalAppStateProviderSelectsMenuBarOnlyFixture() async throws {
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        defer { DockOverlaySettingsTesting.accessibilityTrustedOverride = nil }

        let pinned = DockOverlayFixtures.manyEntries(30)
        // Fixture identity — launcher stubs only; never opens a real user app.
        let menuURL = URL(fileURLWithPath: "/Applications/ChorusMenuBarFixture.app")
        let menuID = "com.chorus.menubar-fixture"
        let menu = DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: menuID, appURL: menuURL),
            displayName: "MenuBarFixture",
            isRunning: true,
            isMenuBarOnly: true
        )
        let name = "b149-m-formal-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.dockCoordinator.isPrimaryInstance = true
        state.dockCoordinator.catalog.freezeSnapshotForTesting(
            DockSnapshot(version: 1, pinned: pinned, running: [], menuBarOnly: [menu])
        )

        let reopened = Box<[URL]>([])
        let activated = Box<Int>(0)
        let opened = Box<[URL]>([])
        let sentinel = NSRunningApplication.current
        let launcher = DockWorkspaceLaunching(
            openApplication: { url in
                opened.value.append(url.standardizedFileURL)
                return sentinel
            },
            reopenRunning: { url in
                reopened.value.append(url.standardizedFileURL)
                return sentinel
            },
            runningApplications: { [] },
            activate: { _ in activated.value += 1 },
            hasOnScreenWindow: { _ in true },
            pressExtrasMenuBar: { _ in false }
        )
        state.dockCoordinator.actionExecutor.replaceLauncherForTesting(launcher)

        var dock = state.settings.dock
        dock.overlayEnabled = true
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        state.dockOverlayController.apply(settings: dock, isPrimaryInstance: true)

        let carbon = try #require(
            state.dockOverlayController.fnTriggerInstallerForTesting
                as? CarbonDockOverlayFnTriggerInstaller
        )
        openOverlayViaHold(carbon)

        guard case .open(let layout, _, _) = state.dockOverlayController.state else {
            Issue.record("expected formal AppState overlay open")
            return
        }
        // Formal AppState entriesProvider (reloadCatalog → overlayEntries), not a
        // hand-built snapshot or catalog.allEntries.
        #expect(layout.labeled.count == 31)
        #expect(layout.labeled[30].entry.isMenuBarOnly == true)
        #expect(layout.labeled[30].entry.identity == menu.identity)

        let key = DockOverlayKeyboardOrder.keys[30]
        #expect(
            carbon.processThroughFormalTapCallbackForTesting(
                type: .keyDown,
                keyCode: Int64(key.keyCode),
                flags: fnControlFlags
            )
        )
        for _ in 0..<80 where opened.value.isEmpty && reopened.value.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(opened.value == [menuURL.standardizedFileURL])
        #expect(reopened.value.isEmpty)
        state.dockOverlayController.shutdown()
    }

    @Test("copyNoLongerSaysReleaseFirst")
    func copyNoLongerSaysReleaseFirst() throws {
        let panel = try SourceText.load(repoRelative: "Chorus/Dock/DockOverlayPanel.swift")
        let settings = try SourceText.load(repoRelative: "Chorus/UI/DockOverlaySettingsSection.swift")
        let activePanel = SourceText.withoutComments(panel)
        let activeSettings = SourceText.withoutComments(settings)
        #expect(!activePanel.contains("放開 fn＋control 後"))
        #expect(activePanel.contains("按住 fn＋control 直接按"))
        #expect(activeSettings.contains("不必放開，直接按"))
    }
}
