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

    /// Per-process memory in binary units (1 GB = 1024³ bytes), matching Activity Monitor:
    /// "412 MB", "1.43 GB", "12 KB".
    public static func memory(_ value: UInt64) -> String {
        let kib = 1024.0
        let bytes = Double(value)
        if bytes < kib { return "\(value) B" }
        if bytes < kib * kib { return String(format: "%.0f KB", bytes / kib) }
        if bytes < kib * kib * kib {
            let mb = bytes / (kib * kib)
            if mb.rounded() < 1024 { return String(format: "%.0f MB", mb.rounded()) }
        }
        let gb = bytes / (kib * kib * kib)
        return gb < 10 ? String(format: "%.2f GB", gb) : String(format: "%.1f GB", gb)
    }

    public static func rate(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        return bytes(UInt64(value.rounded())) + "/s"
    }

    // Speed tiers and two-row layout adapted from exelban/stats
    // (Kit/helpers.swift Units.getReadableTuple, Kit/Widgets/Speed.swift drawTwoRows)
    // https://github.com/exelban/stats @ c5051a9abd6d62ab4ab49a358bbbdb8a44136f38
    // SPDX-License-Identifier: MIT — Copyright (c) 2019 Serhiy Mytrovtsiy
    /// Menu-bar NET rate: B/s, integer KB, one-decimal MB under 100, integer MB at 100+,
    /// one-decimal GB/TB. Rounding that reaches the next tier promotes the unit.
    public static func menuBarRate(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return "—" }
        let value = bytesPerSecond

        if value < 1_000 {
            return String(format: "%.0f B/s", value.rounded())
        }

        let kb = value / 1_000
        let kbRounded = kb.rounded()
        if kbRounded >= 1_000 {
            return formatMenuBarMegabytes(value / 1_000_000)
        }
        if value < 1_000_000 {
            return String(format: "%.0f KB/s", kbRounded)
        }

        return formatMenuBarMegabytes(value / 1_000_000)
    }

    private static func formatMenuBarMegabytes(_ mb: Double) -> String {
        if mb < 100 {
            let rounded = (mb * 10).rounded() / 10
            if rounded >= 100 {
                return String(format: "%.0f MB/s", rounded.rounded())
            }
            if rounded >= 1_000 {
                return formatMenuBarGigabytes(rounded / 1_000)
            }
            return String(format: "%.1f MB/s", rounded)
        }
        if mb < 1_000 {
            let rounded = mb.rounded()
            if rounded >= 1_000 {
                return formatMenuBarGigabytes(rounded / 1_000)
            }
            return String(format: "%.0f MB/s", rounded)
        }
        return formatMenuBarGigabytes(mb / 1_000)
    }

    private static func formatMenuBarGigabytes(_ gb: Double) -> String {
        if gb < 1_000 {
            let rounded = (gb * 10).rounded() / 10
            if rounded >= 1_000 {
                return formatMenuBarTerabytes(rounded / 1_000)
            }
            return String(format: "%.1f GB/s", rounded)
        }
        return formatMenuBarTerabytes(gb / 1_000)
    }

    private static func formatMenuBarTerabytes(_ tb: Double) -> String {
        let clamped = min(999.9, (tb * 10).rounded() / 10)
        return String(format: "%.1f TB/s", clamped)
    }

    public static func minutes(_ value: Int) -> String {
        guard value >= 0 else { return "—" }
        let hours = value / 60
        let mins = value % 60
        return "\(hours):\(String(format: "%02d", mins))"
    }
}
