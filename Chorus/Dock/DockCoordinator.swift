import AppKit
import ChorusCore
import Foundation
import Observation

enum DockTouchBarPhase: String, Equatable, Sendable {
    case disabled
    case enabled
    case paused
}

enum DockTouchBarBlockReason: String, Equatable, Hashable, Sendable, CaseIterable {
    case notPrimaryInstance
    case touchBarDisabled
    case manuallyPaused
    case conflictDetected
    case hardwareUnknown
    case hardwareAbsent
    case serviceNotObserved
    case serviceUnknown
    case frameworkMissing
    case frameworkUnknown
    case abiUnverified

    var chineseDescription: String {
        switch self {
        case .notPrimaryInstance:
            return "非主要實例：具名 instance 不呈現 Touch Bar"
        case .touchBarDisabled:
            return "Touch Bar Dock 未啟用"
        case .manuallyPaused:
            return "已手動暫停 Touch Bar"
        case .conflictDetected:
            return "偵測到 Pock／MTMR 等衝突程式"
        case .hardwareUnknown:
            return "硬體未知：此機型不在 Touch Bar 白名單"
        case .hardwareAbsent:
            return "硬體判定為無 Touch Bar"
        case .serviceNotObserved:
            return "未觀察到 Touch Bar 相關服務"
        case .serviceUnknown:
            return "無法讀取 Touch Bar 服務狀態"
        case .frameworkMissing:
            return "DFRFoundation 框架缺失"
        case .frameworkUnknown:
            return "DFRFoundation 框架狀態未知"
        case .abiUnverified:
            return "私有呈現 ABI 尚未驗證：正式啟動不會呈現 Touch Bar"
        }
    }

    static func fromProbeReason(_ reason: String) -> DockTouchBarBlockReason? {
        DockTouchBarBlockReason(rawValue: reason)
    }
}

@MainActor
@Observable
final class DockCoordinator {
    let catalog: DockCatalog
    let actionExecutor: DockActionExecutor
    private(set) var settings: DockSettings
    private(set) var touchBarPhase: DockTouchBarPhase = .disabled
    private(set) var shortcutPageIndex: Int = 0
    private(set) var pendingShortcutPageIndex: Int?
    private(set) var lastProbe: TouchBarProbeReport?
    private(set) var lastProbeAt: Date?
    private(set) var lastReload: (pinned: Int, running: Int, at: Date)?
    private(set) var manuallyPaused = false
    private(set) var conflictDetected = false
    private(set) var blockReasons: [DockTouchBarBlockReason] = []
    var isPrimaryInstance: Bool = true

    @ObservationIgnored private var shortcutController: DockShortcutController?
    @ObservationIgnored private var touchBarController: DockTouchBarController?
    @ObservationIgnored private var overlayController: DockOverlayController?
    @ObservationIgnored var onSettingsChange: ((DockSettings) -> Void)?

    var lastShortcutResult: DockHotKeyRegistrationResult? { shortcutController?.lastResult }
    var overlayTriggerStatus: DockOverlayTriggerStatus? { overlayController?.triggerStatus }
    var overlayMissingPermissions: Set<DockOverlayPermission> {
        overlayController?.missingPermissions ?? []
    }
    var overlaySessionPartialFailures: [UInt32] {
        overlayController?.sessionPartialFailures ?? []
    }
    var overlayTapCreationFailed: Bool {
        overlayController?.tapCreationFailed ?? false
    }

    /// Pinned apps followed by running (unpinned) apps — overlay source order.
    var overlayEntries: [DockAppEntry] {
        catalog.snapshot.pinned + catalog.snapshot.running
    }

    var touchBarEntrySummary: (total: Int, pinned: Int, running: Int) {
        let pinned = catalog.snapshot.pinned.count
        let running = settings.includeRunningApps ? catalog.snapshot.running.count : 0
        return (pinned + running, pinned, running)
    }

    var shortcutPageCount: Int {
        DockShortcutMapping.pages(from: catalog.snapshot, pendingPageIndex: 0).0.count
    }

    /// Software enablement for Dock settings / status-item copy.
    /// Independent of hardware presentation (`touchBarPhase` stays `.disabled`
    /// when ABI route is nil so production never presents Touch Bar).
    var statusLine: String {
        guard settings.touchBarEnabled else { return "狀態：停用" }
        if manuallyPaused || conflictDetected { return "狀態：暫停" }
        return "狀態：啟用"
    }

    var shortcutStatusLine: String {
        guard settings.shortcutsEnabled else { return "鍵盤備援：已停用" }
        guard let result = lastShortcutResult else { return "鍵盤備援：—" }
        if result.disabled { return "鍵盤備援：已停用" }
        if let failed = result.failedIDs.keys.sorted().first {
            return "鍵盤備援：F\(failed) 註冊失敗（被其他 App 佔用）"
        }
        if result.registeredIDs.isEmpty {
            return "鍵盤備援：已啟用（尚無熱鍵）"
        }
        let symbols = modifierSymbols(settings.shortcutModifiers)
        return "鍵盤備援：已註冊 \(symbols)F1–F8"
    }

    private func modifierSymbols(_ modifiers: DockShortcutModifiers) -> String {
        var parts = ""
        if modifiers.control { parts += "⌃" }
        if modifiers.option { parts += "⌥" }
        if modifiers.command { parts += "⌘" }
        if modifiers.shift { parts += "⇧" }
        return parts
    }

    init(
        catalog: DockCatalog = DockCatalog(),
        actionExecutor: DockActionExecutor = DockActionExecutor(),
        settings: DockSettings = .default
    ) {
        self.catalog = catalog
        self.actionExecutor = actionExecutor
        self.settings = settings
    }

