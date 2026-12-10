import Foundation

/// Merged 溫度 row (熱狀態 + SMC sensors／fans): collapsed summary and expanded detail lines.
public enum SystemMonitorThermalPanel {
    /// Existing SMC row rule: first three readings (session sorts hottest first).
    public static let maxSensorRows = 3
    /// U+0020 U+00B7 U+0020, same bytes as the approved preview.
    public static let separator = " \u{00B7} "
    public static var unavailableNote: String { String(localized: "此 Mac 無法讀取，已停用") }

    public enum Line: Sendable, Equatable {
        case pressure(String)
        case row(title: String, value: String)
        case fan(number: Int, value: String)
        case note(String)
    }

    /// Hottest finite reading, nil when none.
    public static func hottestCelsius(_ reading: SMCReading?) -> Double? {
        reading?.temperatures.map(\.celsius).filter(\.isFinite).max()
    }

    public static func temperatureText(_ celsius: Double, locale: Locale = .current) -> String {
        guard celsius.isFinite else { return "—" }
        let style = Measurement<UnitTemperature>.FormatStyle(
            width: .abbreviated,
            locale: locale,
            usage: .weather,
            numberFormatStyle: .number.precision(.fractionLength(0))
        )
        return style.format(Measurement(value: celsius, unit: .celsius))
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
        let temp = temperatureText(hottest)
        return thermalText + separator + String(localized: "最高 \(temp)")
    }

    /// Expanded detail, in this order: 熱狀態, sensors, 最高, fans.
    public static func detailLines(
        thermalText: String,
        smcEnabled: Bool,
        smcUnavailable: Bool,
        reading: SMCReading?
    ) -> [Line] {
        var lines: [Line] = [.pressure(thermalText)]
        guard smcEnabled else { return lines }
        if smcUnavailable {
            lines.append(.note(unavailableNote))
            return lines
        }
        let temps = reading?.temperatures.filter { $0.celsius.isFinite } ?? []
        if temps.isEmpty {
            lines.append(.row(title: String(localized: "溫度"), value: "—"))
        } else {
            for temp in temps.prefix(maxSensorRows) {
                lines.append(.row(title: temp.key, value: temperatureText(temp.celsius)))
            }
            if let hottest = hottestCelsius(reading) {
                lines.append(.row(title: String(localized: "最高"), value: temperatureText(hottest)))
            }
        }
        for fan in reading?.fans ?? [] {
            // Display numbers are 1-based; SMCFan.index is 0-based.
            lines.append(.fan(number: fan.index + 1, value: rpmText(fan.rpm)))
        }
        return lines
    }
}
