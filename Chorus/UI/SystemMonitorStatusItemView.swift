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
    /// Matches CPU/MEM header weight so ↑/↓ read as labels, not values.
    static let arrowFontSize: CGFloat = 8

    static var valueFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
    }

    static var arrowFont: NSFont {
        NSFont.systemFont(ofSize: arrowFontSize, weight: .regular)
    }

    /// Fixed leading glyph column so rate unit changes do not shift the pair width.
    static let arrowWidth: CGFloat = {
        let attrs: [NSAttributedString.Key: Any] = [.font: arrowFont]
        let widest = ["↓", "↑"].map { ceil(($0 as NSString).size(withAttributes: attrs).width) }.max() ?? 8
        return max(widest, 8)
    }()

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

#if DEBUG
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

private struct StatusItemGeometryReporting: ViewModifier {
    var reportToken: UUID

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "status-item-root")
            .onPreferenceChange(StatusItemFramePreferenceKey.self) { frames in
                SystemMonitorStatusItemTesting.reportedFramesByToken[reportToken] = frames
            }
    }
}
#else
private struct StatusItemGeometryReporting: ViewModifier {
    var reportToken: UUID

    func body(content: Content) -> some View {
        content
    }
}
#endif

/// Drawn NET rate on the formal status-item button. `.hidden()` / clear textColor
/// must fail visibility locks that read `stringValue` + `isHidden` + `textColor`.
/// Ideal-width reporting is DEBUG-only so Release high-frequency path does not
/// write test statics during replicant snapshots.
private struct NetRateValueField: NSViewRepresentable {
    var value: String
    var identifier: String
    var reportToken: UUID

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = NetPairMetrics.valueFont
        field.textColor = .labelColor
        field.alignment = .right
        field.lineBreakMode = .byClipping
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.setAccessibilityIdentifier(identifier)
        reportIdealWidthIfNeeded(for: value)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != value {
            nsView.stringValue = value
        }
        nsView.font = NetPairMetrics.valueFont
        nsView.textColor = .labelColor
        nsView.setAccessibilityIdentifier(identifier)
        reportIdealWidthIfNeeded(for: value)
    }

    private func reportIdealWidthIfNeeded(for value: String) {
        #if DEBUG
        let attrs: [NSAttributedString.Key: Any] = [.font: NetPairMetrics.valueFont]
        let width = ceil((value as NSString).size(withAttributes: attrs).width)
        var map = SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] ?? [:]
        map[identifier] = width
        SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] = map
        #else
        _ = value
        #endif
    }
}

/// Formal ↑/↓ label beside each NET rate. SwiftUI `Text` glyphs often fail to
/// paint inside the status-item hosting view; NSTextField matches CPU/MEM
/// header styling with semantic secondaryLabelColor.
private struct NetDirectionField: NSViewRepresentable {
    var glyph: String
    var identifier: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: glyph)
        field.font = NetPairMetrics.arrowFont
        field.textColor = .secondaryLabelColor
        field.alignment = .center
        field.lineBreakMode = .byClipping
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(glyph == "↓" ? "下行" : "上行")
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != glyph {
            nsView.stringValue = glyph
        }
        nsView.font = NetPairMetrics.arrowFont
        nsView.textColor = .secondaryLabelColor
        nsView.setAccessibilityIdentifier(identifier)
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
        .modifier(StatusItemGeometryReporting(reportToken: reportToken))
    }

    @ViewBuilder
    private func netPairColumn(_ pair: SystemMonitorStatusPair) -> some View {
        VStack(spacing: 0) {
            netRow(arrow: "↓", value: pair.down, id: "status-item-net-down")
            netRow(arrow: "↑", value: pair.up, id: "status-item-net-up")
        }
        .frame(height: barHeight)
    }

    @ViewBuilder
    private func netRow(arrow: String, value: String, id: String) -> some View {
        HStack(spacing: 2) {
            // Formal NSTextField — SwiftUI Text arrows do not reliably paint in
            // the status-item hosting view (same reason rates use NSTextField).
            NetDirectionField(glyph: arrow, identifier: "\(id)-dir")
                .frame(width: NetPairMetrics.arrowWidth, alignment: .center)
            NetRateValueField(value: value, identifier: id, reportToken: reportToken)
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .chorusRenderProbe("\(id):\(arrow)\(value)")
        }
        .frame(height: barHeight / 2, alignment: .center)
        #if DEBUG
        .background(StatusItemFrameReporter(id: id))
        #endif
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
