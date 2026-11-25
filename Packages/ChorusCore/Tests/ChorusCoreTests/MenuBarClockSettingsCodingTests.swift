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
        #expect(decoded == .default)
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
}
