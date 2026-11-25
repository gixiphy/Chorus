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
        weekRule: MenuBarClockSettings.WeekRule = .iso8601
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
        controller.attach(preferences: preferences, clock: clock)
        let handle = try #require(hosting.handles.first)
        handle.performClick()
        let content = try #require(controller.popoverContentViewForTesting())
        // Materialise AX tree the same way other formal UI tests do.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.frame = NSRect(x: 0, y: 0, width: 280, height: 320)
        content.layoutSubtreeIfNeeded()
        return (controller, hosting, content, window, preferences)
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

    @Test func weekNumbersVisible() throws {
        let iso = try openCalendar(weekRule: .iso8601)
        defer { iso.window.close() }
        for row in 0..<6 {
            let text = AccessibilityRenderProbe.value(
                forIdentifier: "menubar-calendar-week-\(row)",
                in: iso.content
            )
            #expect(text != nil)
        }
        #expect(AccessibilityRenderProbe.value(forIdentifier: "menubar-calendar-week-0", in: iso.content) == "44")
        #expect(AccessibilityRenderProbe.value(forIdentifier: "menubar-calendar-week-5", in: iso.content) == "49")

        let system = try openCalendar(weekRule: .system)
        defer { system.window.close() }
        #expect(AccessibilityRenderProbe.value(
            forIdentifier: "menubar-calendar-week-0",
            in: system.content
        ) != nil)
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

    @Test func noCalendarUsageKeys() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") == nil)
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") == nil)
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCalendarsWriteOnlyAccessUsageDescription") == nil)
    }
}
