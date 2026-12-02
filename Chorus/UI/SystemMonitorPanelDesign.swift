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
        /// Aligned with `ChorusPanelChrome` so monitor text stays AA on opaque fills.
        static var primaryText: Color { ChorusPanelChrome.primaryText }
        static var secondaryText: Color { ChorusPanelChrome.secondaryText }
        static var tertiaryText: Color { ChorusPanelChrome.secondaryText.opacity(0.85) }
        static let separator = Color(nsColor: .separatorColor)
        static var accent: Color { Color(nsColor: .controlAccentColor) }
        /// Track behind bars — readable in light and dark on opaque panels.
        static var track: Color { ChorusPanelChrome.barTrack }
        /// Top-processes "注意" tier. Light uses a darker amber: systemOrange is ~2:1 on white.
        static let warn = Color(nsColor: adaptive(
            light: NSColor(srgbRed: 0xB4 / 255, green: 0x53 / 255, blue: 0x09 / 255, alpha: 1),
            dark: NSColor(srgbRed: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255, alpha: 1)
        ))
        /// Top-processes "偏高" tier.
        static let hot = Color(nsColor: adaptive(
            light: NSColor(srgbRed: 0xC8 / 255, green: 0x10 / 255, blue: 0x2E / 255, alpha: 1),
            dark: NSColor(srgbRed: 0xFF / 255, green: 0x5A / 255, blue: 0x4F / 255, alpha: 1)
        ))

        private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }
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
    /// Headline / value column width so long plain-language copy cannot
    /// expand the 320pt panel past its fixed width.
    static var headlineMaxWidth: CGFloat { Row.valueWidth }
    static let detailValueMaxWidth: CGFloat = 160
    static let sparklineWidth: CGFloat = 48

    /// Fixed columns of a panel header row:
    /// `inset | chevron | icon | label | trend | value | inset`, separated by `columnGap`.
    /// Every row (modules, SMC, other devices) uses the same columns, so trend lines
    /// start at the same x with the same width and values share one trailing edge.
    enum Row {
        static let columnGap: CGFloat = Space.s
        static let chevronWidth: CGFloat = Space.m
        static let iconWidth: CGFloat = Space.xl
        /// Fits the longest label (「高佔用程序」, 13pt semibold) without truncation.
        static let labelWidth: CGFloat = 70
        static let trendWidth: CGFloat = sparklineWidth

        /// Panel x where the trend column (sparkline or caption) starts.
        static var trendLeading: CGFloat {
            Space.panelInset + chevronWidth + iconWidth + labelWidth + 3 * columnGap
        }

        /// Panel x where the value column starts.
        static var valueLeading: CGFloat { trendLeading + trendWidth + columnGap }

        /// Panel x where every value ends (trailing aligned).
        static var valueTrailing: CGFloat { panelWidth - Space.panelInset }

        static var valueWidth: CGFloat { valueTrailing - valueLeading }
    }
}
