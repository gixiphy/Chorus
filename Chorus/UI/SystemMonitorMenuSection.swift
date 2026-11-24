import ChorusCore
import SwiftUI

struct SystemMonitorMenuSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.systemMonitorPreferences.enabled {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Button {
                    appState.systemMonitorPreferences.sectionExpanded.toggle()
                    appState.systemMonitor.preferencesChanged()
                } label: {
                    HStack {
                        Text("系統狀態")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: appState.systemMonitorPreferences.sectionExpanded
                              ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if appState.systemMonitorPreferences.sectionExpanded {
                    let metrics = appState.systemMonitorPreferences.configuration.enabledMetrics
                    let snap = appState.systemMonitor.snapshot
                    VStack(alignment: .leading, spacing: 6) {
                        if metrics.contains(.cpu) {
                            row("CPU", SystemMonitorFormatting.percent(snap?.cpu ?? .nan))
                        }
                        if metrics.contains(.gpu) {
                            row("GPU", gpuText(snap?.gpu))
                        }
                        if metrics.contains(.memory) {
                            row("記憶體", memoryText(snap?.memory))
                        }
                        if metrics.contains(.disk) {
                            row("磁碟可用", diskText(snap?.disk))
                        }
                        if metrics.contains(.network) {
                            row("網路", networkText(snap?.network))
                        }
                        if metrics.contains(.battery),
                           snap?.power?.hasInternalBattery != false {
                            row("電池", batteryText(snap?.power?.battery))
                        }
                        if metrics.contains(.thermal) {
                            row("熱狀態", thermalText(snap?.power?.thermal))
                        }
                        SystemMonitorExtendedRows(metrics: metrics, snapshot: snap)
                        SystemMonitorSMCRows(
                            smcEnabled: appState.systemMonitorPreferences.smcEnabled,
                            reading: snap?.smc,
                            unavailable: appState.systemMonitor.smcUnavailable
                                ? (snap?.smcUnavailable ?? .openFailed)
                                : snap?.smcUnavailable
                        )
                        SystemMonitorPeerRows(
                            show: appState.systemMonitorPreferences.showPeerSummaries,
                            peers: peerRows()
                        )
                    }
                    .font(.caption)
                }
            }
        }
    }

    private func peerRows()
        -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    {
        let names = Dictionary(
            uniqueKeysWithValues: appState.pairedPeers.peers.map { ($0.peerID, $0.deviceName) }
        )
        return appState.peerSystemSummaries.active.map { entry in
            (
                peerID: entry.peerID,
                deviceName: names[entry.peerID] ?? entry.peerID,
                summary: entry.summary,
                ageSeconds: entry.ageSeconds
            )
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

    private func gpuText(_ gpu: SystemMonitorGPU?) -> String {
        switch gpu {
        case .percent(let value):
            return SystemMonitorFormatting.percent(value)
        case .unsupported:
            return "不支援"
        case nil:
            return "—"
        }
    }

    private func memoryText(_ memory: MemoryUsage?) -> String {
        guard let memory else { return "—" }
        return "\(SystemMonitorFormatting.bytes(memory.usedBytes)) / \(SystemMonitorFormatting.bytes(memory.totalBytes))"
    }

    private func diskText(_ disk: DiskCapacity?) -> String {
        guard let disk else { return "—" }
        return SystemMonitorFormatting.bytes(disk.availableBytes)
    }

    private func networkText(_ network: NetworkRate?) -> String {
        guard let network else { return "—" }
        return "↓ \(SystemMonitorFormatting.rate(network.downBytesPerSecond)) ↑ \(SystemMonitorFormatting.rate(network.upBytesPerSecond))"
    }

    private func batteryText(_ battery: BatteryDetail?) -> String {
        guard let battery else { return "—" }
        var parts: [String] = []
        if let percent = battery.percent {
            parts.append("\(percent)%")
        }
        if battery.isCharging == true {
            parts.append("充電中")
            if let minutes = battery.minutesToFull {
                parts.append(SystemMonitorFormatting.minutes(minutes))
            }
        } else if let minutes = battery.minutesToEmpty {
            parts.append("剩餘 \(SystemMonitorFormatting.minutes(minutes))")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " ")
    }

    private func thermalText(_ thermal: SystemMonitorThermal?) -> String {
        switch thermal {
        case .nominal: return "正常"
        case .fair: return "偏高"
        case .serious: return "高"
        case .critical: return "過熱"
        case .unknown, nil: return "未知"
        }
    }
}

#if DEBUG
#Preview("系統狀態選單") {
    SystemMonitorMenuSection()
        .environment(AppState())
        .frame(width: 280)
        .padding()
}
#endif
