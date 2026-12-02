import Foundation

/// Settings "選單列整理" three-zone classification.
public enum MenuBarTidyZone: String, Sendable, CaseIterable {
    case regular
    case menuBarOnly
    case helper
}

/// AppKit-free activation kind used by `MenuBarTidyZonePolicy`.
public enum MenuBarTidyActivationKind: Sendable {
    case regular
    case accessory
    case prohibited
    case unknown
}

public enum MenuBarTidyZonePolicy {
    /// Returns nil when a regular app has no menu-bar icon and is not hidden.
    public static func zone(
        kind: MenuBarTidyActivationKind,
        bundlePath: String?,
        displayName: String,
        hasMenuBarIcon: Bool,
        isHidden: Bool
    ) -> MenuBarTidyZone? {
        if isHelper(kind: kind, bundlePath: bundlePath, displayName: displayName) {
            return .helper
        }
        if kind == .regular {
            if hasMenuBarIcon { return .regular }
            return isHidden ? .regular : nil
        }
        return .menuBarOnly
    }

    public static func isHelper(
        kind: MenuBarTidyActivationKind,
        bundlePath: String?,
        displayName: String
    ) -> Bool {
        if kind == .prohibited { return true }
        if let bundlePath {
            var trimmed = bundlePath
            while trimmed.hasSuffix("/") { trimmed.removeLast() }
            if trimmed.hasSuffix(".appex") { return true }
            if bundlePath.contains("/Contents/PlugIns/") { return true }
            if DockAppDedupePolicy.isNestedAppBundle(path: bundlePath) { return true }
            if DockAppDedupePolicy.isBackgroundInstallPath(bundlePath) { return true }
            if bundlePath.contains("/Library/Caches/") { return true }
        }
        return nameLooksLikeHelper(displayName)
    }

    /// Display name containing the word "Helper" (case-insensitive).
    public static func nameLooksLikeHelper(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(
            of: #"\bHelper\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Info.plist flag stored as Bool/NSNumber or as a string ("1"/"true"/"yes").
    public static func plistFlag(_ value: Any?) -> Bool {
        if let number = value as? NSNumber {
            return number.doubleValue != 0
        }
        if let string = value as? String {
            let normalized = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "1" || normalized == "true" || normalized == "yes"
        }
        return false
    }

    /// Merges one scan into the persisted set of bundle IDs known to have a menu-bar icon.
    /// Only IDs in `evaluated` may be removed or added; `folded == nil` means
    /// MenuBarAgent did not answer, so nothing is removed.
    public static func updatedIconSet(
        previous: Set<String>,
        found: Set<String>,
        folded: Set<String>?,
        evaluated: Set<String>,
        hidden: Set<String>
    ) -> Set<String> {
        let hits = found.union(folded ?? []).intersection(evaluated)
        guard let folded else {
            return previous.union(hits)
        }
        let removable = evaluated.subtracting(found.union(folded)).subtracting(hidden)
        return previous.subtracting(removable).union(hits)
    }
}
