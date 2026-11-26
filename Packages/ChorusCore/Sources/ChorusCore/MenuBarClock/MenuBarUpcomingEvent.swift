import Foundation

/// Read-only upcoming calendar item for the Date & Time popover / optional menu-bar hint.
public struct MenuBarUpcomingEvent: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarTitle: String
    public var calendarIdentifier: String

    public init(
        id: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        calendarTitle: String,
        calendarIdentifier: String
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
        self.calendarIdentifier = calendarIdentifier
    }
}

public enum MenuBarCalendarAccess: Sendable, Equatable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

public struct MenuBarCalendarSource: Sendable, Equatable, Identifiable {
    public var id: String { identifier }
    public var identifier: String
    public var title: String

    public init(identifier: String, title: String) {
        self.identifier = identifier
        self.title = title
    }
}
