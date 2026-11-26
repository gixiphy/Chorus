import Foundation

public struct MenuBarClockSettings: Codable, Sendable, Equatable {
    public enum Style: Codable, Sendable, Equatable, Hashable {
        case preset(Preset)
        case components
        case custom
    }

    public enum Preset: String, Codable, Sendable, Equatable, CaseIterable {
        case zhStandard
        case zhFull
        case zhCompact
        case iso
        case enShort
        case timeOnly24
    }

    public enum Language: String, Codable, Sendable, Equatable {
        case chinese
        case english
        case system
    }

    public enum WeekRule: String, Codable, Sendable, Equatable {
        case system
        case iso8601
    }

    public enum Layout: String, Codable, Sendable, Equatable {
        case singleLine
        case twoLine
    }

    public var enabled: Bool
    public var style: Style
    public var showYear: Bool
    public var showDate: Bool
    public var showWeekday: Bool
    public var showSeconds: Bool
    public var use24Hour: Bool
    public var language: Language
    public var customPattern: String
    public var weekRule: WeekRule
    public var layout: Layout
    public var topPattern: String
    public var bottomPattern: String
    /// Opt-in EventKit upcoming-events (default off; never request access until on).
    public var calendarEventsEnabled: Bool
    /// Inclusive horizon in days from now for the upcoming list (default 7).
    public var upcomingEventDays: Int
    /// Max upcoming events shown in the popover (default 8).
    public var upcomingEventLimit: Int
    /// EventKit calendar identifiers the user excluded on the Date & Time page.
    public var excludedCalendarIDs: [String]
    /// Show a month glyph to the left of the menu-bar date (default on).
    public var showMonthIcon: Bool
    /// Glyph style when `showMonthIcon` is on.
    public var monthIconStyle: MenuBarMonthIconStyle

    public static let `default` = MenuBarClockSettings(
        enabled: true,
        style: .preset(.zhStandard),
        showYear: false,
        showDate: true,
        showWeekday: true,
        showSeconds: false,
        use24Hour: true,
        language: .chinese,
        customPattern: "",
        weekRule: .system,
        layout: .singleLine,
        topPattern: "M月d日 EEE",
        bottomPattern: "HH:mm",
        calendarEventsEnabled: false,
        upcomingEventDays: 7,
        upcomingEventLimit: 8,
        excludedCalendarIDs: [],
        showMonthIcon: true,
        monthIconStyle: .calendarPage
    )

    public init(
        enabled: Bool,
        style: Style,
        showYear: Bool,
        showDate: Bool,
        showWeekday: Bool,
        showSeconds: Bool,
        use24Hour: Bool,
        language: Language,
        customPattern: String,
        weekRule: WeekRule,
        layout: Layout = .singleLine,
        topPattern: String = "M月d日 EEE",
        bottomPattern: String = "HH:mm",
        calendarEventsEnabled: Bool = false,
        upcomingEventDays: Int = 7,
        upcomingEventLimit: Int = 8,
        excludedCalendarIDs: [String] = [],
        showMonthIcon: Bool = true,
        monthIconStyle: MenuBarMonthIconStyle = .calendarPage
    ) {
        self.enabled = enabled
        self.style = style
        self.showYear = showYear
        self.showDate = showDate
        self.showWeekday = showWeekday
        self.showSeconds = showSeconds
        self.use24Hour = use24Hour
        self.language = language
        self.customPattern = customPattern
        self.weekRule = weekRule
        self.layout = layout
        self.topPattern = topPattern
        self.bottomPattern = bottomPattern
        self.calendarEventsEnabled = calendarEventsEnabled
        self.upcomingEventDays = Self.clampDays(upcomingEventDays)
        self.upcomingEventLimit = Self.clampLimit(upcomingEventLimit)
        self.excludedCalendarIDs = excludedCalendarIDs
        self.showMonthIcon = showMonthIcon
        self.monthIconStyle = monthIconStyle
    }

    public static func clampDays(_ value: Int) -> Int {
        min(30, max(1, value))
    }

    public static func clampLimit(_ value: Int) -> Int {
        min(20, max(1, value))
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, style, showYear, showDate, showWeekday, showSeconds
        case use24Hour, language, customPattern, weekRule
        case layout, topPattern, bottomPattern
        case calendarEventsEnabled, upcomingEventDays, upcomingEventLimit
        case excludedCalendarIDs
        case showMonthIcon, monthIconStyle
        case preset
    }

    private enum StyleKind: String, Codable {
        case preset, components, custom
    }

