import Foundation

/// The outermost `.app` enclosing a candidate (not the candidate itself).
/// Resolved by the app layer with `Bundle(path:)`; the classifier only
/// consumes this value.
public struct EnclosingApp: Sendable, Equatable {
    public var bundleID: String
    public var kind: MenuBarTidyActivationKind
    public var bundlePath: String
    public var displayName: String

    public init(
        bundleID: String,
        kind: MenuBarTidyActivationKind,
        bundlePath: String,
        displayName: String
    ) {
        self.bundleID = bundleID
        self.kind = kind
        self.bundlePath = bundlePath
        self.displayName = displayName
    }
}

/// One app that could take a menu-bar tidy row, with everything the pure
/// classifier needs already resolved by the app layer.
public struct MenuBarAppCandidate: Sendable, Equatable {
    public var bundleID: String
    public var kind: MenuBarTidyActivationKind
    /// `nil` when the bundle path cannot be resolved.
    public var bundlePath: String?
    public var displayName: String
    /// Outermost enclosing `.app` (not itself), when nested inside one.
    public var enclosingApp: EnclosingApp?

    public init(
        bundleID: String,
        kind: MenuBarTidyActivationKind,
        bundlePath: String?,
        displayName: String,
        enclosingApp: EnclosingApp? = nil
    ) {
        self.bundleID = bundleID
        self.kind = kind
        self.bundlePath = bundlePath
        self.displayName = displayName
        self.enclosingApp = enclosingApp
    }
}

/// Evidence that an app owns a menu-bar icon: it is in the icon record, or
/// the user already hid it. Both settings and the Dock overlay use exactly
/// this threshold; there is no fallback when the icon record is empty.
public struct MenuBarEvidence: Sendable, Equatable {
    public var iconIDs: Set<String>
    public var hiddenIDs: Set<String>

    public init(iconIDs: Set<String>, hiddenIDs: Set<String>) {
        self.iconIDs = iconIDs
        self.hiddenIDs = hiddenIDs
    }

    public var allIDs: Set<String> { iconIDs.union(hiddenIDs) }
}

/// Why a candidate does not get its own row.
public enum ExclusionReason: Sendable, Equatable {
    /// H1: `kind == .prohibited`.
    case prohibited
    /// H2: `.appex` / `.xpc`, or under `PlugIns` / `XPCServices`.
    case appExtensionOrService
    /// H3: nested `.app`, background install path, or `/Library/Caches/`.
    case nestedOrBackgroundInstall
    /// H4: bundle ID is a child of another candidate's bundle ID.
    case bundleIDChild
    /// H5: display name ends with Helper / Agent (including glued forms).
    case helperOrAgentName
    /// Step 2: neither the row nor any of its members has icon evidence.
    /// Never returned by `structuralExclusion`.
    case noEvidence
}

public enum MenuBarAppVerdict: Sendable, Equatable {
    /// A visible row. `members` is the row's own bundle ID plus every
    /// excluded child assigned to it (the IDs a hide toggle must write).
    case listed(zone: MenuBarTidyZone, members: Set<String>)
    /// No own row. `parentID` is the row the candidate is assigned to
    /// (P1 path parent, else P2 bundle-ID parent), when it has one.
    case excluded(reason: ExclusionReason, parentID: String?)
}

/// Shared two-step classification for the settings list and the Dock
/// overlay (plan B):
/// 1. Structural exclusion (H1–H5, no exemptions).
/// 2. A row is listed only with evidence (icon record ∪ hidden list).
public enum MenuBarAppClassifier {
    // MARK: - Step 1: structural exclusion

    /// H1–H5 only; never `.noEvidence`. - Parameter pool: candidates by
    /// bundle ID (H4 looks the parent up here).
    public static func structuralExclusion(
        _ candidate: MenuBarAppCandidate,
        pool: [String: MenuBarAppCandidate]
    ) -> ExclusionReason? {
        if candidate.kind == .prohibited { return .prohibited }
        if let reason = pathExclusion(candidate.bundlePath) { return reason }
        if bundleIDParent(for: candidate, pool: pool) != nil {
            return .bundleIDChild
        }
        if nameEndsWithHelperOrAgent(candidate.displayName) {
            return .helperOrAgentName
        }
        return nil
    }

    /// H1–H3 + H5 (everything except H4), used for the P1 parent check,
    /// which the plan defines over exactly those rules.
    private static func nonPrefixExclusion(_ candidate: MenuBarAppCandidate) -> ExclusionReason? {
        if candidate.kind == .prohibited { return .prohibited }
        if let reason = pathExclusion(candidate.bundlePath) { return reason }
        if nameEndsWithHelperOrAgent(candidate.displayName) {
            return .helperOrAgentName
        }
        return nil
    }

    private static func pathExclusion(_ bundlePath: String?) -> ExclusionReason? {
        guard let bundlePath else { return nil }
        var trimmed = bundlePath
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        // H2
        if trimmed.hasSuffix(".appex") || trimmed.hasSuffix(".xpc") {
            return .appExtensionOrService
        }
        if bundlePath.contains("/Contents/PlugIns/")
            || bundlePath.contains("/XPCServices/")
        {
            return .appExtensionOrService
        }
        // H3
        if DockAppDedupePolicy.isNestedAppBundle(path: bundlePath)
            || DockAppDedupePolicy.isBackgroundInstallPath(bundlePath)
            || bundlePath.contains("/Library/Caches/")
        {
            return .nestedOrBackgroundInstall
        }
        return nil
    }

