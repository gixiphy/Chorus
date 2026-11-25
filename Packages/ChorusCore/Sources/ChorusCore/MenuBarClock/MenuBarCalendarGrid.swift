import Foundation

public struct MenuBarCalendarMonth: Hashable, Sendable {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public func shifted(by months: Int, calendar: Calendar) -> MenuBarCalendarMonth {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let date = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .month, value: months, to: date)
        else {
            return self
        }
        let y = calendar.component(.year, from: shifted)
        let m = calendar.component(.month, from: shifted)
        return MenuBarCalendarMonth(year: y, month: m)
    }
}

public struct MenuBarCalendarDay: Hashable, Sendable {
    public var date: Date
    public var day: Int
    public var isInDisplayedMonth: Bool
    public var isToday: Bool
    public var isWeekend: Bool

    public init(
        date: Date,
        day: Int,
        isInDisplayedMonth: Bool,
        isToday: Bool,
        isWeekend: Bool
    ) {
        self.date = date
        self.day = day
        self.isInDisplayedMonth = isInDisplayedMonth
        self.isToday = isToday
        self.isWeekend = isWeekend
    }
}

public struct MenuBarCalendarWeek: Hashable, Sendable {
    public var weekOfYear: Int
    public var yearForWeekOfYear: Int
    public var days: [MenuBarCalendarDay]

    public init(weekOfYear: Int, yearForWeekOfYear: Int, days: [MenuBarCalendarDay]) {
        self.weekOfYear = weekOfYear
        self.yearForWeekOfYear = yearForWeekOfYear
        self.days = days
    }
}

public enum MenuBarCalendarGrid {
    public static func calendar(
        for rule: MenuBarClockSettings.WeekRule,
        base: Calendar = .autoupdatingCurrent
    ) -> Calendar {
        switch rule {
        case .system:
            return base
        case .iso8601:
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = base.timeZone
            calendar.locale = base.locale
            calendar.firstWeekday = 2
            calendar.minimumDaysInFirstWeek = 4
            return calendar
        }
    }

    /// Always returns 6 rows of 7 days.
    public static func weeks(
        for month: MenuBarCalendarMonth,
        today: Date,
        calendar: Calendar
    ) -> [MenuBarCalendarWeek] {
        var components = DateComponents()
        components.year = month.year
        components.month = month.month
        components.day = 1
        guard let firstOfMonth = calendar.date(from: components) else { return [] }

        let weekdayOfFirst = calendar.component(.weekday, from: firstOfMonth)
        let leading = (weekdayOfFirst - calendar.firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leading, to: firstOfMonth)
        else { return [] }

        let todayStart = calendar.startOfDay(for: today)
        var weeks: [MenuBarCalendarWeek] = []
        for row in 0..<6 {
            var days: [MenuBarCalendarDay] = []
            for col in 0..<7 {
                let offset = row * 7 + col
                guard let date = calendar.date(byAdding: .day, value: offset, to: gridStart)
                else { continue }
                let dayStart = calendar.startOfDay(for: date)
                let day = calendar.component(.day, from: date)
                let inMonth = calendar.component(.month, from: date) == month.month
                    && calendar.component(.year, from: date) == month.year
                let weekday = calendar.component(.weekday, from: date)
                let isWeekend = weekday == 1 || weekday == 7
                days.append(MenuBarCalendarDay(
                    date: dayStart,
                    day: day,
                    isInDisplayedMonth: inMonth,
                    isToday: dayStart == todayStart,
                    isWeekend: isWeekend
                ))
            }
            let anchor = days[0].date
            let weekOfYear = calendar.component(.weekOfYear, from: anchor)
            let yearForWeek = calendar.component(.yearForWeekOfYear, from: anchor)
            weeks.append(MenuBarCalendarWeek(
                weekOfYear: weekOfYear,
                yearForWeekOfYear: yearForWeek,
                days: days
            ))
        }
        return weeks
    }

    public static func weekdaySymbols(calendar: Calendar, locale: Locale) -> [String] {
        var cal = calendar
        cal.locale = locale
        let symbols = cal.veryShortWeekdaySymbols
        guard !symbols.isEmpty else { return [] }
        let first = max(1, min(7, cal.firstWeekday)) - 1
        return Array(symbols[first...]) + Array(symbols[..<first])
    }

    public static func title(for month: MenuBarCalendarMonth, locale: Locale = Locale(identifier: "zh_Hant_TW")) -> String {
        var components = DateComponents()
        components.year = month.year
        components.month = month.month
        components.day = 1
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: components) else {
            return "\(month.year)年\(month.month)月"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "y年M月"
        return formatter.string(from: date)
    }
}