    public init(from decoder: Decoder) throws {
        let defaults = MenuBarClockSettings.default
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        showYear = try container.decodeIfPresent(Bool.self, forKey: .showYear) ?? defaults.showYear
        showDate = try container.decodeIfPresent(Bool.self, forKey: .showDate) ?? defaults.showDate
        showWeekday = try container.decodeIfPresent(Bool.self, forKey: .showWeekday) ?? defaults.showWeekday
        showSeconds = try container.decodeIfPresent(Bool.self, forKey: .showSeconds) ?? defaults.showSeconds
        use24Hour = try container.decodeIfPresent(Bool.self, forKey: .use24Hour) ?? defaults.use24Hour
        language = try container.decodeIfPresent(Language.self, forKey: .language) ?? defaults.language
        customPattern = try container.decodeIfPresent(String.self, forKey: .customPattern) ?? defaults.customPattern
        weekRule = try container.decodeIfPresent(WeekRule.self, forKey: .weekRule) ?? defaults.weekRule
        layout = try container.decodeIfPresent(Layout.self, forKey: .layout) ?? .singleLine
        topPattern = try container.decodeIfPresent(String.self, forKey: .topPattern) ?? defaults.topPattern
        bottomPattern = try container.decodeIfPresent(String.self, forKey: .bottomPattern)
            ?? defaults.bottomPattern
        calendarEventsEnabled = try container.decodeIfPresent(Bool.self, forKey: .calendarEventsEnabled)
            ?? defaults.calendarEventsEnabled
        upcomingEventDays = Self.clampDays(
            try container.decodeIfPresent(Int.self, forKey: .upcomingEventDays)
                ?? defaults.upcomingEventDays
        )
        upcomingEventLimit = Self.clampLimit(
            try container.decodeIfPresent(Int.self, forKey: .upcomingEventLimit)
                ?? defaults.upcomingEventLimit
        )
        // Legacy key showNextEventInMenuBar is intentionally ignored (feature removed).
        excludedCalendarIDs = try container.decodeIfPresent([String].self, forKey: .excludedCalendarIDs)
            ?? defaults.excludedCalendarIDs
        showMonthIcon = try container.decodeIfPresent(Bool.self, forKey: .showMonthIcon)
            ?? defaults.showMonthIcon
        monthIconStyle = try container.decodeIfPresent(MenuBarMonthIconStyle.self, forKey: .monthIconStyle)
            ?? defaults.monthIconStyle

        if let kind = try container.decodeIfPresent(StyleKind.self, forKey: .style) {
            switch kind {
            case .components:
                style = .components
            case .custom:
                style = .custom
            case .preset:
                if let raw = try container.decodeIfPresent(String.self, forKey: .preset),
                   let preset = Preset(rawValue: raw) {
                    style = .preset(preset)
                } else {
                    style = defaults.style
                }
            }
        } else if let raw = try container.decodeIfPresent(String.self, forKey: .preset),
                  let preset = Preset(rawValue: raw) {
            style = .preset(preset)
        } else {
            style = defaults.style
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(showYear, forKey: .showYear)
        try container.encode(showDate, forKey: .showDate)
        try container.encode(showWeekday, forKey: .showWeekday)
        try container.encode(showSeconds, forKey: .showSeconds)
        try container.encode(use24Hour, forKey: .use24Hour)
        try container.encode(language, forKey: .language)
        try container.encode(customPattern, forKey: .customPattern)
        try container.encode(weekRule, forKey: .weekRule)
        try container.encode(layout, forKey: .layout)
        try container.encode(topPattern, forKey: .topPattern)
        try container.encode(bottomPattern, forKey: .bottomPattern)
        try container.encode(calendarEventsEnabled, forKey: .calendarEventsEnabled)
        try container.encode(upcomingEventDays, forKey: .upcomingEventDays)
        try container.encode(upcomingEventLimit, forKey: .upcomingEventLimit)
        try container.encode(excludedCalendarIDs, forKey: .excludedCalendarIDs)
        try container.encode(showMonthIcon, forKey: .showMonthIcon)
        try container.encode(monthIconStyle, forKey: .monthIconStyle)
        switch style {
        case .preset(let preset):
            try container.encode(StyleKind.preset, forKey: .style)
            try container.encode(preset.rawValue, forKey: .preset)
        case .components:
            try container.encode(StyleKind.components, forKey: .style)
        case .custom:
            try container.encode(StyleKind.custom, forKey: .style)
        }
    }
}
