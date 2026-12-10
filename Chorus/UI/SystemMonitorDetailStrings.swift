import ChorusCore
import Foundation

/// Temporary bilingual copy for monitor detail fields (zh-Hant / en).
/// Render with `Text(verbatim:)` so Xcode does not scrape keys into Localizable.xcstrings.
/// A02 replaces lookups here after the string catalog is filled.
enum SystemMonitorDetailStrings {
    static var usesEnglish: Bool {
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

    static var memoryApp: String { usesEnglish ? "App" : "App" }
    static var memoryWired: String { usesEnglish ? "Wired" : "固定" }
    static var memoryCompressed: String { usesEnglish ? "Compressed" : "已壓縮" }
    static var memoryCached: String { usesEnglish ? "Cached" : "快取" }
    static var memoryCachedReclaimable: String {
        usesEnglish ? "Cached (reclaimable)" : "快取（可回收）"
    }
    static var memorySwap: String { usesEnglish ? "Swap" : "交換空間" }
    static var memoryPressure: String { usesEnglish ? "Memory pressure" : "記憶體壓力" }
    static var memoryTotal: String { usesEnglish ? "Total" : "總容量" }

    static var gpuMemory: String { usesEnglish ? "Shared memory" : "共享記憶體" }
    static var gpuRenderer: String { usesEnglish ? "Renderer" : "渲染器" }
    static var gpuTiler: String { usesEnglish ? "Tiler" : "圖塊處理" }

    static var networkDownload: String { usesEnglish ? "Download" : "下行" }
    static var networkUpload: String { usesEnglish ? "Upload" : "上行" }
    static var networkLocalIP: String { usesEnglish ? "Local IP" : "區域網路 IP" }
    static var networkSignal: String { usesEnglish ? "Wi-Fi signal" : "Wi-Fi 訊號" }

    static var diskRead: String { usesEnglish ? "Read" : "讀取" }
    static var diskWrite: String { usesEnglish ? "Write" : "寫入" }
    static func diskCapacity(used: String, total: String) -> String {
        usesEnglish ? "\(used) of \(total)" : "\(used)／\(total)"
    }
    static func diskFree(_ capacity: String) -> String {
        usesEnglish ? "\(capacity) free" : "\(capacity) 可用"
    }

    static var batteryAdapter: String { usesEnglish ? "Power adapter" : "電源轉接器" }
    static var batteryHealth: String { usesEnglish ? "Battery health" : "電池健康度" }
    static var batteryCycles: String { usesEnglish ? "Cycles" : "循環次數" }
    static var batteryState: String { usesEnglish ? "State" : "狀態" }
    static var batteryCharging: String { usesEnglish ? "Charging" : "充電中" }
    static var batteryPluggedIn: String {
        usesEnglish ? "Plugged in, not charging" : "已接上電源，未充電"
    }
    static var batteryDischarging: String { usesEnglish ? "On battery" : "使用電池" }

    static var thermalPressure: String { usesEnglish ? "Thermal pressure" : "熱壓力" }
    static func thermalFan(_ number: Int) -> String {
        let value = number.formatted(.number)
        return usesEnglish ? "Fan \(value)" : "風扇 \(value)"
    }

    static func processTab(
        _ mode: SystemMonitorPreferences.ProcessSortMode, english: Bool = usesEnglish
    ) -> String {
        switch mode {
        case .cpu: return "CPU"
        case .memory: return english ? "Memory" : "記憶體"
        case .disk: return english ? "Disk" : "磁碟"
        case .energy: return english ? "Energy" : "耗能"
        }
    }

    static func processAppHeader(english: Bool) -> String { english ? "App / Process" : "App／行程" }
    static func processSortLabel(english: Bool) -> String { english ? "Rank by" : "排名依據" }
    static var processTag: String { usesEnglish ? "Process" : "行程" }
    static var processNoActivity: String { usesEnglish ? "No activity" : "無活動" }
    static func processRunning(_ count: Int) -> String {
        let number = count.formatted(.number)
        return usesEnglish ? "\(number) running" : "\(number) 執行中"
    }

    static var systemTitle: String { usesEnglish ? "System" : "系統" }
    static var systemModel: String { usesEnglish ? "Model" : "機型" }
    static var systemChip: String { usesEnglish ? "Chip" : "晶片" }
    static var systemUptime: String { usesEnglish ? "Uptime" : "開機時間" }

    static func memoryPressureValue(level: MemoryPressureLevel, availablePercent: Int?) -> String {
        let levelText: String = {
            switch level {
            case .normal: return usesEnglish ? "Normal" : "正常"
            case .warning: return usesEnglish ? "Warning" : "警告"
            case .critical: return usesEnglish ? "Critical" : "嚴重"
            }
        }()
        if let availablePercent {
            let approx = usesEnglish
                ? " (about \(availablePercent)% available)"
                : "（可用約 \(availablePercent)%）"
            return "\(levelText)\(approx)"
        }
        return levelText
    }

    static func gpuMemoryValue(inUse: UInt64?, allocated: UInt64?) -> String? {
        switch (inUse, allocated) {
        case let (inUse?, allocated?) where allocated > 0:
            return "\(SystemMonitorFormatting.bytes(inUse)) / \(SystemMonitorFormatting.bytes(allocated))"
        case let (inUse?, nil):
            return SystemMonitorFormatting.bytes(inUse)
        case let (nil, allocated?) where allocated > 0:
            return usesEnglish
                ? "— / \(SystemMonitorFormatting.bytes(allocated))"
                : "—／\(SystemMonitorFormatting.bytes(allocated))"
        default:
            return nil
        }
    }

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
