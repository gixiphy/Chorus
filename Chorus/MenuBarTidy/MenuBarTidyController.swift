import AppKit
import ApplicationServices
import ChorusCore
import Foundation
import MenuBarTidyKit
import Observation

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
    /// Test seam: mark assertion held without waiting for MenuBarAgent.
    func forceHoldingForTesting(_ holding: Bool) {
        isHoldingAssertion = holding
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
    }

    func setHidden(_ bundleID: String, hidden: Bool) {
        guard bundleID != ownBundleID, !Allowlist.isAppleProcess(bundleID) else { return }
        var list = Set(settings.menuBarTidyHiddenBundleIDs)
        let targets = relatedBundleIDs(for: bundleID)
        if hidden {
            list.formUnion(targets)
        } else {
            list.subtract(targets)
        }
        settings.menuBarTidyHiddenBundleIDs = Array(list).sorted()
        reevaluate(reason: "set-hidden")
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
        let entries = pool
            .filter { $0 != ownBundleID && !Allowlist.isAppleProcess($0) }
            .map(MenuBarTidyAppEntry.init(bundleID:))
        guard let primary = entries.first(where: { $0.bundleID == bundleID }) else {
            return [bundleID]
        }
        let family = DockAppDedupePolicy.familyKey(displayName: primary.name)
        var related: Set<String> = [bundleID]
        for entry in entries where entry.bundleID != bundleID {
            if DockAppDedupePolicy.familyKey(displayName: entry.name) == family {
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

    func shutdown() {
        generation &+= 1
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
            && hiddenBundleIDs.contains(bundleID)
    }

    func revealAndPress(
        bundleID: String,
        pid: pid_t,
        preferred: PressMethod = .accessibility
    ) async -> DockActionResult {
        // Router owns busy/serialization; this path does the temporary reveal + press.
        let item = MenuBarItem(bundleID: bundleID, pid: pid, index: 0, label: nil)
        let previousRevealed = isTemporarilyRevealed
        // Temporarily add to allowlist by revealing.
        var known = Set(settings.menuBarTidyKnownBundleIDs)
        known.insert(bundleID)
        settings.menuBarTidyKnownBundleIDs = Array(known).sorted()

        let allow = Allowlist.compute(
            running: runningBundleIDs(),
            known: Set(settings.menuBarTidyKnownBundleIDs),
            hidden: hiddenBundleIDs,
            revealed: [bundleID],
            ownBundleID: ownBundleID
        )
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            restriction.apply(allowing: allow, force: true) { _ in cont.resume() }
        }

        let outcome = await withCheckedContinuation { (cont: CheckedContinuation<PressOutcome, Never>) in
            ItemPresser().press(item, preferred: preferred) { outcome in
                cont.resume(returning: outcome)
            }
        }

        // Restore hide after menu closes.
        if !previousRevealed {
            reevaluate(reason: "press-finished")
        }

        switch outcome {
        case .finished:
            return .activated
        case .notDrawn:
            return .menuBarNotDrawn
        case .noResponse:
            return .menuBarNoResponse
        }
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

        let allow = Allowlist.compute(
            running: runningBundleIDs(),
            known: Set(settings.menuBarTidyKnownBundleIDs),
            hidden: hiddenBundleIDs,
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
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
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
