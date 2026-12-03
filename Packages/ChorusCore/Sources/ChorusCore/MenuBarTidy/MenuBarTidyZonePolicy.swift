import Foundation

/// Settings "選單列整理" two-zone classification (plan B: helpers are
/// structurally excluded by `MenuBarAppClassifier`, not a third zone).
public enum MenuBarTidyZone: String, Sendable, CaseIterable {
    case regular
    case menuBarOnly
}

/// AppKit-free activation kind used by `MenuBarTidyZonePolicy`.
public enum MenuBarTidyActivationKind: Sendable {
    case regular
    case accessory
    case prohibited
    case unknown
}

public enum MenuBarTidyZonePolicy {
    /// Single-candidate convenience over `MenuBarAppClassifier`: returns
    /// nil when the candidate is structurally excluded, or when neither
    /// it (as its own only member) has icon evidence.
    public static func zone(
        kind: MenuBarTidyActivationKind,
        bundlePath: String?,
        displayName: String,
        hasMenuBarIcon: Bool,
        isHidden: Bool
    ) -> MenuBarTidyZone? {
        let candidate = MenuBarAppCandidate(
            bundleID: "",
            kind: kind,
            bundlePath: bundlePath,
            displayName: displayName
        )
        if MenuBarAppClassifier.structuralExclusion(candidate, pool: ["": candidate]) != nil {
            return nil
        }
        guard hasMenuBarIcon || isHidden else { return nil }
        return kind == .regular ? .regular : .menuBarOnly
    }

    /// True when the shared classifier structurally excludes this
    /// candidate (H1–H5). Kept for callers that only need that bit; the
    /// classifier is the source of truth.
    public static func isHelper(
        kind: MenuBarTidyActivationKind,
        bundlePath: String?,
        displayName: String
    ) -> Bool {
        let candidate = MenuBarAppCandidate(
            bundleID: "",
            kind: kind,
            bundlePath: bundlePath,
            displayName: displayName
        )
        return MenuBarAppClassifier.structuralExclusion(candidate, pool: ["": candidate]) != nil
    }

    /// Display name ends with Helper / Agent (classifier H5 rule).
    public static func nameLooksLikeHelper(_ name: String) -> Bool {
        MenuBarAppClassifier.nameEndsWithHelperOrAgent(name)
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
