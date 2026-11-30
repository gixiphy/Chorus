import AppKit
import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class DockCoordinator {
    let catalog: DockCatalog
    let actionExecutor: DockActionExecutor
    private(set) var settings: DockSettings
    private(set) var lastReload: (pinned: Int, running: Int, at: Date)?
    var isPrimaryInstance: Bool = true

    @ObservationIgnored private var overlayController: DockOverlayController?
    @ObservationIgnored var onSettingsChange: ((DockSettings) -> Void)?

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

    /// Pinned, then running, then menu-bar-only — overlay source order.
    var overlayEntries: [DockAppEntry] {
        catalog.snapshot.pinned + catalog.snapshot.running + catalog.snapshot.menuBarOnly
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

    func attach(overlayController: DockOverlayController? = nil) {
        self.overlayController = overlayController
    }

    func applySettings(_ newSettings: DockSettings) {
        settings = newSettings
        onSettingsChange?(newSettings)
        overlayController?.apply(settings: settings, isPrimaryInstance: isPrimaryInstance)
    }

    func reloadCatalog() {
        _ = catalog.reload()
        lastReload = (
            pinned: catalog.snapshot.pinned.count,
            running: catalog.snapshot.running.count,
            at: Date()
        )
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

    func reconcile() {
        guard isPrimaryInstance else {
            overlayController?.apply(settings: settings, isPrimaryInstance: false)
            return
        }
        overlayController?.apply(settings: settings, isPrimaryInstance: true)
    }

    func shutdown() {
        overlayController?.shutdown()
    }
}
