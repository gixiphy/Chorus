import SwiftUI

/// Lightweight Path sparkline — Shape stroke only (no Canvas / Charts / Metal path).
struct SystemMonitorSparkline: View {
    var values: [Double?]
    var range: ClosedRange<Double>
    var secondaryValues: [Double?] = []

    var body: some View {
        ZStack {
            SparklineShape(values: values, range: range)
                .stroke(
                    ChorusPanelChrome.primaryText.opacity(0.9),
                    style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
                )
            if !secondaryValues.isEmpty {
                SparklineShape(values: secondaryValues, range: range)
                    .stroke(
                        ChorusPanelChrome.primaryText.opacity(0.45 * 0.9),
                        style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .frame(width: SystemMonitorPanelDesign.sparklineWidth, height: 12)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Pure `Shape` so closing the panel does not retain a Canvas / GraphicsContext tree.
private struct SparklineShape: Shape {
    var values: [Double?]
    var range: ClosedRange<Double>

    func path(in rect: CGRect) -> Path {
        // Compress nil gaps and require ≥3 samples so sparse 5s sampling
        // into 1s buckets cannot paint isolated stub strokes.
        let points = values.compactMap { value -> Double? in
            guard let value, value.isFinite else { return nil }
            return value
        }
        guard points.count >= 3 else { return Path() }
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        // Inset so the 1.25pt stroke stays inside the clipped frame (gap\\S lock).
        let inset: CGFloat = 1
        let drawWidth = max(rect.width - inset * 2, 1)
        let drawHeight = max(rect.height - inset * 2, 1)
        var path = Path()
        for (index, value) in points.enumerated() {
            let x = rect.minX + inset + drawWidth * CGFloat(index) / CGFloat(points.count - 1)
            let normalized = (value - range.lowerBound) / span
            let y = rect.minY + inset + drawHeight * (1 - CGFloat(min(1, max(0, normalized))))
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
