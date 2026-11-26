import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarClockSettingsCoding")
struct MenuBarClockSettingsCodingTests {
    @Test func defaultsAndMissingKeys() throws {
        let decoded = try JSONDecoder().decode(
            MenuBarClockSettings.self,
            from: Data("{}".utf8)
        )
        #expect(decoded.enabled == true)
        #expect(decoded.style == .preset(.zhStandard))
        #expect(decoded.weekRule == .system)
        #expect(decoded.calendarEventsEnabled == false)
        #expect(decoded.upcomingEventDays == 7)
        #expect(decoded.upcomingEventLimit == 8)
        #expect(decoded.excludedCalendarIDs.isEmpty)
        #expect(decoded.showMonthIcon == true)
        #expect(decoded.monthIconStyle == .calendarPage)
        #expect(decoded == .default)
    }

    @Test func monthIconDefaultsAndRoundTrip() throws {
        let decoded = try JSONDecoder().decode(
            MenuBarClockSettings.self,
            from: Data("{}".utf8)
        )
        #expect(decoded.showMonthIcon == true)
        #expect(decoded.monthIconStyle == .calendarPage)
        for style in MenuBarMonthIconStyle.allCases {
            var settings = MenuBarClockSettings.default
            settings.monthIconStyle = style
            settings.showMonthIcon = false
            let data = try JSONEncoder().encode(settings)
            let roundTrip = try JSONDecoder().decode(MenuBarClockSettings.self, from: data)
            #expect(roundTrip.monthIconStyle == style)
            #expect(roundTrip.showMonthIcon == false)
        }
    }

    @Test func calendarDefaultsClamp() throws {
        let json = """
        {"calendarEventsEnabled":true,"upcomingEventDays":99,"upcomingEventLimit":0,"showNextEventInMenuBar":true,"excludedCalendarIDs":["a"]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: json)
        #expect(decoded.calendarEventsEnabled == true)
        #expect(decoded.upcomingEventDays == 30)
        #expect(decoded.upcomingEventLimit == 1)
        #expect(decoded.excludedCalendarIDs == ["a"])
        let encoded = try JSONEncoder().encode(decoded)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(object?["showNextEventInMenuBar"] == nil)
    }

    @Test func legacyNextEventKeyIgnoredOnDecode() throws {
        let json = """
        {"calendarEventsEnabled":true,"showNextEventInMenuBar":true}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: json)
        #expect(decoded.calendarEventsEnabled == true)
        let encoded = try JSONEncoder().encode(decoded)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(object?["showNextEventInMenuBar"] == nil)
        let text = String(data: encoded, encoding: .utf8) ?? ""
        #expect(!text.contains("showNextEventInMenuBar"))
    }

    @Test func unknownPresetFallsBack() throws {
        let json = """
        {"enabled":true,"style":"preset","preset":"notARealPreset"}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: json)
        #expect(decoded.style == .preset(.zhStandard))
    }

    @Test func roundTripPreservesCustom() throws {
        var settings = MenuBarClockSettings.default
        settings.style = .custom
        settings.customPattern = "y/MM/dd HH:mm"
        settings.weekRule = .iso8601
        settings.enabled = false
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: data)
        #expect(decoded == settings)
    }

    @Test func legacyDecodesSingleLine() throws {
        let json = """
        {"enabled":true,"style":"preset","preset":"zhStandard","customPattern":""}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: json)
        #expect(decoded.layout == .singleLine)
        #expect(decoded.topPattern == "M月d日 EEE")
        #expect(decoded.bottomPattern == "HH:mm")
    }

    @Test func twoLinePatternsRoundTrip() throws {
        var settings = MenuBarClockSettings.default
        settings.layout = .twoLine
        settings.style = .custom
        settings.topPattern = "M月d日"
        settings.bottomPattern = "HH:mm:ss"
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(MenuBarClockSettings.self, from: data)
        #expect(decoded.layout == .twoLine)
        #expect(decoded.topPattern == "M月d日")
        #expect(decoded.bottomPattern == "HH:mm:ss")
        let parts = MenuBarClockFormat.twoLinePatterns(for: decoded)
        #expect(parts.top == "M月d日")
        #expect(parts.bottom == "HH:mm:ss")
    }
}
