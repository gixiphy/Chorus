import ChorusCore
import SwiftUI

struct SystemMonitorSMCRows: View {
    let smcEnabled: Bool
    let reading: SMCReading?
    let unavailable: SMCUnavailableReason?

    var body: some View {
        Group {
            if smcEnabled {
                if unavailable != nil {
                    Text("此 Mac 無法讀取，已停用")
                        .foregroundStyle(.secondary)
                } else {
                    temperaturesBlock
                    fansBlock
                }
            }
        }
    }

    @ViewBuilder
    private var temperaturesBlock: some View {
        let temps = reading?.temperatures ?? []
        if temps.isEmpty {
            row("溫度", "—")
        } else {
            let top = Array(temps.prefix(3))
            ForEach(Array(top.enumerated()), id: \.offset) { _, temp in
                row(temp.key, celsiusText(temp.celsius))
            }
            if let hottest = temps.first {
                row("最高", celsiusText(hottest.celsius))
            }
        }
    }

    @ViewBuilder
    private var fansBlock: some View {
        let fans = reading?.fans ?? []
        if fans.isEmpty {
            row("風扇", "—")
        } else {
            ForEach(fans, id: \.index) { fan in
                row("風扇 \(fan.index)", rpmText(fan.rpm))
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func celsiusText(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return "\(Int(value.rounded()))°C"
    }

    private func rpmText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int(value.rounded())) rpm"
    }
}
