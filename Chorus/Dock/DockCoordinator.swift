import AppKit
import ChorusCore
import Foundation
import MenuBarTidyKit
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
    @ObservationIgnored var menuBarTidyRouter: MenuBarTidyOverlayRouter?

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
        settings: DockSettings = .default,
        menuBarTidySettingsStore: SettingsStore? = nil
    ) {
        self.catalog = catalog
        self.actionExecutor = actionExecutor
        self.settings = settings
        // §6.3: the Dock overlay shares the settings evidence and pool.
        // Stored lists are used as-is even when menu-bar tidy is off.
        if let menuBarTidySettingsStore {
            catalog.menuBarEvidence = { [weak menuBarTidySettingsStore] in
                guard let store = menuBarTidySettingsStore else {
                    return (MenuBarEvidence(iconIDs: [], hiddenIDs: []), pool: [])
                }
                let hidden = Set(store.menuBarTidyHiddenBundleIDs)
                let icons = Set(store.menuBarTidyMenuBarIconBundleIDs)
                let own = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
                let pool = hidden
                    .union(store.menuBarTidyKnownBundleIDs)
                    .filter { $0 != own && !Allowlist.isAppleProcess($0) }
                    .map { MenuBarTidyAppEntry(bundleID: $0).candidate }
                return (MenuBarEvidence(iconIDs: icons, hiddenIDs: hidden), pool: pool)
            }
        }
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
        menuBarTidyRouter?.requestIconRefresh()
    }

    func previewOverlay() {
        overlayController?.previewOverlay()
    }

    /// Overlay activation: hidden menu-bar-only apps go through menu-bar tidy when active.
    /// Non-hidden menu-bar-only apps report success only when a window opens or an icon is pressed.
    func perform(_ entry: DockAppEntry) async -> DockActionResult {
        if let router = menuBarTidyRouter, router.shouldHandle(entry) {
            return await router.perform(entry)
        }
        if let outcome = await actionExecutor.performMenuBarOnly(entry) {
            switch outcome {
            case .shownWindow, .pressed:
                return .activated
            case .notPressed:
                if let result = await menuBarTidyRouter?.makeRoomAndPress(entry) {
                    return result
                }
                return .menuBarNotDrawn
            }
        }
        return await actionExecutor.perform(entry)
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
