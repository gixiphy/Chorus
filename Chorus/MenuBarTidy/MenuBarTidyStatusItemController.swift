import AppKit
import Foundation
import Observation

/// Menu-bar icon for「選單列整理」— opens Dock overlay; right-click for reveal / settings.
@MainActor
final class MenuBarTidyStatusItemController: NSObject, NSMenuDelegate {
    static let autosaveName = "chorus.statusItem.menuBarTidy"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private weak var appState: AppState?
    private var settings: SettingsStore?
    private weak var controller: MenuBarTidyController?
    private var isObserving = false
    private var isPrimaryInstance = true
    private var clickCount = 0

    var statusHandleForTesting: StatusItemHandle? { handle }
    var clickCountForTesting: Int { clickCount }
    /// Exposed so tests can assert assertion state is unchanged when icon toggles.
    var tidyControllerForTesting: MenuBarTidyController? { controller }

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
        self.appState = appState
        self.settings = settings
        self.controller = controller
        self.isPrimaryInstance = isPrimaryInstance
        reevaluate()
        observe()
    }

    func preferencesChanged() {
        reevaluate()
    }

    func performClickForTesting() {
        guard handle != nil else { return }
        openOverlay()
    }

    private func observe() {
        guard let settings, let controller else { return }
        isObserving = true
        withObservationTracking {
            _ = settings.menuBarTidyEnabled
            _ = settings.menuBarTidyStatusItemVisible
            _ = controller.pauseReason
            _ = controller.isTemporarilyRevealed
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.observe()
            }
        }
    }

    private func reevaluate() {
        guard let settings else { return }
        let shouldShow = isPrimaryInstance
            && settings.menuBarTidyEnabled
            && settings.menuBarTidyStatusItemVisible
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
            refreshAppearance()
        } else if let handle {
            hosting.remove(handle)
            self.handle = nil
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(openOverlay))
        if let real = handle as? NSStatusItemHandle, let button = real.item.button {
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        refreshAppearance()
    }

    private func refreshAppearance() {
        guard let handle else { return }
        let paused = controller?.pauseReason.statusText
        let title = "選單列整理"
        let tooltip = paused ?? title
        let symbol = paused == nil ? "menubar.rectangle" : "menubar.rectangle"
        if let real = handle as? NSStatusItemHandle, let button = real.item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            let image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: title
            )?.withSymbolConfiguration(config)
            button.image = image
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = tooltip
            button.appearsDisabled = paused != nil
            button.setAccessibilityLabel(title)
            button.setAccessibilityIdentifier("status-item-menubar-tidy")
            button.menu = makeContextMenu()
        } else {
            handle.title = title
        }
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let revealTitle = (controller?.isTemporarilyRevealed == true)
            ? "恢復隱藏"
            : "暫時顯示全部圖示"
        let reveal = NSMenuItem(
            title: revealTitle,
            action: #selector(toggleTemporaryReveal),
            keyEquivalent: ""
        )
        reveal.target = self
        menu.addItem(reveal)
        let settingsItem = NSMenuItem(
            title: "選單列整理設定…",
            action: #selector(openSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        return menu
    }

    @objc func openOverlay() {
        clickCount += 1
        appState?.dockCoordinator.previewOverlay()
    }

    @objc private func toggleTemporaryReveal() {
        guard let controller else { return }
        controller.setTemporarilyRevealed(!controller.isTemporarilyRevealed)
        refreshAppearance()
    }

    @objc private func openSettings() {
        appState?.openDockSettings()
    }
}
