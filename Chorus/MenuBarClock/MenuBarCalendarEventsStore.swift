import ChorusCore
import EventKit
import Foundation

/// Read-only calendar access for the Date & Time feature. Never writes or modifies events.
@MainActor
protocol MenuBarCalendarEventsProviding: AnyObject {
    var requestAccessCallCount: Int { get }
    func accessStatus() -> MenuBarCalendarAccess
    func requestAccessIfNeeded() async -> MenuBarCalendarAccess
    func availableCalendars() -> [MenuBarCalendarSource]
    func upcomingEvents(
        now: Date,
        days: Int,
        limit: Int,
        excludedCalendarIDs: Set<String>
    ) -> [MenuBarUpcomingEvent]
    /// 與 `now` 重疊的行程。未授權或選定行事曆都找不到時回空陣列，不把 nil 當成全部行事曆。
    func ongoingEvents(now: Date, calendarIDs: Set<String>) -> [MenuBarUpcomingEvent]
}

@MainActor
final class EventKitMenuBarCalendarEventsStore: MenuBarCalendarEventsProviding {
    private let store = EKEventStore()
    private(set) var requestAccessCallCount = 0

    func accessStatus() -> MenuBarCalendarAccess {
        Self.map(EKEventStore.authorizationStatus(for: .event))
    }

    func requestAccessIfNeeded() async -> MenuBarCalendarAccess {
        let current = accessStatus()
        guard current == .notDetermined else { return current }
        requestAccessCallCount += 1
        do {
            if #available(macOS 14.0, *) {
                _ = try await store.requestFullAccessToEvents()
            } else {
                _ = try await store.requestAccess(to: .event)
            }
        } catch {
            // Denied / failure — surface via status; never crash the clock.
        }
        return accessStatus()
    }

    func availableCalendars() -> [MenuBarCalendarSource] {
        guard accessStatus() == .authorized else { return [] }
        return store.calendars(for: .event).map { calendar in
            let label = MenuBarUpcomingList.calendarLabel(
                title: calendar.title,
                sourceTitle: calendar.source.title,
                isBirthday: calendar.type == .birthday
            )
            return MenuBarCalendarSource(
                identifier: calendar.calendarIdentifier,
                title: label.isEmpty ? calendar.title : label
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func upcomingEvents(
        now: Date,
        days: Int,
        limit: Int,
        excludedCalendarIDs: Set<String>
    ) -> [MenuBarUpcomingEvent] {
        guard accessStatus() == .authorized else { return [] }
        let horizon = MenuBarClockSettings.clampDays(days)
        let cap = MenuBarClockSettings.clampLimit(limit)
        let fetchCap = min(60, max(cap * 3, cap))
        let end = Calendar.current.date(byAdding: .day, value: horizon, to: now) ?? now
        let calendars = store.calendars(for: .event).filter {
            !excludedCalendarIDs.contains($0.calendarIdentifier)
        }
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: calendars)
        let events = store.events(matching: predicate)
            .filter { $0.startDate >= now || $0.isAllDay }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                return (lhs.title ?? "") < (rhs.title ?? "")
            }
            .prefix(fetchCap)
        return events.map(Self.makeEvent(from:))
    }

    func ongoingEvents(now: Date, calendarIDs: Set<String>) -> [MenuBarUpcomingEvent] {
        guard accessStatus() == .authorized else { return [] }
        guard !calendarIDs.isEmpty else { return [] }
        let calendars = store.calendars(for: .event).filter {
            calendarIDs.contains($0.calendarIdentifier)
        }
        // `predicateForEvents` 的 calendars 傳 nil 代表全部行事曆。
        guard !calendars.isEmpty else { return [] }
        let end = now.addingTimeInterval(1)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: calendars)
        return store.events(matching: predicate).map { event in
            var mapped = Self.makeEvent(from: event)
            let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
            let recurringDate: Date? =
                (event.hasRecurrenceRules || event.isDetached) ? event.occurrenceDate : nil
            mapped.id = Self.occurrenceKey(identifier: identifier, recurringDate: recurringDate)
            return mapped
        }
    }

    /// 非重複行程只用識別碼；重複行程加上該次的 `occurrenceDate`。
    static func occurrenceKey(identifier: String, recurringDate: Date?) -> String {
        guard let recurringDate else { return identifier }
        return "\(identifier)|\(recurringDate.timeIntervalSince1970)"
    }

    static func makeEvent(from event: EKEvent) -> MenuBarUpcomingEvent {
        let calendar = event.calendar
        // `EKCalendar.source` / `.type` are IUOs that can trap when access is
        // denied or the calendar was never saved into a store.
        let sourceTitle = (calendar?.value(forKey: "source") as? EKSource)?.title
        let isBirthday: Bool = {
            guard let calendar else { return false }
            if let raw = calendar.value(forKey: "type") as? Int {
                return EKCalendarType(rawValue: raw) == .birthday
            }
            if let number = calendar.value(forKey: "type") as? NSNumber {
                return EKCalendarType(rawValue: number.intValue) == .birthday
            }
            return false
        }()
        return MenuBarUpcomingEvent(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? String(localized: "（無標題）"),
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            calendarTitle: calendar?.title ?? "",
            calendarIdentifier: calendar?.calendarIdentifier ?? "",
            calendarSourceTitle: sourceTitle,
            isBirthdayCalendar: isBirthday
        )
    }

    private static func map(_ status: EKAuthorizationStatus) -> MenuBarCalendarAccess {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied, .writeOnly:
            return .denied
        case .fullAccess:
            return .authorized
        @unknown default:
            // Includes legacy `.authorized` when the compiler still emits it.
            return .authorized
        }
    }
}

