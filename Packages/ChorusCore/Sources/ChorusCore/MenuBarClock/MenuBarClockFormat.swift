import Foundation

public enum MenuBarClockFormat {
    public static let maxCustomPatternLength = 64

    public static func sanitizeCustomPattern(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        if stripped.count <= maxCustomPatternLength { return stripped }
        return String(stripped.prefix(maxCustomPatternLength))
    }

    public static func pattern(for settings: MenuBarClockSettings) -> (pattern: String, locale: Locale) {
        switch settings.style {
        case .preset(let preset):
            return (
                presetPattern(preset),
                resolvedLocale(for: presetLanguage(preset, fallback: settings.language))
            )
        case .custom:
            let custom = sanitizeCustomPattern(settings.customPattern)
            if custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return pattern(for: .default)
            }
            return (custom, resolvedLocale(for: settings.language))
        case .components:
            if settings.language == .system {
                let template = componentsTemplate(settings)
                let format = DateFormatter.dateFormat(
                    fromTemplate: template,
                    options: 0,
                    locale: Locale.autoupdatingCurrent
                ) ?? template
                return (format, Locale.autoupdatingCurrent)
            }
            return (componentsPattern(settings), resolvedLocale(for: settings.language))
        }
    }

    public static func render(
        _ date: Date,
        settings: MenuBarClockSettings,
        timeZone: TimeZone = .current
    ) -> String {
        let (pattern, locale) = pattern(for: settings)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        let text = formatter.string(from: date)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return render(date, settings: .default, timeZone: timeZone)
        }
        return text
    }

    /// Empty custom pattern / blank output → menu bar uses default; settings may show a hint.
    public static func customPatternProducesEmptyOutput(
        settings: MenuBarClockSettings,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> Bool {
        guard case .custom = settings.style else { return false }
        let custom = sanitizeCustomPattern(settings.customPattern)
        if custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        let formatter = DateFormatter()
        formatter.locale = resolvedLocale(for: settings.language)
        formatter.timeZone = timeZone
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = custom
        return formatter.string(from: date)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    public static func nextRefresh(after date: Date, settings: MenuBarClockSettings) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let showsSeconds = displaysSeconds(settings)
        if showsSeconds {
            let nextSecond = floor(date.timeIntervalSince1970) + 1
            return Date(timeIntervalSince1970: nextSecond)
        }
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: date
        )
        components.second = 0
        components.nanosecond = 0
        guard let floored = calendar.date(from: components),
              let next = calendar.date(byAdding: .minute, value: 1, to: floored)
        else {
            return date.addingTimeInterval(60)
        }
        return next
    }

    public static func displaysSeconds(_ settings: MenuBarClockSettings) -> Bool {
        switch settings.style {
        case .preset(let preset):
            switch preset {
            case .zhFull, .iso: return true
            case .zhStandard, .zhCompact, .enShort, .timeOnly24: return false
            }
        case .components:
            return settings.showSeconds
        case .custom:
            let pattern = sanitizeCustomPattern(settings.customPattern)
            return patternContainsUnquoted(pattern, needle: "s")
        }
    }

    // MARK: - Patterns

    private static func presetPattern(_ preset: MenuBarClockSettings.Preset) -> String {
        switch preset {
        case .zhStandard: return "M月d日 EEE HH:mm"
        case .zhFull: return "y年M月d日 EEEE HH:mm:ss"
        case .zhCompact: return "M/d（EEEEE）ah:mm"
        case .iso: return "yyyy-MM-dd HH:mm:ss"
        case .enShort: return "EEE MMM d h:mm a"
        case .timeOnly24: return "HH:mm"
        }
    }

    private static func presetLanguage(
        _ preset: MenuBarClockSettings.Preset,
        fallback: MenuBarClockSettings.Language
    ) -> MenuBarClockSettings.Language {
        switch preset {
        case .zhStandard, .zhFull, .zhCompact: return .chinese
        case .enShort: return .english
        case .iso, .timeOnly24: return fallback == .system ? .english : fallback
        }
    }

    private static func componentsPattern(_ settings: MenuBarClockSettings) -> String {
        var parts: [String] = []
        let chinese = settings.language == .chinese
        if settings.showYear {
            parts.append(chinese ? "y年" : "y")
        }
        if settings.showDate {
            parts.append(chinese ? "M月d日" : "MMM d")
        }
        if settings.showWeekday {
            parts.append(chinese ? "EEE" : "EEE")
        }
        if settings.use24Hour {
            parts.append(settings.showSeconds ? "HH:mm:ss" : "HH:mm")
        } else if chinese {
            parts.append(settings.showSeconds ? "ah:mm:ss" : "ah:mm")
        } else {
            parts.append(settings.showSeconds ? "h:mm:ss a" : "h:mm a")
        }
        if chinese {
            return parts.joined(separator: " ")
        }
        return parts.joined(separator: " ")
    }

    private static func componentsTemplate(_ settings: MenuBarClockSettings) -> String {
        var template = ""
        if settings.showYear { template += "y" }
        if settings.showDate { template += "MMMMd" }
        if settings.showWeekday { template += "EEE" }
        template += settings.use24Hour ? "HHmm" : "hmm"
        if settings.showSeconds { template += "ss" }
        if template.isEmpty { template = "HHmm" }
        return template
    }

    private static func resolvedLocale(for language: MenuBarClockSettings.Language) -> Locale {
        switch language {
        case .chinese: return Locale(identifier: "zh_Hant_TW")
        case .english: return Locale(identifier: "en_US")
        case .system: return Locale.autoupdatingCurrent
        }
    }

    private static func patternContainsUnquoted(_ pattern: String, needle: Character) -> Bool {
        var inQuote = false
        for ch in pattern {
            if ch == "'" {
                inQuote.toggle()
                continue
            }
            if !inQuote, ch == needle { return true }
        }
        return false
    }
}
