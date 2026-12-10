import ChorusCore
import Foundation

/// Localized copy for system monitor detail fields (backed by Localizable.xcstrings).
enum SystemMonitorDetailStrings {
    static func coreKindLabel(_ kind: CoreKind) -> String {
        switch kind {
        case .efficiency: return String(localized: "效率核")
        case .performance: return String(localized: "效能核")
        case .super: return String(localized: "超級核心")
        case .unknown: return String(localized: "未知類型")
        }
    }

    static func coreAccessibility(kind: CoreKind, number: Int, usage: String) -> String {
        let kindText = coreKindLabel(kind)
        return String(localized: "\(kindText)，核心 \(number)，\(usage)")
    }

    static var loadAverage: String { String(localized: "平均負載") }
    static var threads: String { String(localized: "執行緒") }

    static var historyRecent: String {
        String(localized: "systemMonitor.detail.history.recent", defaultValue: "5 分鐘")
    }
    static var historyDay: String { String(localized: "24 小時") }
    static var historyNow: String { String(localized: "現在") }

    static func historyStats(min: String, avg: String, max: String) -> String {
        String(localized: "最低 \(min) · 平均 \(avg) · 最高 \(max)")
    }

    static var warmingUp: String { String(localized: "等待取樣") }
    static var unavailable: String { String(localized: "無法讀取") }
    static var unknown: String { String(localized: "未知") }

    static var memoryApp: String { String(localized: "App") }
    static var memoryWired: String { String(localized: "固定") }
    static var memoryCompressed: String { String(localized: "已壓縮") }
    static var memoryCached: String { String(localized: "快取") }
    static var memoryCachedReclaimable: String { String(localized: "快取（可回收）") }
    static var memorySwap: String { String(localized: "交換空間") }
    static var memoryPressure: String { String(localized: "記憶體壓力") }
    static var memoryTotal: String { String(localized: "總容量") }

    static var gpuMemory: String { String(localized: "共享記憶體") }
    static var gpuRenderer: String { String(localized: "渲染器") }
    static var gpuTiler: String { String(localized: "圖塊處理") }

    static var networkDownload: String { String(localized: "下行") }
    static var networkUpload: String { String(localized: "上行") }
    static var networkLocalIP: String { String(localized: "區域網路 IP") }
    static var networkSignal: String { String(localized: "Wi-Fi 訊號") }

    static var diskRead: String { String(localized: "讀取") }
    static var diskWrite: String { String(localized: "寫入") }
    static func diskCapacity(used: String, total: String) -> String {
        String(localized: "\(used)／\(total)")
    }
    static func diskFree(_ capacity: String) -> String {
        String(localized: "\(capacity) 可用")
    }

    static var batteryAdapter: String { String(localized: "電源轉接器") }
    static var batteryHealth: String { String(localized: "電池健康度") }
    static var batteryCycles: String { String(localized: "循環次數") }
    static var batteryState: String { String(localized: "狀態") }
    static var batteryCharging: String { String(localized: "充電中") }
    static var batteryPluggedIn: String { String(localized: "已接上電源，未充電") }
    static var batteryDischarging: String { String(localized: "使用電池") }

    static var thermalPressure: String { String(localized: "熱壓力") }
    static func thermalFan(_ number: Int) -> String {
        let value = number.formatted(.number)
        return String(localized: "風扇 \(value)")
    }

    static func processTab(
        _ mode: SystemMonitorPreferences.ProcessSortMode,
        english: Bool? = nil
    ) -> String {
        if let english {
            switch mode {
            case .cpu: return localizedInBundle("CPU", english: english, fallbackEnglish: "CPU")
            case .memory: return localizedInBundle("記憶體", english: english, fallbackEnglish: "Memory")
            case .disk: return localizedInBundle("磁碟", english: english, fallbackEnglish: "Disk")
            case .energy: return localizedInBundle("耗能", english: english, fallbackEnglish: "Energy")
            }
        }
        switch mode {
        case .cpu: return String(localized: "CPU")
        case .memory: return String(localized: "記憶體")
        case .disk: return String(localized: "磁碟")
        case .energy: return String(localized: "耗能")
        }
    }

    static func processAppHeader(english: Bool? = nil) -> String {
        if let english {
            return localizedInBundle("App／行程", english: english, fallbackEnglish: "App / Process")
        }
        return String(localized: "App／行程")
    }

    static func processSortLabel(english: Bool? = nil) -> String {
        if let english {
            return localizedInBundle("排名依據", english: english, fallbackEnglish: "Rank by")
        }
        return String(localized: "排名依據")
    }

    static var processTag: String { String(localized: "行程") }
    static var processNoActivity: String { String(localized: "無活動") }
    static func processRunning(_ count: Int) -> String {
        let number = count.formatted(.number)
        return String(localized: "\(number) 執行中")
    }

    static var systemTitle: String { String(localized: "系統") }
    static var systemModel: String { String(localized: "機型") }
    static var systemChip: String { String(localized: "晶片") }
    static var systemUptime: String { String(localized: "開機時間") }

    static func memoryPressureValue(level: MemoryPressureLevel, availablePercent: Int?) -> String {
        let levelText: String = {
            switch level {
            case .normal: return String(localized: "正常")
            case .warning: return String(localized: "警告")
            case .critical: return String(localized: "嚴重")
            }
        }()
        if let availablePercent {
            return String(localized: "\(levelText)（可用約 \(availablePercent)%）")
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
            let total = SystemMonitorFormatting.bytes(allocated)
            return String(localized: "—／\(total)")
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

    private static func localizedInBundle(
        _ key: String,
        english: Bool,
        fallbackEnglish: String
    ) -> String {
        let lproj = english ? "en" : "zh-Hant"
        if let path = Bundle.main.path(forResource: lproj, ofType: "lproj"),
           let bundle = Bundle(path: path)
        {
            let value = bundle.localizedString(forKey: key, value: nil, table: nil)
            if value != key || !english || key == fallbackEnglish {
                return value
            }
        }
        return english ? fallbackEnglish : key
    }
}
