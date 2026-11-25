import AppKit
import SwiftUI

/// Chorus-owned visual tokens for the system-monitor panel.
/// Layout/interaction inspired by AirStats (MIT, Byren Cheema) panel design;
/// values and code are rewritten for Chorus — no upstream source copied.
enum SystemMonitorPanelDesign {
    enum Space {
        static let hairline: CGFloat = 1
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 8
        static let l: CGFloat = 12
        static let xl: CGFloat = 16
        static let panelInset: CGFloat = 14
        static let rowGap: CGFloat = 12
    }

    enum Text {
        static let sectionHeader = Font.system(size: 11, weight: .semibold)
        static let label = Font.system(size: 11, weight: .regular)
        static let value = Font.system(size: 11, weight: .medium).monospacedDigit()
        static let headline = Font.system(size: 20, weight: .medium).monospacedDigit()
        static let caption = Font.system(size: 10, weight: .regular)
        static let micro = Font.system(size: 9, weight: .regular)
    }

    enum Palette {
        static let primaryText = Color(nsColor: .labelColor)
        static let secondaryText = Color(nsColor: .secondaryLabelColor)
        static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
        static let separator = Color(nsColor: .separatorColor)
        static var accent: Color { Color(nsColor: .controlAccentColor) }
        /// Track behind bars — readable in light and dark.
        static let track = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 1, alpha: 0.24)
                : NSColor(white: 0, alpha: 0.25)
        })
    }

    enum Radius {
        static let control: CGFloat = 6
        static let bar: CGFloat = 2.5
    }

    enum Motion {
        static let disclosure = Animation.easeOut(duration: 0.18)
        static let hover = Animation.easeOut(duration: 0.12)

        static func respectingAccessibility(_ animation: Animation) -> Animation? {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation
        }
    }

    static let panelWidth: CGFloat = 320
    /// Headline / value column upper bound so long plain-language copy cannot
    /// expand the 320pt panel past its fixed width.
    static let headlineMaxWidth: CGFloat = 120
    static let detailValueMaxWidth: CGFloat = 160
    static let sparklineWidth: CGFloat = 48
}
