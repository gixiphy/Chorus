import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarExtrasVisibility")
@MainActor
struct MenuBarExtrasVisibilityTests {
    private func makeMonitor(
        suite: String
    ) -> (SystemMonitorPreferences, SystemMonitorStore, SystemMonitorStatusItemController, RecordingStatusHosting) {
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let hosting = RecordingStatusHosting(label: "monitor") { _ in }
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        controller.attach(store: store, preferences: preferences)
        return (preferences, store, controller, hosting)
    }

    @Test("monitorMasterToggleCreatesAndRemovesItem2")
    func monitorMasterToggleCreatesAndRemovesItem2() async {
        let suite = "vis-monitor-master-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let (preferences, _, controller, hosting) = makeMonitor(suite: suite)
        #expect(hosting.created == 1)
        #expect(hosting.handles.count == 1)

        preferences.enabled = false
        controller.preferencesChanged()
        #expect(hosting.handles.isEmpty)
        #expect(hosting.removed == 1)

        preferences.enabled = true
        controller.preferencesChanged()
        #expect(hosting.handles.count == 1)
        #expect(hosting.created == 2)

        preferences.enabled = false
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(hosting.handles.isEmpty)
    }

    @Test("monitorStatusItemToggle")
    func monitorStatusItemToggle() async {
        let suite = "vis-monitor-status-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let (preferences, _, controller, hosting) = makeMonitor(suite: suite)
        #expect(hosting.handles.count == 1)

        var status = preferences.statusItem
        status.enabled = false
        preferences.statusItem = status
        controller.preferencesChanged()
        #expect(hosting.handles.isEmpty)

        status.enabled = true
        preferences.statusItem = status
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(hosting.handles.count == 1)
    }

    private struct FormalClockSettingsHost: View {
        var sink: ChorusRenderProbeSink
        var state: AppState
        var body: some View {
            // Must host the formal Date & Time settings tab — removing the Section from
            // DateTimeSettingsTab must fail this suite.
            ChorusRenderProbeHost(
                sink: sink,
                content: Form { DateTimeSettingsTab() }.environment(state)
            )
        }
    }

