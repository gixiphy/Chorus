import AppKit
import ChorusCore
import Foundation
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

        // Observation path: no preferencesChanged().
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
        // Observation only.
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(hosting.handles.count == 1)
    }

    @Test("dockToggleCreatesAndRemovesItem3")
    func dockToggleCreatesAndRemovesItem3() async {
        let (coordinator, controller, hosting) = makeDock()
        // Default touchBarEnabled is false → item 3 absent.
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

        // Observation path.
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
}
