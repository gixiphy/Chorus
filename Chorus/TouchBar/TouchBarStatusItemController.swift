import AppKit
import ChorusCore
import Foundation
import Observation

@MainActor
final class TouchBarStatusItemController: NSObject, NSMenuDelegate {
    static let autosaveName = "chorus.statusItem.touchBar"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private weak var coordinator: DockCoordinator?
    private var isPrimaryInstance = true
    private var onOpenSettings: (() -> Void)?
    private var onRediscover: (() -> Void)?
    /// Blocks re-entrant `menuNeedsUpdate` while `removeAllItems` may re-enter the delegate.
    private var isRebuildingMenu = false
    private var isObserving = false

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(
        coordinator: DockCoordinator,
        isPrimaryInstance: Bool,
        onOpenSettings: @escaping () -> Void,
        onRediscover: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.isPrimaryInstance = isPrimaryInstance
        self.onOpenSettings = onOpenSettings
        self.onRediscover = onRediscover
        reevaluate()
        observeCoordinator()
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: promote primary without replacing AppState's installer callback.
    func setPrimaryInstanceForTesting(_ isPrimary: Bool) {
        isPrimaryInstance = isPrimary
        reevaluate()
    }

    func refreshMenu() {
        guard let handle else { return }
        configureMenu(handle)
    }

    private func observeCoordinator() {
        guard let coordinator else { return }
        isObserving = true
        withObservationTracking {
            _ = coordinator.settings.touchBarEnabled
            _ = coordinator.settings.statusItemEnabled
            _ = coordinator.touchBarPhase
            _ = coordinator.manuallyPaused
            _ = coordinator.blockReasons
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
        // b145: item 3 follows Touch Bar Dock enablement AND the Dock status-item toggle.
        let shouldShow = isPrimaryInstance
            && coordinator.settings.touchBarEnabled
            && coordinator.settings.statusItemEnabled
        if shouldShow {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                if let image = NSImage(
                    systemSymbolName: "rectangle.and.hand.point.up.left",
                    accessibilityDescription: "Dock"
                ) {
                    if let real = created as? NSStatusItemHandle {
                        real.item.button?.image = image
                        real.item.button?.imagePosition = .imageOnly
                    } else {
                        created.title = "Dock"
                    }
                } else {
                    created.title = "Dock"
                }
                handle = created
            }
            configureMenu(handle!)
        } else if let handle {
            hosting.remove(handle)
            self.handle = nil
        }
    }

    private func configureMenu(_ handle: StatusItemHandle) {
        guard let coordinator else { return }
        let menu: NSMenu
        if let real = handle as? NSStatusItemHandle, let existing = real.item.menu {
            menu = existing
        } else if let fake = handle as? FakeMenuStatusHandle, let existing = fake.menu {
            menu = existing
        } else {
            menu = NSMenu()
            menu.delegate = self
        }
        rebuild(menu, coordinator: coordinator)
        if let real = handle as? NSStatusItemHandle {
            real.item.menu = menu
        } else if let fake = handle as? FakeMenuStatusHandle {
            fake.menu = menu
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isRebuildingMenu else { return }
        guard let coordinator else { return }
        rebuild(menu, coordinator: coordinator)
    }

    /// AppKit forbids structural menu changes here; rebuild happens in `menuNeedsUpdate`.
    func menuWillOpen(_ menu: NSMenu) {}

    private func rebuild(_ menu: NSMenu, coordinator: DockCoordinator) {
        isRebuildingMenu = true
        defer { isRebuildingMenu = false }
        menu.removeAllItems()

        let statusItem = NSMenuItem(title: coordinator.statusLine, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        let summary = coordinator.touchBarEntrySummary
        let entryItem = NSMenuItem(
            title: "Touch Bar 項目：\(summary.total) 個（固定 \(summary.pinned)＋執行中 \(summary.running)）",
            action: nil,
            keyEquivalent: ""
        )
        entryItem.isEnabled = false
        menu.addItem(entryItem)

        for reason in coordinator.blockReasons {
            let item = NSMenuItem(title: reason.chineseDescription, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let enable = NSMenuItem(
            title: "啟用 Touch Bar Dock",
            action: #selector(toggleTouchBarEnabled),
            keyEquivalent: ""
        )
        enable.target = self
        enable.state = coordinator.settings.touchBarEnabled ? .on : .off
        menu.addItem(enable)

        let pauseTitle = coordinator.manuallyPaused ? "恢復 Touch Bar" : "暫停 Touch Bar"
        let pause = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)

        let rediscover = NSMenuItem(title: "重新探測", action: #selector(rediscover), keyEquivalent: "")
        rediscover.target = self
        menu.addItem(rediscover)

        let settings = NSMenuItem(
            title: "Dock 設定…",
            action: #selector(openSettings),
            keyEquivalent: ""
        )
        settings.target = self
        menu.addItem(settings)
    }

    @objc func toggleTouchBarEnabled() {
        guard let coordinator else { return }
        var settings = coordinator.settings
        settings.touchBarEnabled.toggle()
        coordinator.applySettings(settings)
        refreshMenu()
    }

    @objc func togglePause() {
        guard let coordinator else { return }
        if coordinator.manuallyPaused {
            coordinator.resumeTouchBarManually()
        } else {
            coordinator.pauseTouchBarManually()
        }
        refreshMenu()
    }

    @objc func rediscover() {
        onRediscover?()
        refreshMenu()
    }

    @objc func openSettings() {
        onOpenSettings?()
    }
}

/// Test-only handle that stores an NSMenu for assertions.
@MainActor
final class FakeMenuStatusHandle: StatusItemHandle {
    var title: String = ""
    var buttonWindow: NSWindow? { nil }
    var autosaveName: String?
    var menu: NSMenu?
    private var target: AnyObject?
    private var action: Selector?

    func setButtonAction(target: AnyObject?, action: Selector?) {
        self.target = target
        self.action = action
    }

    func performClick() {
        guard let target, let action else { return }
        _ = target.perform(action)
    }
}
