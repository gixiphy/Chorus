import SwiftUI

/// Lightweight Path sparkline — no Charts framework.
struct SystemMonitorSparkline: View {
    var values: [Double?]
    var range: ClosedRange<Double>
    var secondaryValues: [Double?] = []

    var body: some View {
        Canvas { context, size in
            // Paint opaque panel fill first so empty / sparse canvases match row chrome
            // under bitmap probes (clear Canvas pixels otherwise disagree with fill).
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(ChorusPanelChrome.fill)
            )
            draw(values: values, in: context, size: size, opacity: 1)
            if !secondaryValues.isEmpty {
                draw(values: secondaryValues, in: context, size: size, opacity: 0.45)
            }
        }
        .frame(width: SystemMonitorPanelDesign.sparklineWidth, height: 12)
        .clipped()
        .accessibilityHidden(true)
    }

    private func draw(
        values: [Double?],
        in context: GraphicsContext,
        size: CGSize,
        opacity: Double
    ) {
        // Compress nil gaps and require ≥3 samples so sparse 5s sampling
        // into 1s buckets cannot paint isolated stub strokes.
        let points = values.compactMap { value -> Double? in
            guard let value, value.isFinite else { return nil }
            return value
        }
        guard points.count >= 3 else { return }
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        var path = Path()
        for (index, value) in points.enumerated() {
            let x = size.width * CGFloat(index) / CGFloat(points.count - 1)
            let normalized = (value - range.lowerBound) / span
            let y = size.height * (1 - CGFloat(min(1, max(0, normalized))))
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.stroke(
            path,
            with: .color(ChorusPanelChrome.primaryText.opacity(opacity * 0.9)),
            style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
        )
    }
}
