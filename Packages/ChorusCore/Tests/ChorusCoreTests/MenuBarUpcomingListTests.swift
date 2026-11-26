import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarUpcomingList")
struct MenuBarUpcomingListTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Taipei")!
        cal.locale = Locale(identifier: "zh_Hant_TW")
        return cal
    }

    private let locale = Locale(identifier: "zh_Hant_TW")

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!
    }

    private func event(
        id: String,
        title: String,
        start: Date,
        isAllDay: Bool,
        calendarTitle: String,
        sourceTitle: String? = nil,
        isBirthday: Bool = false
    ) -> MenuBarUpcomingEvent {
        MenuBarUpcomingEvent(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(isAllDay ? 86_400 : 3_600),
            isAllDay: isAllDay,
            calendarTitle: calendarTitle,
            calendarIdentifier: id,
            calendarSourceTitle: sourceTitle,
            isBirthdayCalendar: isBirthday
        )
    }

    @Test func birthdayDedupedSameDay() {
        let now = day(2026, 11, 26, hour: 10)
        let start = day(2026, 11, 29)
        let events = [
            event(
                id: "b1",
                title: "Cindy Yan的生日",
                start: start,
                isAllDay: true,
                calendarTitle: "gix94749@gmail.com",
                sourceTitle: "Google"
            ),
            event(
                id: "b2",
                title: "Cindy Yan的生日",
                start: start,
                isAllDay: true,
                calendarTitle: "生日",
                isBirthday: true
            ),
        ]
        let sections = MenuBarUpcomingList.build(
            events: events,
            now: now,
            calendar: calendar,
            limit: 8,
            locale: locale
        )
        let rows = sections.flatMap(\.rows)
        #expect(rows.count == 1)
        #expect(rows[0].title == "Cindy Yan的生日")
        #expect(rows[0].calendarLabel == "生日")
    }

    @Test func sameTitleDifferentDaysKept() {
        let now = day(2026, 11, 26, hour: 10)
        let events = [
            event(id: "a", title: "站會", start: day(2026, 11, 27, hour: 9), isAllDay: false, calendarTitle: "工作"),
            event(id: "b", title: "站會", start: day(2026, 11, 28, hour: 9), isAllDay: false, calendarTitle: "工作"),
        ]
        let rows = MenuBarUpcomingList.build(
            events: events, now: now, calendar: calendar, limit: 8, locale: locale
        ).flatMap(\.rows)
        #expect(rows.count == 2)
    }

    @Test func timedDedupeNeedsSameMinute() {
        let now = day(2026, 11, 26, hour: 10)
        let dayStart = day(2026, 11, 27)
        let different = [
            event(id: "t1", title: "設計", start: day(2026, 11, 27, hour: 17), isAllDay: false, calendarTitle: "工作"),
            event(id: "t2", title: "設計", start: day(2026, 11, 27, hour: 17, minute: 30), isAllDay: false, calendarTitle: "工作"),
        ]
        #expect(
            MenuBarUpcomingList.build(
                events: different, now: now, calendar: calendar, limit: 8, locale: locale
            ).flatMap(\.rows).count == 2
        )
        let same = [
            event(id: "s1", title: "設計", start: day(2026, 11, 27, hour: 17), isAllDay: false, calendarTitle: ""),
            event(id: "s2", title: "設計", start: day(2026, 11, 27, hour: 17), isAllDay: false, calendarTitle: "工作"),
        ]
        let rows = MenuBarUpcomingList.build(
            events: same, now: now, calendar: calendar, limit: 8, locale: locale
        ).flatMap(\.rows)
        #expect(rows.count == 1)
        #expect(rows[0].calendarLabel == "工作")
        #expect(calendar.isDate(dayStart, inSameDayAs: same[0].start))
    }

    @Test func dedupeBeforeLimit() {
        let now = day(2026, 11, 26, hour: 10)
        let events = [
            event(id: "1", title: "A", start: day(2026, 11, 27, hour: 9), isAllDay: false, calendarTitle: "工作"),
            event(id: "2", title: "A", start: day(2026, 11, 27, hour: 9), isAllDay: false, calendarTitle: "工作"),
            event(id: "3", title: "B", start: day(2026, 11, 27, hour: 10), isAllDay: false, calendarTitle: "工作"),
            event(id: "4", title: "C", start: day(2026, 11, 27, hour: 11), isAllDay: false, calendarTitle: "工作"),
            event(id: "5", title: "D", start: day(2026, 11, 27, hour: 12), isAllDay: false, calendarTitle: "工作"),
        ]
        let rows = MenuBarUpcomingList.build(
            events: events, now: now, calendar: calendar, limit: 3, locale: locale
        ).flatMap(\.rows)
        #expect(rows.count == 3)
        #expect(Set(rows.map(\.title)) == Set(["A", "B", "C"]))
    }

    @Test func emailNeverLabel() {
        #expect(
            MenuBarUpcomingList.calendarLabel(
                title: "gix94749@gmail.com",
                sourceTitle: "Google",
                isBirthday: false
            ) == "Google"
        )
        #expect(
            MenuBarUpcomingList.calendarLabel(
                title: "a@b.com",
                sourceTitle: "c@d.com",
                isBirthday: false
            ) == ""
        )
        let positives = [
            "a@b.com", "gix94749@gmail.com", "x@y.co", "me@example.org", "t@test.edu.tw",
        ]
        let negatives = [
            "工作", "Google", "a@", "@b.com", "not an email", "foo@",
        ]
        for sample in positives {
            #expect(MenuBarUpcomingList.looksLikeEmail(sample), "\(sample) should look like email")
        }
        for sample in negatives {
            #expect(!MenuBarUpcomingList.looksLikeEmail(sample), "\(sample) should not look like email")
        }
    }

    @Test func groupedByDay() {
        let now = day(2026, 11, 26, hour: 10)
        let events = [
            event(id: "today-timed", title: "午後", start: day(2026, 11, 26, hour: 15), isAllDay: false, calendarTitle: "工作"),
            event(id: "today-all", title: "整天事", start: day(2026, 11, 26), isAllDay: true, calendarTitle: "工作"),
            event(id: "tomorrow", title: "明天", start: day(2026, 11, 27, hour: 9), isAllDay: false, calendarTitle: "工作"),
            event(id: "nov29", title: "演唱會", start: day(2026, 11, 29, hour: 19), isAllDay: false, calendarTitle: "工作"),
            event(id: "dec1", title: "會議", start: day(2026, 12, 1, hour: 10), isAllDay: false, calendarTitle: "工作"),
        ]
        let sections = MenuBarUpcomingList.build(
            events: events, now: now, calendar: calendar, limit: 8, locale: locale
        )
        #expect(sections.count == 4)
        #expect(sections[0].header == "今天")
        #expect(sections[0].rows.first?.title == "整天事")
        #expect(sections[1].header == "明天")
        #expect(sections[2].header.contains("11月29日"))
        #expect(sections[3].header.contains("12月1日"))
    }

    @Test func sameLayoutForTimedAndAllDay() {
        let now = day(2026, 11, 26, hour: 10)
        let events = [
            event(id: "all", title: "假", start: day(2026, 11, 28), isAllDay: true, calendarTitle: "工作"),
            event(id: "timed", title: "會", start: day(2026, 11, 28, hour: 17), isAllDay: false, calendarTitle: "工作"),
        ]
        let rows = MenuBarUpcomingList.build(
            events: events, now: now, calendar: calendar, limit: 8, locale: locale
        ).flatMap(\.rows)
        #expect(rows.map(\.timeText) == ["整天", "17:00"])
        for row in rows {
            #expect(!row.timeText.contains("·"))
            #expect(!row.timeText.contains("/"))
            #expect(!row.timeText.contains("月"))
        }
    }
}
