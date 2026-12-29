import AppKit
import ChorusCore
import SwiftUI

struct SystemMonitorPeerRows: View {
    let show: Bool
    let peers: [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if show, !peers.isEmpty {
            VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.s) {
                ForEach(peers, id: \.peerID) { peer in
                    peerCard(peer)
                }
            }
        }
    }

    private var statusAppearance: SystemMonitorStatusAppearance {
        colorScheme == .dark ? .dark : .light
    }

    private func peerCard(
        _ peer: (peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)
    ) -> some View {
        let columns = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: peer.summary)
        return VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            HStack(spacing: SystemMonitorPanelDesign.Space.s) {
                Image(systemName: "laptopcomputer")
                    .font(SystemMonitorPanelDesign.Text.sectionHeader)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                Text(peer.deviceName)
                    .font(SystemMonitorPanelDesign.Text.label)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: SystemMonitorPanelDesign.Space.s)
                Text(ageText(peer.ageSeconds))
                    .font(SystemMonitorPanelDesign.Text.caption)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .monospacedDigit()
            }
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                    if index > 0 {
                        Spacer(minLength: SystemMonitorPanelDesign.Space.m)
                    }
                    peerCombinedColumn(column)
                }
            }
            .accessibilityElement(children: .contain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(peer.deviceName)，\(ageText(peer.ageSeconds))")
    }

    @ViewBuilder
    private func peerCombinedColumn(_ column: SystemMonitorStatusColumn) -> some View {
        HStack(spacing: 3) {
            if let rings = column.rings, let group = column.group {
                let glyph = SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: group,
                    rings: rings,
                    ring: .default,
                    appearance: statusAppearance,
                    scale: NSScreen.main?.backingScaleFactor ?? 2
                ))
                Image(nsImage: glyph)
                    .renderingMode(usesAbsoluteCombinedColors(group) ? .original : .template)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.primaryText)
                    .frame(
                        width: SystemMonitorStatusGlyphRenderer.combinedSide,
                        height: SystemMonitorStatusGlyphRenderer.combinedSide
                    )
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(column.value)
                    .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                    .foregroundStyle(primaryValueColor(column))
                    .lineLimit(1)
                Text(column.secondaryValue ?? "")
                    .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                    .foregroundStyle(secondaryValueColor(column))
                    .lineLimit(1)
            }
        }
        .accessibilityLabel(peerAccessibilityLabel(column))
    }

    private func usesAbsoluteCombinedColors(_ group: SystemMonitorStatusGroup) -> Bool {
        switch group {
        case .networkWiFi, .batteryThermal:
            return true
        case .cpuGPU, .memoryDisk:
            // Peer rows use `.default` ring (status mode).
            return true
        }
    }

    private func primaryValueColor(_ column: SystemMonitorStatusColumn) -> Color {
        if column.group == .networkWiFi {
            return Color(nsColor: SystemMonitorStatusGlyphRenderer.networkDownColor)
        }
        if column.group == .cpuGPU || column.group == .memoryDisk {
            // Peer strip is value+icon two-line; keep label for two-line ring style,
            // but status color still applies when valueOnly (no rings).
            if column.mode == .valueOnly {
                return Color(nsColor: SystemMonitorStatusPalette.menuBar(
                    column.tint, colorMode: .status, isText: true
                ))
            }
            return SystemMonitorPanelDesign.Palette.primaryText
        }
        return SystemMonitorPanelDesign.Palette.primaryText
    }

    private func secondaryValueColor(_ column: SystemMonitorStatusColumn) -> Color {
        if column.group == .networkWiFi {
            return Color(nsColor: SystemMonitorStatusGlyphRenderer.networkUpColor)
        }
        // Battery/thermal text: same threshold tint path as the local status item.
        if column.group == .batteryThermal {
            return tintColor(column.secondaryTint)
        }
        if column.group == .cpuGPU || column.group == .memoryDisk {
            if column.mode == .valueOnly {
                return Color(nsColor: SystemMonitorStatusPalette.menuBar(
                    column.secondaryTint, colorMode: .status, isText: true
                ))
            }
            return SystemMonitorPanelDesign.Palette.primaryText
        }
        return SystemMonitorPanelDesign.Palette.primaryText
    }

    private func tintColor(_ tint: SystemMonitorStatusItemTint) -> Color {
        switch tint {
        case .primary:
            return SystemMonitorPanelDesign.Palette.primaryText
        case .secondary:
            return SystemMonitorPanelDesign.Palette.secondaryText
        case .warning:
            return Color(nsColor: .systemOrange)
        case .critical:
            return Color(nsColor: .systemRed)
        case .unavailable:
            return SystemMonitorPanelDesign.Palette.tertiaryText
        case .normal:
            return Color(nsColor: SystemMonitorStatusPalette.normal)
        case .caution:
            return Color(nsColor: SystemMonitorStatusPalette.caution)
        }
    }

    private func peerAccessibilityLabel(_ column: SystemMonitorStatusColumn) -> String {
        let secondary = column.secondaryValue.map { " \($0)" } ?? ""
        if column.group == .networkWiFi {
            return "下行 \(column.value) 上行\(secondary)"
        }
        return "\(column.header) \(column.value)\(secondary)"
    }

    private func ageText(_ age: Double) -> String {
        let seconds = max(0, Int(age.rounded()))
        return "\(seconds) 秒前"
    }
}

#if DEBUG
#Preview("其他裝置") {
    SystemMonitorPeerRows(
        show: true,
        peers: [
            (
                peerID: "p1",
                deviceName: "書房的 Mac",
                summary: SystemSummary(
                    sampledAt: Date(),
                    cpu: 26,
                    gpu: 31,
                    memoryUsedPercent: 80,
                    diskUsedPercent: 76,
                    networkDown: 51_000,
                    networkUp: 16_000,
                    batteryPercent: 91,
                    isCharging: false,
                    thermal: .nominal
                ),
                ageSeconds: 3
            ),
        ]
    )
    .frame(width: 420)
    .padding()
    .chorusPanelSurface()
}
#endif
