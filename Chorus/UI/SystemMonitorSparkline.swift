import SwiftUI

/// Lightweight Path sparkline — no Charts framework.
struct SystemMonitorSparkline: View {
    var values: [Double?]
    var range: ClosedRange<Double>
    var secondaryValues: [Double?] = []

    var body: some View {
        Canvas { context, size in
            draw(values: values, in: context, size: size, opacity: 1)
            if !secondaryValues.isEmpty {
                draw(values: secondaryValues, in: context, size: size, opacity: 0.45)
            }
        }
        .frame(width: 56, height: 12)
        .accessibilityHidden(true)
    }

    private func draw(
        values: [Double?],
        in context: GraphicsContext,
        size: CGSize,
        opacity: Double
    ) {
        guard values.count > 1 else { return }
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        var path = Path()
        var started = false
        for (index, value) in values.enumerated() {
            guard let value, value.isFinite else {
                started = false
                continue
            }
            let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
            let normalized = (value - range.lowerBound) / span
            let y = size.height * (1 - CGFloat(min(1, max(0, normalized))))
            if started {
                path.addLine(to: CGPoint(x: x, y: y))
            } else {
                path.move(to: CGPoint(x: x, y: y))
                started = true
            }
        }
        context.stroke(
            path,
            with: .color(Color(nsColor: .secondaryLabelColor).opacity(opacity)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        )
    }
}
