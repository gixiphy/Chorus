import AppKit
import SwiftUI

/// Shared floating-panel surface: opaque enough that content behind the panel
/// does not read through, with light/dark fills and AA-minded text tokens.
enum ChorusPanelChrome {
    /// Resolved panel fill for the given appearance (alpha must stay ≥0.99).
    static func fillNSColor(for appearance: NSAppearance) -> NSColor {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(calibratedWhite: 0.13, alpha: 1)
            : NSColor(calibratedWhite: 0.98, alpha: 1)
    }

    /// Resolved secondary text for the given appearance (must keep ≥4.5:1 on fill).
    static func secondaryTextNSColor(for appearance: NSAppearance) -> NSColor {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // Dark: ~#B8B8B8 on #212121 → ~8:1; Light: ~#5C5C5C on #FAFAFA → ~7:1.
        return dark
            ? NSColor(calibratedWhite: 0.72, alpha: 1)
            : NSColor(calibratedWhite: 0.36, alpha: 1)
    }

    /// Panel fill (fully opaque) — follows light / dark aqua so content behind never reads through.
    static var fill: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            fillNSColor(for: appearance)
        })
    }

    /// Primary body text — system label (passes AA on `fill`).
    static var primaryText: Color { Color(nsColor: .labelColor) }

    /// Secondary / caption text tuned for ≥4.5:1 on `fill` in light and dark.
    static var secondaryText: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            secondaryTextNSColor(for: appearance)
        })
    }

    /// Track behind usage bars — visible on opaque light and dark fills.
    static var barTrack: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark
                ? NSColor(white: 1, alpha: 0.28)
                : NSColor(white: 0, alpha: 0.22)
        })
    }

    /// Filled portion of usage / progress bars.
    static var barFill: Color { primaryText.opacity(0.88) }

    /// Corner radius for free-floating overlays (Dock, OSD).
    static let overlayCornerRadius: CGFloat = 14
}

extension View {
    /// Opaque adaptive fill for MenuBarExtra / NSPopover / floating panels.
    func chorusPanelSurface(cornerRadius: CGFloat = 0) -> some View {
        modifier(ChorusPanelSurfaceModifier(cornerRadius: cornerRadius))
    }
}

private struct ChorusPanelSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                if cornerRadius > 0 {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(ChorusPanelChrome.fill)
                } else {
                    Rectangle()
                        .fill(ChorusPanelChrome.fill)
                }
            }
    }
}
