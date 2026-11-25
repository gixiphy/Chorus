import SwiftUI

struct MenuBarClockTwoLineView: View {
    var top: String
    var bottom: String

    var body: some View {
        VStack(spacing: 0) {
            Text(top)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
            Text(bottom)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
        }
        .multilineTextAlignment(.center)
        .frame(maxHeight: 22)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("menubar-clock-two-line")
    }
}
