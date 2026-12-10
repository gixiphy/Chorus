import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemMonitorDetailStrings")
struct SystemMonitorDetailStringsTests {
    private static let monitorDetailKeys: [String] = [
        "%@ 可用",
        "%@ 執行中",
        "%@ 趨勢",
        "%@（可用約 %lld%%）",
        "%@，核心 %lld，%@",
        "%@／%@",
        "24 小時",
        "App",
        "App／行程",
        "CPU",
        "UPS 電池",
        "Wi-Fi 訊號",
        "systemMonitor.detail.history.recent",
        "—／%@",
        "上行",
        "下行",
        "下行 %@，上行 %@",
        "主要介面",
        "交換空間",
        "使用率",
        "使用電池",
        "偏高",
        "充電中",
        "共享記憶體",
        "其他裝置",
        "剩餘時間",
        "區域網路 IP",
        "卷宗",
        "可清除",
        "嚴重",
        "固定",
        "圖塊處理",
        "執行緒",
        "寫入",
        "已壓縮",
        "已接上電源，未充電",
        "平均負載",
        "循環次數",
        "快取",
        "快取（可回收）",
        "排名依據",
        "效率核",
        "效能核",
        "晶片",
        "最低 %@ · 平均 %@ · 最高 %@",
        "最高",
        "最高 %@",
        "未知",
        "未知類型",
        "機型",
        "正常",
        "此 Mac 無法讀取，已停用",
        "每 %lld 秒更新",
        "渲染器",
        "溫度",
        "無法讀取",
        "無活動",
        "熱壓力",
        "狀態",
        "現在",
        "磁碟",
        "磁碟 I/O",
        "等待取樣",
        "系統",
        "系統狀態",
        "約 %lld 分",
        "約 %lld 小時 %lld 分",
        "網路",
        "總容量",
        "耗能",
        "行程",
        "記憶體",
        "記憶體壓力",
        "設定…",
        "警告",
        "讀取",
        "超級核心",
        "過熱",
        "開機時間",
        "電力來源",
        "電池",
        "電池健康度",
        "電源轉接器",
        "電量",
        "風扇 %@",
        "高",
    ]

