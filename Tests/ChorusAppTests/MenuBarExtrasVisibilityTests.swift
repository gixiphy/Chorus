import AppKit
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

    private func makeDock(
    ) -> (DockCoordinator, TouchBarStatusItemController, RecordingStatusHosting) {
        let hosting = RecordingStatusHosting(label: "touchBar") { _ in }
        let controller = TouchBarStatusItemController(hosting: hosting)
        let coordinator = DockCoordinator()
        controller.attach(
            coordinator: coordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )
        return (coordinator, controller, hosting)
    }

    private struct FormalDockToggleHost: View {
        var sink: ChorusRenderProbeSink
        var state: AppState
        var body: some View {
            ChorusRenderProbeHost(
                sink: sink,
                content: DockSettingsView().environment(state)
            )
        }
    }

    private func hostFormalDockSettings() throws -> (
        state: AppState,
        hosting: NSHostingView<FormalDockToggleHost>,
        window: NSWindow,
        dockHost: RecordingStatusHosting,
        monitorHost: RecordingStatusHosting,
        sink: ChorusRenderProbeSink
    ) {
        let name = "b145-dockicon-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // --instance marks AppState non-primary; re-attach so item-3 create/remove works.
        state.dockCoordinator.isPrimaryInstance = true
        state.touchBarStatusItem.attach(
            coordinator: state.dockCoordinator,
            isPrimaryInstance: true,
            onOpenSettings: {},
            onRediscover: {}
        )
        let dockHost = try #require(state.menuBarExtrasInstaller.recordingTouchBarHosting)
        let monitorHost = try #require(state.menuBarExtrasInstaller.recordingMonitorHosting)
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorStatusItem.preferencesChanged()
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: FormalDockToggleHost(sink: sink, state: state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 900)
        )
        return (state, hosting, window, dockHost, monitorHost, sink)
    }

    private func waitForStatusItemToggle(
        sink: ChorusRenderProbeSink,
        hosting: NSView
    ) async {
        for _ in 0..<80 {
            if DockStatusItemToggleTesting.set != nil,
               sink.tokens.contains(where: { $0.hasPrefix("dock-status-item-toggle:") })
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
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

    @Test("dockToggleCreatesAndRemovesItem3")
    func dockToggleCreatesAndRemovesItem3() async {
        let (coordinator, controller, hosting) = makeDock()
        #expect(hosting.created == 0)

        var settings = coordinator.settings
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.created == 1)
        #expect(hosting.handles.count == 1)

        settings.touchBarEnabled = false
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.handles.isEmpty)
        #expect(hosting.removed == 1)

        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(hosting.handles.count == 1)

        settings.touchBarEnabled = false
        coordinator.applySettings(settings)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(hosting.handles.isEmpty)
    }

    @Test("shortcutsAloneDoNotShowItem3")
    func shortcutsAloneDoNotShowItem3() {
        let (coordinator, controller, hosting) = makeDock()
        var settings = coordinator.settings
        settings.shortcutsEnabled = true
        settings.touchBarEnabled = false
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.created == 0)
        #expect(hosting.handles.isEmpty)
    }

    @Test("dockIconToggleOffRemovesOnlyDockItem")
    func dockIconToggleOffRemovesOnlyDockItem() async throws {
        let harness = try hostFormalDockSettings()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.touchBarEnabled = true
        dock.statusItemEnabled = true
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)
        harness.state.touchBarStatusItem.preferencesChanged()
        #expect(harness.dockHost.handles.count == 1)
        let monitorBefore = harness.monitorHost.handles.count
        #expect(monitorBefore >= 1)

        await waitForStatusItemToggle(sink: harness.sink, hosting: harness.hosting)
        let setToggle = try #require(DockStatusItemToggleTesting.set)
        let removedBefore = harness.dockHost.removed
        setToggle(false)
        harness.state.menuBarExtrasInstaller.reevaluateAll()
        for _ in 0..<60 {
            if harness.state.settings.dock.statusItemEnabled == false,
               harness.dockHost.handles.isEmpty
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        #expect(harness.state.settings.dock.statusItemEnabled == false)
        #expect(harness.dockHost.handles.isEmpty)
        #expect(harness.dockHost.removed > removedBefore)
        #expect(harness.monitorHost.handles.count == monitorBefore)
        #expect(harness.state.systemMonitorPreferences.enabled)
        #expect(
            harness.sink.tokens.contains(where: { $0.hasPrefix("dock-status-item-toggle:off:") })
                || harness.state.settings.dock.statusItemEnabled == false
        )
    }

    @Test("dockIconToggleOnRestoresDockItemImmediately")
    func dockIconToggleOnRestoresDockItemImmediately() async throws {
        let harness = try hostFormalDockSettings()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.touchBarEnabled = true
        dock.statusItemEnabled = false
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)
        harness.state.touchBarStatusItem.preferencesChanged()
        #expect(harness.dockHost.handles.isEmpty)

        await waitForStatusItemToggle(sink: harness.sink, hosting: harness.hosting)
        let setToggle = try #require(DockStatusItemToggleTesting.set)
        setToggle(true)
        harness.state.menuBarExtrasInstaller.reevaluateAll()
        for _ in 0..<60 where harness.dockHost.handles.isEmpty {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.dockHost.handles.count == 1)
        #expect(harness.state.settings.dock.statusItemEnabled == true)
        let name = harness.dockHost.handles.first?.autosaveName
        #expect(name == TouchBarStatusItemController.autosaveName)
    }

    @Test("dockIconDefaultMatchesB144")
    func dockIconDefaultMatchesB144() {
        let suite = "vis-dock-default-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(defaults.object(forKey: DockSettingsCoding.statusItemEnabledKey) == nil)
        var settings = DockSettingsCoding.load(from: defaults)
        #expect(settings.statusItemEnabled == true)

        let (coordinator, controller, hosting) = makeDock()
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.handles.count == 1)

        settings.touchBarEnabled = false
        coordinator.applySettings(settings)
        controller.preferencesChanged()
        #expect(hosting.handles.isEmpty)
    }

    @Test("dockIconToggleDisabledWhenDockOff")
    func dockIconToggleDisabledWhenDockOff() async throws {
        let harness = try hostFormalDockSettings()
        defer { harness.window.close() }
        var dock = harness.state.settings.dock
        dock.touchBarEnabled = false
        dock.statusItemEnabled = true
        harness.state.settings.dock = dock
        harness.state.dockCoordinator.applySettings(dock)

        await waitForStatusItemToggle(sink: harness.sink, hosting: harness.hosting)
        for _ in 0..<60 {
            if harness.sink.tokens.contains(where: {
                $0.hasPrefix("dock-status-item-toggle:on:disabled=true")
            }) || harness.sink.tokens.contains("dock-status-item-toggle-hint:disabled") {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            harness.hosting.layoutSubtreeIfNeeded()
        }
        #expect(DockStatusItemToggleTesting.set != nil)
        #expect(
            harness.sink.tokens.contains(where: {
                $0.hasPrefix("dock-status-item-toggle:on:disabled=true")
            })
            || harness.sink.tokens.contains("dock-status-item-toggle-hint:disabled")
        )
        #expect(harness.state.settings.dock.statusItemEnabled == true)
        #expect(harness.state.settings.dock.touchBarEnabled == false)
    }
}
