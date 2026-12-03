import AppKit
import ChorusCore
import Foundation

/// Value-type record of an `NSRunningApplication` for catalog reload tests.
struct DockRunningAppRecord: Equatable, Sendable {
    var bundleIdentifier: String?
    var bundleURL: URL?
    var localizedName: String?
    var activationPolicy: NSApplication.ActivationPolicy
    var processIdentifier: pid_t
    var isTerminated: Bool

    init(
        bundleIdentifier: String?,
        bundleURL: URL?,
        localizedName: String?,
        activationPolicy: NSApplication.ActivationPolicy,
        processIdentifier: pid_t,
        isTerminated: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        self.localizedName = localizedName
        self.activationPolicy = activationPolicy
        self.processIdentifier = processIdentifier
        self.isTerminated = isTerminated
    }

    init(app: NSRunningApplication) {
        self.init(
            bundleIdentifier: app.bundleIdentifier,
            bundleURL: app.bundleURL,
            localizedName: app.localizedName,
            activationPolicy: app.activationPolicy,
            processIdentifier: app.processIdentifier,
            isTerminated: app.isTerminated
        )
    }
}

@MainActor
final class DockCatalog {
    /// Supplies the shared menu-bar evidence and the settings candidate
    /// pool (§6.3), wired from `SettingsStore` by `DockCoordinator`.
    typealias MenuBarEvidenceProvider =
        @MainActor () -> (MenuBarEvidence, pool: [MenuBarAppCandidate])

    private let preferences: DockPreferencesReader
    private let excludedBundleIDs: Set<String>
    /// When nil, the evidence is empty and the pool is running apps only:
    /// with no evidence, no menu-bar-only tile is listed (§3.4, no
    /// fallback branch). No parent tile is ever synthesized here (§6.3).
    var menuBarEvidence: MenuBarEvidenceProvider?
    private(set) var snapshot: DockSnapshot
    private(set) var lastReadStatus: DockPreferencesReadStatus = .ok
    private var nextVersion: UInt64 = 1
    private var previousRunningOrder: [DockAppIdentity] = []
    private var previousMenuBarOrder: [DockAppIdentity] = []

    /// When set, `reload` returns this frozen list (AppState entriesProvider path).
    private var frozenTestingSnapshot: DockSnapshot?

    init(
        preferences: DockPreferencesReader = DockPreferencesReader(),
        excludedBundleIDs: Set<String> = ["com.hermes.Chorus"],
        initial: DockSnapshot? = nil,
        menuBarEvidence: MenuBarEvidenceProvider? = nil
    ) {
        self.preferences = preferences
        self.excludedBundleIDs = excludedBundleIDs
        self.menuBarEvidence = menuBarEvidence
        if let initial {
            self.snapshot = initial
            self.nextVersion = initial.version + 1
            self.previousRunningOrder = initial.running.map(\.identity)
            self.previousMenuBarOrder = initial.menuBarOnly.map(\.identity)
        } else {
            self.snapshot = DockSnapshot(version: 0, pinned: [], running: [], menuBarOnly: [])
        }
    }

    /// Freeze overlay/Dock order for tests that must use AppState's formal provider.
    func freezeSnapshotForTesting(_ snapshot: DockSnapshot) {
        frozenTestingSnapshot = snapshot
        self.snapshot = snapshot
        nextVersion = max(nextVersion, snapshot.version + 1)
        previousRunningOrder = snapshot.running.map(\.identity)
        previousMenuBarOrder = snapshot.menuBarOnly.map(\.identity)
    }

    @discardableResult
    func reload(runningApplications: [NSRunningApplication] = NSWorkspace.shared.runningApplications) -> DockSnapshot {
        reload(records: runningApplications.map(DockRunningAppRecord.init(app:)))
    }

