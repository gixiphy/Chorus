import ChorusCore
import SwiftUI

struct SystemMonitorExtendedRows: View {
    let metrics: Set<SystemMonitorMetric>
    let snapshot: SystemMonitorSnapshot?

    var body: some View {
        Group {
            if metrics.contains(.cpuCores) {
                coreLoadsRow(snapshot)
            }
            if metrics.contains(.diskIO) {
                row("磁碟 I/O", diskIOText(snapshot?.diskIO))
            }
            if metrics.contains(.batteryHealth) {
                row("電池健康", batteryHealthText(snapshot?.batteryHealth))
            }
            if metrics.contains(.processes) {
                processesBlock(snapshot?.processes)
            }
            if metrics.contains(.wifiSignal) {
                row("Wi-Fi", wifiText(snapshot?.wifi))
                Text(SystemMonitorPlainText.wifiSSIDOmitted())
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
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

    @ViewBuilder
    private func coreLoadsRow(_ snapshot: SystemMonitorSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("分核心 CPU")
                Spacer()
                if let values = snapshot?.cpuCores?.values, !values.isEmpty {
                    // Drawn count on the formal row — store-only assertions must not suffice.
                    MonitorDetailValueTextField(
                        value: "\(values.count)",
                        identifier: "monitor-cpuCores-count"
                    )
                }
            }
            if let values = snapshot?.cpuCores?.values, !values.isEmpty {
                HStack(spacing: 2) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(2, CGFloat(value ?? 0) / 100.0 * 14))
                            .frame(height: 14, alignment: .bottom)
                            .background(Color.secondary.opacity(0.15))
                    }
                }
                .frame(
                    width: SystemMonitorPanelDesign.panelWidth
                        - 2 * SystemMonitorPanelDesign.Space.panelInset
                )
                .frame(height: 14)
                .accessibilityIdentifier("monitor-cpuCores-bars")
            } else if case .unavailable(let reason) = snapshot?.states[.cpuCores] {
                let text = SystemMonitorPlainText.text(
                    for: .unavailable(reason),
                    metric: .cpuCores
                )
                MonitorDetailValueTextField(
                    value: text,
                    identifier: "monitor-cpuCores-state"
                )
            } else {
                MonitorDetailValueTextField(
                    value: SystemMonitorPlainText.text(for: .warmingUp, metric: .cpuCores),
                    identifier: "monitor-cpuCores-state"
                )
            }
        }
        .accessibilityIdentifier("monitor-nested-cpuCores-row")
    }

    @ViewBuilder
    private func processesBlock(_ processes: [ProcessUsage]?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("行程 Top")
            if let processes, !processes.isEmpty {
                ForEach(processes, id: \.pid) { process in
                    HStack {
                        Text(process.name)
                            .lineLimit(1)
                        Spacer()
                        Text(SystemMonitorFormatting.percent(process.cpuPercent))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } else {
                Text(SystemMonitorPlainText.text(for: .warmingUp, metric: .processes))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func diskIOText(_ rate: DiskIORate?) -> String {
        guard let rate else {
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .diskIO)
        }
        return "↓ \(SystemMonitorFormatting.rate(rate.readBytesPerSecond)) ↑ \(SystemMonitorFormatting.rate(rate.writeBytesPerSecond))"
    }

    private func batteryHealthText(_ health: BatteryHealth?) -> String {
        guard let health else {
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .batteryHealth)
        }
        var parts: [String] = []
        if let percent = health.healthPercent {
            parts.append("\(percent)%")
        }
        if let cycles = health.cycleCount {
            parts.append("循環 \(cycles)")
        }
        if let watts = health.watts {
            parts.append(String(format: "%.0f W", watts))
        }
        return parts.isEmpty
            ? SystemMonitorPlainText.text(for: .warmingUp, metric: .batteryHealth)
            : parts.joined(separator: " · ")
    }

    private func wifiText(_ signal: WiFiSignal?) -> String {
        guard let signal else {
            return SystemMonitorPlainText.text(for: .warmingUp, metric: .wifiSignal)
        }
        var parts: [String] = []
        if let rssi = signal.rssi {
            parts.append("\(rssi) dBm")
        }
        if let channel = signal.channel {
            var channelText = "ch \(channel)"
            if let band = signal.band {
                channelText += " \(band)"
            }
            parts.append(channelText)
        }
        if let tx = signal.txRateMbps {
            parts.append(String(format: "%.0f Mbps", tx))
        }
        return parts.isEmpty
            ? SystemMonitorPlainText.text(for: .warmingUp, metric: .wifiSignal)
            : parts.joined(separator: " · ")
    }
}

#if DEBUG
#Preview("細項列") {
    SystemMonitorExtendedRows(
        metrics: [.cpuCores, .diskIO, .batteryHealth, .processes, .wifiSignal],
        snapshot: SystemMonitorSnapshot(
            cpuCores: CoreLoads([12, 40, 8, 70]),
            diskIO: DiskIORate(readBytesPerSecond: 1_500_000, writeBytesPerSecond: 200_000),
            batteryHealth: BatteryHealth(
                cycleCount: 120,
                designCapacity: 5000,
                maxCapacity: 4500,
                healthPercent: 90,
                watts: 12
            ),
            processes: [
                ProcessUsage(pid: 1, name: "Chorus", cpuPercent: 12.5),
                ProcessUsage(pid: 2, name: "Xcode", cpuPercent: 8),
            ],
            wifi: WiFiSignal(rssi: -55, noise: -90, channel: 36, band: "5 GHz", txRateMbps: 600)
        )
    )
    .font(.caption)
    .frame(width: 280)
    .padding()
}
#endif