    private static func formatSpecifiers(in text: String) -> [String] {
        let pattern = #"%(\d+\$)?(@|lld|ld|d|u|f|\.\d+f|%)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match in
            guard let range = Range(match.range(at: 2), in: text) else { return nil }
            return String(text[range])
        }
    }

    private struct Catalog: Decodable {
        let sourceLanguage: String
        let strings: [String: Entry]

        struct Entry: Decodable {
            let extractionState: String?
            let localizations: [String: Localization]?
        }

        struct Localization: Decodable {
            let stringUnit: StringUnit?
        }

        struct StringUnit: Decodable {
            let state: String?
            let value: String?
        }
    }

    @Test("Localizable.xcstrings parses and has complete en and zh-Hans monitor detail translations")
    func catalogHasCompleteMonitorDetailTranslations() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalogURL = repoRoot.appendingPathComponent("Chorus/Resources/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)

        #expect(catalog.sourceLanguage == "zh-Hant")

        for key in Self.monitorDetailKeys {
            let entry = try #require(catalog.strings[key], "Missing key in catalog: \(key)")
            #expect(entry.extractionState != "stale", "Monitor detail key should not be stale: \(key)")
            let localizations = try #require(entry.localizations, "Missing localizations for: \(key)")

            let sourceSpecifiers = Self.formatSpecifiers(in: key)
            for lang in ["en", "zh-Hans"] {
                let unit = try #require(
                    localizations[lang]?.stringUnit,
                    "Missing \(lang) stringUnit for: \(key)"
                )
                #expect(unit.state == "translated", "\(key) [\(lang)] state must be translated")
                let value = try #require(unit.value)
                #expect(!value.isEmpty, "\(key) [\(lang)] value must not be empty")
                if key != "systemMonitor.detail.history.recent" {
                    let translatedSpecifiers = Self.formatSpecifiers(in: value)
                    #expect(
                        translatedSpecifiers == sourceSpecifiers,
                        "Format specifier mismatch for \(key) [\(lang)]: \(translatedSpecifiers) vs \(sourceSpecifiers)"
                    )
                }
            }
        }

        let recentZhHant = catalog.strings["systemMonitor.detail.history.recent"]?
            .localizations?["zh-Hant"]?.stringUnit
        #expect(recentZhHant?.state == "translated")
        #expect(recentZhHant?.value == "5 分鐘")
    }

    @Test("SystemMonitorDetailStrings entry points produce expected formatted outputs")
    func detailStringEntryPoints() {
        for kind in [CoreKind.efficiency, .performance, .super, .unknown] {
            #expect(!SystemMonitorDetailStrings.coreKindLabel(kind).isEmpty)
            let ax = SystemMonitorDetailStrings.coreAccessibility(kind: kind, number: 2, usage: "42%")
            #expect(ax.contains("2"))
            #expect(ax.contains("42%"))
        }

        #expect(!SystemMonitorDetailStrings.loadAverage.isEmpty)
        #expect(!SystemMonitorDetailStrings.threads.isEmpty)
        #expect(!SystemMonitorDetailStrings.historyRecent.isEmpty)
        #expect(!SystemMonitorDetailStrings.historyDay.isEmpty)
        #expect(!SystemMonitorDetailStrings.historyNow.isEmpty)

        let stats = SystemMonitorDetailStrings.historyStats(min: "10%", avg: "25%", max: "80%")
        #expect(stats.contains("10%"))
        #expect(stats.contains("25%"))
        #expect(stats.contains("80%"))

        #expect(!SystemMonitorDetailStrings.warmingUp.isEmpty)
        #expect(!SystemMonitorDetailStrings.unavailable.isEmpty)
        #expect(!SystemMonitorDetailStrings.unknown.isEmpty)

        #expect(!SystemMonitorDetailStrings.memoryApp.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryWired.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryCompressed.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryCached.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryCachedReclaimable.isEmpty)
        #expect(!SystemMonitorDetailStrings.memorySwap.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryPressure.isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryTotal.isEmpty)

        #expect(!SystemMonitorDetailStrings.gpuMemory.isEmpty)
        #expect(!SystemMonitorDetailStrings.gpuRenderer.isEmpty)
        #expect(!SystemMonitorDetailStrings.gpuTiler.isEmpty)

        #expect(!SystemMonitorDetailStrings.networkDownload.isEmpty)
        #expect(!SystemMonitorDetailStrings.networkUpload.isEmpty)
        #expect(!SystemMonitorDetailStrings.networkLocalIP.isEmpty)
        #expect(!SystemMonitorDetailStrings.networkSignal.isEmpty)

        #expect(!SystemMonitorDetailStrings.diskRead.isEmpty)
        #expect(!SystemMonitorDetailStrings.diskWrite.isEmpty)
        #expect(SystemMonitorDetailStrings.diskCapacity(used: "120 GB", total: "500 GB").contains("120 GB"))
        #expect(SystemMonitorDetailStrings.diskCapacity(used: "120 GB", total: "500 GB").contains("500 GB"))
        #expect(SystemMonitorDetailStrings.diskFree("380 GB").contains("380 GB"))

        #expect(!SystemMonitorDetailStrings.batteryAdapter.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryHealth.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryCycles.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryState.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryCharging.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryPluggedIn.isEmpty)
        #expect(!SystemMonitorDetailStrings.batteryDischarging.isEmpty)

        #expect(!SystemMonitorDetailStrings.thermalPressure.isEmpty)
        #expect(SystemMonitorDetailStrings.thermalFan(1).contains("1"))

        #expect(!SystemMonitorDetailStrings.processTag.isEmpty)
        #expect(!SystemMonitorDetailStrings.processNoActivity.isEmpty)
        #expect(SystemMonitorDetailStrings.processRunning(580).contains("580"))

        #expect(!SystemMonitorDetailStrings.systemTitle.isEmpty)
        #expect(!SystemMonitorDetailStrings.systemModel.isEmpty)
        #expect(!SystemMonitorDetailStrings.systemChip.isEmpty)
        #expect(!SystemMonitorDetailStrings.systemUptime.isEmpty)

        let pressureWithPercent = SystemMonitorDetailStrings.memoryPressureValue(
            level: .warning,
            availablePercent: 35
        )
        #expect(pressureWithPercent.contains("35%"))
        #expect(!SystemMonitorDetailStrings.memoryPressureValue(level: .normal, availablePercent: nil).isEmpty)
        #expect(!SystemMonitorDetailStrings.memoryPressureValue(level: .critical, availablePercent: nil).isEmpty)

        #expect(SystemMonitorDetailStrings.gpuMemoryValue(inUse: nil, allocated: nil) == nil)
        #expect(SystemMonitorDetailStrings.gpuMemoryValue(inUse: nil, allocated: 1 << 30)?.contains("—") == true)
        #expect(SystemMonitorDetailStrings.percentOrDash(nil) == "—")
        #expect(SystemMonitorDetailStrings.percentOrDash(.nan) == "—")
        #expect(SystemMonitorDetailStrings.loadAverageText(nil) == SystemMonitorDetailStrings.warmingUp)
    }

    @Test("Explicit english flag returns English and Traditional Chinese process table labels")
    func explicitEnglishProcessTableLookups() {
        #expect(SystemMonitorDetailStrings.processTab(.cpu, english: true) == "CPU")
        #expect(SystemMonitorDetailStrings.processTab(.memory, english: true) == "Memory")
        #expect(SystemMonitorDetailStrings.processTab(.disk, english: true) == "Disk")
        #expect(SystemMonitorDetailStrings.processTab(.energy, english: true) == "Energy")
        #expect(SystemMonitorDetailStrings.processAppHeader(english: true) == "App / Process")
        #expect(SystemMonitorDetailStrings.processSortLabel(english: true) == "Rank by")

        #expect(SystemMonitorDetailStrings.processTab(.cpu, english: false) == "CPU")
        #expect(SystemMonitorDetailStrings.processTab(.memory, english: false) == "記憶體")
        #expect(SystemMonitorDetailStrings.processTab(.disk, english: false) == "磁碟")
        #expect(SystemMonitorDetailStrings.processTab(.energy, english: false) == "耗能")
        #expect(SystemMonitorDetailStrings.processAppHeader(english: false) == "App／行程")
        #expect(SystemMonitorDetailStrings.processSortLabel(english: false) == "排名依據")
    }
}
