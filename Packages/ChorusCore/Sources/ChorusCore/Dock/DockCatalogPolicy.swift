import Foundation

public enum DockCatalogPolicy {
    public static let finderBundleIdentifier = "com.apple.finder"

    /// Merge pinned Dock apps with running regular apps and menu-bar-only accessories.
    /// - Finder is always first in pinned (deduped).
    /// - Running zone: `.regular` apps not already pinned; stable by bundle+URL on first build,
    ///   then append-only for new identities (caller supplies previous running order).
    /// - Menu-bar-only zone appends after running; never shifts the first N Dock keys.
    /// - Chorus itself is never auto-added (`excludedBundleIDs`).
    public static func merge(
        pinnedFromDock: [DockAppEntry],
        runningCandidates: [DockAppEntry],
        previousRunningOrder: [DockAppIdentity] = [],
        menuBarCandidates: [DockAppEntry] = [],
        previousMenuBarOrder: [DockAppIdentity] = [],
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

        // Accessory apps already pinned in Dock still get running flags.
        let menuByBundle = Dictionary(
            menuBarCandidates.map { ($0.identity.bundleIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for i in pinned.indices {
            let bundleID = pinned[i].identity.bundleIdentifier
            if let match = menuByBundle[bundleID] {
                pinned[i].isRunning = true
                pinned[i].processIdentifier = match.processIdentifier
                pinned[i].availability = .available
            }
        }

        let pinnedIDs = Set(pinned.map(\.identity))
        var running: [DockAppEntry] = []
        var seenRunning = Set<DockAppIdentity>()

        func considerRunning(_ entry: DockAppEntry) {
            let identity = entry.identity
            if pinnedIDs.contains(identity) { return }
            if excludedBundleIDs.contains(identity.bundleIdentifier) { return }
            if seenRunning.contains(identity) { return }
            var copy = entry
            copy.isPinned = false
            copy.isFinder = false
            copy.isMenuBarOnly = false
            running.append(copy)
            seenRunning.insert(identity)
        }

        let candidatesByID = Dictionary(
            runningCandidates.map { ($0.identity, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for identity in previousRunningOrder {
            if let entry = candidatesByID[identity] {
                considerRunning(entry)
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
            considerRunning(entry)
        }

        let dockIDs = pinnedIDs.union(seenRunning)
        let dockBundles = Set((pinned + running).map(\.identity.bundleIdentifier))
        var menuBarOnly: [DockAppEntry] = []
        var seenMenu = Set<DockAppIdentity>()
        var seenMenuBundles = Set<String>()

        func considerMenu(_ entry: DockAppEntry) {
            let identity = entry.identity
            if dockIDs.contains(identity) { return }
            if dockBundles.contains(identity.bundleIdentifier) { return }
            if excludedBundleIDs.contains(identity.bundleIdentifier) { return }
            if seenMenu.contains(identity) { return }
            if seenMenuBundles.contains(identity.bundleIdentifier) { return }
            var copy = entry
            copy.isPinned = false
            copy.isFinder = false
            copy.isMenuBarOnly = true
            copy.isRunning = true
            menuBarOnly.append(copy)
            seenMenu.insert(identity)
            seenMenuBundles.insert(identity.bundleIdentifier)
        }

        let menuByID = Dictionary(
            menuBarCandidates.map { ($0.identity, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for identity in previousMenuBarOrder {
            if let entry = menuByID[identity] {
                considerMenu(entry)
            }
        }
        let freshMenu = menuByID.values
            .filter {
                !seenMenu.contains($0.identity)
                    && !dockIDs.contains($0.identity)
                    && !dockBundles.contains($0.identity.bundleIdentifier)
            }
            .sorted {
                if $0.identity.bundleIdentifier != $1.identity.bundleIdentifier {
                    return $0.identity.bundleIdentifier < $1.identity.bundleIdentifier
                }
                return $0.identity.appURL.path < $1.identity.appURL.path
            }
        for entry in freshMenu {
            considerMenu(entry)
        }

        // Pinned: path-only omit + bundle-id dedupe. Never drop user-pinned tiles just
        // because the display name ends in Helper/Agent (R2-M1).
        let collapsedPinned: [DockAppEntry] = {
            guard let finder = pinned.first else {
                return DockAppDedupePolicy.collapsing(
                    pinned,
                    omitStandalone: false,
                    collapseFamilies: false
                )
            }
            let rest = DockAppDedupePolicy.collapsing(
                Array(pinned.dropFirst()),
                omitStandalone: false,
                collapseFamilies: false
            )
            .filter { entry in
                entry.identity.bundleIdentifier != finderBundleIdentifier
                    && !DockAppDedupePolicy.shouldOmitPinned(
                        displayName: entry.displayName,
                        appPath: entry.identity.appURL.path
                    )
            }
            return [finder] + rest
        }()
        let collapsedRunning = DockAppDedupePolicy.collapsing(running)
            .filter { entry in
                !collapsedPinned.contains(where: {
                    $0.identity == entry.identity
                        || $0.identity.bundleIdentifier == entry.identity.bundleIdentifier
                        || DockAppDedupePolicy.familyKey(displayName: $0.displayName)
                            == DockAppDedupePolicy.familyKey(displayName: entry.displayName)
                })
            }
        let collapsedMenu = DockAppDedupePolicy.collapsing(menuBarOnly)
            .filter { entry in
                let dock = collapsedPinned + collapsedRunning
                return !dock.contains(where: {
                    $0.identity == entry.identity
                        || $0.identity.bundleIdentifier == entry.identity.bundleIdentifier
                        || DockAppDedupePolicy.familyKey(displayName: $0.displayName)
                            == DockAppDedupePolicy.familyKey(displayName: entry.displayName)
                })
            }

        return DockSnapshot(
            version: snapshotVersion,
            pinned: collapsedPinned,
            running: collapsedRunning,
            menuBarOnly: collapsedMenu
        )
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
