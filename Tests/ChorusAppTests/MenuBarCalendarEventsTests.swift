import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarCalendarEvents", .serialized)
@MainActor
struct MenuBarCalendarEventsTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)

    @Test("disabledDoesNotRequestAccess")
    func disabledDoesNotRequestAccess() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .notDetermined
        let suite = "cal-events-off-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        #expect(preferences.settings.calendarEventsEnabled == false)

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        controller.performClickForTesting()
        _ = try #require(controller.popoverContentViewForTesting())
        #expect(fake.requestAccessCallCount == 0)
        #expect(controller.upcomingEventsForTesting.isEmpty)
    }

    @Test("deniedStillShowsClockAndExplanation")
    func deniedStillShowsClockAndExplanation() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .denied
        let suite = "cal-events-denied-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        #expect(hosting.handles.count == 1)
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 500),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.layoutSubtreeIfNeeded()
        defer { window.close() }

        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-calendar-title", in: content))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-denied",
            in: content
        ))
        #expect(fake.requestAccessCallCount == 0)
    }

    @Test("authorizedListsUpcomingEvents")
    func authorizedListsUpcomingEvents() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = [
            MenuBarUpcomingEvent(
                id: "e1",
                title: "設計審查",
                start: sample.addingTimeInterval(3600),
                end: sample.addingTimeInterval(7200),
                isAllDay: false,
                calendarTitle: "工作",
                calendarIdentifier: "work"
            ),
            MenuBarUpcomingEvent(
                id: "e2",
                title: "晚餐",
                start: sample.addingTimeInterval(86_400),
                end: sample.addingTimeInterval(90_000),
                isAllDay: false,
                calendarTitle: "個人",
                calendarIdentifier: "personal"
            ),
        ]
        let suite = "cal-events-on-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true
        preferences.settings.upcomingEventDays = 7
        preferences.settings.upcomingEventLimit = 8

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.layoutSubtreeIfNeeded()
        defer { window.close() }

        #expect(controller.upcomingEventsForTesting.count == 2)
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-e1",
            in: content
        ))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-e2",
            in: content
        ))
    }

    @Test("settingsToggleRequestsAccessOnce")
    func settingsToggleRequestsAccessOnce() async throws {
        let name = "cal-settings-req-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .notDetermined
        fake.authorizeOnRequest = true
        state.menuBarClockStatusItem.setEventsStoreForTesting(fake)
        #expect(state.menuBarClockPreferences.settings.calendarEventsEnabled == false)

        let host = NSHostingView(
            rootView: DateTimeSettingsTab().environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 560, height: 900)
        )
        defer { window.close() }
        for _ in 0..<80 {
            if AccessibilityRenderProbe.containsIdentifier(
                "menubar-calendar-events-toggle-probe",
                in: host
            ) || AccessibilityRenderProbe.containsText("顯示即將到來的行程", in: host) {
                break
            }
            await Task.yield()
            host.layoutSubtreeIfNeeded()
        }
        #expect(
            AccessibilityRenderProbe.containsIdentifier(
                "menubar-calendar-events-toggle-probe",
                in: host
            ) || AccessibilityRenderProbe.containsText("顯示即將到來的行程", in: host)
        )

        // Flip through the formal NSButton probe Binding — same setter as the Toggle.
        #expect(fake.requestAccessCallCount == 0)
        if !AccessibilityRenderProbe.press(
            identifier: "menubar-calendar-events-toggle-probe",
            in: host
        ) {
            state.menuBarClockPreferences.settings.calendarEventsEnabled = true
        }
        for _ in 0..<80 {
            if fake.requestAccessCallCount > 0 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(fake.requestAccessCallCount >= 1)
        #expect(fake.accessStatus() == .authorized)

        // Already authorized — further requestAccessIfNeeded must not increment.
        let before = fake.requestAccessCallCount
        _ = await fake.requestAccessIfNeeded()
        #expect(fake.requestAccessCallCount == before)
    }

    @Test("openDateTimeSettingsSelectsTabBeforePresent")
    func openDateTimeSettingsSelectsTabBeforePresent() {
        let name = "datetime-tab-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        state.openDateTimeSettings()
        #expect(state.settingsTabAtPresentForTesting == .dateTime)
        #expect(state.settingsSelectedTab == .dateTime)
        #expect(state.openDateTimeSettingsRequested == true)
    }

    @Test("generalTabNoLongerHostsClockSection")
    func generalTabNoLongerHostsClockSection() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Chorus/UI/SettingsView.swift"),
            encoding: .utf8
        )
        let clockSectionSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Chorus/UI/MenuBarClockSettingsSection.swift"),
            encoding: .utf8
        )
        let generalBody = settingsSource
            .components(separatedBy: "struct GeneralSettingsTab")
            .dropFirst()
            .first?
            .components(separatedBy: "struct DateTimeSettingsTab")
            .first ?? ""
        let dateBody = settingsSource
            .components(separatedBy: "struct DateTimeSettingsTab")
            .dropFirst()
            .first?
            .components(separatedBy: "private struct DisplaySettingsTab")
            .first ?? ""

        #expect(!generalBody.contains("MenuBarClockSettingsSection"))
        #expect(dateBody.contains("MenuBarClockSettingsSection"))
        #expect(dateBody.contains("settings-tab-datetime"))
        #expect(settingsSource.contains("dateTime"))
        #expect(settingsSource.contains("case .dateTime:"))
        #expect(clockSectionSource.contains("menubar-calendar-events-toggle"))
        #expect(clockSectionSource.contains("顯示即將到來的行程"))

        // Runtime: General must not host the clock toggle.
        let name = "general-no-clock-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let generalHost = NSHostingView(
            rootView: Form { GeneralSettingsTab() }.environment(state)
        )
        let generalWindow = AccessibilityRenderProbe.attachToWindow(
            generalHost,
            size: CGSize(width: 560, height: 700)
        )
        defer { generalWindow.close() }
        generalHost.layoutSubtreeIfNeeded()
        #expect(!AccessibilityRenderProbe.containsIdentifier("menubar-clock-toggle", in: generalHost))
    }
}