    func attach(
        shortcutController: DockShortcutController?,
        touchBarController: DockTouchBarController?,
        overlayController: DockOverlayController? = nil
    ) {
        self.shortcutController = shortcutController
        self.touchBarController = touchBarController
        self.overlayController = overlayController
    }

    func applySettings(_ newSettings: DockSettings) {
        settings = newSettings
        onSettingsChange?(newSettings)
        // Always recompute Touch Bar entries (even when ABI route is nil / not presented).
        touchBarController?.update(snapshot: catalog.snapshot, settings: settings)
        overlayController?.apply(settings: settings, isPrimaryInstance: isPrimaryInstance)
        reconcile()
    }

    func reloadCatalog() {
        _ = catalog.reload()
        lastReload = (
            pinned: catalog.snapshot.pinned.count,
            running: catalog.snapshot.running.count,
            at: Date()
        )
        shortcutController?.apply(snapshot: catalog.snapshot, settings: settings, pageIndex: shortcutPageIndex)
        touchBarController?.update(snapshot: catalog.snapshot, settings: settings)
    }

    func previewOverlay() {
        overlayController?.previewOverlay()
    }

    func suspendOverlayTrigger() {
        overlayController?.suspendTrigger()
    }

    func resumeOverlayTrigger() {
        overlayController?.resumeTrigger()
    }

    func setShortcutPage(_ page: Int) {
        let count = shortcutPageCount
        if count <= 0 {
            pendingShortcutPageIndex = 0
            return
        }
        pendingShortcutPageIndex = min(max(0, page), count - 1)
    }

    func commitPendingPage() {
        if let pending = pendingShortcutPageIndex {
            let count = shortcutPageCount
            shortcutPageIndex = count <= 0 ? 0 : min(max(0, pending), count - 1)
            pendingShortcutPageIndex = nil
        }
        shortcutController?.apply(snapshot: catalog.snapshot, settings: settings, pageIndex: shortcutPageIndex)
    }

    func pauseTouchBarManually() {
        guard settings.touchBarEnabled else { return }
        manuallyPaused = true
        touchBarPhase = .paused
        touchBarController?.dismiss()
        refreshBlockReasons()
    }

    func resumeTouchBarManually() {
        manuallyPaused = false
        reconcile()
    }

    func noteConflictDetected(_ detected: Bool) {
        conflictDetected = detected
        if detected {
            touchBarPhase = .paused
            touchBarController?.dismiss()
            refreshBlockReasons()
        } else if !manuallyPaused {
            reconcile()
        } else {
            refreshBlockReasons()
        }
    }

    func noteSessionInvalidated() {
        touchBarController?.dismiss()
        if touchBarPhase == .enabled {
            touchBarPhase = .paused
        }
        refreshBlockReasons()
    }

    func reconcile(probe: TouchBarProbeReport? = nil) {
        if let probe {
            lastProbe = probe
            lastProbeAt = Date()
        }
        guard isPrimaryInstance else {
            shortcutController?.stop()
            touchBarController?.dismiss()
            overlayController?.apply(settings: settings, isPrimaryInstance: false)
            touchBarPhase = .disabled
            refreshBlockReasons()
            return
        }

        // Always go through apply so lastResult reflects disabled vs registered.
        shortcutController?.apply(
            snapshot: catalog.snapshot,
            settings: settings,
            pageIndex: shortcutPageIndex
        )
        overlayController?.apply(settings: settings, isPrimaryInstance: true)

        let routeAvailable = touchBarController?.isPresentationRouteAvailable ?? false
        let presentationAllowed = (lastProbe?.presentationAllowed ?? false)
            && routeAvailable
            && settings.touchBarEnabled
            && !manuallyPaused
            && !conflictDetected

        if presentationAllowed {
            touchBarPhase = .enabled
            touchBarController?.presentIfAllowed(snapshot: catalog.snapshot, settings: settings)
        } else {
            touchBarPhase = settings.touchBarEnabled && (manuallyPaused || conflictDetected)
                ? .paused
                : .disabled
            touchBarController?.dismiss()
        }
        refreshBlockReasons()
    }

    func shutdown() {
        shortcutController?.stop()
        touchBarController?.shutdown()
        overlayController?.shutdown()
        touchBarPhase = .disabled
        refreshBlockReasons()
    }

    func perform(slot: DockSlot) async -> DockActionResult {
        guard let entry = DockShortcutMapping.entry(in: catalog.snapshot, slot: slot) else {
            return .failed
        }
        return await actionExecutor.perform(entry.identity, availability: entry.availability)
    }

    private func refreshBlockReasons() {
        var reasons: [DockTouchBarBlockReason] = []
        if !isPrimaryInstance {
            reasons.append(.notPrimaryInstance)
        }
        if !settings.touchBarEnabled {
            reasons.append(.touchBarDisabled)
        }
        if manuallyPaused {
            reasons.append(.manuallyPaused)
        }
        if conflictDetected {
            reasons.append(.conflictDetected)
        }
        if let probe = lastProbe {
            for raw in probe.reasons {
                if let mapped = DockTouchBarBlockReason.fromProbeReason(raw),
                   !reasons.contains(mapped) {
                    reasons.append(mapped)
                }
            }
        } else if touchBarController?.isPresentationRouteAvailable != true {
            // Without a probe yet, still surface the production ABI gate.
            if !reasons.contains(.abiUnverified) {
                reasons.append(.abiUnverified)
            }
        }
        blockReasons = reasons
    }
}
