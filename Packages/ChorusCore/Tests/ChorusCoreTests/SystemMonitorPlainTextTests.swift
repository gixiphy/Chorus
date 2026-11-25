import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorPlainText")
struct SystemMonitorPlainTextTests {
    @Test func everyStateHasPlainText() {
        let metrics: [SystemMonitorMetric] = [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
            .cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal,
        ]
        let reasons: [SystemMonitorUnavailable] = [
            .readerFailed, .noPhysicalInterface, .noInternalBattery, .gpuNotExposed, .metricOff,
        ]
        var states: [SystemMonitorReadState] = [.warmingUp]
        states.append(contentsOf: reasons.map { .unavailable($0) })

        for state in states {
            for metric in metrics {
                let text = SystemMonitorPlainText.text(for: state, metric: metric)
                #expect(!text.isEmpty)
                #expect(text != "此版無法讀取")
                #expect(text != "—")
            }
        }
    }
}
