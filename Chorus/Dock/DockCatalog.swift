import AppKit
import ChorusCore
import Foundation

@MainActor
final class DockCatalog {
    private let preferences: DockPreferencesReader
    private let excludedBundleIDs: Set<String>
    private(set) var snapshot: DockSnapshot
    private(set) var lastReadStatus: DockPreferencesReadStatus = .ok
    private var nextVersion: UInt64 = 1
    private var previousRunningOrder: [DockAppIdentity] = []

    /// When set, `reload` returns this frozen list (AppState entriesProvider path).
    private var frozenTestingSnapshot: DockSnapshot?

    init(
        preferences: DockPreferencesReader = DockPreferencesReader(),
        excludedBundleIDs: Set<String> = ["com.hermes.Chorus"],
        initial: DockSnapshot? = nil
    ) {
        self.preferences = preferences
        self.excludedBundleIDs = excludedBundleIDs
        if let initial {
            self.snapshot = initial
            self.nextVersion = initial.version + 1
            self.previousRunningOrder = initial.running.map(\.identity)
        } else {
            self.snapshot = DockSnapshot(version: 0, pinned: [], running: [])
        }
    }

    /// Freeze overlay/Dock order for tests that must use AppState's formal provider.
    func freezeSnapshotForTesting(_ snapshot: DockSnapshot) {
        frozenTestingSnapshot = snapshot
        self.snapshot = snapshot
        nextVersion = max(nextVersion, snapshot.version + 1)
        previousRunningOrder = snapshot.running.map(\.identity)
    }

    @discardableResult
    func reload(runningApplications: [NSRunningApplication] = NSWorkspace.shared.runningApplications) -> DockSnapshot {
        if let frozen = frozenTestingSnapshot {
            let bumped = DockSnapshot(
                version: nextVersion,
                pinned: frozen.pinned,
                running: frozen.running
            )
            nextVersion += 1
            snapshot = bumped
            return bumped
        }
        let pinned: [DockAppEntry]
        do {
            pinned = try preferences.loadPinnedEntries()
            lastReadStatus = .ok
        } catch {
            if snapshot.version == 0 {
                lastReadStatus = .failed
                pinned = []
            } else {
                lastReadStatus = .usingCachedSnapshot
                return snapshot
            }
        }

        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let runningCandidates: [DockAppEntry] = runningApplications.compactMap { app in
            guard app.activationPolicy == .regular else { return nil }
            guard let bundleID = app.bundleIdentifier else { return nil }
            guard let url = app.bundleURL else { return nil }
            return DockAppEntry(
                identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
                displayName: app.localizedName ?? bundleID,
                isRunning: true,
                isFrontmost: bundleID == frontmost,
                availability: .available,
                processIdentifier: app.processIdentifier
            )
        }

        // Update running/frontmost flags on pinned copies.
        var pinnedAnnotated = pinned
        for i in pinnedAnnotated.indices {
            if let match = runningCandidates.first(where: { $0.identity == pinnedAnnotated[i].identity }) {
                pinnedAnnotated[i].isRunning = true
                pinnedAnnotated[i].isFrontmost = match.isFrontmost
                pinnedAnnotated[i].processIdentifier = match.processIdentifier
                pinnedAnnotated[i].availability = .available
            } else if pinnedAnnotated[i].availability == .available {
                pinnedAnnotated[i].isRunning = false
                pinnedAnnotated[i].isFrontmost = false
                pinnedAnnotated[i].processIdentifier = nil
            }
        }

        let version = nextVersion
        nextVersion += 1
        let merged = DockCatalogPolicy.merge(
            pinnedFromDock: pinnedAnnotated,
            runningCandidates: runningCandidates,
            previousRunningOrder: previousRunningOrder,
            excludedBundleIDs: excludedBundleIDs,
            snapshotVersion: version
        )
        snapshot = merged
        previousRunningOrder = merged.running.map(\.identity)
        return merged
    }
}
