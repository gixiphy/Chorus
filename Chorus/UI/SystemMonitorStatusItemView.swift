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

    /// Pre-rasterized ↑/↓ for the Release path. SwiftUI `Text` arrows often fail
    /// to paint inside the status-item hosting view; `NSViewRepresentable`
    /// NSTextField paints but retriggers replicant snapshots (High 1).
    static let downArrowImage: NSImage = rasterizeArrow("↓")
    static let upArrowImage: NSImage = rasterizeArrow("↑")

    private static func rasterizeArrow(_ glyph: String) -> NSImage {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: arrowFont,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let size = (glyph as NSString).size(withAttributes: attrs)
        let width = max(ceil(size.width), arrowWidth)
        let height = max(ceil(size.height), ceil(arrowFontSize) + 2)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let x = (width - size.width) / 2
            let y = (height - size.height) / 2
            (glyph as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Fixed combined-group value widths (§4.2 / §6.3): each metric uses its widest sample
/// so digit/unit changes never resize `item.length`.
enum StatusValueMetrics {
    static let twoLineFontSize: CGFloat = NetPairMetrics.fontSize
    static let singleLineFontSize: CGFloat = 11

    static func width(samples: [String], fontSize: CGFloat) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        return samples.map { ceil(($0 as NSString).size(withAttributes: attrs).width) }.max() ?? 28
    }

    static let percentSamples = ["100%", "N/A", "—"]
    /// Disk combined/module values are used percent (e.g. 76%), not free capacity.
    static let diskSamples = ["100%", "—"]
    static let batterySamples = ["100%", "—"]
    static let thermalSamples = ["正常", "偏高", "過熱", "999°C", "—"]

    static let percentWidth = width(samples: percentSamples, fontSize: twoLineFontSize)
    static let diskWidth = width(samples: diskSamples, fontSize: twoLineFontSize)
    static let batteryWidth = width(samples: batterySamples, fontSize: twoLineFontSize)
    static let thermalWidth = width(samples: thermalSamples, fontSize: twoLineFontSize)

    static let singlePercentWidth = width(samples: percentSamples, fontSize: singleLineFontSize)
    static let singleDiskWidth = width(samples: diskSamples, fontSize: singleLineFontSize)
    static let singleBatteryWidth = width(samples: batterySamples, fontSize: singleLineFontSize)
    static let singleThermalWidth = width(samples: thermalSamples, fontSize: singleLineFontSize)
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

#if DEBUG
/// Drawn NET rate on the formal status-item button. `.hidden()` / clear textColor
/// must fail visibility locks that read `stringValue` + `isHidden` + `textColor`.
/// DEBUG / test builds only — Release uses SwiftUI `Text` + raster arrows so
/// replicant snapshots never hit `NSViewRepresentable` (High 1).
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
        guard nsView.stringValue != value else { return }
        nsView.stringValue = value
        reportIdealWidthIfNeeded(for: value)
    }

    private func reportIdealWidthIfNeeded(for value: String) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NetPairMetrics.valueFont]
        let width = ceil((value as NSString).size(withAttributes: attrs).width)
        var map = SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] ?? [:]
        map[identifier] = width
        SystemMonitorStatusItemTesting.reportedIdealWidthsByToken[reportToken] = map
    }
}

/// Formal ↑/↓ label beside each NET rate (DEBUG / tests only).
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
        guard nsView.stringValue != glyph else { return }
        nsView.stringValue = glyph
    }
}
#endif

