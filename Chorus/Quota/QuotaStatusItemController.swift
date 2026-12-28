import AppKit
import Foundation
import Observation
import SwiftUI

/// AI 額度自己的選單列圖示，點開是獨立的詳情頁。
@MainActor
final class QuotaStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.quota"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var store: QuotaStore?
    private var settings: SettingsStore?
    private var popover: NSPopover?
    /// Bridge window when the status-item window is occluded and button-relative show fails.
    private var popoverBridgeWindow: NSWindow?

    var statusHandleForTesting: StatusItemHandle? { handle }
    var popoverForTesting: NSPopover? { popover }

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(store: QuotaStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
        reevaluate()
        observeSettings()
    }

    func preferencesChanged() {
        reevaluate()
    }

    private func observeSettings() {
        guard let settings else { return }
        withObservationTracking {
            _ = settings.quotaEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.reevaluate()
                self.observeSettings()
            }
        }
    }

    private func reevaluate() {
        guard let settings else { return }
        if settings.quotaEnabled {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
            }
            if let real = handle as? NSStatusItemHandle, !real.item.isVisible {
                real.item.isVisible = true
            }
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
        let label = String(localized: "AI 額度")
        guard let button = (handle as? NSStatusItemHandle)?.item.button else {
            handle.title = label
            return
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        button.image = NSImage(systemSymbolName: QuotaDetailView.symbolName, accessibilityDescription: label)?
            .withSymbolConfiguration(config)
        button.title = ""
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier("status-item-quota")
    }

    @objc func togglePopover() {
        guard let handle, let store else { return }
        if popover != nil {
            closePopover()
            return
        }
        let button = (handle as? NSStatusItemHandle)?.item.button
        let visibleFrame = button?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let maxHeight = MenuBarCalendarView.maxPopoverHeight(visibleFrame: visibleFrame, anchorScreenRect: nil)

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let root = QuotaDetailView(store: store, maxHeight: maxHeight) { [weak self, weak popover] height in
            guard let self, let popover, self.popover === popover else { return }
            self.applyPopoverHeight(height)
        }
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.preferredContentSize]
        controller.view.setAccessibilityIdentifier("quota-panel")
        popover.contentViewController = controller
        let fitted = controller.sizeThatFits(in: NSSize(width: QuotaDetailView.panelWidth, height: maxHeight))
        popover.contentSize = NSSize(width: QuotaDetailView.panelWidth, height: max(160, fitted.height))
        self.popover = popover

        if let button {
            presentPopover(popover, from: button)
        } else {
            // Recording/fake handles: layout content only — never counts as shown.
            controller.view.frame = NSRect(origin: .zero, size: popover.contentSize)
            controller.view.layoutSubtreeIfNeeded()
        }
    }

    private func applyPopoverHeight(_ height: CGFloat) {
        guard let popover, height > 1 else { return }
        let next = NSSize(width: QuotaDetailView.panelWidth, height: ceil(height))
        guard abs(popover.contentSize.height - next.height) > 1 else { return }
        DispatchQueue.main.async { [weak self, weak popover] in
            guard let self, let popover, self.popover === popover else { return }
            popover.contentSize = next
        }
    }

    private func presentPopover(_ popover: NSPopover, from button: NSButton) {
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { return }

        let buttonInWindow = button.convert(button.bounds, to: nil)
        let screenRect: CGRect
        if let statusWindow = button.window {
            screenRect = statusWindow.convertToScreen(buttonInWindow)
        } else if let screen = NSScreen.main {
            screenRect = CGRect(x: screen.visibleFrame.midX - 22, y: screen.visibleFrame.maxY - 24, width: 44, height: 22)
        } else {
            closePopover()
            return
        }
        let bridge = NSWindow(contentRect: screenRect, styleMask: .borderless, backing: .buffered, defer: false)
        bridge.isReleasedWhenClosed = false
        bridge.isOpaque = false
        bridge.backgroundColor = .clear
        bridge.hasShadow = false
        bridge.level = .popUpMenu
        bridge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        bridge.ignoresMouseEvents = true
        let anchor = NSView(frame: NSRect(origin: .zero, size: screenRect.size))
        bridge.contentView = anchor
        bridge.orderFrontRegardless()
        popoverBridgeWindow = bridge
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if !popover.isShown { closePopover() }
    }

    private func closePopover() {
        guard let closing = popover else { return }
        popover = nil
        closing.performClose(nil)
        releasePopoverResources(closing)
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPopover, closing === popover else { return }
        popover = nil
        releasePopoverResources(closing)
    }

    /// Drop the SwiftUI tree so a closed panel keeps no TimelineView alive.
    private func releasePopoverResources(_ closing: NSPopover) {
        closing.delegate = nil
        closing.contentViewController = nil
        popoverBridgeWindow?.orderOut(nil)
        popoverBridgeWindow?.close()
        popoverBridgeWindow = nil
    }
}
