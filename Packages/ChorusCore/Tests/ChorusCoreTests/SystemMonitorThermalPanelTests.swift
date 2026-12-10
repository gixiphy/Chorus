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
        #expect(headline == "正常 · 最高 \(SystemMonitorThermalPanel.temperatureText(49))")
        #expect(Array(headline.utf8) == Array("正常 · 最高 \(SystemMonitorThermalPanel.temperatureText(49))".utf8))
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
        #expect(headline == "正常 · 最高 \(SystemMonitorThermalPanel.temperatureText(61.6))")
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.row(title: "最高", value: "\(SystemMonitorThermalPanel.temperatureText(61.6))")))
    }

    @Test("SMC off keeps only the thermal state")
    func smcOff() {
        let r = reading(temps: [("TCMb", 49)])
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: false, smcUnavailable: false, reading: r
        ) == "正常")
        #expect(SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: false, smcUnavailable: false, reading: r
        ) == [.pressure("正常")])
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
            .pressure("正常"),
            .note("此 Mac 無法讀取，已停用"),
        ])
    }

    @Test("No reading yet shows the temperature placeholder")
    func noReading() {
        for r in [nil, SMCReading(temperatures: [], fans: [])] as [SMCReading?] {
            #expect(SystemMonitorThermalPanel.headline(
                thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
            ) == "正常")
            #expect(SystemMonitorThermalPanel.detailLines(
                thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
            ) == [
                .pressure("正常"),
                .row(title: "溫度", value: "—"),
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
            .pressure("正常"),
            .row(title: "k1", value: "\(SystemMonitorThermalPanel.temperatureText(50))"),
            .row(title: "k2", value: "\(SystemMonitorThermalPanel.temperatureText(49))"),
            .row(title: "k3", value: "\(SystemMonitorThermalPanel.temperatureText(48))"),
            .row(title: "最高", value: "\(SystemMonitorThermalPanel.temperatureText(50))"),
        ])
    }

    @Test("One sensor shows that sensor plus 最高")
    func fewerThanThree() {
        let r = reading(temps: [("k1", 44.4)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines == [
            .pressure("正常"),
            .row(title: "k1", value: "\(SystemMonitorThermalPanel.temperatureText(44.4))"),
            .row(title: "最高", value: "\(SystemMonitorThermalPanel.temperatureText(44.4))"),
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
            case .pressure: return "熱狀態"
            case .row(let title, _): return title
            case .fan(let number, _): return "風扇 \(number)"
            case .note(let text): return text
            }
        }
        #expect(titles == ["熱狀態", "k1", "k2", "k3", "最高", "風扇 1", "風扇 2"])
    }

    @Test("Nil or NaN fan rpm shows a dash")
    func fanRPMDash() {
        #expect(SystemMonitorThermalPanel.rpmText(0) == "0 rpm")
        #expect(SystemMonitorThermalPanel.rpmText(nil) == "—")
        #expect(SystemMonitorThermalPanel.rpmText(.nan) == "—")
        let r = reading(temps: [("k1", 40)], fans: [SMCFan(index: 0, rpm: nil), SMCFan(index: 1, rpm: .nan)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.fan(number: 1, value: "—")))
        #expect(lines.contains(.fan(number: 2, value: "—")))
    }

    @Test("Fan display titles are 1-based while SMCFan.index stays 0-based")
    func fanDisplayIsOneBased() {
        let r = reading(temps: [("k1", 40)], fans: [SMCFan(index: 0, rpm: 900)])
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: r
        )
        #expect(lines.contains(.fan(number: 1, value: "900 rpm")))
        #expect(!lines.contains(where: {
            if case .fan(let number, _) = $0 { return number == 0 }
            return false
        }))
    }

    @Test("Non-finite temperatures do not count toward 最高")
    func nonFinite() {
        let mixed = reading(temps: [("k1", .nan), ("k2", 41)])
        #expect(SystemMonitorThermalPanel.hottestCelsius(mixed) == 41)
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: mixed
        ) == "正常 · 最高 \(SystemMonitorThermalPanel.temperatureText(41))")
        let allNaN = reading(temps: [("k1", .nan), ("k2", .infinity)])
        #expect(SystemMonitorThermalPanel.hottestCelsius(allNaN) == nil)
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "正常", smcEnabled: true, smcUnavailable: false, reading: allNaN
        ) == "正常")
    }

    @Test func temperatureTextUsesLocaleUnits() {
        #expect(SystemMonitorThermalPanel.temperatureText(50, locale: Locale(identifier: "en_US")) == "122°F")
        #expect(SystemMonitorThermalPanel.temperatureText(50, locale: Locale(identifier: "zh_TW")) == "50°C")
    }

    @Test("Elevated thermal text carries through the headline")
    func elevated() {
        let r = reading(temps: [("k1", 80)])
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "過熱", smcEnabled: true, smcUnavailable: false, reading: r
        ) == "過熱 · 最高 \(SystemMonitorThermalPanel.temperatureText(80))")
        #expect(SystemMonitorThermalPanel.headline(
            thermalText: "偏高", smcEnabled: true, smcUnavailable: false, reading: r
        ) == "偏高 · 最高 \(SystemMonitorThermalPanel.temperatureText(80))")
    }
}
