import AppKit
import SwiftUI

/// Menu-bar clock label: optional month icon on the left, one or two date lines on the right.
struct MenuBarClockLabelView: View {
    var icon: NSImage?
    var top: String
    var bottom: String

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: icon.size.width, height: icon.size.height)
                    .accessibilityIdentifier("menubar-clock-month-icon")
            }
            VStack(spacing: 0) {
                Text(top)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                if !bottom.isEmpty {
                    Text(bottom)
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxHeight: 22)
        // Keep child ids (month icon + lines) visible for AX probes.
        .accessibilityIdentifier("menubar-clock-two-line")
    }
}

/// Backwards-compatible alias used by existing two-line tests that still construct the view.
typealias MenuBarClockTwoLineView = MenuBarClockLabelView

extension MenuBarClockLabelView {
    init(top: String, bottom: String) {
        self.init(icon: nil, top: top, bottom: bottom)
    }
}
