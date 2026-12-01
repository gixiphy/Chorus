import AppKit
import Foundation

/// Former dedicated menu-bar icon for「選單列整理」— icon removed; feature lives in Settings > Dock.
@MainActor
final class MenuBarTidyStatusItemController: NSObject {
    static let autosaveName = "chorus.statusItem.menuBarTidy"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?

    var statusHandleForTesting: StatusItemHandle? { handle }
    var clickCountForTesting: Int { 0 }
    var tidyControllerForTesting: MenuBarTidyController? { nil }

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(
        appState: AppState,
        settings: SettingsStore,
        controller: MenuBarTidyController,
        isPrimaryInstance: Bool
    ) {
        _ = appState
        _ = settings
        _ = controller
        _ = isPrimaryInstance
        removeIfPresent()
    }

    func preferencesChanged() {
        removeIfPresent()
    }

    func performClickForTesting() {
        // No icon — clicks are a no-op.
    }

    private func removeIfPresent() {
        if let handle {
            hosting.remove(handle)
            self.handle = nil
        }
    }
}
