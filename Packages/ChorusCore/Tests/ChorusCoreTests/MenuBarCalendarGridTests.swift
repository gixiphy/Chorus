import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarCalendarGrid")
struct MenuBarCalendarGridTests {
    private let today = Date(timeIntervalSince1970: 1_795_586_709) // 2026-11-25 Asia/Taipei noon-ish

    private func isoCalendar() -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private func sundayFirstCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    @Test func isoNovember2026() {
        let calendar = isoCalendar()
        let weeks = MenuBarCalendarGrid.weeks(
            for: MenuBarCalendarMonth(year: 2026, month: 11),
            today: today,
            calendar: calendar
        )
        #expect(weeks.count == 6)
        #expect(weeks[0].days.map(\.day) == [26, 27, 28, 29, 30, 31, 1])
        #expect(weeks[0].days.first?.isInDisplayedMonth == false)
        #expect(weeks[0].weekOfYear == 44)

        let weekOf25 = weeks.first { week in
            week.days.contains { $0.day == 25 && $0.isInDisplayedMonth }
        }
        #expect(weekOf25?.weekOfYear == 48)

        let todayCells = weeks.flatMap(\.days).filter(\.isToday)
        #expect(todayCells.count == 1)
        #expect(todayCells.first?.day == 25)
    }

    @Test func sundayFirstNovember2026() {
        let calendar = sundayFirstCalendar()
        let weeks = MenuBarCalendarGrid.weeks(
            for: MenuBarCalendarMonth(year: 2026, month: 11),
            today: today,
            calendar: calendar
        )
        #expect(weeks[0].days.map(\.day) == [1, 2, 3, 4, 5, 6, 7])
        #expect(weeks[0].weekOfYear == 45)
    }

    @Test func isoYearBoundary() {
        let calendar = isoCalendar()
        let dec = MenuBarCalendarGrid.weeks(
            for: MenuBarCalendarMonth(year: 2026, month: 12),
            today: today,
            calendar: calendar
        )
        let jan = MenuBarCalendarGrid.weeks(
            for: MenuBarCalendarMonth(year: 2027, month: 1),
            today: today,
            calendar: calendar
        )
        // Fixed 6-row grid: Dec's last row spills into 2027-W01; W53 is the
        // week that contains Dec 28–31. Jan's first row is that same W53.
        let decW53 = dec.first { $0.weekOfYear == 53 }
        #expect(decW53?.yearForWeekOfYear == 2026)
        #expect(decW53?.days.contains { $0.day == 28 && $0.isInDisplayedMonth } == true)
        #expect(jan.first?.weekOfYear == 53)
        #expect(jan.first?.yearForWeekOfYear == 2026)
    }

    @Test func shiftAcrossYear() {
        let calendar = isoCalendar()
        let fromDec = MenuBarCalendarMonth(year: 2026, month: 12)
            .shifted(by: 1, calendar: calendar)
        #expect(fromDec == MenuBarCalendarMonth(year: 2027, month: 1))
        let fromJan = MenuBarCalendarMonth(year: 2026, month: 1)
            .shifted(by: -1, calendar: calendar)
        #expect(fromJan == MenuBarCalendarMonth(year: 2025, month: 12))
    }
}
