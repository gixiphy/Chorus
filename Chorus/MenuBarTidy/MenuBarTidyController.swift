import AppKit
import ApplicationServices
import ChorusCore
import Foundation
import MenuBarTidyKit
import Observation

/// Injected scan result for tests. `MenuBarTidyKit.MenuBarScan` has no public
/// initializer and MenuBarTidyKit is out of scope to change, so tests inject
/// this value type instead; production converts the real scan into it.
struct MenuBarScanTestDouble: Sendable {
    var found: Set<String>
    var folded: Set<String>?
}

/// Why menu-bar tidy is not holding an assertion right now.
enum MenuBarTidyPauseReason: Equatable, Sendable {
    case disabled
    case notPrimaryInstance
    case unsupportedOS
    case privateAPIUnavailable
    case installLocation(InstallLocation.Problem)
    case accessibilityMissing
    case clockTapFailed
    case upstreamCapyBar
    case temporarilyRevealed
    case nothingHiddenRunning
    case none

    var statusText: String? {
        switch self {
        case .disabled, .none, .nothingHiddenRunning, .temporarilyRevealed:
            return nil
        case .notPrimaryInstance:
            return "非主要實例，選單列整理不會隱藏圖示"
        case .unsupportedOS:
            return "這個 macOS 版本不支援選單列整理"
        case .privateAPIUnavailable:
            return "這個 macOS 版本不支援選單列整理"
        case .installLocation(.outsideApplications):
            return "需要從『應用程式』檔案夾執行"
        case .installLocation(.otherCopy):
            return "需要從『應用程式』檔案夾執行"
        case .accessibilityMissing:
            return "需要輔助使用權限"
        case .clockTapFailed:
            return "無法監聽系統時鐘，已停止隱藏"
        case .upstreamCapyBar:
            return "偵測到 CapyBar 正在執行，選單列整理已暫停"
        }
    }
}

/// Coordinates allowlist, restriction, clock bridge, and upstream pause.
@MainActor
@Observable
final class MenuBarTidyController {
    private let settings: SettingsStore
    private let restriction: Restriction
    private let isPrimaryInstance: Bool
    private let ownBundleID: String
    // IUO: created with [weak self] closures after other stored lets are set.
    private var clockBridge: ClockBridge!
    private var upstreamWatch: UpstreamCapyBarWatch!
    private var keeper: RestrictionKeeper!
    private var agentWatch = MenuBarAgentWatch(currentPID: MenuBarAgentWatch.currentPID())
    private var workspaceObservers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    private var lastLogAt: [String: TimeInterval] = [:]
    private(set) var pauseReason: MenuBarTidyPauseReason = .disabled
    private(set) var isHoldingAssertion = false
    private(set) var isTemporarilyRevealed = false
    private(set) var scannedBundleIDs: [String] = []
    private var clockArmed = false
    /// Test seam: override install-location / AX / OS checks.
    var installLocationOKForTesting: Bool?
    var accessibilityTrustedForTesting: Bool?
    var privateAPIAvailableForTesting: Bool?
    var clockTapOKForTesting: Bool?
    var osSupportsForTesting: Bool?
    /// Test seam: pretend a hidden app is running so needsRestriction can become true.
    var runningBundleIDsForTesting: Set<String>?
    /// Test seam: inject display names / paths for family collapse (no real apps required).
    var familyMembersForTesting: [FamilyMember]?
    /// Test seam: override whether a bundle resolves inside /Applications.
    var resolvedApplicationsCopyForTesting: Bool?
    /// Test seam: override same-app check used by the roomFor retry gate.
    var sameAppForTesting: Bool?
    /// Test seam: script press outcomes (first call, then roomFor retry).
    var pressHandlerForTesting: (@MainActor (MenuBarItem, PressMethod) async -> PressOutcome)?
    /// Test seam: injected scan result; nil means run the real scanner.
    var menuBarScanForTesting: MenuBarScanTestDouble?
    /// Test seam: async scan injection that can pause mid-flight (cancel tests).
    var menuBarScanHandlerForTesting: (() async -> MenuBarScanTestDouble?)?
    /// Test seam: bundle IDs sent into the most recent scan.
    private(set) var lastScanRequestForTesting: [String]?
    /// Test seam: counts UserDefaults writes of icon evidence (equal-skip checks).
    private(set) var iconEvidenceWriteCountForTesting = 0
    /// Test seam: counts iconless list writes.
    private(set) var iconlessWriteCountForTesting = 0
    /// Test seam: shorten the post-reveal settle wait.
    var revealSettleDelayForTesting: Duration?
    /// Test seam: inject running candidates for F0 seeding (skips live AppKit snapshot).
    var runningCandidatesForTesting: [MenuBarAppCandidate]?
    /// Test seam: override owner resolution (H2 tests).
    var menuBarOwnerResolverForTesting: ((Set<String>, OwnerPhase) async -> Owner?)?
    /// Test seam: skip post-roomFor settle wait.
    var roomForSettleForTesting: (() async -> Void)?
    /// Test seam: fallback open-window probe for revealAndPress.
    var fallbackOpenForTesting: ((String, pid_t) async -> Bool)?
    /// Test seam: background refresh throttle interval (default 60s).
    var backgroundRefreshMinIntervalForTesting: Duration?
    private(set) var backgroundRefreshStartCountForTesting = 0
    private(set) var backgroundRefreshCompletedCountForTesting = 0
    private var revealScanTask: Task<Void, Never>?
    private var launchScanTask: Task<Void, Never>?
    private var backgroundRefreshTask: Task<Void, Never>?
    private var lastBackgroundRefreshCompletedAt: ContinuousClock.Instant?
    /// Bundle IDs kept revealed while a press is in flight (whole family).
    private var pressingRevealedBundleIDs: Set<String> = []
    /// Test seam: mark assertion held without waiting for MenuBarAgent.
    func forceHoldingForTesting(_ holding: Bool) {
        isHoldingAssertion = holding
    }

