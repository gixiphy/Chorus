import AppKit
import ChorusCore
import SwiftUI

/// Shared green / yellow / red palette for CPU / GPU / memory / disk status colors.
enum SystemMonitorStatusPalette {
    static let normal = NSColor(name: "SystemMonitorStatusNormal") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)
            : NSColor(srgbRed: 0x24 / 255, green: 0x8A / 255, blue: 0x3D / 255, alpha: 1)
    }

    static let caution = NSColor(name: "SystemMonitorStatusCaution") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0xFF / 255, green: 0xD6 / 255, blue: 0x0A / 255, alpha: 1)
            : NSColor(srgbRed: 0x9C / 255, green: 0x7A / 255, blue: 0x00 / 255, alpha: 1)
    }

    /// Menu-bar tint. Glyphs in monochrome always return `labelColor`.
    static func menuBar(
        _ tint: SystemMonitorStatusItemTint,
        colorMode: SystemMonitorRingColorMode,
        isText: Bool
    ) -> NSColor {
        if !isText, colorMode == .monochrome {
            return .labelColor
        }
        switch tint {
        case .normal:
            return colorMode == .status ? normal : .labelColor
        case .caution:
            return caution
        case .critical:
            return .systemRed
        case .warning:
            return .systemOrange
        case .primary:
            return .labelColor
        case .secondary, .unavailable:
            return .secondaryLabelColor
        }
    }

    /// Panel SwiftUI color; nil means keep the caller's existing color.
    static func panel(_ tint: SystemMonitorStatusItemTint) -> Color? {
        switch tint {
        case .normal:
            return Color(nsColor: normal)
        case .caution:
            return Color(nsColor: caution)
        case .critical:
            return SystemMonitorPanelDesign.Palette.hot
        case .primary, .secondary, .warning, .unavailable:
            return nil
        }
    }

    /// Panel `NSColor` for AppKit text fields; nil means keep `.labelColor`.
    static func panelNSColor(_ tint: SystemMonitorStatusItemTint) -> NSColor? {
        switch tint {
        case .normal:
            return normal
        case .caution:
            return caution
        case .critical:
            return NSColor(SystemMonitorPanelDesign.Palette.hot)
        case .primary, .secondary, .warning, .unavailable:
            return nil
        }
    }
}
