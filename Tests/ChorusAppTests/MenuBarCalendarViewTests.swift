import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarCalendarView")
@MainActor
struct MenuBarCalendarViewTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)

    private func openCalendar(
        weekRule: MenuBarClockSettings.WeekRule = .iso8601,
        systemCalendar: Calendar? = nil,
        onOpenGeneralSettings: @escaping () -> Void = {}
    ) throws -> (
        controller: MenuBarClockStatusItemController,
        hosting: RecordingStatusHosting,
        content: NSView,
        window: NSWindow,
        preferences: MenuBarClockPreferences
    ) {
        let suite = "cal-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.weekRule = weekRule
        let clock = ManualMenuBarClockClock(now: sample)
        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(hosting: hosting, clock: clock)
        if let systemCalendar {
            controller.setSystemCalendarOverrideForTesting(systemCalendar)
        }
        controller.attach(
            preferences: preferences,
            clock: clock,
            onOpenGeneralSettings: onOpenGeneralSettings
        )
        let handle = try #require(hosting.handles.first)
        handle.performClick()
        let content = try #require(controller.popoverContentViewForTesting())
        let size = controller.popoverContentSizeForTesting()
            ?? NSSize(width: 280, height: 320)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: max(300, size.width + 20), height: max(360, size.height + 40)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.frame = NSRect(origin: .zero, size: size)
        content.layoutSubtreeIfNeeded()
        return (controller, hosting, content, window, preferences)
    }

    private func sundayFirstCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    @Test func clickOpensCalendarForTodayMonth() throws {
        let opened = try openCalendar()
        defer { opened.window.close() }
        let title = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        )
        #expect(title == "2026年11月")
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-day-2026-11-25-today",
            in: opened.content
        ))
        // Today must have solid circle + AX value「今天」, not just the id suffix.
        let todayValue = AccessibilityRenderProbe.value(
            forIdentifier: "menubar-calendar-day-2026-11-25-today",
            in: opened.content
        )
        #expect(todayValue == "今天")
    }

    @Test func nextPrevButtonsChangeMonth() async throws {
        let opened = try openCalendar()
        defer { opened.window.close() }
        #expect(AccessibilityRenderProbe.press(identifier: "menubar-calendar-next", in: opened.content))
        opened.content.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-calendar-title",
                in: opened.content
            ) == "2026年12月" { break }
            await Task.yield()
            opened.content.layoutSubtreeIfNeeded()
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        ) == "2026年12月")

        #expect(AccessibilityRenderProbe.press(identifier: "menubar-calendar-prev", in: opened.content))
        #expect(AccessibilityRenderProbe.press(identifier: "menubar-calendar-prev", in: opened.content))
        opened.content.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-calendar-title",
                in: opened.content
            ) == "2026年10月" { break }
            await Task.yield()
            opened.content.layoutSubtreeIfNeeded()
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        ) == "2026年10月")

        #expect(AccessibilityRenderProbe.press(identifier: "menubar-calendar-today", in: opened.content))
        opened.content.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-calendar-title",
                in: opened.content
            ) == "2026年11月" { break }
            await Task.yield()
            opened.content.layoutSubtreeIfNeeded()
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        ) == "2026年11月")
    }

    @Test func arrowKeysChangeMonth() async throws {
        let opened = try openCalendar()
        defer { opened.window.close() }
        #expect(AccessibilityRenderProbe.sendKeyDown(keyCode: 124, in: opened.content)) // →
        opened.content.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-calendar-title",
                in: opened.content
            ) == "2026年12月" { break }
            await Task.yield()
            opened.content.layoutSubtreeIfNeeded()
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        ) == "2026年12月")

        #expect(AccessibilityRenderProbe.sendKeyDown(keyCode: 123, in: opened.content)) // ←
        #expect(AccessibilityRenderProbe.sendKeyDown(keyCode: 123, in: opened.content))
        opened.content.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "menubar-calendar-title",
                in: opened.content
            ) == "2026年10月" { break }
            await Task.yield()
            opened.content.layoutSubtreeIfNeeded()
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: opened.content
        ) == "2026年10月")
    }

    @Test func weekNumbersVisible() throws {
        let isoExpected = ["44", "45", "46", "47", "48", "49"]
        let iso = try openCalendar(weekRule: .iso8601)
        defer { iso.window.close() }
        for row in 0..<6 {
            let text = AccessibilityRenderProbe.value(
                forIdentifier: "menubar-calendar-week-\(row)",
                in: iso.content
            )
            #expect(text == isoExpected[row], "ISO week row \(row) want \(isoExpected[row]) got \(String(describing: text))")
        }

        let systemExpected = ["45", "46", "47", "48", "49", "50"]
        let system = try openCalendar(
            weekRule: .system,
            systemCalendar: sundayFirstCalendar()
        )
        defer { system.window.close() }
        for row in 0..<6 {
            let text = AccessibilityRenderProbe.value(
                forIdentifier: "menubar-calendar-week-\(row)",
                in: system.content
            )
            #expect(
                text == systemExpected[row],
                "system week row \(row) want \(systemExpected[row]) got \(String(describing: text))"
            )
        }
    }

    @Test func settingsLinkSelectsDateTimeTab() async throws {
        // Lock formal openSettings() body + painted DateTimeSettingsTab.
        // Do not register a test spy — that papered over an empty scene closure.
        try assertDateTimeOpenSettingsWiring()

        let name = "cal-settings-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        #expect(state.openSettingsAction == nil)
        #expect(state.openSettingsSource == .none)

        // Open calendar through the formal status-item controller already attached by AppState.
        let controller = state.menuBarClockStatusItem
        let clockHost = try #require(state.menuBarExtrasInstaller.recordingClockHosting)
        #expect(clockHost.handles.count == 1)
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let calWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        calWindow.isReleasedWhenClosed = false
        calWindow.alphaValue = 0
        calWindow.contentView = content
        calWindow.orderFrontRegardless()
        content.layoutSubtreeIfNeeded()
        defer { calWindow.close() }

        #expect(AccessibilityRenderProbe.press(
            identifier: "menubar-calendar-open-settings",
            in: content
        ))
        for _ in 0..<80 {
            if state.settingsSelectedTab == .dateTime,
               state.settingsTabAtPresentForTesting == .dateTime
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.settingsTabAtPresentForTesting == .dateTime)
        #expect(state.settingsSelectedTab == .dateTime)
        #expect(state.openDateTimeSettingsRequested == true)
        // Formal Tab content must be DateTimeSettingsTab — unused rootView case fails.
        try await assertDateTimeSettingsTabRendered(state: state)
        // XCTest host typically cannot materialize a visible SwiftUI Settings window.
        let settingsVisible = NSApp.windows.contains {
            $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible
        }
        _ = settingsVisible
    }

    @Test func reopenResetsToCurrentMonth() throws {
        let opened = try openCalendar()
        defer { opened.window.close() }
        #expect(AccessibilityRenderProbe.press(identifier: "menubar-calendar-next", in: opened.content))
        opened.content.layoutSubtreeIfNeeded()
        opened.controller.performClickForTesting()
        opened.controller.performClickForTesting()
        let content = try #require(opened.controller.popoverContentViewForTesting())
        opened.window.contentView = content
        content.frame = NSRect(x: 0, y: 0, width: 280, height: 320)
        content.layoutSubtreeIfNeeded()
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-title",
            in: content
        ) == "2026年11月")
    }

    @Test func calendarUsageKeysPresentForReadOnlyAccess() {
        // b148 J: EventKit read-only upcoming events — usage strings must be present.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") as? String != nil)
        #expect(
            Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") as? String
                != nil
        )
        #expect(
            Bundle.main.object(forInfoDictionaryKey: "NSCalendarsWriteOnlyAccessUsageDescription") == nil
        )
    }
}
