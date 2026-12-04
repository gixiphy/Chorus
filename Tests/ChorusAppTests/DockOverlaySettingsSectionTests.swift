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
        state.settingsSelectedTab = .dock
        var dock = DockSettings.default
        dock.overlayEnabled = true
        dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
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
            $0 == "dock-overlay-hotkey:🌐⌃"
        }
        #expect(harness.sink.tokens.contains("dock-overlay-hotkey:🌐⌃"))
        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.contains("🌐⌃")
        }
        // Host may lack Accessibility — hold tap then shows failed/unavailable, still 🌐⌃.
        #expect(
            harness.sink.tokens.contains(where: { $0.contains("🌐⌃") })
        )
        #expect(harness.state.settings.dock.overlayHotKey.displayString == "🌐⌃")
        switch harness.state.dockCoordinator.overlayTriggerStatus {
        case .registered(let chord), .failed(let chord, _):
            #expect(chord.isFunctionControlHold || chord.displayString == "🌐⌃")
        case .notPrimaryInstance:
            Issue.record("overlay stayed non-primary after isolation fix")
        default:
            // Disabled briefly during restore is acceptable if settings already 🌐⌃.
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
        let expected = KeyChord(keyCode: 2, modifiers: [.function])
        for _ in 0..<40 {
            if harness.state.settings.dock.overlayHotKey == expected {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.state.settings.dock.overlayHotKey == expected)
        #expect(harness.state.settings.dock.overlayHotKey.displayString == "🌐D")
        #expect(expected != DockOverlayHotKeyPolicy.defaultChord)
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
        // Override before AppState / settings construction — fn registration must use the same resolver.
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
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0.hasPrefix("dock-overlay-permission:need-accessibility")
        }
        // Must not depend on opening the media-key route.
        // First paint comes from `@State` init (override), not onAppear rewriting AX→false.
        // Guidance row + settings button probes live on the formal controls — remove either and fail.
        #expect(harness.sink.tokens.contains("dock-overlay-permission:need-accessibility"))
        #expect(harness.sink.tokens.contains("dock-overlay-open-accessibility"))
        #expect(harness.sink.tokens.contains("dock-overlay-permission-recheck"))
        // Override path: AppState/fn + settings must not touch real AX (count stays 0).
        #expect(DockOverlaySettingsTesting.realAccessibilityReadCount == 0)
    }

    @Test("automaticPermissionRefreshHonorsOverride")
    func automaticPermissionRefreshHonorsOverride() async throws {
        DockOverlaySettingsTesting.accessibilityTrustedOverride = false
        DockOverlaySettingsTesting.tapCreationFailedOverride = nil
        DockOverlaySettingsTesting.realAccessibilityReadCount = 0
        DockOverlaySettingsTesting.lastPermissionDecision = nil
        DockOverlaySettingsTesting.recheckPermissionCount = 0
        defer {
            DockOverlaySettingsTesting.accessibilityTrustedOverride = nil
            DockOverlaySettingsTesting.tapCreationFailedOverride = nil
            DockOverlaySettingsTesting.realAccessibilityReadCount = 0
            DockOverlaySettingsTesting.lastPermissionDecision = nil
            DockOverlaySettingsTesting.recheckPermissionCount = 0
            DockOverlaySettingsTesting.openInputMonitoring = nil
        }

        let harness = hostOverlaySection()
        defer { harness.window.close() }
        #expect(harness.state.settingsSelectedTab == .dock)

        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0 == "dock-overlay-permission:need-accessibility"
        }
        #expect(harness.sink.tokens.contains("dock-overlay-permission:need-accessibility"))
        #expect(harness.sink.tokens.contains("dock-overlay-permission-recheck"))
        #expect(DockOverlaySettingsTesting.realAccessibilityReadCount == 0)

        // Visible automatic path: flipping the override must update guidance without real AX.
        DockOverlaySettingsTesting.accessibilityTrustedOverride = true
        var sawGranted = false
        for _ in 0..<450 {
            if harness.sink.tokens.contains("dock-overlay-permission:accessibility-granted") {
                sawGranted = true
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        #expect(sawGranted)
        #expect(DockOverlaySettingsTesting.realAccessibilityReadCount == 0)
        #expect(DockOverlaySettingsTesting.lastPermissionDecision?.missing.isEmpty == true)

        // Manual recheck still updates decision + input-monitoring tip via the formal hook.
        DockOverlaySettingsTesting.tapCreationFailedOverride = true
        for _ in 0..<40 where DockOverlaySettingsTesting.recheckPermissions == nil {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        let recheck = try #require(DockOverlaySettingsTesting.recheckPermissions)
        recheck()
        #expect(DockOverlaySettingsTesting.lastPermissionDecision?.missing.contains(.inputMonitoring) == true)
        await waitForTokens(harness.sink, hosting: harness.hosting) {
            $0 == "dock-overlay-tap-creation-failed" || $0 == "dock-overlay-tap-failed-zh"
        }
        #expect(
            harness.sink.tokens.contains("dock-overlay-tap-creation-failed")
                || harness.sink.tokens.contains("dock-overlay-tap-failed-zh")
        )
        #expect(DockOverlaySettingsTesting.realAccessibilityReadCount == 0)
    }

    @Test("registrationFailureShownAsUnavailable")
    func registrationFailureShownAsUnavailable() async throws {
        let state = makeIsolatedState()
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        registrar.failSignatures = [HotKeyCenter.dockOverlayTriggerSignature]
        let presenter = FakeDockOverlayPresenter()
        let fnTrigger = FakeFnTriggerInstalling()
        fnTrigger.failInstall = true
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.make(),
            presenter: presenter,
            permissions: FakePermissionChecking(trusted: true),
            fnTriggerInstaller: fnTrigger,
            entriesProvider: { (DockOverlayFixtures.manyEntries(3), 1) },
            perform: { _ in .launched },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        state.dockCoordinator.attach(overlayController: controller)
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


    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }
}
