import Testing
@testable import ChorusCore

@Suite("AppVersionDisplay")
struct AppVersionDisplayTests {
    @Test("V-1 tag nil empty whitespace and test tag")
    func v1VersionDisplay() {
        #expect(AppVersionDisplay.string(short: "1.16.1", build: "170", tag: nil) == "1.16.1 (build 170)")
        #expect(AppVersionDisplay.string(short: "1.16.1", build: "170", tag: "") == "1.16.1 (build 170)")
        #expect(AppVersionDisplay.string(short: "1.16.1", build: "170", tag: "  ") == "1.16.1 (build 170)")
        #expect(
            AppVersionDisplay.string(short: "1.16.1", build: "170", tag: "stats-color-t1")
                == "1.16.1 (build 170) · 測試版 stats-color-t1"
        )
    }
}
