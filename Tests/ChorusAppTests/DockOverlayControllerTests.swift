import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockOverlayController")
@MainActor
struct DockOverlayControllerTests {
    private func makeHarness(
        entries: [DockAppEntry] = DockOverlayFixtures.manyEntries(5),
        version: UInt64 = 1,
        trusted: Bool = true,
        failTrigger: Bool = false
    ) -> (
        controller: DockOverlayController,
        center: HotKeyCenter,
        registrar: RecordingDockHotKeyRegistrar,
        presenter: FakeDockOverlayPresenter,
        clock: ManualOverlayClock,
        permissions: FakePermissionChecking,
        tap: FakeEventTapInstalling,
        launched: Box<[URL]>,
        activated: Box<Int>,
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
        let launched = Box<[URL]>([])
        let activated = Box<Int>(0)
        let notices = Box<[String]>([])
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            clock: clock,
            permissions: permissions,
            tapInstaller: tap,
            entriesProvider: { (entries, version) },
            perform: { entry in
                if entry.isRunning {
                    activated.value += 1
                    return .activated
                }
                launched.value.append(entry.identity.appURL)
                return .launched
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
        return (controller, center, registrar, presenter, clock, permissions, tap, launched, activated, notices)
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func dispatchTrigger(_ center: HotKeyCenter) {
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

    @Test("triggerRegistersDefaultChordControlOptionShiftD")
    func triggerRegistersDefaultChordControlOptionShiftD() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
        let call = h.registrar.registerCalls.last
        #expect(call?.keyCode == 2)
        #expect(call?.modifiers == UInt32(controlKey | optionKey | shiftKey))
        #expect(call?.signature == HotKeyCenter.dockOverlayTriggerSignature)
        #expect(call?.id == 1)
    }

    @Test("triggerOpensOverlayWithLabeledApps")
    func triggerOpensOverlayWithLabeledApps() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchTrigger(h.center)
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
        let h = makeHarness(entries: DockOverlayFixtures.manyEntries(20))
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        let layout = h.presenter.shown[0]
        #expect(layout.labeled.count == 12)
        #expect(layout.overflowCount == 8)
        #expect(layout.overflow.allSatisfy { $0.functionKeyNumber == nil })
    }

    @Test("functionKeyActivatesRunningApp")
    func functionKeyActivatesRunningApp() async {
        var entries = DockOverlayFixtures.manyEntries(3)
        entries[0] = DockOverlayFixtures.entry("Run", running: true)
        let h = makeHarness(entries: entries)
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        dispatchSession(h.center, id: 1)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.activated.value == 1)
        #expect(h.launched.value.isEmpty)
        #expect(!h.presenter.isVisible)
    }

    @Test("functionKeyLaunchesNotRunningApp")
    func functionKeyLaunchesNotRunningApp() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        dispatchSession(h.center, id: 2)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.launched.value == [URL(fileURLWithPath: "/Applications/A2.app")])
        #expect(h.activated.value == 0)
    }

    @Test("functionKeyMapsToCorrectAppInDockOrder")
    func functionKeyMapsToCorrectAppInDockOrder() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        dispatchSession(h.center, id: 3)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.launched.value.first?.lastPathComponent == "A3.app")
    }

    @Test("unmappedFunctionKeyIsIgnored")
    func unmappedFunctionKeyIsIgnored() {
        let h = makeHarness(entries: DockOverlayFixtures.manyEntries(2))
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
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
        dispatchTrigger(h.center)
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
        dispatchTrigger(h.center)
        #expect(h.controller.sessionIsActive)
        dispatchSession(h.center, id: DockOverlayKeySession.escapeID)
        #expect(!h.controller.sessionIsActive)
        #expect(!h.presenter.isVisible)
        #expect(h.registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }.count == h.registrar.unregisterCount - 1 || h.registrar.unregisterCount >= 13)
    }

    @Test("timeoutAfterEightSecondsClosesAndStopsIntercepting")
    func timeoutAfterEightSecondsClosesAndStopsIntercepting() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        // Wait until the timeout Task has registered its sleeper.
        for _ in 0..<50 where !h.clock.hasWaiters {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(h.clock.hasWaiters)
        h.clock.advance(by: .milliseconds(7900))
        await Task.yield()
        #expect(h.presenter.isVisible)
        h.clock.advance(by: .milliseconds(200))
        for _ in 0..<50 where h.presenter.isVisible {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(!h.presenter.isVisible)
        #expect(!h.controller.sessionIsActive)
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
        dispatchTrigger(h.center)
        dispatchSession(h.center, id: DockOverlayKeySession.escapeID)
        dispatchSession(h.center, id: 1)
        await Task.yield()
        #expect(h.launched.value.isEmpty)
    }

    @Test("retriggerWhileOpenCloses")
    func retriggerWhileOpenCloses() {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        h.controller.apply(settings: .default, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        #expect(h.presenter.shown.count == 1)
        dispatchTrigger(h.center)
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
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        #expect(h.presenter.shown.isEmpty)
        #expect(!h.controller.sessionIsActive)
        #expect(h.notices.value == ["需要輔助使用權限（見 Dock 設定）"])
    }

    @Test("carbonRouteOpensWithoutAnyPermission")
    func carbonRouteOpensWithoutAnyPermission() {
        let h = makeHarness(trusted: false)
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayCapturesMediaKeys = false
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        dispatchTrigger(h.center)
        #expect(h.presenter.shown.count == 1)
    }

    @Test("triggerRegistrationFailureReportsStatus")
    func triggerRegistrationFailureReportsStatus() {
        let h = makeHarness(failTrigger: true)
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
        dispatchTrigger(h.center)
        var settings = DockSettings.default
        settings.overlayEnabled = false
        let unregisterBefore = h.registrar.unregisterCount
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .disabled)
        #expect(!h.presenter.isVisible)
        #expect(h.registrar.unregisterCount > unregisterBefore)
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
        let firstCount = h.registrar.registerCalls.count
        var settings = DockSettings.default
        settings.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.registrar.registerCalls.count == firstCount + 1)
        #expect(h.registrar.registerCalls.last?.keyCode == 38)
        guard case .registered(let chord) = h.controller.triggerStatus else {
            Issue.record("expected registered")
            return
        }
        #expect(chord.keyCode == 38)
    }

    @Test("hidingDockIconKeepsOverlayHotKey")
    func hidingDockIconKeepsOverlayHotKey() async {
        let h = makeHarness()
        defer { h.controller.shutdown() }
        var settings = DockSettings.default
        settings.statusItemEnabled = false
        settings.overlayEnabled = true
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.controller.triggerStatus == .registered(DockOverlayHotKeyPolicy.defaultChord))
        let unregisterBefore = h.registrar.unregisterCount
        // Applying again with only statusItem change must not unregister trigger.
        h.controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(h.registrar.unregisterCount == unregisterBefore)
        dispatchTrigger(h.center)
        #expect(h.presenter.shown.count == 1)
        dispatchSession(h.center, id: 1)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.launched.value.first?.lastPathComponent == "A1.app")
    }
}
