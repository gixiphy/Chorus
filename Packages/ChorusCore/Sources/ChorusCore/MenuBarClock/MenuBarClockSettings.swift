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
        weekRule: .system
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
        weekRule: WeekRule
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
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, style, showYear, showDate, showWeekday, showSeconds
        case use24Hour, language, customPattern, weekRule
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
