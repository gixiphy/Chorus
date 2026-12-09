import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorThermalPanel")
struct SystemMonitorThermalPanelTests {
    private func reading(
        temps: [(String, Double)],
        fans: [SMCFan] = []
    ) -> SMCReading {
        SMCReading(
            temperatures: temps.map { SMCTemperature(key: $0.0, celsius: $0.1) },
            fans: fans
        )
    }

    @Test("Preview headline string and separator bytes")
    func previewHeadline() {
        let headline = SystemMonitorThermalPanel.headline(
            thermalText: "正常",
            smcEnabled: true,
            smcUnavailable: false,
            reading: reading(temps: [("TCMb", 49), ("TCHP", 38), ("TB0T", 32)])
        )
        #expect(headline == "正常 · 最高 49°C")
        #expect(Array(headline.utf8) == Array("正常 · 最高 49°C".utf8))
        // Separator is exactly U+0020 U+00B7 U+0020.
        #expect(Array(SystemMonitorThermalPanel.separator.utf8) == [0x20, 0xC2, 0xB7, 0x20])
        #expect(headline.contains("正常\u{20}\u{00B7}\u{20}最高"))
    }

    @Test("Hottest is the true maximum, not the first reading")
    func realMaximum() {
        let r = reading(temps: [("k1", 30), ("k2", 61.6), ("k3", 45)])
        let headline = SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(headline == "正常 · 最高 62°C")
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.row(title: "最高", value: "62°C")))
    }

    @Test("SMC off keeps only the thermal state")
    func smcOff() {
        let r = reading(temps: [("TCMb", 49)])
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: false, smcUnavailable: false, reading: r
        ) == "正常")
        #expect(SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: false, smcUnavailable: false, reading: r
        ) == [.row(title: "熱狀態", value: "正常")])
    }

    @Test("SMC unavailable shows the note in detail only")
    func smcUnavailable() {
        let r = reading(temps: [("TCMb", 49)])
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: true, reading: r
        ) == "正常")
        #expect(SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: true, reading: r
        ) == [
            .row(title: "熱狀態", value: "正常"),
            .note("此 Mac 無法讀取，已停用"),
        ])
    }

    @Test("No reading yet shows placeholders")
    func noReading() {
        for r in [nil, SMCReading(temperatures: [], fans: [])] as [SMCReading?] {
            #expect(SystemMonitorThermalPanel.headline(
                thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
            ) == "正常")
            #expect(SystemMonitorThermalPanel.detailLines(
                thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
            ) == [
                .row(title: "熱狀態", value: "正常"),
                .row(title: "溫度", value: "—"),
                .row(title: "風扇", value: "—"),
            ])
        }
    }

    @Test("More than three sensors shows only the first three plus 最高")
    func moreThanThree() {
        let r = reading(temps: [("k1", 50), ("k2", 49), ("k3", 48), ("k4", 47), ("k5", 46)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines == [
            .row(title: "熱狀態", value: "正常"),
            .row(title: "k1", value: "50°C"),
            .row(title: "k2", value: "49°C"),
            .row(title: "k3", value: "48°C"),
            .row(title: "最高", value: "50°C"),
            .row(title: "風扇", value: "—"),
        ])
    }

    @Test("One sensor shows that sensor plus 最高")
    func fewerThanThree() {
        let r = reading(temps: [("k1", 44.4)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines == [
            .row(title: "熱狀態", value: "正常"),
            .row(title: "k1", value: "44°C"),
            .row(title: "最高", value: "44°C"),
            .row(title: "風扇", value: "—"),
        ])
    }

    @Test("Detail order is 熱狀態, sensors, 最高, fans")
    func order() {
        let r = reading(
            temps: [("k1", 50), ("k2", 49), ("k3", 48)],
            fans: [SMCFan(index: 0, rpm: 1000), SMCFan(index: 1, rpm: 1100)]
        )
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        let titles: [String] = lines.map {
            switch $0 {
            case .row(let title, _): return title
            case .note(let text): return text
            }
        }
        #expect(titles == ["熱狀態", "k1", "k2", "k3", "最高", "風扇 1", "風扇 2"])
    }

    @Test("Nil or NaN fan rpm shows a dash")
    func fanRPMDash() {
        #expect(SystemMonitorThermalPanel.rpmText(nil) == "—")
        #expect(SystemMonitorThermalPanel.rpmText(.nan) == "—")
        let r = reading(temps: [("k1", 40)], fans: [SMCFan(index: 0, rpm: nil), SMCFan(index: 1, rpm: .nan)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.row(title: "風扇 1", value: "—")))
        #expect(lines.contains(.row(title: "風扇 2", value: "—")))
    }

    @Test("Fan display titles are 1-based while SMCFan.index stays 0-based")
    func fanDisplayIsOneBased() {
        let r = reading(temps: [("k1", 40)], fans: [SMCFan(index: 0, rpm: 900)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.row(title: "風扇 1", value: "900 rpm")))
        #expect(!lines.contains(where: {
            if case .row(let title, _) = $0 { return title == "風扇 0" }
            return false
        }))
    }

    @Test("Non-finite temperatures do not count toward 最高")
    func nonFinite() {
        let mixed = reading(temps: [("k1", .nan), ("k2", 41)])
        #expect(SystemMonitorThermalPanel.hottestCelsius(mixed) == 41)
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: mixed
        ) == "正常 · 最高 41°C")
        let allNaN = reading(temps: [("k1", .nan), ("k2", .infinity)])
        #expect(SystemMonitorThermalPanel.hottestCelsius(allNaN) == nil)
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: allNaN
        ) == "正常")
    }

    @Test("Elevated thermal text carries through the headline")
    func elevated() {
        let r = reading(temps: [("k1", 80)])
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "過熱", smcEnabled: true, smcUnavailable: false, reading: r
        ) == "過熱 · 最高 80°C")
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "偏高", smcEnabled: true, smcUnavailable: false, reading: r
        ) == "偏高 · 最高 80°C")
    }
}
