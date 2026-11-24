import AppKit
import ChorusCore
import Foundation
import Observation

enum DockTouchBarPhase: String, Equatable, Sendable {
    case disabled
    case enabled
    case paused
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
    }

    func resumeTouchBarManually() {
        manuallyPaused = false
        reconcile()
    }

    func noteConflictDetected(_ detected: Bool) {
        if detected {
            touchBarPhase = .paused
            touchBarController?.dismiss()
        } else if !manuallyPaused {
            reconcile()
        }
    }

    func noteSessionInvalidated() {
        touchBarController?.dismiss()
        if touchBarPhase == .enabled {
            touchBarPhase = .paused
        }
    }

    func reconcile(probe: TouchBarProbeReport? = nil) {
        if let probe { lastProbe = probe }
        guard isPrimaryInstance else {
            shortcutController?.stop()
            touchBarController?.dismiss()
            touchBarPhase = .disabled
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

        let presentationAllowed = (lastProbe?.presentationAllowed ?? false)
            && TouchBarPrivateBridge.abiVerified
            && settings.touchBarEnabled
            && !manuallyPaused

        if presentationAllowed {
            touchBarPhase = .enabled
            touchBarController?.presentIfAllowed(snapshot: catalog.snapshot, settings: settings)
        } else {
            touchBarPhase = settings.touchBarEnabled && manuallyPaused ? .paused : .disabled
            touchBarController?.dismiss()
        }
    }

    func shutdown() {
        shortcutController?.stop()
        touchBarController?.shutdown()
        touchBarPhase = .disabled
    }

    func perform(slot: DockSlot) async -> DockActionResult {
        guard let entry = DockShortcutMapping.entry(in: catalog.snapshot, slot: slot) else {
            return .failed
        }
        return await actionExecutor.perform(entry.identity, availability: entry.availability)
    }
}
