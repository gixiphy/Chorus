import ChorusCore
import SwiftUI

struct SystemMonitorPeerRows: View {
    let show: Bool
    let peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]

    var body: some View {
        if show, !peers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("其他裝置")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(peers, id: \.peerID) { peer in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(peer.deviceName)
                            Spacer()
                            Text(ageText(peer.ageSeconds))
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text(cpuText(peer.summary.cpu))
                            Text(memoryText(peer.summary.memoryUsedPercent))
                            Text(batteryText(peer.summary))
                            Text(thermalText(peer.summary.thermal))
                        }
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                }
            }
            .font(.caption)
        }
    }

    private func ageText(_ age: Double) -> String {
        let seconds = max(0, Int(age.rounded()))
        return "\(seconds) 秒前"
    }

    private func cpuText(_ value: Double?) -> String {
        guard let value else { return "CPU —" }
        return "CPU \(SystemMonitorFormatting.percent(value))"
    }

    private func memoryText(_ value: Double?) -> String {
        guard let value else { return "記憶體 —" }
        return "記憶體 \(SystemMonitorFormatting.percent(value))"
    }

    private func batteryText(_ summary: SystemSummary) -> String {
        guard let percent = summary.batteryPercent else { return "電池 —" }
        var text = "電池 \(percent)%"
        if summary.isCharging == true { text += " 充電" }
        return text
    }

    private func thermalText(_ thermal: SystemMonitorThermal?) -> String {
        switch thermal {
        case .nominal: return "熱 正常"
        case .fair: return "熱 偏高"
        case .serious: return "熱 高"
        case .critical: return "熱 過熱"
        case .unknown, nil: return "熱 —"
        }
    }
}

#if DEBUG
#Preview("其他裝置") {
    SystemMonitorPeerRows(
        show: true,
        peers: [
            (
                peerID: "p1",
                deviceName: "MacBook Pro",
                summary: SystemSummary(
                    sampledAt: Date(),
                    cpu: 22,
                    memoryUsedPercent: 48,
                    batteryPercent: 70,
                    isCharging: false,
                    thermal: .nominal
                ),
                ageSeconds: 3
            ),
        ]
    )
    .frame(width: 280)
    .padding()
}
#endif
