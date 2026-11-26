import Foundation

/// Menu-bar month glyph styles. `rawValue` is the persisted key — do not rename.
public enum MenuBarMonthIconStyle: String, Codable, Sendable, CaseIterable {
    case calendarPage
    case outline
    case filledRounded
    case textOnly
    case filledCircle
}
