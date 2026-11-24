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
    private(set) var manuallyPaused = false
    private(set) var conflictDetected = false
    private(set) var blockReasons: [DockTouchBarBlockReason] = []
    var isPrimaryInstance: Bool = true

    @ObservationIgnored private var shortcutController: DockShortcutController?
    @ObservationIgnored private var touchBarController: DockTouchBarController?
    @ObservationIgnored var onSettingsChange: ((DockSettings) -> Void)?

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
        touchBarController: DockTouchBarController?
    ) {
        self.shortcutController = shortcutController
        self.touchBarController = touchBarController
    }

    func applySettings(_ newSettings: DockSettings) {
        settings = newSettings
        onSettingsChange?(newSettings)
        reconcile()
    }

    func reloadCatalog() {
        _ = catalog.reload()
        shortcutController?.apply(snapshot: catalog.snapshot, settings: settings, pageIndex: shortcutPageIndex)
        touchBarController?.update(snapshot: catalog.snapshot, settings: settings)
    }

    func setShortcutPage(_ page: Int) {
        pendingShortcutPageIndex = page
    }

    func commitPendingPage() {
        if let pending = pendingShortcutPageIndex {
            shortcutPageIndex = pending
            pendingShortcutPageIndex = nil
        }
        shortcutController?.apply(snapshot: catalog.snapshot, settings: settings, pageIndex: shortcutPageIndex)
    }

    func pauseTouchBarManually() {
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
        if let probe { lastProbe = probe }
        guard isPrimaryInstance else {
            shortcutController?.stop()
            touchBarController?.dismiss()
            touchBarPhase = .disabled
            refreshBlockReasons()
            return
        }

        if settings.shortcutsCanActivate {
            shortcutController?.apply(
                snapshot: catalog.snapshot,
                settings: settings,
                pageIndex: shortcutPageIndex
            )
        } else {
            shortcutController?.stop()
        }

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