    enum OwnerPhase: Sendable {
        case initial
        case afterRoom
    }

    enum OwnerSource: String, Sendable {
        case axItems
        case slot
    }

    struct Owner: Sendable, Equatable {
        var bundleID: String
        var pid: pid_t
        var source: OwnerSource
    }

    struct FamilyMember: Equatable, Sendable {
        var bundleID: String
        var displayName: String
        var bundlePath: String?
        var kind: MenuBarTidyActivationKind = .unknown
        var enclosingApp: EnclosingApp? = nil
    }

    var hiddenBundleIDs: Set<String> { Set(settings.menuBarTidyHiddenBundleIDs) }

    init(
        settings: SettingsStore,
        isPrimaryInstance: Bool,
        ownBundleID: String = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus",
        backend: (any AssertionBackend)? = nil
    ) {
        self.settings = settings
        self.isPrimaryInstance = isPrimaryInstance
        self.ownBundleID = ownBundleID
        if let backend {
            self.restriction = Restriction(backend: backend)
        } else {
            self.restriction = Restriction()
        }
        self.clockBridge = ClockBridge(
            lift: { [weak self] in self?.suspendForClock() ?? false },
            restore: { [weak self] in self?.resumeAfterClock() }
        )
        self.upstreamWatch = UpstreamCapyBarWatch { [weak self] _ in
            self?.reevaluate(reason: "upstream")
        }
        self.keeper = RestrictionKeeper(
            isWanted: { [weak self] in self?.shouldWantRestriction() ?? false },
            resend: { [weak self] done in
                self?.resendRestriction(done: done)
            }
        )
    }

    func start() {
        upstreamWatch.start()
        installWorkspaceObservers()
        reevaluate(reason: "start")
    }

    func preferencesChanged() {
        reevaluate(reason: "preferences")
    }