    /// H5: name ends with Helper / Agent. Covers bare names, whitespace
    /// separated forms (any case), and CamelCase-glued forms (the glued
    /// word must start with a capital and follow a letter or digit, so
    /// `Useragent` does not qualify).
    public static func nameEndsWithHelperOrAgent(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(
            of: #"(?:(?:^|\s)(?i:helper|agent)|(?<=[A-Za-z0-9])(?:Helper|Agent))(?:\s*\([^)]*\))?$"#,
            options: [.regularExpression]
        ) != nil
    }

    /// Longest bundle-ID parent that may claim `candidate` under H4, or nil.
    /// Guards: the parent is in the pool, the parent is not itself excluded
    /// by H1–H5, and the child is not a regular app (two independent apps
    /// may share a prefix, e.g. `com.google.Chrome.canary`).
    private static func bundleIDParent(
        for candidate: MenuBarAppCandidate,
        pool: [String: MenuBarAppCandidate]
    ) -> MenuBarAppCandidate? {
        guard candidate.kind != .regular else { return nil }
        let parents = pool.values.filter { parent in
            parent.bundleID != candidate.bundleID
                && candidate.bundleID.hasPrefix(parent.bundleID + ".")
        }
        .sorted { $0.bundleID.count > $1.bundleID.count }
        for parent in parents {
            if structuralExclusion(parent, pool: pool) == nil {
                return parent
            }
        }
        return nil
    }

    // MARK: - Parent assignment (P1 path, then P2 bundle ID)

    /// Direct parent row ID for an excluded candidate. P1 (enclosing app
    /// by path) wins; the enclosing app must not be excluded by H1–H3/H5.
    /// Otherwise P2: the H4 bundle-ID parent. Nil when unassigned.
    private static func directParentID(
        for candidate: MenuBarAppCandidate,
        pool: [String: MenuBarAppCandidate]
    ) -> String? {
        if let enclosing = candidate.enclosingApp,
           !enclosing.bundleID.isEmpty,
           enclosing.bundleID != candidate.bundleID
        {
            let enclosingCandidate = MenuBarAppCandidate(
                bundleID: enclosing.bundleID,
                kind: enclosing.kind,
                bundlePath: enclosing.bundlePath,
                displayName: enclosing.displayName
            )
            if nonPrefixExclusion(enclosingCandidate) == nil {
                return enclosing.bundleID
            }
        }
        return bundleIDParent(for: candidate, pool: pool)?.bundleID
    }

    // MARK: - Step 2: classify

    /// Classifies every pool candidate. Parents found by P1 that are not
    /// in the pool are synthesized as rows (P2 never synthesizes). The
    /// classifier is pure: it never mutates `evidence` (in particular the
    /// hidden list is never pruned here).
    public static func classify(
        pool candidates: [MenuBarAppCandidate],
        evidence: MenuBarEvidence
    ) -> [String: MenuBarAppVerdict] {
        var pool: [String: MenuBarAppCandidate] = [:]
        for candidate in candidates where pool[candidate.bundleID] == nil {
            pool[candidate.bundleID] = candidate
        }

        var structural: [String: ExclusionReason] = [:]
        for (id, candidate) in pool {
            if let reason = structuralExclusion(candidate, pool: pool) {
                structural[id] = reason
            }
        }

        // Synthesize P1 parents that are not in the pool.
        var synthesized: [String: MenuBarAppCandidate] = [:]
        for (id, candidate) in pool where structural[id] != nil {
            guard let enclosing = candidate.enclosingApp,
                  enclosing.bundleID == directParentID(for: candidate, pool: pool),
                  pool[enclosing.bundleID] == nil,
                  synthesized[enclosing.bundleID] == nil
            else { continue }
            synthesized[enclosing.bundleID] = MenuBarAppCandidate(
                bundleID: enclosing.bundleID,
                kind: enclosing.kind,
                bundlePath: enclosing.bundlePath,
                displayName: enclosing.displayName
            )
        }

        // Row roots: non-excluded pool candidates + synthesized parents.
        var roots: [String: MenuBarAppCandidate] = [:]
        for (id, candidate) in pool where structural[id] == nil {
            roots[id] = candidate
        }
        for (id, candidate) in synthesized { roots[id] = candidate }

        func lookupCandidate(_ id: String) -> MenuBarAppCandidate? {
            pool[id] ?? synthesized[id]
        }

        /// Follows direct parents until a row root (or nowhere).
        func ultimateRoot(for candidate: MenuBarAppCandidate) -> String? {
            var current = candidate
            var visited: Set<String> = [current.bundleID]
            while true {
                guard let parentID = directParentID(for: current, pool: pool),
                      !visited.contains(parentID)
                else { return nil }
                if roots[parentID] != nil { return parentID }
                guard let parent = lookupCandidate(parentID) else { return nil }
                visited.insert(parentID)
                current = parent
            }
        }

        var members: [String: Set<String>] = [:]
        for id in roots.keys { members[id] = [id] }
        for (id, candidate) in pool where structural[id] != nil {
            if let root = ultimateRoot(for: candidate) {
                members[root, default: [root]].insert(id)
            }
        }

        var verdicts: [String: MenuBarAppVerdict] = [:]
        let evidenceIDs = evidence.allIDs
        for (id, root) in roots {
            let rowMembers = members[id] ?? [id]
            if rowMembers.isDisjoint(with: evidenceIDs) {
                verdicts[id] = .excluded(reason: .noEvidence, parentID: nil)
            } else {
                verdicts[id] = .listed(
                    zone: root.kind == .regular ? .regular : .menuBarOnly,
                    members: rowMembers
                )
            }
        }
        for (id, candidate) in pool {
            guard let reason = structural[id] else { continue }
            verdicts[id] = .excluded(
                reason: reason,
                parentID: directParentID(for: candidate, pool: pool)
            )
        }
        return verdicts
    }
}
