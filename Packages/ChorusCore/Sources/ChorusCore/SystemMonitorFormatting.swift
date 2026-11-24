import Foundation

public enum SystemMonitorFormatting {
    public static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let clamped = min(100, max(0, value))
        return "\(Int(clamped.rounded()))%"
    }

    public static func bytes(_ value: UInt64) -> String {
        if value < 1000 {
            return "\(value) B"
        }
        let units = ["KB", "MB", "GB", "TB"]
        var scaled = Double(value)
        var unitIndex = -1
        while scaled >= 1000, unitIndex < units.count - 1 {
            scaled /= 1000
            unitIndex += 1
        }
        let unit = units[unitIndex]
        if scaled < 10 {
            let rounded = (scaled * 10).rounded() / 10
            if rounded >= 1000, unitIndex < units.count - 1 {
                // Accept "1000 KB" without promoting unit (plan example).
                return String(format: "%.0f %@", rounded, unit)
            }
            return String(format: "%.1f %@", rounded, unit)
        }
        return String(format: "%.0f %@", scaled.rounded(), unit)
    }

    public static func rate(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        return bytes(UInt64(value.rounded())) + "/s"
    }

    public static func minutes(_ value: Int) -> String {
        guard value >= 0 else { return "—" }
        let hours = value / 60
        let mins = value % 60
        return "\(hours):\(String(format: "%02d", mins))"
    }
}
