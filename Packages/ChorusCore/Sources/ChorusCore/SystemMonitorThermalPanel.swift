import Foundation

/// Merged 溫度 row (熱狀態 + SMC sensors／fans): collapsed summary and expanded detail lines.
public enum SystemMonitorThermalPanel {
    /// Existing SMC row rule: first three readings (session sorts hottest first).
    public static let maxSensorRows = 3
    /// U+0020 U+00B7 U+0020, same bytes as the approved preview.
    public static let separator = " \u{00B7} "
    public static let unavailableNote = "此 Mac 無法讀取，已停用"

    public enum Line: Sendable, Equatable {
        case row(title: String, value: String)
        case note(String)
    }

    /// Hottest finite reading, nil when none.
    public static func hottestCelsius(_ reading: SMCReading?) -> Double? {
        reading?.temperatures.map(\.celsius).filter(\.isFinite).max()
    }

    public static func celsiusText(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return "\(Int(value.rounded()))°C"
    }

    public static func rpmText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int(value.rounded())) rpm"
    }

    /// 「正常 · 最高 49°C」. Falls back to the plain 熱狀態 text when SMC is off,
    /// unavailable, or has no temperature yet. It never makes up a number.
    public static func headline(
        thermalText: String,
        smcEnabled: Bool,
        smcUnavailable: Bool,
        reading: SMCReading?
    ) -> String {
        guard smcEnabled, !smcUnavailable, let hottest = hottestCelsius(reading) else {
            return thermalText
        }
        return thermalText + separator + "最高 " + celsiusText(hottest)
    }

    /// Expanded detail, in this order: 熱狀態, sensors, 最高, fans.
    public static func detailLines(
        thermalText: String,
        smcEnabled: Bool,
        smcUnavailable: Bool,
        reading: SMCReading?
    ) -> [Line] {
        var lines: [Line] = [.row(title: "熱狀態", value: thermalText)]
        guard smcEnabled else { return lines }
        if smcUnavailable {
            lines.append(.note(unavailableNote))
            return lines
        }
        let temps = reading?.temperatures ?? []
        if temps.isEmpty {
            lines.append(.row(title: "溫度", value: "—"))
        } else {
            for temp in temps.prefix(maxSensorRows) {
                lines.append(.row(title: temp.key, value: celsiusText(temp.celsius)))
            }
            if let hottest = hottestCelsius(reading) {
                lines.append(.row(title: "最高", value: celsiusText(hottest)))
            }
        }
        let fans = reading?.fans ?? []
        if fans.isEmpty {
            lines.append(.row(title: "風扇", value: "—"))
        } else {
            for fan in fans {
                // UI is 1-based; SMCFan.index stays 0-based for SMC keys.
                lines.append(.row(title: "風扇 \(fan.index + 1)", value: rpmText(fan.rpm)))
            }
        }
        return lines
    }
}
