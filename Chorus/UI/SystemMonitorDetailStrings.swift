import ChorusCore
import Foundation

/// Temporary bilingual copy for monitor detail fields (zh-Hant / en).
/// Render with `Text(verbatim:)` so Xcode does not scrape keys into Localizable.xcstrings.
/// A02 replaces lookups here after the string catalog is filled.
enum SystemMonitorDetailStrings {
    private static var usesEnglish: Bool {
        Locale.preferredLanguages.first?
            .lowercased()
            .hasPrefix("en") == true
    }

    static func coreKindLabel(_ kind: CoreKind) -> String {
        switch kind {
        case .efficiency: return usesEnglish ? "Efficiency cores" : "效率核"
        case .performance: return usesEnglish ? "Performance cores" : "效能核"
        case .super: return usesEnglish ? "Super cores" : "超級核心"
        case .unknown: return usesEnglish ? "Unknown core type" : "未知類型"
        }
    }

    static func coreAccessibility(kind: CoreKind, number: Int, usage: String) -> String {
        let kindText = coreKindLabel(kind)
        if usesEnglish {
            return "\(kindText), core \(number), \(usage)"
        }
        return "\(kindText)，核心 \(number)，\(usage)"
    }

    static var loadAverage: String { usesEnglish ? "Load average" : "平均負載" }
    static var threads: String { usesEnglish ? "Threads" : "執行緒" }

    static var historyRecent: String { usesEnglish ? "5 min" : "5 分鐘" }
    static var historyDay: String { usesEnglish ? "24 hr" : "24 小時" }
    static var historyNow: String { usesEnglish ? "Now" : "現在" }

    static func historyStats(min: String, avg: String, max: String) -> String {
        if usesEnglish {
            return "Min \(min) · Avg \(avg) · Max \(max)"
        }
        return "最低 \(min) · 平均 \(avg) · 最高 \(max)"
    }

    static var warmingUp: String { usesEnglish ? "Waiting for sample" : "等待取樣" }
    static var unavailable: String { usesEnglish ? "Unavailable" : "無法讀取" }
    static var unknown: String { usesEnglish ? "Unknown" : "未知" }

    static func percentOrDash(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return SystemMonitorFormatting.percent(value)
    }

    static func loadAverageText(_ average: CPULoadAverage?) -> String {
        guard let average else { return warmingUp }
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 2
        formatter.numberStyle = .decimal
        func format(_ value: Double) -> String {
            formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        }
        return "\(format(average.one)) · \(format(average.five)) · \(format(average.fifteen))"
    }
}
