import Foundation

public struct MenuBarUpcomingDedupeKey: Hashable, Sendable {
    public let foldedTitle: String
    public let dayStart: Date
    public let isAllDay: Bool
    public let startMinute: Int?

    public init(foldedTitle: String, dayStart: Date, isAllDay: Bool, startMinute: Int?) {
        self.foldedTitle = foldedTitle
        self.dayStart = dayStart
        self.isAllDay = isAllDay
        self.startMinute = startMinute
    }

    public static func make(
        from event: MenuBarUpcomingEvent,
        calendar: Calendar
    ) -> MenuBarUpcomingDedupeKey {
        let dayStart = calendar.startOfDay(for: event.start)
        let folded = foldTitle(event.title)
        let startMinute: Int?
        if event.isAllDay {
            startMinute = nil
        } else {
            let components = calendar.dateComponents([.hour, .minute], from: event.start)
            startMinute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        }
        return MenuBarUpcomingDedupeKey(
            foldedTitle: folded,
            dayStart: dayStart,
            isAllDay: event.isAllDay,
            startMinute: startMinute
        )
    }

    public static func foldTitle(_ title: String) -> String {
        title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

public struct MenuBarUpcomingRow: Sendable, Equatable, Identifiable {
    public let id: String
    public let timeText: String
    public let title: String
    public let calendarLabel: String

    public init(id: String, timeText: String, title: String, calendarLabel: String) {
        self.id = id
        self.timeText = timeText
        self.title = title
        self.calendarLabel = calendarLabel
    }
}

public struct MenuBarUpcomingDaySection: Sendable, Equatable, Identifiable {
    public var id: Date { dayStart }
    public let dayStart: Date
    public let header: String
    public let rows: [MenuBarUpcomingRow]

    public init(dayStart: Date, header: String, rows: [MenuBarUpcomingRow]) {
        self.dayStart = dayStart
        self.header = header
        self.rows = rows
    }
}

public enum MenuBarUpcomingList {
    public static func build(
        events: [MenuBarUpcomingEvent],
        now: Date,
        calendar: Calendar,
        limit: Int,
        locale: Locale,
        use24Hour: Bool = true
    ) -> [MenuBarUpcomingDaySection] {
        let cappedLimit = MenuBarClockSettings.clampLimit(limit)
        let deduped = dedupe(events, calendar: calendar)
        let limited = Array(deduped.prefix(cappedLimit))

        var grouped: [Date: [MenuBarUpcomingEvent]] = [:]
        var dayOrder: [Date] = []
        for event in limited {
            let day = calendar.startOfDay(for: event.start)
            if grouped[day] == nil {
                dayOrder.append(day)
            }
            grouped[day, default: []].append(event)
        }

        return dayOrder.compactMap { day -> MenuBarUpcomingDaySection? in
            guard var dayEvents = grouped[day] else { return nil }
            dayEvents.sort { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay && !rhs.isAllDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            let rows = dayEvents.map { event -> MenuBarUpcomingRow in
                MenuBarUpcomingRow(
                    id: event.id,
                    timeText: timeText(for: event, use24Hour: use24Hour, locale: locale),
                    title: event.title,
                    calendarLabel: calendarLabel(
                        title: event.calendarTitle,
                        sourceTitle: event.calendarSourceTitle,
                        isBirthday: event.isBirthdayCalendar
                    )
                )
            }
            return MenuBarUpcomingDaySection(
                dayStart: day,
                header: dayHeader(for: day, now: now, calendar: calendar, locale: locale),
                rows: rows
            )
        }
    }

    public static func calendarLabel(
        title: String,
        sourceTitle: String?,
        isBirthday: Bool
    ) -> String {
        if isBirthday {
            return "生日"
        }
        if !looksLikeEmail(title), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let sourceTitle,
           !looksLikeEmail(sourceTitle),
           !sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    public static func looksLikeEmail(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: { $0.isWhitespace }) else { return false }
        guard let at = trimmed.firstIndex(of: "@") else { return false }
        let local = trimmed[..<at]
        let domain = trimmed[trimmed.index(after: at)...]
        guard !local.isEmpty, !domain.isEmpty else { return false }
        return domain.contains(".")
    }

    private static func dedupe(
        _ events: [MenuBarUpcomingEvent],
        calendar: Calendar
    ) -> [MenuBarUpcomingEvent] {
        var bestByKey: [MenuBarUpcomingDedupeKey: MenuBarUpcomingEvent] = [:]
        var order: [MenuBarUpcomingDedupeKey] = []
        for event in events {
            let key = MenuBarUpcomingDedupeKey.make(from: event, calendar: calendar)
            if let existing = bestByKey[key] {
                if event.isBirthdayCalendar, !existing.isBirthdayCalendar {
                    bestByKey[key] = event
                } else {
                    let existingLabel = calendarLabel(
                        title: existing.calendarTitle,
                        sourceTitle: existing.calendarSourceTitle,
                        isBirthday: existing.isBirthdayCalendar
                    )
                    let newLabel = calendarLabel(
                        title: event.calendarTitle,
                        sourceTitle: event.calendarSourceTitle,
                        isBirthday: event.isBirthdayCalendar
                    )
                    if existingLabel.isEmpty, !newLabel.isEmpty {
                        bestByKey[key] = event
                    }
                }
            } else {
                bestByKey[key] = event
                order.append(key)
            }
        }
        return order.compactMap { bestByKey[$0] }
    }

    private static func timeText(
        for event: MenuBarUpcomingEvent,
        use24Hour: Bool,
        locale: Locale
    ) -> String {
        if event.isAllDay {
            return "整天"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return formatter.string(from: event.start)
    }

    private static func dayHeader(
        for day: Date,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> String {
        let today = calendar.startOfDay(for: now)
        if calendar.isDate(day, inSameDayAs: today) {
            return "今天"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(day, inSameDayAs: tomorrow)
        {
            return "明天"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "M月d日 EEE"
        return formatter.string(from: day)
    }
}
