import AppKit
import ChorusCore
import SwiftUI

struct SystemMonitorStatusItemView: View {
    var columns: [SystemMonitorStatusColumn]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                if column.isBatteryCapsule {
                    batteryCapsule(column)
                } else {
                    VStack(spacing: 0) {
                        Text(column.header)
                            .font(.system(size: 8, weight: .regular))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .accessibilityIdentifier("status-item-header-\(column.header)")
                        Text(column.value)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(tintColor(column.tint))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .accessibilityIdentifier("status-item-value-\(column.header)")
                            .chorusRenderProbe("status-item-value-\(column.header):\(column.value)")
                    }
                    .frame(minWidth: 28)
                }
            }
        }
        .padding(.horizontal, 4)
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