@MainActor
final class FakeMenuBarCalendarEventsStore: MenuBarCalendarEventsProviding {
    var status: MenuBarCalendarAccess = .notDetermined
    var calendars: [MenuBarCalendarSource] = []
    var events: [MenuBarUpcomingEvent] = []
    private(set) var requestAccessCallCount = 0
    private(set) var ongoingEventsCallCount = 0
    /// When true, `requestAccessIfNeeded` flips status to `authorizedAfterRequest`.
    var authorizeOnRequest = false
    var authorizedAfterRequest: MenuBarCalendarAccess = .authorized

    func accessStatus() -> MenuBarCalendarAccess { status }

    func requestAccessIfNeeded() async -> MenuBarCalendarAccess {
        guard status == .notDetermined else { return status }
        requestAccessCallCount += 1
        if authorizeOnRequest {
            status = authorizedAfterRequest
        }
        return status
    }

    func availableCalendars() -> [MenuBarCalendarSource] {
        guard status == .authorized else { return [] }
        return calendars
    }

    func upcomingEvents(
        now: Date,
        days: Int,
        limit: Int,
        excludedCalendarIDs: Set<String>
    ) -> [MenuBarUpcomingEvent] {
        guard status == .authorized else { return [] }
        let end = Calendar.current.date(
            byAdding: .day,
            value: MenuBarClockSettings.clampDays(days),
            to: now
        ) ?? now
        let cap = MenuBarClockSettings.clampLimit(limit)
        let fetchCap = min(60, max(cap * 3, cap))
        // No dedupe here — MenuBarUpcomingList.build is the shared path.
        return Array(
            events
                .filter { !excludedCalendarIDs.contains($0.calendarIdentifier) }
                .filter { ($0.start >= now || $0.isAllDay) && $0.start <= end }
                .sorted { $0.start < $1.start }
                .prefix(fetchCap)
        )
    }

    func ongoingEvents(now: Date, calendarIDs: Set<String>) -> [MenuBarUpcomingEvent] {
        ongoingEventsCallCount += 1
        guard status == .authorized else { return [] }
        guard !calendarIDs.isEmpty else { return [] }
        return events.filter { calendarIDs.contains($0.calendarIdentifier) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
