import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarCalendarAlignment", .serialized)
@MainActor
struct MenuBarCalendarAlignmentTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)
    private let tolerance: CGFloat = 0.5

    @Test("Weekday columns align with the first date row for the system week start")
    func systemWeekStartAlignment() async throws {
        try await assertAlignment(weekRule: .system, systemCalendar: sundayFirstCalendar())
    }

    @Test("Weekday columns align with the first date row for ISO 8601")
    func iso8601Alignment() async throws {
        try await assertAlignment(weekRule: .iso8601, systemCalendar: nil)
    }

    @Test("The last date cell stays inside the panel padding")
    func lastDayStaysInsidePadding() async throws {
        let hosted = try await host(weekRule: .iso8601, systemCalendar: nil)
        defer { hosted.window.close() }
        let last = try #require(hosted.model.weeks.first?.days.last)
        let frame = try #require(
            AccessibilityRenderProbe.frame(forIdentifier: dayIdentifier(last), in: hosted.hosting)
        )
        let limit = MenuBarCalendarView.panelWidth - MenuBarCalendarView.contentPadding
        #expect(frame.maxX <= limit + 0.01, "last day maxX \(frame.maxX) exceeds \(limit)")
    }

    private func assertAlignment(
        weekRule: MenuBarClockSettings.WeekRule,
        systemCalendar: Calendar?
    ) async throws {
        let hosted = try await host(weekRule: weekRule, systemCalendar: systemCalendar)
        defer { hosted.window.close() }

        let week = try #require(
            AccessibilityRenderProbe.frame(forIdentifier: "menubar-calendar-week-0", in: hosted.hosting)
        )
        let weekday0 = try #require(
            AccessibilityRenderProbe.frame(forIdentifier: "menubar-calendar-weekday-0", in: hosted.hosting)
        )
        let weekDiff = abs(weekday0.midX - week.midX)
        print(
            "ALIGN rule=\(weekRule) col=0 weekday midX=\(fmt(weekday0.midX)) week midX=\(fmt(week.midX)) diff=\(fmt(weekDiff)) weekday=\(rect(weekday0)) week=\(rect(week)) idealHeight=\(fmt(hosted.idealHeight))"
        )
        #expect(weekDiff < tolerance, "週 vs week-0 midX diff \(weekDiff)")

        let days = try #require(hosted.model.weeks.first?.days)
        #expect(days.count == 7)
        for index in 0..<7 {
            let weekday = try #require(
                AccessibilityRenderProbe.frame(
                    forIdentifier: "menubar-calendar-weekday-\(index + 1)",
                    in: hosted.hosting
                )
            )
            let day = try #require(
                AccessibilityRenderProbe.frame(forIdentifier: dayIdentifier(days[index]), in: hosted.hosting)
            )
            let diff = abs(weekday.midX - day.midX)
            print(
                "ALIGN rule=\(weekRule) col=\(index + 1) weekday midX=\(fmt(weekday.midX)) day midX=\(fmt(day.midX)) diff=\(fmt(diff)) weekday=\(rect(weekday)) day=\(rect(day))"
            )
            #expect(diff < tolerance, "weekday-\(index + 1) vs day midX diff \(diff)")
        }
    }

    private func host(
        weekRule: MenuBarClockSettings.WeekRule,
        systemCalendar: Calendar?
    ) async throws -> (model: MenuBarCalendarModel, hosting: NSHostingView<MenuBarCalendarView>, window: NSWindow, idealHeight: CGFloat) {
        let model = MenuBarCalendarModel(now: sample, weekRule: weekRule)
        if let systemCalendar {
            model.systemCalendarOverride = systemCalendar
            model.resetToToday(settings: settings(weekRule: weekRule), now: sample)
        }
        var settings = MenuBarClockSettings.default
        settings.weekRule = weekRule
        settings.calendarEventsEnabled = false
        var idealHeight: CGFloat = 0
        let view = MenuBarCalendarView(
            model: model,
            settings: settings,
            onOpenSettings: {},
            onIdealHeightChange: { idealHeight = $0 }
        )
        let hosting = NSHostingView(rootView: view)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: MenuBarCalendarView.panelWidth, height: 420)
        )
        for _ in 0..<40 {
            hosting.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.frame(forIdentifier: "menubar-calendar-weekday-0", in: hosting) != nil,
               AccessibilityRenderProbe.frame(forIdentifier: "menubar-calendar-week-0", in: hosting) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        hosting.layoutSubtreeIfNeeded()
        if idealHeight <= 1 {
            idealHeight = hosting.fittingSize.height
        }
        return (model, hosting, window, idealHeight)
    }

    private func settings(weekRule: MenuBarClockSettings.WeekRule) -> MenuBarClockSettings {
        var settings = MenuBarClockSettings.default
        settings.weekRule = weekRule
        settings.calendarEventsEnabled = false
        return settings
    }

    private func sundayFirstCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    private func dayIdentifier(_ day: MenuBarCalendarDay) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let y = cal.component(.year, from: day.date)
        let m = cal.component(.month, from: day.date)
        let d = cal.component(.day, from: day.date)
        let idBase = String(format: "menubar-calendar-day-%04d-%02d-%02d", y, m, d)
        return day.isToday ? "\(idBase)-today" : idBase
    }

    private func fmt(_ value: CGFloat) -> String {
        String(format: "%.3f", value)
    }

    private func rect(_ frame: CGRect) -> String {
        String(format: "x=%.2f w=%.2f", frame.minX, frame.width)
    }
}
