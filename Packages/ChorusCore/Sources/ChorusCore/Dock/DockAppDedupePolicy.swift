import Foundation

/// Collapse Dock / overlay rows so helpers, nested apps, agents, and family
/// duplicates (Box UI, Teams WebView, …) do not each take a slot.
public enum DockAppDedupePolicy {
    /// Nested `.app` inside another `.app` (e.g. `Box.app/.../Box UI.app`).
    public static func isNestedAppBundle(path: String) -> Bool {
        var trimmed = path
        if trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard trimmed.hasSuffix(".app") else { return false }
        guard let range = trimmed.range(of: ".app", options: [.backwards]) else { return false }
        return trimmed[..<range.lowerBound].contains(".app/")
    }

    /// LoginItems, LaunchAgents/Daemons, or nested Helpers folders.
    public static func isBackgroundInstallPath(_ path: String) -> Bool {
        if path.contains("/LoginItems/") { return true }
        if path.contains("/LaunchAgents/") || path.contains("/LaunchDaemons/") { return true }
        if path.contains("/Contents/Library/LoginItems/") { return true }
        if path.contains("/Contents/Helpers/") { return true }
        if path.contains("/Contents/Frameworks/") && path.contains("/Helpers/") { return true }
        return false
    }

    /// Display name ends like a helper / agent (e.g. "Box Helper", "Orca Helper (GPU)").
    /// Mid-name matches such as "Agent Smith" or "Helpful Tools" do not qualify.
    public static func nameLooksLikeHelper(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.compare("Helper", options: [.caseInsensitive]) == .orderedSame { return true }
        if trimmed.compare("Agent", options: [.caseInsensitive]) == .orderedSame { return true }
        return trimmed.range(
            of: #"(\s+Helper|\s+Agent)(\s*\([^)]*\))?$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Pinned Dock tiles: omit only by path (nested .app / LoginItems / Helpers), never by name.
    public static func shouldOmitPinned(displayName: String, appPath: String) -> Bool {
        _ = displayName
        if isNestedAppBundle(path: appPath) { return true }
        if isBackgroundInstallPath(appPath) { return true }
        return false
    }

    /// Satellite-style label relative to a parent app name.
    public static func isSatelliteDisplayName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if nameLooksLikeHelper(trimmed) { return true }
        if trimmed.range(
            of: #"\s*\(Notification Center\)\s*$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil {
            return true
        }
        if trimmed.range(
            of: #"\s+WebView\s*$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil {
            return true
        }
        if trimmed.range(
            of: #"\s+UI\s*$"#,
            options: [.regularExpression]
        ) != nil {
            return true
        }
        return false
    }

    /// Family key used to collapse Box / Box UI / Box Helper into one row.
    public static func familyKey(displayName: String) -> String {
        var name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"\s*\(Notification Center\)\s*$"#,
            #"\s+WebView\s*$"#,
            #"\s+Helper(\s*\([^)]*\))?\s*$"#,
            #"\s+Agent(\s*\([^)]*\))?\s*$"#,
            #"\s+UI\s*$"#,
        ]
        for pattern in patterns {
            if let range = name.range(
                of: pattern,
                options: [.regularExpression, .caseInsensitive]
            ) {
                name = String(name[..<range.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return name.lowercased()
    }

    /// Drop even without a parent present (nested helper, LoginItems, Helper name…).
    public static func shouldOmitStandalone(displayName: String, appPath: String) -> Bool {
        if isNestedAppBundle(path: appPath) { return true }
        if isBackgroundInstallPath(appPath) { return true }
        if nameLooksLikeHelper(displayName) { return true }
        // Autoupdater / Application Support copies of satellites (e.g. Box Helper).
        if isSatelliteDisplayName(displayName),
           appPath.contains("/Library/Application Support/")
        {
            return true
        }
        return false
    }

    /// Prefer `/Applications` and shorter paths when two entries share a bundle id.
    /// Path-only — never treat display names as satellites here (pinned user tiles).
    public static func preferred(_ lhs: DockAppEntry, _ rhs: DockAppEntry) -> DockAppEntry {
        let lPath = shouldOmitPinned(
            displayName: lhs.displayName,
            appPath: lhs.identity.appURL.path
        )
        let rPath = shouldOmitPinned(
            displayName: rhs.displayName,
            appPath: rhs.identity.appURL.path
        )
        if lPath != rPath { return lPath ? rhs : lhs }
        let lApp = lhs.identity.appURL.path.hasPrefix("/Applications/")
        let rApp = rhs.identity.appURL.path.hasPrefix("/Applications/")
        if lApp != rApp { return lApp ? lhs : rhs }
        if lhs.identity.appURL.path.count != rhs.identity.appURL.path.count {
            return lhs.identity.appURL.path.count <= rhs.identity.appURL.path.count ? lhs : rhs
        }
        return lhs
    }

    /// Filter helpers / nested apps, then collapse duplicate bundle IDs and families.
    /// - Parameter omitStandalone: when false, keep solo nested / satellite rows.
    /// - Parameter collapseFamilies: when false (pinned Dock tiles), only dedupe by
    ///   bundle id — keep both "Foo Helper" and "Foo Agent" if the user pinned them.
    public static func collapsing(
        _ entries: [DockAppEntry],
        omitStandalone: Bool = true,
        collapseFamilies: Bool = true
    ) -> [DockAppEntry] {
        let kept = omitStandalone
            ? entries.filter { entry in
                !shouldOmitStandalone(
                    displayName: entry.displayName,
                    appPath: entry.identity.appURL.path
                )
            }
            : entries

        var byBundle: [String: DockAppEntry] = [:]
        var bundleOrder: [String] = []
        for entry in kept {
            let id = entry.identity.bundleIdentifier
            if let existing = byBundle[id] {
                byBundle[id] = preferred(existing, entry)
            } else {
                byBundle[id] = entry
                bundleOrder.append(id)
            }
        }
        let bundleCollapsed = bundleOrder.compactMap { byBundle[$0] }
        guard collapseFamilies else { return bundleCollapsed }

        var byFamily: [String: DockAppEntry] = [:]
        var familyOrder: [String] = []
        for entry in bundleCollapsed {
            let key = familyKey(displayName: entry.displayName)
            if key.isEmpty {
                familyOrder.append("\0\(entry.identity.bundleIdentifier)")
                byFamily["\0\(entry.identity.bundleIdentifier)"] = entry
                continue
            }
            if let existing = byFamily[key] {
                let existingSat = isSatelliteDisplayName(existing.displayName)
                let entrySat = isSatelliteDisplayName(entry.displayName)
                if existingSat && !entrySat {
                    byFamily[key] = entry
                } else if !existingSat && entrySat {
                    // keep existing
                } else {
                    byFamily[key] = preferred(existing, entry)
                }
            } else {
                byFamily[key] = entry
                familyOrder.append(key)
            }
        }
        return familyOrder.compactMap { byFamily[$0] }
    }
}