struct SystemMonitorStatusItemView: View {
    var columns: [SystemMonitorStatusColumn]
    var layout: SystemMonitorStatusLayout = .twoLine
    var ring: SystemMonitorRingStyle = .default
    var appearance: SystemMonitorStatusAppearance = .light
    var barHeight: CGFloat
    /// Locked from the status-item button window so glyph cache keys stay stable.
    var backingScale: CGFloat = 2
    /// Isolates geometry reports per hosting refresh (tests read by this token).
    var reportToken: UUID = UUID()

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(columns.enumerated()), id: \.element.stableID) { _, column in
                columnView(column)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: barHeight)
        .modifier(StatusItemGeometryReporting(reportToken: reportToken))
    }

    @ViewBuilder
    private func columnView(_ column: SystemMonitorStatusColumn) -> some View {
        if column.group != nil {
            combinedColumn(column)
        } else if column.isBatteryCapsule || (column.metric == .battery && column.mode != .valueOnly) {
            batteryCapsule(column)
                .frame(height: barHeight)
                .accessibilityLabel(accessibilityLabel(for: column))
        } else if column.metric == .network, column.mode == .iconOnly, let gauge = column.gauge {
            metricGlyph(metric: .network, gauge: gauge)
                .accessibilityLabel(accessibilityLabel(for: column))
        } else if let pair = column.pair, column.mode != .iconOnly {
            HStack(spacing: 2) {
                if column.mode == .iconAndValue, let gauge = column.gauge, let metric = column.metric {
                    metricGlyph(metric: metric, gauge: gauge)
                }
                netPairColumn(pair)
            }
        } else {
            moduleColumn(column)
        }
    }

    @ViewBuilder
    private func combinedColumn(_ column: SystemMonitorStatusColumn) -> some View {
        HStack(spacing: 3) {
            if column.mode != .valueOnly, let rings = column.rings, let group = column.group {
                let glyph = SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: group,
                    rings: rings,
                    ring: ring,
                    appearance: appearance,
                    scale: backingScale
                ))
                Image(nsImage: glyph)
                    .renderingMode(usesAbsoluteCombinedColors(group) ? .original : .template)
                    .frame(
                        width: SystemMonitorStatusGlyphRenderer.combinedSide,
                        height: SystemMonitorStatusGlyphRenderer.combinedSide
                    )
            }
            if column.mode != .iconOnly {
                if layout == .twoLine {
                    VStack(alignment: .leading, spacing: 0) {
                        combinedValueRow(
                            header: column.mode == .valueOnly ? column.header : nil,
                            value: column.value,
                            valueWidth: combinedFixedValueWidth(group: column.group, primary: true),
                            color: combinedPrimaryValueColor(column),
                            isNetwork: column.group == .networkWiFi,
                            down: true
                        )
                        combinedValueRow(
                            header: column.mode == .valueOnly ? column.secondaryHeader : nil,
                            value: column.secondaryValue ?? "",
                            valueWidth: combinedFixedValueWidth(group: column.group, primary: false),
                            color: combinedSecondaryValueColor(column),
                            isNetwork: column.group == .networkWiFi,
                            down: false
                        )
                    }
                } else {
                    HStack(spacing: 2) {
                        if column.mode == .valueOnly {
                            Text(column.header)
                                .font(.system(size: 9, weight: .regular))
                                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        }
                        if column.group == .networkWiFi, let pair = column.pair {
                            netInlineCombined(pair)
                        } else {
                            Text(column.value)
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(combinedPrimaryValueColor(column))
                                .frame(
                                    width: combinedFixedValueWidth(group: column.group, primary: true),
                                    alignment: .trailing
                                )
                                .lineLimit(1)
                            Text("·")
                                .font(.system(size: 9))
                                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            if column.mode == .valueOnly, let secondaryHeader = column.secondaryHeader {
                                Text(secondaryHeader)
                                    .font(.system(size: 9, weight: .regular))
                                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            }
                            Text(column.secondaryValue ?? "")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(combinedSecondaryValueColor(column))
                                .frame(
                                    width: combinedFixedValueWidth(group: column.group, primary: false),
                                    alignment: .trailing
                                )
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .frame(height: barHeight)
        .accessibilityLabel(accessibilityLabel(for: column))
    }

    private func combinedFixedValueWidth(group: SystemMonitorStatusGroup?, primary: Bool) -> CGFloat {
        let single = layout == .singleLine
        switch group {
        case .networkWiFi:
            return NetPairMetrics.valueWidth
        case .cpuGPU:
            return single ? StatusValueMetrics.singlePercentWidth : StatusValueMetrics.percentWidth
        case .memoryDisk:
            if primary {
                return single ? StatusValueMetrics.singlePercentWidth : StatusValueMetrics.percentWidth
            }
            return single ? StatusValueMetrics.singleDiskWidth : StatusValueMetrics.diskWidth
        case .batteryThermal:
            if primary {
                return single ? StatusValueMetrics.singleBatteryWidth : StatusValueMetrics.batteryWidth
            }
            return single ? StatusValueMetrics.singleThermalWidth : StatusValueMetrics.thermalWidth
        case nil:
            return single ? StatusValueMetrics.singlePercentWidth : StatusValueMetrics.percentWidth
        }
    }

    private func usesAbsoluteCombinedColors(_ group: SystemMonitorStatusGroup) -> Bool {
        group == .networkWiFi || group == .batteryThermal
    }

    /// Battery percent stays menu-bar foreground (not thermal tint). Network uses down-link blue.
    /// Single-line cpuGPU / memoryDisk keep threshold tint from column.tint.
    private func combinedPrimaryValueColor(_ column: SystemMonitorStatusColumn) -> Color {
        if column.group == .networkWiFi {
            return Color(nsColor: SystemMonitorStatusGlyphRenderer.networkDownColor)
        }
        if column.group == .batteryThermal {
            return Color(nsColor: .labelColor)
        }
        if layout == .singleLine {
            return tintColor(column.tint)
        }
        return Color(nsColor: .labelColor)
    }

    /// Thermal text uses secondaryTint (works in valueOnly); network uses up-link orange.
    private func combinedSecondaryValueColor(_ column: SystemMonitorStatusColumn) -> Color {
        if column.group == .networkWiFi {
            return Color(nsColor: SystemMonitorStatusGlyphRenderer.networkUpColor)
        }
        if column.group == .batteryThermal {
            return tintColor(column.secondaryTint)
        }
        return Color(nsColor: .labelColor)
    }

    @ViewBuilder
    private func combinedValueRow(
        header: String?,
        value: String,
        valueWidth: CGFloat,
        color: Color,
        isNetwork: Bool,
        down: Bool
    ) -> some View {
        HStack(spacing: 2) {
            if let header {
                Text(header)
                    .font(.system(size: 8, weight: .regular))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
            Text(value)
                .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                .foregroundStyle(color)
                .frame(width: valueWidth, alignment: .trailing)
                .lineLimit(1)
        }
        .frame(height: barHeight / 2, alignment: .center)
        .accessibilityLabel(
            isNetwork
                ? (down ? "下行 \(value)" : "上行 \(value)")
                : "\(header ?? "") \(value)"
        )
    }

    /// Combined single-line network: color only, no ↑↓ arrows.
    @ViewBuilder
    private func netInlineCombined(_ pair: SystemMonitorStatusPair) -> some View {
        HStack(spacing: 2) {
            Text(pair.down)
                .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(nsColor: SystemMonitorStatusGlyphRenderer.networkDownColor))
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .lineLimit(1)
            Text(pair.up)
                .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(nsColor: SystemMonitorStatusGlyphRenderer.networkUpColor))
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .lineLimit(1)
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

    @ViewBuilder
    private func netRow(arrow: String, value: String, id: String) -> some View {
        HStack(spacing: 2) {
            #if DEBUG
            // Tests lock formal NSTextField stringValue / isHidden / textColor.
            NetDirectionField(glyph: arrow, identifier: "\(id)-dir")
                .frame(width: NetPairMetrics.arrowWidth, alignment: .center)
            NetRateValueField(value: value, identifier: id, reportToken: reportToken)
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .chorusRenderProbe("\(id):\(arrow)\(value)")
            #else
            // Release: no NSViewRepresentable — AppKitPlatformViewHost + NSTextField
            // re-dirtied every replicant snapshot and kept the main thread at ~58% CPU.
            Image(nsImage: arrow == "↓" ? NetPairMetrics.downArrowImage : NetPairMetrics.upArrowImage)
                .renderingMode(.template)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: NetPairMetrics.arrowWidth, alignment: .center)
                .accessibilityIdentifier("\(id)-dir")
                .accessibilityLabel(arrow == "↓" ? "下行" : "上行")
            Text(value)
                .font(.system(size: NetPairMetrics.fontSize, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(nsColor: .labelColor))
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .frame(width: NetPairMetrics.valueWidth, alignment: .trailing)
                .accessibilityIdentifier(id)
                .chorusRenderProbe("\(id):\(arrow)\(value)")
            #endif
        }
        .frame(height: barHeight / 2, alignment: .center)
        #if DEBUG
        .background(StatusItemFrameReporter(id: id))
        #endif
    }

    @ViewBuilder
    private func moduleColumn(_ column: SystemMonitorStatusColumn) -> some View {
        HStack(spacing: 2) {
            if column.mode != .valueOnly, let gauge = column.gauge, let metric = column.metric {
                metricGlyph(metric: metric, gauge: gauge)
            }
            if column.mode != .iconOnly {
                if layout == .twoLine && column.mode == .valueOnly {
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
                } else if layout == .twoLine {
                    VStack(spacing: 0) {
                        Text(column.value)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(tintColor(column.tint))
                            .lineLimit(1)
                    }
                } else {
                    HStack(spacing: 2) {
                        if column.mode == .valueOnly {
                            Text(column.header)
                                .font(.system(size: 10, weight: .regular))
                                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        }
                        Text(column.value)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(tintColor(column.tint))
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(height: barHeight)
        .accessibilityLabel(accessibilityLabel(for: column))
    }

    private func metricGlyph(metric: SystemMonitorMetric, gauge: SystemMonitorStatusGauge) -> some View {
        Image(nsImage: SystemMonitorStatusGlyphRenderer.image(for: .init(
            metric: metric,
            gauge: gauge,
            ring: ring,
            appearance: appearance,
            scale: backingScale
        )))
        .frame(width: CGFloat(ring.size.points), height: CGFloat(ring.size.points))
    }

    private func batteryCapsule(_ column: SystemMonitorStatusColumn) -> some View {
        HStack(spacing: 2) {
            if column.mode != .iconOnly {
                Text(column.value)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tintColor(column.tint))
            }
            let fill = CGFloat(column.gauge?.level ?? 0) / 20.0
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(tintColor(column.tint), lineWidth: 1)
                .frame(width: 18, height: 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(tintColor(column.tint))
                        .frame(width: max(0, 14 * fill), height: 6)
                        .padding(.leading, 2)
                }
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
        case .unavailable: return Color(nsColor: .secondaryLabelColor)
        }
    }

    private func accessibilityLabel(for column: SystemMonitorStatusColumn) -> String {
        if column.mode != .iconOnly {
            if let secondary = column.secondaryValue, let secondaryHeader = column.secondaryHeader {
                return "\(column.header) \(column.value) \(secondaryHeader) \(secondary)"
            }
            return "\(column.header) \(column.value)"
        }
        if let gauge = column.gauge {
            switch gauge.kind {
            case .percent, .battery:
                let pct = (gauge.level ?? 0) * 5
                return "\(column.header) 約 \(pct)%"
            case .wifi:
                return "Wi-Fi 訊號 \(gauge.level ?? 0)／4"
            case .networkBars:
                return "下行 等級 \(gauge.level ?? 0)／5 上行 等級 \(gauge.secondaryLevel ?? 0)／5"
            case .thermal:
                return "\(column.header) 等級 \(gauge.level ?? 0)"
            }
        }
        if let rings = column.rings {
            return "\(column.header) \(rings.outer.level ?? 0) \(column.secondaryHeader ?? "") \(rings.inner.level ?? 0)"
        }
        return column.header
    }
}

private extension SystemMonitorStatusColumn {
    var stableID: String {
        if let group { return "group-\(group.rawValue)" }
        if let metric { return "metric-\(metric.rawValue)" }
        return "header-\(header)"
    }
}
