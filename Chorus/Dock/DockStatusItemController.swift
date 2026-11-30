import AppKit
import ChorusCore
import Foundation
import Observation

/// Menu-bar Dock icon — static SF Symbol; click opens the same overlay as the hotkey.
/// No timer, no periodic rebuild, no width refresh loop.
@MainActor
final class DockStatusItemController: NSObject {
    static let autosaveName = "chorus.statusItem.dock"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private weak var coordinator: DockCoordinator?
    private var isObserving = false
    private var clickCount = 0

    var statusHandleForTesting: StatusItemHandle? { handle }
    var clickCountForTesting: Int { clickCount }

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(coordinator: DockCoordinator) {
        self.coordinator = coordinator
        reevaluate()
        observeCoordinator()
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: invoke the formal button action without a real status-bar click.
    func performClickForTesting() {
        guard handle != nil else { return }
        openOverlay()
    }

    func statusItemButtonForTesting() -> NSButton? {
        (handle as? NSStatusItemHandle)?.item.button
    }

    private func observeCoordinator() {
        guard let coordinator else { return }
        isObserving = true
        withObservationTracking {
            _ = coordinator.settings.menuBarIconEnabled
            _ = coordinator.isPrimaryInstance
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.observeCoordinator()
            }
        }
    }

    private func reevaluate() {
        guard let coordinator else { return }
        let shouldShow = coordinator.isPrimaryInstance && coordinator.settings.menuBarIconEnabled
        if shouldShow {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
            }
            if let real = handle as? NSStatusItemHandle, !real.item.isVisible {
                real.item.isVisible = true
            }
        } else if let handle {
            hosting.remove(handle)
            self.handle = nil
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(openOverlay))
        // Appearance is set once at create — content never changes, so no refresh loop.
        if let real = handle as? NSStatusItemHandle, let button = real.item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            button.image = NSImage(
                systemSymbolName: "rectangle.and.hand.point.up.left",
                accessibilityDescription: String(localized: "Dock")
            )?.withSymbolConfiguration(config)
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = String(localized: "Dock")
            button.setAccessibilityLabel(String(localized: "Dock"))
            button.setAccessibilityIdentifier("status-item-dock")
        } else {
            handle.title = String(localized: "Dock")
        }
    }

    @objc func openOverlay() {
        clickCount += 1
        coordinator?.previewOverlay()
    }
}
