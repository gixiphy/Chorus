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
    /// `keepIfMissing` protects menu-bar-only accessory IDs from one missed scan.
    public static func updatedIconSet(
        previous: Set<String>,
        found: Set<String>,
        folded: Set<String>?,
        evaluated: Set<String>,
        hidden: Set<String>,
        keepIfMissing: Set<String> = []
    ) -> Set<String> {
        let hits = found.union(folded ?? []).intersection(evaluated)
        guard let folded else {
            return previous.union(hits)
        }
        let removable = evaluated
            .subtracting(found.union(folded))
            .subtracting(hidden)
            .subtracting(keepIfMissing)
        return previous.subtracting(removable).union(hits)
    }

    /// Evidence kept when unhiding: previous icon record ∪ unhidden IDs.
    public static func iconSetAfterUnhide(previous: Set<String>, unhidden: Set<String>) -> Set<String> {
        previous.union(unhidden)
    }

    /// Running menu-bar-only row roots that need no AX/slot proof to be listed.
    public static func seededAccessoryIDs(
        running candidates: [MenuBarAppCandidate],
        iconless: Set<String>,
        ownBundleID: String
    ) -> Set<String> {
        let pool = Dictionary(uniqueKeysWithValues: candidates.map { ($0.bundleID, $0) })
        var result: Set<String> = []
        for candidate in candidates {
            guard candidate.kind == .accessory else { continue }
            guard candidate.bundleID != ownBundleID else { continue }
            guard !candidate.bundleID.hasPrefix("com.apple.") else { continue }
            guard !iconless.contains(candidate.bundleID) else { continue }
            guard let path = candidate.bundlePath, isSeedableApplicationsPath(path) else { continue }
            guard MenuBarAppClassifier.structuralExclusion(candidate, pool: pool) == nil else { continue }
            result.insert(candidate.bundleID)
        }
        return result
    }

    /// When MenuBarAgent answered (`folded != nil`), seeded accessories with
    /// neither extras nor a slot (and not hidden) are demoted to iconless.
    public static func demotedAccessoryIDs(
        seeded: Set<String>,
        evaluated: Set<String>,
        found: Set<String>,
        folded: Set<String>?,
        hidden: Set<String>
    ) -> Set<String> {
        guard let folded else { return [] }
        return seeded.intersection(evaluated)
            .subtracting(found)
            .subtracting(folded)
            .subtracting(hidden)
    }

    /// `/Applications/<Name>.app` or `/Applications/<OneFolder>/<Name>.app`, not nested.
    public static func isSeedableApplicationsPath(_ path: String) -> Bool {
        var trimmed = path
        if trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard trimmed.hasSuffix(".app") else { return false }
        if DockAppDedupePolicy.isNestedAppBundle(path: trimmed) { return false }
        let prefix = "/Applications/"
        guard trimmed.hasPrefix(prefix) else { return false }
        let rest = String(trimmed.dropFirst(prefix.count))
        let parts = rest.split(separator: "/", omittingEmptySubsequences: true)
        switch parts.count {
        case 1:
            return parts[0].hasSuffix(".app")
        case 2:
            return !parts[0].hasSuffix(".app") && parts[1].hasSuffix(".app")
        default:
            return false
        }
    }
}
