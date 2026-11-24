import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorFormatting")
struct SystemMonitorFormattingTests {
    @Test func percentExamples() {
        #expect(SystemMonitorFormatting.percent(-3) == "0%")
        #expect(SystemMonitorFormatting.percent(100.4) == "100%")
        #expect(SystemMonitorFormatting.percent(37.5) == "38%")
        #expect(SystemMonitorFormatting.percent(.nan) == "—")
    }

    @Test func bytesExamples() {
        #expect(SystemMonitorFormatting.bytes(0) == "0 B")
        #expect(SystemMonitorFormatting.bytes(999) == "999 B")
        #expect(SystemMonitorFormatting.bytes(1_234_567) == "1.2 MB")
        #expect(SystemMonitorFormatting.bytes(12_345_678_901) == "12 GB")
        #expect(SystemMonitorFormatting.bytes(999_999) == "1000 KB")
    }

    @Test func rateExamples() {
        #expect(SystemMonitorFormatting.rate(0) == "0 B/s")
        #expect(SystemMonitorFormatting.rate(1_500_000) == "1.5 MB/s")
        #expect(SystemMonitorFormatting.rate(-1) == "—")
    }

    @Test func minutesExamples() {
        #expect(SystemMonitorFormatting.minutes(0) == "0:00")
        #expect(SystemMonitorFormatting.minutes(125) == "2:05")
        #expect(SystemMonitorFormatting.minutes(-1) == "—")
    }
}
