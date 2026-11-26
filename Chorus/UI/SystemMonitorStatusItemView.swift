import AppKit
import ChorusCore
import SwiftUI

/// Fixed NET pair metrics for menu-bar two-row layout.
/// Speed tiers and two-row layout adapted from exelban/stats
/// (Kit/helpers.swift Units.getReadableTuple, Kit/Widgets/Speed.swift drawTwoRows)
/// https://github.com/exelban/stats @ c5051a9abd6d62ab4ab49a358bbbdb8a44136f38
/// SPDX-License-Identifier: MIT — Copyright (c) 2019 Serhiy Mytrovtsiy
enum NetPairMetrics {
    static let fontSize: CGFloat = 9

    static var valueFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
    }

    /// Widest menuBarRate sample → fixed trailing value column.
    static let valueWidth: CGFloat = {
        let samples = [
            "999 B/s", "999 KB/s", "99.9 MB/s", "999 MB/s", "9.9 GB/s", "999.9 TB/s",
        ]
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let widest = samples.map { ceil(($0 as NSString).size(withAttributes: attrs).width) }.max() ?? 48
        return widest
    }()
}

/// Optional frame sink for formal status-item geometry tests (panel-local coordinates).
@MainActor
enum SystemMonitorStatusItemTesting {
    static var reportedFramesByToken: [UUID: [String: CGRect]] = [:]
    static var reportedIdealWidthsByToken: [UUID: [String: CGFloat]] = [:]
}

private struct StatusItemFrameReporter: View {
    let id: String

    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: StatusItemFramePreferenceKey.self,
                value: [id: geo.frame(in: .named("status-item-root"))]
            )
        }
    }
}

private struct StatusItemFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct SystemMonitorStatusItemView: View {
    var columns: [SystemMonitorStatusColumn]
    var barHeight: CGFloat
    /// Isolates geometry reports per hosting refresh (tests read by this token).
    var reportToken: UUID = UUID()

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                if column.isBatteryCapsule {
                    batteryCapsule(column)
                        .frame(height: barHeight)
                } else if let pair = column.pair {
                    netPairColumn(pair)
                } else {
                    standardColumn(column)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: barHeight)
        .coordinateSpace(name: "status-item-root")
        .onPreferenceChange(StatusItemFramePreferenceKey.self) { frames in
            SystemMonitorStatusItemTesting.reportedFramesByToken[reportToken] = frames
        }
    }

    @ViewBuilder
    private func netPairColumn(_ pair: SystemMonitorStatusPair) -> some View {
        VStack(spacing: 0) {
            netRow(arrow: "↓", value: pair.down, id: "status-item-net-down")
            netRow(arrow: "↑", value: pair.up, id: "status-item-net-up")
        }
        .frame(height: barHeight)
    }

    private func netRow(arrow: String, value: String, id: String) -> some View {
        HStack(spacing: 2) {
            Text(arrow)
                .font(.system(size: NetPairMetrics.fontSize))
                .foregroundStyle(Color(nsColor: .labelColor))
            Text(value)
                .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                var map = SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] ?? [:]
                                map[id] = geo.size.width
                                SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] = map
                            }
                            .onChange(of: value) { _, _ in
                                var map = SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] ?? [:]
                                map[id] = geo.size.width
                                SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] = map
                            }
                    }
                )
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .chorusRenderProbe("\(id):\(arrow)\(value)")
                .accessibilityIdentifier(id)
        }
        .frame(height: barHeight / 2, alignment: .center)
        .background(StatusItemFrameReporter(id: id))
    }

    private func standardColumn(_ column: SystemMonitorStatusColumn) -> some View {
        VStack(spacing: 0) {
            Text(column.header)
                .font(.system(size: 8, weight: .regular))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .accessibilityIdentifier("status-item-header-\(column.header)")
            Text(column.value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(tintColor(column.tint))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .accessibilityIdentifier("status-item-value-\(column.header)")
                .chorusRenderProbe("status-item-value-\(column.header):\(column.value)")
        }
        .frame(minWidth: 28)
        .frame(height: barHeight)
    }

    private func batteryCapsule(_ column: SystemMonitorStatusColumn) -> some View {
        HStack(spacing: 2) {
            Text(column.value)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(tintColor(column.tint))
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(tintColor(column.tint), lineWidth: 1)
                .frame(width: 18, height: 10)
                .overlay(alignment: .trailing) {
                    Capsule()
                        .fill(tintColor(column.tint))
                        .frame(width: 2, height: 4)
                        .offset(x: 3)
                }
        }
    }

    private func tintColor(_ tint: SystemMonitorStatusItemTint) -> Color {
        switch tint {
        case .primary: return Color(nsColor: .labelColor)
        case .secondary: return Color(nsColor: .secondaryLabelColor)
        case .warning: return Color(nsColor: .systemOrange)
        case .critical: return Color(nsColor: .systemRed)
        }
    }
}
