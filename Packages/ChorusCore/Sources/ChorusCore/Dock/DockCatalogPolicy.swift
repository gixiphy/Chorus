import Foundation

public enum DockCatalogPolicy {
    public static let finderBundleIdentifier = "com.apple.finder"

    /// Merge pinned Dock apps with running regular apps.
    /// - Finder is always first in pinned (deduped).
    /// - Running zone: `.regular` apps not already pinned; stable by bundle+URL on first build,
    ///   then append-only for new identities (caller supplies previous running order).
    /// - Chorus itself is never auto-added (`excludedBundleIDs`).
    public static func merge(
        pinnedFromDock: [DockAppEntry],
        runningCandidates: [DockAppEntry],
        previousRunningOrder: [DockAppIdentity] = [],
        excludedBundleIDs: Set<String> = [],
        snapshotVersion: UInt64
    ) -> DockSnapshot {
        var pinned: [DockAppEntry] = []
        var seenPinned = Set<DockAppIdentity>()

        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let finderIdentity = DockAppIdentity(
            bundleIdentifier: finderBundleIdentifier,
            appURL: finderURL
        )
        let finderFromDock = pinnedFromDock.first { $0.identity.bundleIdentifier == finderBundleIdentifier }
        let finder = DockAppEntry(
            identity: finderFromDock?.identity ?? finderIdentity,
            displayName: finderFromDock?.displayName ?? "Finder",
            isFinder: true,
            isPinned: true,
            isRunning: finderFromDock?.isRunning ?? true,
            isFrontmost: finderFromDock?.isFrontmost ?? false,
            availability: finderFromDock?.availability ?? .available,
            processIdentifier: finderFromDock?.processIdentifier
        )
        pinned.append(finder)
        seenPinned.insert(finder.identity)

        for entry in pinnedFromDock {
            let identity = entry.identity
            if identity.bundleIdentifier == finderBundleIdentifier { continue }
            if excludedBundleIDs.contains(identity.bundleIdentifier) { continue }
            if seenPinned.contains(identity) { continue }
            var copy = entry
            copy.isPinned = true
            copy.isFinder = false
            pinned.append(copy)
            seenPinned.insert(identity)
        }

        let pinnedIDs = Set(pinned.map(\.identity))
        var running: [DockAppEntry] = []
        var seenRunning = Set<DockAppIdentity>()

        func consider(_ entry: DockAppEntry) {
            let identity = entry.identity
            if pinnedIDs.contains(identity) { return }
            if excludedBundleIDs.contains(identity.bundleIdentifier) { return }
            if seenRunning.contains(identity) { return }
            var copy = entry
            copy.isPinned = false
            copy.isFinder = false
            running.append(copy)
            seenRunning.insert(identity)
        }

        // Preserve previous running order first, then append new sorted candidates.
        // Same identity may appear more than once (multiple PIDs); keep the first.
        let candidatesByID = Dictionary(
            runningCandidates.map { ($0.identity, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for identity in previousRunningOrder {
            if let entry = candidatesByID[identity] {
                consider(entry)
            }
        }
        let fresh = candidatesByID.values
            .filter { !seenRunning.contains($0.identity) && !pinnedIDs.contains($0.identity) }
            .sorted {
                if $0.identity.bundleIdentifier != $1.identity.bundleIdentifier {
                    return $0.identity.bundleIdentifier < $1.identity.bundleIdentifier
                }
                return $0.identity.appURL.path < $1.identity.appURL.path
            }
        for entry in fresh {
            consider(entry)
        }

        return DockSnapshot(version: snapshotVersion, pinned: pinned, running: running)
    }

    /// Keep unavailable/disconnected apps in place rather than dropping the slot.
    public static func markUnavailable(_ entry: DockAppEntry) -> DockAppEntry {
        var copy = entry
        copy.availability = .unavailable
        copy.isRunning = false
        copy.isFrontmost = false
        copy.processIdentifier = nil
        return copy
    }
}