    @discardableResult
    func reload(records: [DockRunningAppRecord]) -> DockSnapshot {
        if let frozen = frozenTestingSnapshot {
            let bumped = DockSnapshot(
                version: nextVersion,
                pinned: frozen.pinned,
                running: frozen.running,
                menuBarOnly: frozen.menuBarOnly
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

        // Shared classifier inputs (§6): settings pool ∪ running apps.
        let evidenceBundle = menuBarEvidence?()
            ?? (MenuBarEvidence(iconIDs: [], hiddenIDs: []), pool: [])
        var poolByID: [String: MenuBarAppCandidate] = [:]
        for candidate in evidenceBundle.pool where poolByID[candidate.bundleID] == nil {
            poolByID[candidate.bundleID] = candidate
        }
        for record in records {
            guard !record.isTerminated,
                  let bundleID = record.bundleIdentifier, !bundleID.isEmpty,
                  let url = record.bundleURL
            else { continue }
            poolByID[bundleID] = Self.candidate(
                for: record, bundleID: bundleID, url: url,
                name: record.localizedName ?? bundleID
            )
        }
        let verdicts = MenuBarAppClassifier.classify(
            pool: Array(poolByID.values), evidence: evidenceBundle.0
        )

        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let runningCandidates: [DockAppEntry] = records.compactMap { record in
            guard !record.isTerminated else { return nil }
            guard record.activationPolicy == .regular else { return nil }
            guard let bundleID = record.bundleIdentifier else { return nil }
            guard let url = record.bundleURL else { return nil }
            let name = record.localizedName ?? bundleID
            // Helpers / nested .app / agents never take a running slot.
            if DockAppDedupePolicy.shouldOmitStandalone(displayName: name, appPath: url.path) {
                return nil
            }
            // §6.2: running regulars also pass H1–H5 (no evidence gate).
            if let candidate = poolByID[bundleID],
               MenuBarAppClassifier.structuralExclusion(candidate, pool: poolByID) != nil
            {
                return nil
            }
            return DockAppEntry(
                identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
                displayName: name,
                isRunning: true,
                isFrontmost: bundleID == frontmost,
                availability: .available,
                processIdentifier: record.processIdentifier
            )
        }

        let menuBarCandidates: [DockAppEntry] = records.compactMap { record in
            guard Self.isMenuBarOnlyCandidate(record, excludedBundleIDs: excludedBundleIDs) else {
                return nil
            }
            guard let bundleID = record.bundleIdentifier, let url = record.bundleURL else { return nil }
            let name = record.localizedName ?? bundleID
            if DockAppDedupePolicy.shouldOmitStandalone(displayName: name, appPath: url.path) {
                return nil
            }
            // §6.3: same structural rules and same evidence gate as the
            // settings list. An excluded child's evidence counts toward
            // its parent row, never toward a tile of its own, and no
            // parent tile is synthesized for non-running parents.
            if let candidate = poolByID[bundleID],
               MenuBarAppClassifier.structuralExclusion(candidate, pool: poolByID) != nil
            {
                return nil
            }
            guard case .listed = verdicts[bundleID] else { return nil }
            return DockAppEntry(
                identity: DockAppIdentity(bundleIdentifier: bundleID, appURL: url),
                displayName: name,
                isRunning: true,
                isFrontmost: false,
                availability: .available,
                processIdentifier: record.processIdentifier,
                isMenuBarOnly: true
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
            } else if let match = menuBarCandidates.first(where: {
                $0.identity.bundleIdentifier == pinnedAnnotated[i].identity.bundleIdentifier
            }) {
                pinnedAnnotated[i].isRunning = true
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
            menuBarCandidates: menuBarCandidates,
            previousMenuBarOrder: previousMenuBarOrder,
            excludedBundleIDs: excludedBundleIDs,
            snapshotVersion: version
        )
        snapshot = merged
        previousRunningOrder = merged.running.map(\.identity)
        previousMenuBarOrder = merged.menuBarOnly.map(\.identity)
        return merged
    }

    static func isMenuBarOnlyCandidate(
        _ record: DockRunningAppRecord,
        excludedBundleIDs: Set<String>
    ) -> Bool {
        guard !record.isTerminated else { return false }
        guard record.activationPolicy == .accessory else { return false }
        guard let bundleID = record.bundleIdentifier, !bundleID.isEmpty else { return false }
        guard !excludedBundleIDs.contains(bundleID) else { return false }
        guard let url = record.bundleURL else { return false }
        let path = url.path
        guard path.hasSuffix(".app") else { return false }
        if path.hasPrefix("/System/") { return false }
        if path.hasPrefix("/Library/Apple/") { return false }
        // Structural exclusion (nested apps, LoginItems, …) is applied by
        // the shared classifier in `reload`, not here.
        return true
    }

    static func candidate(
        for record: DockRunningAppRecord,
        bundleID: String,
        url: URL,
        name: String
    ) -> MenuBarAppCandidate {
        MenuBarAppCandidate(
            bundleID: bundleID,
            kind: activationKind(for: record.activationPolicy),
            bundlePath: url.path,
            displayName: name,
            enclosingApp: MenuBarTidyAppEntry.enclosingApp(for: url.path)
        )
    }

    static func activationKind(
        for policy: NSApplication.ActivationPolicy
    ) -> MenuBarTidyActivationKind {
        switch policy {
        case .regular: return .regular
        case .accessory: return .accessory
        case .prohibited: return .prohibited
        @unknown default: return .unknown
        }
    }
}