    private func hostFormalClockSettings() throws -> (
        state: AppState,
        hosting: NSHostingView<FormalClockSettingsHost>,
        window: NSWindow,
        clockHost: RecordingStatusHosting,
        monitorHost: RecordingStatusHosting,
        sink: ChorusRenderProbeSink
    ) {
        let name = "b146-clock-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.dockCoordinator.isPrimaryInstance = true
        let clockHost = try #require(state.menuBarExtrasInstaller.recordingClockHosting)
        let monitorHost = try #require(state.menuBarExtrasInstaller.recordingMonitorHosting)
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorStatusItem.preferencesChanged()
        #expect(clockHost.handles.count == 1)
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalClockSettingsHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 700)
        )
        return (state, hosting, window, clockHost, monitorHost, sink)
    }

    private func waitForClockToggle(hosting: NSView) async {
        for _ in 0..<80 {
            if MenuBarClockToggleTesting.set != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
    }

    @Test("clockToggleOffRemovesOnlyClockItem")
    func clockToggleOffRemovesOnlyClockItem() async throws {
        let harness = try hostFormalClockSettings()
        defer { harness.window.close() }
        let monitorBefore = harness.monitorHost.handles.count
        let monitorEnabled = harness.state.systemMonitorPreferences.enabled

        await waitForClockToggle(hosting: harness.hosting)
        let setToggle = try #require(MenuBarClockToggleTesting.set)
        let removedBefore = harness.clockHost.removed
        setToggle(false)
        for _ in 0..<80 {
            if harness.clockHost.handles.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.clockHost.handles.isEmpty)
        #expect(harness.clockHost.removed == removedBefore + 1)
        #expect(harness.monitorHost.handles.count == monitorBefore)
        #expect(harness.state.systemMonitorPreferences.enabled == monitorEnabled)
    }

    @Test("clockToggleOnRestoresImmediately")
    func clockToggleOnRestoresImmediately() async throws {
        let harness = try hostFormalClockSettings()
        defer { harness.window.close() }
        await waitForClockToggle(hosting: harness.hosting)
        let setToggle = try #require(MenuBarClockToggleTesting.set)
        setToggle(false)
        for _ in 0..<80 {
            if harness.clockHost.handles.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.clockHost.handles.isEmpty)
        setToggle(true)
        for _ in 0..<80 {
            if !harness.clockHost.handles.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.clockHost.handles.count == 1)
    }

    @Test("clockSettingsPreviewMatchesStatusTitle")
    func clockSettingsPreviewMatchesStatusTitle() async throws {
        let harness = try hostFormalClockSettings()
        defer { harness.window.close() }
        await waitForClockToggle(hosting: harness.hosting)
        let handle = try #require(harness.clockHost.handles.first)
        for _ in 0..<80 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-clock-preview",
                in: harness.hosting
            ) != nil { break }
            await Task.yield()
            harness.hosting.layoutSubtreeIfNeeded()
        }
        let preview = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-clock-preview",
            in: harness.hosting
        )
        #expect(preview == handle.title)
    }

    @Test("disablingClockKeepsChorusMainStatusItem")
    func disablingClockKeepsChorusMainStatusItem() async throws {
        // Main MenuBarExtra must stay unconditional — not gated by clock enabled.
        // Comment-stripped so leaving `MenuBarExtra {` only in a comment fails;
        // binding isInserted to the clock toggle must also fail.
        let appSource = try SourceText.load(repoRelative: "Chorus/App/ChorusApp.swift")
        let active = SourceText.withoutComments(appSource)
        let compact = SourceText.compact(appSource)
        #expect(active.contains("MenuBarExtra {"))
        #expect(active.contains("ChorusMenuBarExtraLabel(appState: appState)"))
        #expect(!active.contains("if appState.menuBarClockPreferences.settings.enabled"))
        #expect(!compact.contains("isInserted:"))
        #expect(!compact.contains(".isInserted("))
        #expect(!active.contains("menuBarClockPreferences.settings.enabled"))
        // First MenuBarExtra block must not reference clock insertion.
        let firstExtra = active.components(separatedBy: "MenuBarExtra {").dropFirst().first ?? ""
        let firstExtraHead = firstExtra.components(separatedBy: "Settings {").first ?? firstExtra
        #expect(!firstExtraHead.contains("isInserted"))
        #expect(!firstExtraHead.contains("menuBarClockPreferences"))

        let harness = try hostFormalClockSettings()
        defer { harness.window.close() }
        let monitorBefore = harness.monitorHost.handles.count
        await waitForClockToggle(hosting: harness.hosting)
        let setToggle = try #require(MenuBarClockToggleTesting.set)
        let extrasBefore = harness.state.menuBarExtrasInstaller
        setToggle(false)
        for _ in 0..<80 {
            if harness.clockHost.handles.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.clockHost.handles.isEmpty)
        // Other extras keep their handles — not vacuously >= 0.
        #expect(harness.monitorHost.handles.count == monitorBefore)
        #expect(harness.state.menuBarExtrasInstaller === extrasBefore)
        #expect(harness.state.systemMonitorPreferences.enabled)
        // Do not mount a spare MenuBarLabel as stand-in for the formal MenuBarExtra —
        // scene wire is locked above (comment-stripped).
    }

    @Test("twoLineCustomTypingUpdatesPreviewAndFormalButton")
    func twoLineCustomTypingUpdatesPreviewAndFormalButton() async throws {
        let name = "clock-type-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        var settings = state.menuBarClockPreferences.settings
        settings.enabled = true
        settings.layout = .twoLine
        settings.style = .custom
        settings.topPattern = "M月d日"
        settings.bottomPattern = "HH:mm"
        state.menuBarClockPreferences.settings = settings

        let formal = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: SystemMenuBarClockClock()
        )
        formal.attach(preferences: state.menuBarClockPreferences)
        defer {
            state.menuBarClockPreferences.settings.enabled = false
            formal.preferencesChanged()
        }

        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: Form {
                    MenuBarClockSettingsSection()
                }
                .formStyle(.grouped)
                .environment(state)
            )
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 700)
        )
        defer { window.close() }
        for _ in 0..<80 {
            let ids = AccessibilityRenderProbe.identifiers(in: hosting)
            if ids.contains("menubar-clock-top-pattern"),
               ids.contains("menubar-clock-bottom-pattern")
            {
                break
            }
            await Task.yield()
            hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(5))
        }
        let ids = AccessibilityRenderProbe.identifiers(in: hosting)
        #expect(ids.contains("menubar-clock-top-pattern"))
        #expect(ids.contains("menubar-clock-bottom-pattern"))
        // Formal TextField Bindings only — emptying those setters must leave prefs unchanged.
        #expect(
            AccessibilityRenderProbe.typeIntoTextField(
                identifier: "menubar-clock-top-pattern",
                value: "yyyy/MM/dd",
                in: hosting
            )
        )
        #expect(
            AccessibilityRenderProbe.typeIntoTextField(
                identifier: "menubar-clock-bottom-pattern",
                value: "HH:mm:ss",
                in: hosting
            )
        )
        for _ in 0..<40 {
            if state.menuBarClockPreferences.settings.topPattern == "yyyy/MM/dd",
               state.menuBarClockPreferences.settings.bottomPattern == "HH:mm:ss"
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(state.menuBarClockPreferences.settings.topPattern == "yyyy/MM/dd")
        #expect(state.menuBarClockPreferences.settings.bottomPattern == "HH:mm:ss")
        #expect(MenuBarClockFormat.displaysSeconds(state.menuBarClockPreferences.settings))

        // Refresh from prefs already written by the formal TextField Bindings.
        formal.preferencesChanged()
        let button = try #require(formal.statusItemButtonForTesting())
        for _ in 0..<40 {
            if button.subviews.contains(where: { $0 is NSHostingView<MenuBarClockTwoLineView> }) {
                break
            }
            await Task.yield()
            button.layoutSubtreeIfNeeded()
        }
        let hosted = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
        #expect(hosted.count == 1)
        hosting.layoutSubtreeIfNeeded()
        let preview = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-clock-preview",
            in: hosting
        )
        let lines = MenuBarClockFormat.renderTwoLine(
            Date(),
            settings: state.menuBarClockPreferences.settings,
            timeZone: .current
        )
        // Preview must show BOTH rows — not top-or-slash.
        #expect(preview?.contains(lines.top) == true)
        #expect(preview?.contains(lines.bottom) == true)
        #expect(hosted.first?.rootView.top == lines.top)
        #expect(hosted.first?.rootView.bottom == lines.bottom)
    }
}
