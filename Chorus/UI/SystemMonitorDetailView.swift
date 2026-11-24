import ChorusCore
import SwiftUI

/// Shared metric rows for the menu section and status-item popover.
struct SystemMonitorDetailView: View {
    var enabled: Bool
    var sectionExpanded: Bool
    var metrics: Set<SystemMonitorMetric>
    var snapshot: SystemMonitorSnapshot?
    var smcEnabled: Bool
    var smcUnavailable: Bool
    var smcUnavailableReason: SMCUnavailableReason?
    var showPeerSummaries: Bool
    var peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    var onToggleExpanded: (() -> Void)?

    var body: some View {
        if enabled {
            VStack(alignment: .leading, spacing: 8) {
                if let onToggleExpanded {
                    Button(action: onToggleExpanded) {
                        HStack {
                            Text("系統狀態")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: sectionExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if sectionExpanded || onToggleExpanded == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if metrics.contains(.cpu) {
                            row("CPU", SystemMonitorFormatting.percent(snapshot?.cpu ?? .nan))
                        }
                        if metrics.contains(.gpu) {
                            row("GPU", gpuText(snapshot?.gpu))
                        }
                        if metrics.contains(.memory) {
                            row("記憶體", memoryText(snapshot?.memory))
                        }
                        if metrics.contains(.disk) {
                            row("磁碟可用", diskText(snapshot?.disk))
                        }
                        if metrics.contains(.network) {
                            row("網路", networkText(snapshot?.network))
                        }
                        if metrics.contains(.battery),
                           snapshot?.power?.hasInternalBattery != false {
                            row("電池", batteryText(snapshot?.power?.battery))
                        }
                        if metrics.contains(.thermal) {
                            row("熱狀態", thermalText(snapshot?.power?.thermal))
                        }
                        SystemMonitorExtendedRows(metrics: metrics, snapshot: snapshot)
                        SystemMonitorSMCRows(
                            smcEnabled: smcEnabled,
                            reading: snapshot?.smc,
                            unavailable: smcUnavailable
                                ? (smcUnavailableReason ?? .openFailed)
                                : snapshot?.smcUnavailable
                        )
                        SystemMonitorPeerRows(show: showPeerSummaries, peers: peers)
                    }
                    .font(.caption)
                }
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
#Preview("系統狀態詳細") {
    SystemMonitorDetailView(
        enabled: true,
        sectionExpanded: true,
        metrics: [.cpu, .memory, .disk],
        snapshot: SystemMonitorSnapshot(cpu: 12.5),
        smcEnabled: false,
        smcUnavailable: false,
        smcUnavailableReason: nil,
        showPeerSummaries: false,
        peers: []
    )
    .frame(width: 280)
    .padding()
}
#endif
