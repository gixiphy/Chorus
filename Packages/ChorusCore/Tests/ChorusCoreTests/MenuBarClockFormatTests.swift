import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarClockFormat")
struct MenuBarClockFormatTests {
    private let taipei = TimeZone(identifier: "Asia/Taipei")!
    private let sample = Date(timeIntervalSince1970: 1_795_586_709) // 2026-11-25 14:05:09 +0800

    private func settings(
        style: MenuBarClockSettings.Style,
        language: MenuBarClockSettings.Language = .chinese,
        showYear: Bool = false,
        showDate: Bool = true,
        showWeekday: Bool = true,
        showSeconds: Bool = false,
        use24Hour: Bool = true,
        customPattern: String = ""
    ) -> MenuBarClockSettings {
        MenuBarClockSettings(
            enabled: true,
            style: style,
            showYear: showYear,
            showDate: showDate,
            showWeekday: showWeekday,
            showSeconds: showSeconds,
            use24Hour: use24Hour,
            language: language,
            customPattern: customPattern,
            weekRule: .system
        )
    }

    @Test(arguments: [
        (MenuBarClockSettings.Preset.zhStandard, "11月25日 週三 14:05"),
        (.zhFull, "2026年11月25日 星期三 14:05:09"),
        (.zhCompact, "11/25（三）下午2:05"),
        (.iso, "2026-11-25 14:05:09"),
        (.enShort, "Wed Nov 25 2:05 PM"),
        (.timeOnly24, "14:05"),
    ] as [(MenuBarClockSettings.Preset, String)])
    func presetsRenderExactStrings(preset: MenuBarClockSettings.Preset, expected: String) {
        let text = MenuBarClockFormat.render(
            sample,
            settings: settings(style: .preset(preset)),
            timeZone: taipei
        )
        #expect(text == expected)
    }

    @Test func componentsBuilderOrderAndSeparators() {
        let withYear = MenuBarClockFormat.render(
            sample,
            settings: settings(
                style: .components,
                language: .chinese,
                showYear: true,
                showDate: true,
                showWeekday: true,
                showSeconds: true,
                use24Hour: false
            ),
            timeZone: taipei
        )
        #expect(withYear == "2026年 11月25日 週三 下午2:05:09")

        let english = MenuBarClockFormat.render(
            sample,
            settings: settings(
                style: .components,
                language: .english,
                showYear: true,
                showDate: true,
                showWeekday: true,
                showSeconds: false,
                use24Hour: false
            ),
            timeZone: taipei
        )
        #expect(english == "2026 Nov 25 Wed 2:05 PM")
    }

    @Test func customPatternEmptyFallsBackToDefault() {
        let text = MenuBarClockFormat.render(
            sample,
            settings: settings(style: .custom, customPattern: "   "),
            timeZone: taipei
        )
        #expect(text == "11月25日 週三 14:05")
        #expect(MenuBarClockFormat.customPatternProducesEmptyOutput(
            settings: settings(style: .custom, customPattern: ""),
            date: sample,
            timeZone: taipei
        ))
    }

    @Test func customPatternIsTruncatedTo64() {
        let long = String(repeating: "y", count: 80)
        let sanitized = MenuBarClockFormat.sanitizeCustomPattern(long)
        #expect(sanitized.count == 64)
        let withNewline = MenuBarClockFormat.sanitizeCustomPattern("y\nMM\rdd")
        #expect(withNewline == "yMMdd")
    }

    @Test func quotedLiteralPreserved() {
        let text = MenuBarClockFormat.render(
            sample,
            settings: settings(style: .custom, language: .english, customPattern: "'Hi' HH:mm"),
            timeZone: taipei
        )
        #expect(text == "Hi 14:05")
    }

    @Test func nextRefreshAlignsToSecondOrMinute() {
        let withSeconds = Date(timeIntervalSince1970: 1_795_586_709.4) // 14:05:09.4
        let nextSecond = MenuBarClockFormat.nextRefresh(
            after: withSeconds,
            settings: settings(style: .preset(.zhFull))
        )
        #expect(nextSecond.timeIntervalSince1970 == 1_795_586_710)

        let nextMinute = MenuBarClockFormat.nextRefresh(
            after: withSeconds,
            settings: settings(style: .preset(.zhStandard))
        )
        #expect(nextMinute.timeIntervalSince1970 == 1_795_586_760) // 14:06:00
    }

    @Test func twoLineBottomSecondsDrivesDisplaysSeconds() {
        var twoLine = MenuBarClockSettings.default
        twoLine.layout = .twoLine
        twoLine.style = .custom
        twoLine.customPattern = "HH:mm" // single-line pattern without seconds
        twoLine.topPattern = "M月d日"
        twoLine.bottomPattern = "HH:mm:ss"
        #expect(MenuBarClockFormat.displaysSeconds(twoLine))
        let next = MenuBarClockFormat.nextRefresh(after: sample, settings: twoLine)
        #expect(next.timeIntervalSince(sample) <= 1.0 + 0.01)

        twoLine.bottomPattern = "HH:mm"
        #expect(!MenuBarClockFormat.displaysSeconds(twoLine))
    }
}
