import ChorusCore
import SwiftUI

/// Shared detail-panel history chart with 5-minute / 24-hour window toggle.
struct SystemMonitorDetailHistory: View {
    let series: SystemMonitorHistory.Series
    let history: SystemMonitorHistory
    var secondarySeries: SystemMonitorHistory.Series? = nil
    var range: ClosedRange<Double> = 0...100
    var accessibilityIdentifier: String = "monitor-detail-history"

    @State private var window: SystemMonitorHistory.DetailWindow = .recent

    var body: some View {
        VStack(alignment: .leading, spacing: SystemMonitorPanelDesign.Space.xs) {
            chart
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .clipped()
                .accessibilityIdentifier("\(accessibilityIdentifier)-chart")

            HStack(alignment: .center, spacing: SystemMonitorPanelDesign.Space.s) {
                Picker(selection: $window) {
                    Text(verbatim: SystemMonitorDetailStrings.historyRecent)
                        .tag(SystemMonitorHistory.DetailWindow.recent)
                    Text(verbatim: SystemMonitorDetailStrings.historyDay)
                        .tag(SystemMonitorHistory.DetailWindow.day)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 140)
                .accessibilityIdentifier("\(accessibilityIdentifier)-window")

                Spacer(minLength: 0)
                statsLabel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    @ViewBuilder
    private var chart: some View {
        let primary = history.detailValues(for: series, window: window)
        let secondary = secondarySeries.map { history.detailValues(for: $0, window: window) } ?? []
        let bridge = window == .recent
            ? SystemMonitorHistory.recentMaxBridgeableEmptyBuckets
            : 0
        let ready = SystemMonitorHistory.drawableAdjacentPairCount(
            primary,
            maxBridgeableEmptyBuckets: bridge
        ) >= 1
        ZStack {
            if ready {
                DetailHistoryShape(
                    values: primary,
                    range: range,
                    maxBridgeableEmptyBuckets: bridge
                )
                    .stroke(
                        ChorusPanelChrome.primaryText.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                if SystemMonitorHistory.drawableAdjacentPairCount(
                    secondary,
                    maxBridgeableEmptyBuckets: bridge
                ) >= 1 {
                    DetailHistoryShape(
                        values: secondary,
                        range: range,
                        maxBridgeableEmptyBuckets: bridge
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
                Text(verbatim: SystemMonitorDetailStrings.warmingUp)
                    .font(SystemMonitorPanelDesign.Text.caption)
                    .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private var statsLabel: some View {
        if let stats = history.detailStatistics(for: series, window: window) {
            Text(verbatim: SystemMonitorDetailStrings.historyStats(
                min: SystemMonitorFormatting.percent(stats.min),
                avg: SystemMonitorFormatting.percent(stats.average),
                max: SystemMonitorFormatting.percent(stats.max)
            ))
            .font(SystemMonitorPanelDesign.Text.micro)
            .foregroundStyle(SystemMonitorPanelDesign.Palette.secondaryText)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityIdentifier("\(accessibilityIdentifier)-stats")
        } else {
            Text(verbatim: SystemMonitorDetailStrings.warmingUp)
                .font(SystemMonitorPanelDesign.Text.micro)
                .foregroundStyle(SystemMonitorPanelDesign.Palette.tertiaryText)
                .lineLimit(1)
        }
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
        let span = max(range.upperBound - range.lowerBound, 0.0001)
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
            let normalized = (value - range.lowerBound) / span
            let y = rect.minY + inset + drawHeight * (1 - CGFloat(min(1, max(0, normalized))))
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
