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
        failTap: Bool = false,
        failFnTrigger: Bool = false
    ) -> (
        controller: DockOverlayController,
        center: HotKeyCenter,
        registrar: RecordingDockHotKeyRegistrar,
        presenter: FakeDockOverlayPresenter,
        clock: ManualOverlayClock,
        permissions: FakePermissionChecking,
        tap: FakeEventTapInstalling,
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
        let tap = FakeEventTapInstalling()
        tap.failInstall = failTap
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
            tapInstaller: tap,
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
        return (controller, center, registrar, presenter, clock, permissions, tap, fnTrigger, launched, activated, notices)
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
        // maxLabeled = 22 (F1–F12 then 1–9,0); beyond that stays unlabeled.
        let h = makeHarness(entries: DockOverlayFixtures.manyEntries(25))
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        let layout = h.presenter.shown[0]
        #expect(layout.labeled.count == 22)
        #expect(layout.overflowCount == 3)
        #expect(layout.overflow.allSatisfy { $0.shortcut == nil })
        #expect(layout.labeled[12].shortcut == .digit(1))
        #expect(layout.labeled[21].shortcut == .digit(0))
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
        dock.overlayCapturesMediaKeys = false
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

    @Test("functionKeyActivatesRunningApp")
    func functionKeyActivatesRunningApp() async throws {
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

    @Test("functionKeyLaunchesNotRunningApp")
    func functionKeyLaunchesNotRunningApp() async {
        let h = makeAppStateOverlayHarness(entries: DockOverlayFixtures.manyEntries(5))
        defer { h.state.dockOverlayController.shutdown() }
        h.state.dockOverlayController.previewOverlay()
        dispatchAppStateSession(h.state, id: 2)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.launched.value == [URL(fileURLWithPath: "/Applications/A2.app")])
        #expect(h.activated.value.isEmpty)
    }

    @Test("functionKeyMapsToCorrectAppInDockOrder")
    func functionKeyMapsToCorrectAppInDockOrder() async {
        let h = makeAppStateOverlayHarness(entries: DockOverlayFixtures.manyEntries(5))
        defer { h.state.dockOverlayController.shutdown() }
        h.state.dockOverlayController.previewOverlay()
        dispatchAppStateSession(h.state, id: 3)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(h.launched.value.first?.lastPathComponent == "A3.app")
    }

    @Test("unmappedFunctionKeyIsIgnored")
    func unmappedFunctionKeyIsIgnored() {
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
        dispatchSession(h.center, id: 13) // Esc ID; keyCode 53 asserted in KeySession tests
        #expect(!h.controller.sessionIsActive)
        #expect(!h.presenter.isVisible)
        #expect(h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }.count == 13)
        #expect(Set(sessionRefs).isSubset(of: Set(h.registrar.unregisteredRefs)))
        #expect(h.registrar.unregisteredRefs.count == 13)
        #expect(h.tap.installCount == h.tap.removeCount)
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
        #expect(h.tap.installCount == h.tap.removeCount)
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
        dispatchSession(h.center, id: 13)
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

    @Test("missingAccessibilityInMediaRouteDoesNotOpen")
    func missingAccessibilityInMediaRouteDoesNotOpen() {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayCapturesMediaKeys = true
        settings.overlayHotKey = KeyChord(keyCode: 2, modifiers: [.control, .option, .shift])
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchCarbonTrigger(h.center)
        #expect(h.presenter.shown.isEmpty)
        #expect(!h.controller.sessionIsActive)
        #expect(h.notices.value == ["需要輔助使用權限（見 Dock 設定）"])
    }

    @Test("carbonChordOpensWithoutAccessibility")
    func carbonChordOpensWithoutAccessibility() {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayCapturesMediaKeys = false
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

    @Test("mediaTapCreationFailureDoesNotOpenAndFlagsInputMonitoring")
    func mediaTapCreationFailureDoesNotOpenAndFlagsInputMonitoring() {
        let h = makeHarness(failTap: true)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayCapturesMediaKeys = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.isEmpty)
        #expect(!h.controller.sessionIsActive)
        #expect(h.controller.tapCreationFailed)
        #expect(h.controller.missingPermissions.contains(.inputMonitoring))
        #expect(h.registrar.unregisteredRefs.count >= 13)
        #expect(h.notices.value.contains(where: { $0.contains("輸入監控") }))
    }

    @Test("mediaTapCreationRetriesAfterPriorFailure")
    func mediaTapCreationRetriesAfterPriorFailure() {
        let h = makeHarness(failTap: true)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayCapturesMediaKeys = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.isEmpty)
        #expect(h.controller.tapCreationFailed)
        // Permission arrives — next trigger must retry install and open.
        h.tap.failInstall = false
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.presenter.shown.count == 1)
        #expect(h.presenter.isVisible)
        #expect(!h.controller.tapCreationFailed)
        #expect(h.controller.sessionIsActive)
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
            tapInstaller: FakeEventTapInstalling(),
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

    @Test("digitKeyActivatesThirteenthEntry")
    func digitKeyActivatesThirteenthEntry() async {
        let entries = DockOverlayFixtures.manyEntries(15)
        let h = makeHarness(entries: entries)
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchFnTrigger(h.fnTrigger)
        #expect(h.controller.sessionIsActive)

        let digitCalls = h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && DockOverlayKeyCodes.digitKeyCodes.contains($0.keyCode)
        }
        // Omitting digitCount (default 0) must fail this — digits must be registered.
        #expect(digitCalls.count >= 1)
        #expect(digitCalls.contains { $0.keyCode == DockOverlayKeyCodes.digitKeyCodes[0] })

        dispatchSession(h.center, id: DockOverlayKeySession.digitIDBase)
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
}
