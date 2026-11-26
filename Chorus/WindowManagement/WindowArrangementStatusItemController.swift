import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

/// Dedicated menu-bar item for window arrangement — own popover, not the Chorus menu.
@MainActor
final class WindowArrangementStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.windowArrangement"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var settings: SettingsStore?
    private weak var appState: AppState?
    private var popover: NSPopover?
    private var detailOpen = false
    private var onOpenSettings: () -> Void = {}
    private var isObserving = false
    /// Button the formal popover was last shown relative to (nil if never shown).
    private weak var popoverAnchorButton: NSButton?

    var statusHandleForTesting: StatusItemHandle? { handle }

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(
        appState: AppState,
        settings: SettingsStore,
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.appState = appState
        self.settings = settings
        self.onOpenSettings = onOpenSettings
        reevaluate()
        observeSettings()
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: open/close via the formal button action.
    /// Acceptance tests must click the real status-item button instead of this alone.
    func performClickForTesting() {
        guard handle != nil else { return }
        togglePopover()
    }

    func popoverContentViewForTesting() -> NSView? {
        popover?.contentViewController?.view
    }

    /// Formal `NSPopover.isShown` after `popover.show` on the status-item button.
    func popoverIsShownForTesting() -> Bool {
        popover?.isShown ?? false
    }

    /// The status-item button `popover.show` was anchored to (nil if show never ran).
    func popoverAnchorButtonForTesting() -> NSButton? {
        popoverAnchorButton
    }

    /// Real menu-bar button (nil for recording/fake handles).
    func statusItemButtonForTesting() -> NSButton? {
        (handle as? NSStatusItemHandle)?.item.button
    }

    private func observeSettings() {
        guard let settings else { return }
        isObserving = true
        withObservationTracking {
            _ = settings.windowArrangementEnabled
            _ = settings.windowArrangementStatusItemVisible
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.observeSettings()
            }
        }
    }

    private func reevaluate() {
        guard let settings else { return }
        let shouldShow = settings.windowArrangementEnabled
            && settings.windowArrangementStatusItemVisible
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
            refreshButtonAppearance()
        } else {
            closePopover()
            if let handle {
                hosting.remove(handle)
                self.handle = nil
            }
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
        refreshButtonAppearance()
    }

    private func refreshButtonAppearance() {
        guard let handle else { return }
        if let real = handle as? NSStatusItemHandle, let button = real.item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            button.image = NSImage(
                systemSymbolName: "rectangle.split.3x1",
                accessibilityDescription: String(localized: "視窗排列")
            )?.withSymbolConfiguration(config)
            button.title = ""
            button.toolTip = String(localized: "視窗排列")
            button.setAccessibilityLabel(String(localized: "視窗排列"))
            button.setAccessibilityIdentifier("status-item-window-arrangement")
        } else {
            handle.title = String(localized: "視窗排列")
        }
    }

    @objc func togglePopover() {
        guard let handle, let appState else { return }
        if detailOpen {
            closePopover()
            return
        }
        let root = WindowArrangementMenuSection(
            showsAsStandalonePanel: true,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            }
        )
        .environment(appState)
        .accessibilityIdentifier("window-arrangement-panel")

        let hostingView = NSHostingView(rootView: root)
        let controller = NSViewController()
        controller.view = hostingView
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 300, height: 520)
        popover.contentViewController = controller
        popover.delegate = self
        self.popover = popover
        detailOpen = true
        if let button = (handle as? NSStatusItemHandle)?.item.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popoverAnchorButton = button
        } else {
            // Recording/fake handles: layout content only — never counts as shown.
            popoverAnchorButton = nil
            _ = popover.contentViewController?.view
            hostingView.frame = NSRect(x: 0, y: 0, width: 300, height: 520)
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        popoverAnchorButton = nil
        detailOpen = false
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        popoverAnchorButton = nil
        detailOpen = false
    }
}