    func setTemporarilyRevealed(_ revealed: Bool) {
        isTemporarilyRevealed = revealed
        reevaluate(reason: "temporary-reveal")
        revealScanTask?.cancel()
        revealScanTask = nil
        if revealed {
            revealScanTask = Task { @MainActor [weak self] in
                guard let self else { return }
                // Wait until the restriction clear has been sent (max 1 s).
                let deadline = ContinuousClock.now + .seconds(1)
                while self.isHoldingAssertion, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                    if Task.isCancelled { return }
                }
                try? await Task.sleep(for: self.revealSettleDelayForTesting ?? .milliseconds(1500))
                if Task.isCancelled { return }
                guard self.isTemporarilyRevealed else { return }
                let scan = await self.refreshMenuBarIcons(demoteMissingAccessory: true)
                if let scan, scan.folded == nil, self.isTemporarilyRevealed {
                    try? await Task.sleep(for: self.revealSettleDelayForTesting ?? .seconds(1))
                    if Task.isCancelled { return }
                    guard self.isTemporarilyRevealed else { return }
                    _ = await self.refreshMenuBarIcons(demoteMissingAccessory: true)
                }
            }
        }
    }

    func setHidden(_ bundleID: String, hidden: Bool) {
        guard bundleID != ownBundleID, !Allowlist.isAppleProcess(bundleID) else { return }
        var list = Set(settings.menuBarTidyHiddenBundleIDs)
        let targets = relatedBundleIDs(for: bundleID)
        if hidden {
            list.formUnion(targets)
        } else {
            let unhidden = targets.intersection(list)
            if !unhidden.isEmpty {
                let nextIcons = MenuBarTidyZonePolicy.iconSetAfterUnhide(
                    previous: Set(settings.menuBarTidyMenuBarIconBundleIDs),
                    unhidden: unhidden
                )
                let sortedIcons = Array(nextIcons).sorted()
                if sortedIcons != settings.menuBarTidyMenuBarIconBundleIDs {
                    settings.menuBarTidyMenuBarIconBundleIDs = sortedIcons
                    iconEvidenceWriteCountForTesting += 1
                }
                var iconless = Set(settings.menuBarTidyIconlessBundleIDs)
                iconless.subtract(unhidden)
                let sortedIconless = Array(iconless).sorted()
                if sortedIconless != settings.menuBarTidyIconlessBundleIDs {
                    settings.menuBarTidyIconlessBundleIDs = sortedIconless
                    iconlessWriteCountForTesting += 1
                }
            }
            list.subtract(targets)
        }
        settings.menuBarTidyHiddenBundleIDs = Array(list).sorted()
        reevaluate(reason: "set-hidden")
    }

    /// Scans for menu-bar icons and updates `menuBarTidyMenuBarIconBundleIDs`.
    /// With `only`, just that launched app is evaluated; others keep their record.
    /// Returns nil when disabled, unsupported, or Accessibility is not granted
    /// (in which case nothing is written). Cancelled or disabled callers never write.
    @discardableResult
    func refreshMenuBarIcons(
        only launchedBundleID: String? = nil,
        demoteMissingAccessory: Bool = false
    ) async -> MenuBarScanTestDouble? {
        guard settings.menuBarTidyEnabled else { return nil }
        guard osSupportsForTesting ?? Self.osSupportsMenuBarTidy() else { return nil }
        if Task.isCancelled { return nil }

        let evaluated: Set<String>
        var preparedPIDs: [pid_t] = []
        var preparedBundleIDs: [String] = []
        var seedCandidates: [MenuBarAppCandidate] = []
        if let launchedBundleID {
            guard launchedBundleID != ownBundleID, !Allowlist.isAppleProcess(launchedBundleID) else {
                return nil
            }
            evaluated = [launchedBundleID]
            if let injected = runningCandidatesForTesting {
                seedCandidates = injected.filter { $0.bundleID == launchedBundleID }
            } else if menuBarScanForTesting == nil, menuBarScanHandlerForTesting == nil {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: launchedBundleID)
                    .first(where: { !$0.isTerminated })
                {
                    preparedPIDs = [app.processIdentifier]
                    preparedBundleIDs = [launchedBundleID]
                    seedCandidates = [candidateFromRunningApp(app)]
                }
            } else {
                seedCandidates = [MenuBarAppCandidate(
                    bundleID: launchedBundleID,
                    kind: .accessory,
                    bundlePath: nil,
                    displayName: launchedBundleID
                )]
            }
        } else {
            let runningSnapshot = runningApplicationsDetailedSnapshot()
            let runningIDs = Set(runningSnapshot.keys)
            if runningBundleIDsForTesting == nil {
                scannedBundleIDs = Array(runningIDs).sorted()
            }
            let pool = Set(settings.menuBarTidyHiddenBundleIDs)
                .union(settings.menuBarTidyKnownBundleIDs)
                .union(scannedBundleIDs)
            let ordered = runningIDs.intersection(pool)
                .filter { $0 != ownBundleID && !Allowlist.isAppleProcess($0) }
                .sorted()
            evaluated = Set(ordered)
            if let injected = runningCandidatesForTesting {
                seedCandidates = injected
            } else {
                seedCandidates = Array(runningSnapshot.values.map(\.candidate))
            }
            if menuBarScanForTesting == nil, menuBarScanHandlerForTesting == nil {
                for id in ordered {
                    if let entry = runningSnapshot[id] {
                        preparedPIDs.append(entry.pid)
                        preparedBundleIDs.append(id)
                    }
                }
            }
        }
        lastScanRequestForTesting = evaluated.sorted()

        let result: MenuBarScanTestDouble?
        var scanEvaluated = evaluated
        if let handler = menuBarScanHandlerForTesting {
            if accessibilityTrustedForTesting == false {
                result = nil
            } else {
                if Task.isCancelled { return nil }
                result = await handler()
            }
        } else if let injected = menuBarScanForTesting {
            result = accessibilityTrustedForTesting == false ? nil : injected
        } else {
            scanEvaluated = Set(preparedBundleIDs)
            lastScanRequestForTesting = preparedBundleIDs
            let pids = preparedPIDs
            let bundleIDs = preparedBundleIDs
            if Task.isCancelled { return nil }
            result = await Task.detached {
                let apps: [(pid: pid_t, bundleID: String)] = zip(pids, bundleIDs).map {
                    (pid: $0, bundleID: $1)
                }
                guard let scan = MenuBarScanner.scan(apps) else { return nil as MenuBarScanTestDouble? }
                return MenuBarScanTestDouble(
                    found: Set(scan.items.map(\.bundleID)), folded: scan.folded)
            }.value
        }
        if Task.isCancelled { return nil }
        guard settings.menuBarTidyEnabled else { return nil }
        guard let result else { return nil }

        let iconless = Set(settings.menuBarTidyIconlessBundleIDs)
        let accessoryIDs = Set(seedCandidates.filter { $0.kind == .accessory }.map(\.bundleID))
        let keepIfMissing = scanEvaluated.intersection(accessoryIDs)
        let seeded = MenuBarTidyZonePolicy.seededAccessoryIDs(
            running: seedCandidates,
            iconless: iconless,
            ownBundleID: ownBundleID
        )
        var updated = MenuBarTidyZonePolicy.updatedIconSet(
            previous: Set(settings.menuBarTidyMenuBarIconBundleIDs),
            found: result.found,
            folded: result.folded,
            evaluated: scanEvaluated,
            hidden: Set(settings.menuBarTidyHiddenBundleIDs),
            keepIfMissing: keepIfMissing
        ).union(seeded)

        var nextIconless = iconless
        let proven = result.found.union(result.folded ?? [])
        nextIconless.subtract(proven)

        if demoteMissingAccessory, isTemporarilyRevealed, result.folded != nil {
            let demoted = MenuBarTidyZonePolicy.demotedAccessoryIDs(
                seeded: seeded,
                evaluated: scanEvaluated.union(seeded),
                found: result.found,
                folded: result.folded,
                hidden: Set(settings.menuBarTidyHiddenBundleIDs)
            )
            if !demoted.isEmpty {
                nextIconless.formUnion(demoted)
                updated.subtract(demoted)
                log("demoted count=\(demoted.count) seeded=\(seeded.count)")
            }
        }

        let sorted = Array(updated).sorted()
        if sorted != settings.menuBarTidyMenuBarIconBundleIDs {
            settings.menuBarTidyMenuBarIconBundleIDs = sorted
            iconEvidenceWriteCountForTesting += 1
        }
        let sortedIconless = Array(nextIconless).sorted()
        if sortedIconless != settings.menuBarTidyIconlessBundleIDs {
            settings.menuBarTidyIconlessBundleIDs = sortedIconless
            iconlessWriteCountForTesting += 1
        }
        if !seeded.isEmpty {
            log("seeded count=\(seeded.count) found=\(result.found.count)")
        }
        return result
    }

    /// Throttled, deduped background refresh for overlay open (F3).
    func requestBackgroundIconRefresh() {
        guard settings.menuBarTidyEnabled else { return }
        guard osSupportsForTesting ?? Self.osSupportsMenuBarTidy() else { return }
        guard isPrimaryInstance else { return }
        let trusted = accessibilityTrustedForTesting ?? AXIsProcessTrusted()
        guard trusted else { return }
        if backgroundRefreshTask != nil { return }
        let minInterval = backgroundRefreshMinIntervalForTesting ?? .seconds(60)
        if let last = lastBackgroundRefreshCompletedAt,
           ContinuousClock.now - last < minInterval
        {
            return
        }
        backgroundRefreshStartCountForTesting += 1
        backgroundRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.refreshMenuBarIcons()
            self.lastBackgroundRefreshCompletedAt = .now
            self.backgroundRefreshCompletedCountForTesting += 1
            self.backgroundRefreshTask = nil
        }
    }

    private struct RunningAppDetail {
        var pid: pid_t
        var candidate: MenuBarAppCandidate
    }

    private func runningApplicationsDetailedSnapshot() -> [String: RunningAppDetail] {
        if let runningCandidatesForTesting {
            var map: [String: RunningAppDetail] = [:]
            for candidate in runningCandidatesForTesting {
                if map[candidate.bundleID] == nil {
                    map[candidate.bundleID] = RunningAppDetail(pid: 0, candidate: candidate)
                }
            }
            if let runningBundleIDsForTesting {
                for id in runningBundleIDsForTesting where map[id] == nil {
                    map[id] = RunningAppDetail(
                        pid: 0,
                        candidate: MenuBarAppCandidate(
                            bundleID: id, kind: .unknown, bundlePath: nil, displayName: id
                        )
                    )
                }
            }
            return map
        }
        if let runningBundleIDsForTesting {
            return Dictionary(uniqueKeysWithValues: runningBundleIDsForTesting.map {
                ($0, RunningAppDetail(
                    pid: 0,
                    candidate: MenuBarAppCandidate(
                        bundleID: $0, kind: .unknown, bundlePath: nil, displayName: $0
                    )
                ))
            })
        }
        var map: [String: RunningAppDetail] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, !app.isTerminated else { continue }
            if map[id] == nil {
                map[id] = RunningAppDetail(pid: app.processIdentifier, candidate: candidateFromRunningApp(app))
            }
        }
        return map
    }

    private func candidateFromRunningApp(_ app: NSRunningApplication) -> MenuBarAppCandidate {
        let path = app.bundleURL?.path
        let kind: MenuBarTidyActivationKind
        switch app.activationPolicy {
        case .regular: kind = .regular
        case .accessory: kind = .accessory
        case .prohibited: kind = .prohibited
        @unknown default: kind = .unknown
        }
        let enclosing = path.flatMap { MenuBarTidyAppEntry.enclosingApp(for: $0) }
        return MenuBarAppCandidate(
            bundleID: app.bundleIdentifier ?? "",
            kind: kind,
            bundlePath: path,
            displayName: app.localizedName ?? app.bundleIdentifier ?? "",
            enclosingApp: enclosing
        )
    }

    /// True when any family member (including satellites) is in the hidden list.
    func isFamilyHidden(_ bundleID: String) -> Bool {
        !relatedBundleIDs(for: bundleID).isDisjoint(with: hiddenBundleIDs)
    }

    /// Primary plus same-family satellites (Box UI, Teams WebView, …) currently known.
    func relatedBundleIDs(for bundleID: String) -> Set<String> {
        let pool = Set(settings.menuBarTidyHiddenBundleIDs)
            .union(settings.menuBarTidyKnownBundleIDs)
            .union(scannedBundleIDs)
            .union([bundleID])
        let members = familyMembers(in: pool)
        let verdicts = MenuBarAppClassifier.classify(
            pool: members.map {
                MenuBarAppCandidate(
                    bundleID: $0.bundleID,
                    kind: $0.kind,
                    bundlePath: $0.bundlePath,
                    displayName: $0.displayName,
                    enclosingApp: $0.enclosingApp
                )
            },
            evidence: MenuBarEvidence(
                iconIDs: Set(settings.menuBarTidyMenuBarIconBundleIDs),
                hiddenIDs: hiddenBundleIDs
            )
        )
        return relatedBundleIDs(for: bundleID, members: members, verdicts: verdicts)
    }

    /// Shared family membership used by settings snapshots and `setHidden`.
    func relatedBundleIDs(
        for bundleID: String,
        members: [FamilyMember],
        verdicts: [String: MenuBarAppVerdict]
    ) -> Set<String> {
        guard let primary = members.first(where: { $0.bundleID == bundleID }) else {
            return [bundleID]
        }
        var related: Set<String> = [bundleID]
        // Classifier members: P1/P2 children assigned to this row, which
        // includes H4 bundle-ID children (e.g. AllMyBatteriesMacHelper)
        // that neither share a family name nor live inside the parent.
        if case .listed(_, let classifierMembers) = verdicts[bundleID] {
            related.formUnion(classifierMembers)
        }
        for member in members where member.bundleID != bundleID {
            if case .excluded(_, let parentID) = verdicts[member.bundleID],
               parentID == bundleID
            {
                related.insert(member.bundleID)
            }
        }
        let family = DockAppDedupePolicy.familyKey(displayName: primary.displayName)
        for entry in members where entry.bundleID != bundleID {
            if DockAppDedupePolicy.familyKey(displayName: entry.displayName) == family {
                related.insert(entry.bundleID)
                continue
            }
            if let parentPath = primary.bundlePath,
               let childPath = entry.bundlePath,
               childPath.hasPrefix(parentPath.hasSuffix(".app") ? parentPath : parentPath + ".app")
            {
                related.insert(entry.bundleID)
            }
        }
        return related
    }

    /// One-shot running-app map of bundleID → pid for full-scan preparation.
    private func runningApplicationsSnapshot() -> [String: pid_t] {
        if let runningBundleIDsForTesting {
            return Dictionary(uniqueKeysWithValues: runningBundleIDsForTesting.map { ($0, pid_t(0)) })
        }
        var map: [String: pid_t] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, !app.isTerminated else { continue }
            if map[id] == nil {
                map[id] = app.processIdentifier
            }
        }
        return map
    }

    private func familyMembers(in pool: Set<String>) -> [FamilyMember] {
        if let familyMembersForTesting {
            return familyMembersForTesting.filter {
                pool.contains($0.bundleID)
                    && $0.bundleID != ownBundleID
                    && !Allowlist.isAppleProcess($0.bundleID)
            }
        }
        return pool
            .filter { $0 != ownBundleID && !Allowlist.isAppleProcess($0) }
            .map { id in
                let entry = MenuBarTidyAppEntry(bundleID: id)
                return FamilyMember(
                    bundleID: entry.bundleID,
                    displayName: entry.name,
                    bundlePath: entry.bundlePath,
                    kind: entry.activationKind,
                    enclosingApp: entry.enclosingApp
                )
            }
    }

    func shutdown() {
        generation &+= 1
        revealScanTask?.cancel()
        revealScanTask = nil
        launchScanTask?.cancel()
        launchScanTask = nil
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = nil
        keeper?.cancel()
        clockBridge.disarm()
        clockArmed = false
        upstreamWatch.stop()
        removeWorkspaceObservers()
        restriction.clear()
        isHoldingAssertion = false
        pauseReason = .disabled
        log("shutdown clear")
    }

    /// Whether overlay routing should intercept a menu-bar-only hidden app.
    func shouldRouteHiddenMenuBarOnly(_ bundleID: String) -> Bool {
        settings.menuBarTidyEnabled
            && isHoldingAssertion
            && isFamilyHidden(bundleID)
    }

    /// Whether the make-room path may temporarily shrink the allowlist (F6).
    func canMakeRoom(for bundleID: String) -> Bool {
        guard bundleID != ownBundleID, !Allowlist.isAppleProcess(bundleID) else { return false }
        let reason = evaluatePauseReason()
        guard reason == .none || reason == .nothingHiddenRunning else { return false }
        if pauseReason == .clockTapFailed { return false }
        armClockIfNeeded()
        guard clockArmed else { return false }
        return true
    }

    func revealAndPress(
        bundleID: String,
        pid: pid_t,
        preferred: PressMethod = .accessibility
    ) async -> DockActionResult {
        let family = relatedBundleIDs(for: bundleID)
        pressingRevealedBundleIDs = family
        defer {
            pressingRevealedBundleIDs = []
            reevaluate(reason: "press-finished")
        }

        var known = Set(settings.menuBarTidyKnownBundleIDs)
        known.formUnion(family)
        settings.menuBarTidyKnownBundleIDs = Array(known).sorted()

        await applyAllowlist(revealed: family, roomFor: nil, extraAllowed: [])

        var madeRoom = false
        var firstPress: PressOutcome?
        var secondPress: PressOutcome?
        var owner = await ownerFor(
            phase: .initial, family: family, rootBundleID: bundleID, rootPID: pid
        )
        log(
            "revealAndPress bundle=\(bundleID) familyCount=\(family.count) owner=\(owner?.bundleID ?? "nil") ownerSource=\(owner?.source.rawValue ?? "nil") ownerPID=\(owner?.pid ?? -1)"
        )

        var outcome: PressOutcome = .notDrawn
        if let owner, owner.source == .axItems {
            let item = MenuBarItem(
                bundleID: owner.bundleID, pid: owner.pid, index: 0, label: nil
            )
            outcome = await pressItem(item, preferred: preferred)
            firstPress = outcome
            if case .finished = outcome {
                log("revealAndPress firstPress=finished result=activated")
                return .activated
            }
            if case .noResponse = outcome {
                log("revealAndPress firstPress=noResponse result=menuBarNoResponse")
                return .menuBarNoResponse
            }
        }

        let isSameApp = sameAppForTesting
            ?? (NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID)
        let isResolvedCopy = resolvedApplicationsCopyForTesting
            ?? Self.isResolvedApplicationsCopy(bundleID: bundleID)
        let needsRoom = Allowlist.makesRoom(
            after: .notDrawn,
            isSameApp: isSameApp,
            isResolvedCopy: isResolvedCopy,
            madeRoom: madeRoom
        )
        if needsRoom {
            madeRoom = true
            let roomTarget = owner?.bundleID ?? bundleID
            await applyAllowlist(revealed: family, roomFor: roomTarget, extraAllowed: family)
            if let settle = roomForSettleForTesting {
                await settle()
            }
            owner = await ownerFor(
                phase: .afterRoom, family: family, rootBundleID: bundleID, rootPID: pid
            )
            log(
                "revealAndPress roomFor=\(roomTarget) owner=\(owner?.bundleID ?? "nil") ownerSource=\(owner?.source.rawValue ?? "nil")"
            )
            if let owner {
                let item = MenuBarItem(
                    bundleID: owner.bundleID, pid: owner.pid, index: 0, label: nil
                )
                outcome = await pressItem(item, preferred: preferred)
                secondPress = outcome
            } else {
                outcome = .notDrawn
                secondPress = .notDrawn
            }
        }

        if case .finished = outcome {
            log(
                "revealAndPress firstPress=\(String(describing: firstPress)) secondPress=\(String(describing: secondPress)) roomFor=\(madeRoom) result=activated"
            )
            return .activated
        }
        if case .noResponse = outcome {
            log("revealAndPress result=menuBarNoResponse")
            return .menuBarNoResponse
        }

        let opened = await fallbackOpen(bundleID: bundleID, pid: pid, family: family)
        if opened {
            log("revealAndPress fallback=opened result=activated")
            return .activated
        }
        let result: DockActionResult = madeRoom ? .menuBarNoRoom : .menuBarNotDrawn
        log(
            "revealAndPress firstPress=\(String(describing: firstPress)) secondPress=\(String(describing: secondPress)) roomFor=\(madeRoom) fallback=false result=\(result)"
        )
        return result
    }

    private func ownerFor(
        phase: OwnerPhase,
        family: Set<String>,
        rootBundleID: String,
        rootPID: pid_t
    ) async -> Owner? {
        if let resolver = menuBarOwnerResolverForTesting {
            return await resolver(family, phase)
        }
        if pressHandlerForTesting != nil {
            // Legacy test mode (r3 S5.3a): root is the owner; no AX/slot probes.
            return Owner(bundleID: rootBundleID, pid: rootPID, source: .axItems)
        }
        return await resolveMenuBarOwner(family: family, rootPID: rootPID, phase: phase)
    }

    private func resolveMenuBarOwner(
        family: Set<String>,
        rootPID: pid_t,
        phase: OwnerPhase
    ) async -> Owner? {
        let candidates: [(bundleID: String, pid: pid_t)] = family.compactMap { id in
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { !$0.isTerminated })
            {
                return (id, app.processIdentifier)
            }
            return nil
        }
        guard !candidates.isEmpty else { return nil }

        let timeout: TimeInterval = phase == .initial ? 1.5 : 3.0
        let axOwner: Owner? = await withTaskGroup(of: Owner?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let items = MenuBarScanner.waitForItems(
                        pid: candidate.pid, bundleID: candidate.bundleID, timeout: timeout
                    )
                    guard !items.isEmpty else { return nil }
                    return Owner(
                        bundleID: candidate.bundleID, pid: candidate.pid, source: .axItems
                    )
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }
        if let axOwner { return axOwner }
        if phase == .afterRoom { return nil }
        for candidate in candidates {
            if MenuBarScanner.hasSlot(pid: candidate.pid) {
                return Owner(bundleID: candidate.bundleID, pid: candidate.pid, source: .slot)
            }
        }
        _ = rootPID
        return nil
    }

    private func fallbackOpen(bundleID: String, pid: pid_t, family: Set<String>) async -> Bool {
        if let override = fallbackOpenForTesting {
            return await override(bundleID, pid)
        }
        // Legacy press-handler tests: treat missing fallback as no window opened.
        if pressHandlerForTesting != nil {
            return false
        }
        let url = NSRunningApplication(processIdentifier: pid)?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        if let url {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        if let app = NSRunningApplication(processIdentifier: pid) {
            _ = app.activate()
        }
        try? await Task.sleep(for: .milliseconds(300))
        return family.contains { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .contains { !$0.isTerminated && Self.hasLayerZeroWindow(pid: $0.processIdentifier) }
        }
    }

    private static func hasLayerZeroWindow(pid: pid_t) -> Bool {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return info.contains { entry in
            guard let owner = entry[kCGWindowOwnerPID as String] as? pid_t, owner == pid else {
                return false
            }
            let layer = entry[kCGWindowLayer as String] as? Int ?? -1
            return layer == 0
        }
    }

    private func applyAllowlist(
        revealed: Set<String>,
        roomFor: String?,
        extraAllowed: Set<String> = []
    ) async {
        var allow = Allowlist.compute(
            running: runningBundleIDs(),
            known: Set(settings.menuBarTidyKnownBundleIDs),
            hidden: hiddenBundleIDs,
            revealed: revealed,
            roomFor: roomFor,
            ownBundleID: ownBundleID
        )
        allow.formUnion(extraAllowed)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            restriction.apply(allowing: allow, force: true) { _ in cont.resume() }
        }
    }

    private func pressItem(_ item: MenuBarItem, preferred: PressMethod) async -> PressOutcome {
        if let pressHandlerForTesting {
            return await pressHandlerForTesting(item, preferred)
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<PressOutcome, Never>) in
            ItemPresser().press(item, preferred: preferred) { outcome in
                cont.resume(returning: outcome)
            }
        }
    }

    private static func isResolvedApplicationsCopy(bundleID: String) -> Bool {
        let url = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated }?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        guard let path = url?.path else { return false }
        return InstallLocation.isInApplications(path)
    }

    // MARK: - Evaluation

    func reevaluate(reason: String) {
        generation &+= 1
        let myGeneration = generation
        let decision = evaluatePauseReason()
        pauseReason = decision
        log("reevaluate reason=\(reason) pause=\(String(describing: decision))")

        guard decision == .none || decision == .nothingHiddenRunning || decision == .temporarilyRevealed else {
            clearRestriction(generation: myGeneration)
            return
        }

        if decision == .temporarilyRevealed {
            clearRestriction(generation: myGeneration)
            return
        }

        guard decision == .none else {
            // nothingHiddenRunning
            clearRestriction(generation: myGeneration)
            return
        }

        armClockIfNeeded()
        guard clockArmed else {
            pauseReason = .clockTapFailed
            clearRestriction(generation: myGeneration)
            return
        }

        let revealed = pressingRevealedBundleIDs
        let allow = Allowlist.compute(
            running: runningBundleIDs(),
            known: Set(settings.menuBarTidyKnownBundleIDs),
            hidden: hiddenBundleIDs,
            revealed: revealed,
            ownBundleID: ownBundleID
        )
        restriction.apply(allowing: allow) { [weak self] failure in
            guard let self, self.generation == myGeneration else { return }
            if let failure {
                self.isHoldingAssertion = false
                self.log("assertion rejected: \(failure)")
                self.keeper?.trigger(.failed)
            } else {
                self.isHoldingAssertion = self.restriction.allowed != nil
                self.log("assertion confirmed count=\(allow.count)")
            }
        }
        isHoldingAssertion = restriction.allowed != nil
        noteKnownRunning()
    }

    private func evaluatePauseReason() -> MenuBarTidyPauseReason {
        guard settings.menuBarTidyEnabled else { return .disabled }
        guard isPrimaryInstance else { return .notPrimaryInstance }
        if !(osSupportsForTesting ?? Self.osSupportsMenuBarTidy()) {
            return .unsupportedOS
        }
        let apiOK = privateAPIAvailableForTesting ?? restriction.isAvailable
        guard apiOK else { return .privateAPIUnavailable }
        if let problem = installProblem() {
            return .installLocation(problem)
        }
        let trusted = accessibilityTrustedForTesting ?? AXIsProcessTrusted()
        guard trusted else { return .accessibilityMissing }
        if upstreamWatch.isUpstreamRunning { return .upstreamCapyBar }
        if isTemporarilyRevealed { return .temporarilyRevealed }
        let needs = Allowlist.needsRestriction(
            running: runningBundleIDs(),
            hidden: hiddenBundleIDs,
            ownBundleID: ownBundleID
        )
        guard needs else { return .nothingHiddenRunning }
        return .none
    }

    private func shouldWantRestriction() -> Bool {
        let reason = evaluatePauseReason()
        return reason == .none
    }

    private func clearRestriction(generation: UInt64) {
        keeper?.cancel()
        clockBridge.disarm()
        clockArmed = false
        restriction.clear()
        isHoldingAssertion = false
        log("clear generation=\(generation)")
    }

    private func armClockIfNeeded() {
        // Test seam: inject success/failure without relying on a real CGEvent tap.
        if let override = clockTapOKForTesting {
            clockArmed = override
            if override { _ = clockBridge.arm() }
            return
        }
        if clockArmed { return }
        clockArmed = clockBridge.arm()
        if !clockArmed {
            pauseReason = .clockTapFailed
            log("clock tap create failed")
        }
    }

    private func suspendForClock() -> Bool {
        let ok = restriction.suspend()
        if ok { log("temporarily lifted for clock") }
        return ok
    }

    private func resumeAfterClock() {
        restriction.resume { [weak self] failure in
            guard let self else { return }
            if failure != nil {
                self.isHoldingAssertion = false
                self.keeper?.trigger(.failed)
            } else {
                self.isHoldingAssertion = self.restriction.allowed != nil
            }
            self.log("restored after clock failure=\(String(describing: failure))")
        }
    }

    private func resendRestriction(done: @escaping @MainActor (Bool) -> Void) {
        let myGeneration = generation
        let allow = Allowlist.compute(
            running: runningBundleIDs(),
            known: Set(settings.menuBarTidyKnownBundleIDs),
            hidden: hiddenBundleIDs,
            ownBundleID: ownBundleID
        )
        restriction.apply(allowing: allow, force: true) { [weak self] failure in
            guard let self, self.generation == myGeneration else {
                done(false)
                return
            }
            self.isHoldingAssertion = failure == nil && self.restriction.allowed != nil
            done(failure == nil)
        }
    }

    private func installProblem() -> InstallLocation.Problem? {
        if let override = installLocationOKForTesting {
            return override ? nil : .outsideApplications
        }
        let bundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ownBundleID)?
            .resolvingSymlinksInPath().path
        return InstallLocation.problem(bundlePath: bundlePath, resolvedPath: resolved)
    }

    private static func osSupportsMenuBarTidy() -> Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    private func runningBundleIDs() -> Set<String> {
        if let runningBundleIDsForTesting { return runningBundleIDsForTesting }
        let apps = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        scannedBundleIDs = Array(Set(apps)).sorted()
        return Set(apps)
    }

    private func noteKnownRunning() {
        var known = Set(settings.menuBarTidyKnownBundleIDs)
        let before = known.count
        known.formUnion(runningBundleIDs().filter { !Allowlist.isAppleProcess($0) && $0 != ownBundleID })
        if known.count != before {
            settings.menuBarTidyKnownBundleIDs = Array(known).sorted()
        }
    }

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            Task { @MainActor in
                self?.handleWorkspace(isWake: false)
                self?.scheduleLaunchScan(bundleID: bundleID)
            }
        }
        workspaceObservers.append(launchToken)
        let names: [NSNotification.Name] = [
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didWakeNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let isWake = note.name == NSWorkspace.didWakeNotification
                Task { @MainActor in
                    self?.handleWorkspace(isWake: isWake)
                }
            }
            workspaceObservers.append(token)
        }
    }

    private func scheduleLaunchScan(bundleID: String?) {
        guard let bundleID, bundleID != ownBundleID, !Allowlist.isAppleProcess(bundleID) else { return }
        launchScanTask?.cancel()
        launchScanTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            await self?.refreshMenuBarIcons(only: bundleID)
        }
    }

    private func handleWorkspace(isWake: Bool) {
        if isWake {
            keeper?.trigger(.woke)
            return
        }
        if agentWatch.observe(MenuBarAgentWatch.currentPID()) {
            keeper?.trigger(.agentRestarted)
        }
        reevaluate(reason: "workspace")
    }

    private func removeWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers = []
    }

    private func log(_ message: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastLogAt[message], now - last < 30 { return }
        lastLogAt[message] = now
        DiagnosticLog.shared.write(level: .info, category: "menuBarTidy", message: message)
    }
}
