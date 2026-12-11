import ChorusCore
import SwiftUI

/// Shared detail-panel 24-hour history chart.
struct SystemMonitorDetailHistory: View {
    enum ValueFormat: Sendable {
        case percent
        case rate
        case temperature
    }

    let series: SystemMonitorHistory.Series
    let history: SystemMonitorHistory
    var secondarySeries: SystemMonitorHistory.Series? = nil
    var range: ClosedRange<Double> = 0...100
    var valueFormat: ValueFormat = .percent
    var accessibilityIdentifier: String = "monitor-detail-history"

    static let window: SystemMonitorHistory.DetailWindow = .day

    var body: some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            chart
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .clipped()
                .accessibilityIdentifier("\(accessibilityIdentifier)-chart")
                .background {
                    DetailHistoryIdentifierAnchor(identifier: "\(accessibilityIdentifier)-chart")
                }

            HStack(alignment: .center, spacing: SystemMonitorPanelDesign.Space.s) {
                Spacer(minLength: 0)
                statsLabel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var chartRange: ClosedRange<Double> {
        switch valueFormat {
        case .percent:
            return range
        case .temperature:
            guard let stats = history.detailStatistics(for: series, window: Self.window) else {
                return SMCSensorPolicy.temperatureMinCelsius...SMCSensorPolicy.temperatureMaxCelsius
            }
            let padding = max(2, (20 - (stats.max - stats.min)) / 2)
            return (stats.min - padding)...(stats.max + padding)
        case .rate:
            return history.detailRateRange(
                primary: series,
                secondary: secondarySeries,
                window: Self.window
            )
        }
    }

    @ViewBuilder
    private var chart: some View {
        let primary = history.detailValues(for: series, window: Self.window)
        let secondary = secondarySeries.map { history.detailValues(for: $0, window: Self.window) } ?? []
        let plotRange = chartRange
        let ready = SystemMonitorHistory.drawableAdjacentPairCount(
            primary,
            maxBridgeableEmptyBuckets: 0
        ) >= 1
        ZStack {
            if ready {
                DetailHistoryShape(
                    values: primary,
                    range: plotRange,
                    maxBridgeableEmptyBuckets: 0
                )
                    .stroke(
                        ChorusPanelChrome.primaryText.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                if SystemMonitorHistory.drawableAdjacentPairCount(
                    secondary,
                    maxBridgeableEmptyBuckets: 0
                ) >= 1 {
                    DetailHistoryShape(
                        values: secondary,
                        range: plotRange,
                        maxBridgeableEmptyBuckets: 0
                    )
                        .stroke(
                            ChorusPanelChrome.primaryText.opacity(0.4),
                            style: StrokeStyle(
                                lineWidth: 1.25,
                                lineCap: .round,
                                lineJoin: .round,
                                dash: [3, 3]
                            )
                        )
                }
            } else {
                Text(SystemMonitorDetailStrings.warmingUp)
                    .font(SystemMonitorPanelDesign.Text.caption)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private var statsLabel: some View {
        if let stats = history.detailStatistics(for: series, window: Self.window) {
            let statsText = SystemMonitorDetailStrings.historyStats(
                min: formatStat(stats.min),
                avg: formatStat(stats.average),
                max: formatStat(stats.max)
            )
            Text(statsText)
            .font(SystemMonitorPanelDesign.Text.micro)
            .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityIdentifier("\(accessibilityIdentifier)-stats")
            .background {
                DetailHistoryIdentifierAnchor(
                    identifier: "\(accessibilityIdentifier)-stats",
                    value: statsText
                )
            }
        } else {
            Text(SystemMonitorDetailStrings.warmingUp)
                .font(SystemMonitorPanelDesign.Text.micro)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                .lineLimit(1)
        }
    }

    private func formatStat(_ value: Double) -> String {
        switch valueFormat {
        case .percent:
            return SystemMonitorFormatting.percent(value)
        case .rate:
            return SystemMonitorFormatting.rate(value)
        case .temperature:
            return SystemMonitorThermalPanel.temperatureText(value)
        }
    }
}

/// Non-drawing probe anchor. SwiftUI `.accessibilityIdentifier` on Shape/Text
/// is not visible to `AccessibilityRenderProbe` in this app; sparkline frames
/// use the same NSViewRepresentable pattern.
private struct DetailHistoryIdentifierAnchor: NSViewRepresentable {
    var identifier: String
    var value: String?

    func makeNSView(context: Context) -> DetailHistoryIdentifierAnchorView {
        let view = DetailHistoryIdentifierAnchorView()
        view.apply(identifier: identifier, value: value)
        return view
    }

    func updateNSView(_ nsView: DetailHistoryIdentifierAnchorView, context: Context) {
        nsView.apply(identifier: identifier, value: value)
    }
}

private final class DetailHistoryIdentifierAnchorView: NSView {
    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        wantsLayer = false
        setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(identifier: String, value: String?) {
        setAccessibilityIdentifier(identifier)
        setAccessibilityValue(value)
    }
}

/// Detail chart shape: time-based X; short empty runs (normal sampling) are
/// bridged; longer nil runs break the stroke (true gaps / missed samples).
private struct DetailHistoryShape: Shape {
    var values: [Double?]
    var range: ClosedRange<Double>
    var maxBridgeableEmptyBuckets: Int = 0

    func path(in rect: CGRect) -> Path {
        guard values.count >= 2 else { return Path() }
        let inset: CGFloat = 1
        let drawWidth = max(rect.width - inset * 2, 1)
        let drawHeight = max(rect.height - inset * 2, 1)
        var path = Path()
        var drawing = false
        var emptyRun = 0
        let last = CGFloat(max(values.count - 1, 1))
        for (index, value) in values.enumerated() {
            guard let value, value.isFinite else {
                emptyRun += 1
                if emptyRun > maxBridgeableEmptyBuckets {
                    drawing = false
                }
                continue
            }
            emptyRun = 0
            let x = rect.minX + inset + drawWidth * CGFloat(index) / last
            let unit = SystemMonitorHistory.detailNormalizedUnit(value: value, range: range)
            let y = rect.minY + inset + drawHeight * (1 - CGFloat(unit))
            let point = CGPoint(x: x, y: y)
            if drawing {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                drawing = true
            }
        }
        return path
    }
}
