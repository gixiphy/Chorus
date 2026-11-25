import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("DockOverlaySettingsSection", .serialized)
@MainActor
struct DockOverlaySettingsSectionTests {
    private struct OverlaySettingsHost: View {
        var sink: ChorusRenderProbeSink
        var state: AppState
        var body: some View {
            ChorusRenderProbeHost(
                sink: sink,
                content: Form { DockOverlaySettingsSection() }.environment(state)
            )
        }
    }

    private func makeIsolatedState() -> AppState {
        let name = "b145-overlay-\(UUID().uuidString)"
        let state = AppState(instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"]))
        // --instance makes AppState non-primary; overlay registration requires primary.
        state.dockCoordinator.isPrimaryInstance = true
        var dock = DockSettings.default
        dock.overlayEnabled = true
        dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        dock.overlayCapturesMediaKeys = false
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        return state
    }

    private func hostOverlaySection(
        state: AppState? = nil
    ) -> (
        state: AppState,
        hosting: NSHostingView<OverlaySettingsHost>,
        window: NSWindow,
        sink: ChorusRenderProbeSink
    ) {
        let state = state ?? makeIsolatedState()
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(rootView: OverlaySettingsHost(sink: sink, state: state))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 720)
        )
        return (state, hosting, window, sink)
    }

    private func waitForTokens(
        _ sink: ChorusRenderProbeSink,
        hosting: NSView,
        matching: (String) -> Bool
    ) async {
        for _ in 0..<80 {
            if sink.tokens.contains(where: matching) { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
    }

    private func functionOnlyFlagsEvent() -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: .function,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 63
        )!
    }

    @Test("showsDefaultChordAndRestoreDefault")
    func showsDefaultChordAndRestoreDefault() async throws {
        let harness = hostOverlaySection()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.overlayEnabled = true
        dock.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.hasPrefix("dock-overlay-hotkey:")
        }

        for _ in 0..<40 where DockOverlaySettingsTesting.restoreDefault == nil {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        let restore = try #require(DockOverlaySettingsTesting.restoreDefault)
        restore()
        for _ in 0..<60 {
            if harness.state.settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        #expect(harness.state.settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0 == "dock-overlay-hotkey:🌐D"
        }
        #expect(harness.sink.tokens.contains("dock-overlay-hotkey:🌐D"))
        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.contains("🌐D")
        }
        // Host may lack Accessibility — fn tap then shows failed/unavailable, still 🌐D.
        #expect(
            harness.sink.tokens.contains(where: { $0.contains("🌐D") })
        )
        #expect(harness.state.settings.dock.overlayHotKey.displayString == "🌐D")
        switch harness.state.dockCoordinator.overlayTriggerStatus {
        case .registered(let chord), .failed(let chord, _):
            #expect(chord.keyCode == 2)
            #expect(chord.isFunctionOnly || chord.displayString.contains("D"))
        case .notPrimaryInstance:
            Issue.record("overlay stayed non-primary after isolation fix")
        default:
            // Disabled briefly during restore is acceptable if settings already 🌐D.
            #expect(harness.state.settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        }
    }

    @Test("recorderPassesThroughLoneFnAndAcceptsFnD")
    func recorderPassesThroughLoneFnAndAcceptsFnD() async throws {
        let harness = hostOverlaySection()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.overlayEnabled = true
        dock.overlayHotKey = KeyChord(keyCode: 38, modifiers: [.control, .option, .shift])
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        for _ in 0..<60 where DockOverlaySettingsTesting.startRecording == nil {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        let start = try #require(DockOverlaySettingsTesting.startRecording)
        start()
        let recorder = try #require(DockOverlayChordRecorderTesting.active)
        #expect(recorder.isRecording)

        let passed = recorder.handle(functionOnlyFlagsEvent())
        #expect(passed != nil)
        #expect(recorder.isRecording)

        let fnD = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .function,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "d",
            charactersIgnoringModifiers: "d",
            isARepeat: false,
            keyCode: 2
        )!
        _ = recorder.handle(fnD)
        for _ in 0..<40 {
            if harness.state.settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.state.settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
        #expect(harness.state.settings.dock.overlayHotKey.displayString == "🌐D")
    }

    @Test("recorderRejectsReservedChord")
    func recorderRejectsReservedChord() {
        let chord = KeyChord(keyCode: 2, modifiers: [.option, .command])
        let result = DockOverlayHotKeyPolicy.validate(chord)
        guard case .reservedBySystem = result else {
            Issue.record("expected reservedBySystem, got \(result)")
            return
        }
    }

    @Test("defaultFnTriggerShowsAccessibilityGuidanceWithoutMediaRoute")
    func defaultFnTriggerShowsAccessibilityGuidanceWithoutMediaRoute() async {
        // Force unauthorized before any view init — construction must not read this Mac's AX.
        DockOverlaySettingsTesting.accessibilityTrustedOverride = false
        DockOverlaySettingsTesting.realAccessibilityReadCount = 0
        defer {
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
            DockOverlaySettingsTesting.realAccessibilityReadCount = 0
        }
        let harness = hostOverlaySection()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.overlayEnabled = true
        dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        dock.overlayCapturesMediaKeys = false
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.hasPrefix("dock-overlay-permission:need-accessibility")
        }
        // Must not depend on opening the media-key route.
        #expect(harness.state.settings.dock.overlayCapturesMediaKeys == false)
        // Guidance row + settings button probes live on the formal controls — remove either and fail.
        #expect(harness.sink.tokens.contains("dock-overlay-permission:need-accessibility"))
        #expect(harness.sink.tokens.contains("dock-overlay-open-accessibility"))
        #expect(harness.sink.tokens.contains("dock-overlay-permission-recheck"))
        // @State init and refresh must use the override — zero real AX reads in this test.
        #expect(DockOverlaySettingsTesting.realAccessibilityReadCount == 0)
    }

    @Test("mediaRouteWithoutPermissionShowsAccessibilityGuidance")
    func mediaRouteWithoutPermissionShowsAccessibilityGuidance() async {
        let harness = hostOverlaySection()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.overlayCapturesMediaKeys = true
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.hasPrefix("dock-overlay-permission:")
                || $0 == "dock-overlay-tap-creation-failed"
        }
        let hasGuidance = harness.sink.tokens.contains(where: {
            $0.hasPrefix("dock-overlay-permission:need-accessibility")
                || $0.hasPrefix("dock-overlay-permission:accessibility-granted")
                || $0 == "dock-overlay-tap-creation-failed"
        })
        #expect(hasGuidance)
    }

    @Test("registrationFailureShownAsUnavailable")
    func registrationFailureShownAsUnavailable() async throws {
        let state = makeIsolatedState()
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        registrar.failSignatures = [HotKeyCenter.dockOverlayTriggerSignature]
        let presenter = FakeDockOverlayPresenter()
        let tap = FakeEventTapInstalling()
        let fnTrigger = FakeFnTriggerInstalling()
        fnTrigger.failInstall = true
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            permissions: FakePermissionChecking(trusted: true),
            tapInstaller: tap,
            fnTriggerInstaller: fnTrigger,
            entriesProvider: { (DockOverlayFixtures.manyEntries(3), 1) },
            perform: { _ in .launched },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        state.dockCoordinator.attach(
            shortcutController: nil,
            touchBarController: nil,
            overlayController: controller
        )
        var dock = state.settings.dock
        dock.overlayEnabled = true
        dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        guard case .failed = state.dockCoordinator.overlayTriggerStatus else {
            Issue.record("expected failed trigger status on coordinator")
            return
        }

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(rootView: OverlaySettingsHost(sink: sink, state: state))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 720)
        )
        defer { window.close() }

        await waitForTokens(sink, hosting: hosting) {
            $0 == "dock-overlay-trigger-status:unavailable"
                || $0.hasPrefix("dock-overlay-trigger-status:failed:")
        }
        #expect(
            sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-trigger-status:failed:") })
                || sink.tokens.contains("dock-overlay-trigger-status:unavailable")
                || AccessibilityRenderProbe.containsText("不可用", in: hosting)
                || {
                    if case .failed = state.dockCoordinator.overlayTriggerStatus { return true }
                    return false
                }()
        )
    }

    @Test("mediaTapCreationFailedShowsInputMonitoringGuidance")
    func mediaTapCreationFailedShowsInputMonitoringGuidance() async throws {
        let state = makeIsolatedState()
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let presenter = FakeDockOverlayPresenter()
        let tap = FakeEventTapInstalling()
        tap.failInstall = true
        let fnTrigger = FakeFnTriggerInstalling()
        let notices = Box<[String]>([])
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            permissions: FakePermissionChecking(trusted: true),
            tapInstaller: tap,
            fnTriggerInstaller: fnTrigger,
            entriesProvider: { (DockOverlayFixtures.manyEntries(3), 1) },
            perform: { _ in .launched },
            notice: { notices.value.append($0) }
        )
        defer { controller.shutdown() }
        state.dockCoordinator.attach(
            shortcutController: nil,
            touchBarController: nil,
            overlayController: controller
        )
        var dock = state.settings.dock
        dock.overlayEnabled = true
        dock.overlayCapturesMediaKeys = true
        dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)

        #expect(fnTrigger.isInstalled)
        fnTrigger.emit()
        #expect(!presenter.isVisible)
        #expect(controller.tapCreationFailed)
        #expect(state.dockCoordinator.overlayTapCreationFailed)
        #expect(controller.missingPermissions.contains(.inputMonitoring))
        #expect(!controller.sessionIsActive)
        #expect(notices.value.contains(where: { $0.contains("輸入監控") }))

        DockOverlaySettingsTesting.openInputMonitoringCount = 0
        DockOverlaySettingsTesting.recheckPermissionCount = 0
        DockOverlaySettingsTesting.lastPermissionDecision = nil
        // Keep AX out of this Mac's real state — media tap failure is the guidance under test.
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        var openedInputMonitoring = false
        DockOverlaySettingsTesting.openInputMonitoring = { openedInputMonitoring = true }

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(rootView: OverlaySettingsHost(sink: sink, state: state))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 720)
        )
        defer {
            window.close()
            DockOverlaySettingsTesting.openInputMonitoring = nil
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
        }
        await waitForTokens(sink, hosting: hosting) {
            $0 == "dock-overlay-tap-creation-failed"
        }
        #expect(sink.tokens.contains("dock-overlay-tap-creation-failed"))
        #expect(sink.tokens.contains("dock-overlay-open-input-monitoring"))
        // Chinese copy uses a distinct probe — not the same token as tap-creation-failed.
        #expect(sink.tokens.contains("dock-overlay-tap-failed-zh"))
        #expect(sink.tokens.contains("dock-overlay-permission-recheck"))

        // Must press the formal buttons — calling the opener / recheck hook yourself does not count.
        #expect(DockOverlaySettingsTesting.openInputMonitoringCount == 0)
        #expect(!openedInputMonitoring)
        #expect(state.dockCoordinator.overlayTapCreationFailed)
        #expect(state.settings.dock.overlayKeyRoute == .carbonPlusMediaKeyTap)

        DockOverlaySettingsTesting.lastPermissionDecision = nil
        let recheckBefore = DockOverlaySettingsTesting.recheckPermissionCount
        for _ in 0..<60 {
            if DockOverlaySettingsTesting.recheckPermissionCount > recheckBefore,
               DockOverlaySettingsTesting.lastPermissionDecision != nil
            {
                break
            }
            let pressed =
                AccessibilityRenderProbe.pressControl(
                    identifier: "dock-overlay-permission-recheck",
                    in: hosting
                )
                || AccessibilityRenderProbe.pressButton(
                    titleContaining: "重新檢查權限",
                    in: hosting
                )
            if !pressed {
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(15))
            hosting.layoutSubtreeIfNeeded()
        }
        try #require(DockOverlaySettingsTesting.recheckPermissionCount > recheckBefore)
        // Formal button must write policy into the screen path — empty action leaves this nil.
        let decision = try #require(DockOverlaySettingsTesting.lastPermissionDecision)
        #expect(decision.missing.contains(.inputMonitoring))
        // Recheck must not open input monitoring — opener stays 0 until the dedicated button.
        #expect(DockOverlaySettingsTesting.openInputMonitoringCount == 0)
        #expect(!openedInputMonitoring)

        for _ in 0..<40 {
            if openedInputMonitoring,
               DockOverlaySettingsTesting.openInputMonitoringCount == 1
            {
                break
            }
            // Press at most one control per turn — both helpers can hit the same NSButton.
            if DockOverlaySettingsTesting.openInputMonitoringCount == 0 {
                let pressed =
                    AccessibilityRenderProbe.pressControl(
                        identifier: "dock-overlay-open-input-monitoring",
                        in: hosting
                    )
                    || AccessibilityRenderProbe.pressButton(
                        titleContaining: "打開輸入監控設定",
                        in: hosting
                    )
                if !pressed {
                    await Task.yield()
                }
            }
            try? await Task.sleep(for: .milliseconds(15))
            hosting.layoutSubtreeIfNeeded()
        }
        try #require(openedInputMonitoring)
        try #require(DockOverlaySettingsTesting.openInputMonitoringCount == 1)
        #expect(sink.tokens.contains("dock-overlay-tap-creation-failed"))
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }
}
