import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

final class MenuBarClockHosting: StatusItemHosting {
    func make() -> StatusItemHandle {
        let handle = NSStatusItemHandle(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
        handle.item.button?.font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize,
            weight: .regular
        )
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        guard let real = handle as? NSStatusItemHandle else { return }
        NSStatusBar.system.removeStatusItem(real.item)
    }
}

@MainActor
final class MenuBarClockStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.clock"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var preferences: MenuBarClockPreferences?
    private var clock: any MenuBarClockClock
    private var tickerTask: Task<Void, Never>?
    private var popover: NSPopover?
    private var detailOpen = false
    private var isObserving = false
    private var notificationObservers: [NSObjectProtocol] = []
    private var calendarModel = MenuBarCalendarModel()

    var statusHandleForTesting: StatusItemHandle? { handle }

    init(
        hosting: StatusItemHosting = MenuBarClockHosting(),
        clock: (any MenuBarClockClock)? = nil
    ) {
        self.hosting = hosting
        self.clock = clock ?? SystemMenuBarClockClock()
        super.init()
    }

    func attach(preferences: MenuBarClockPreferences, clock: (any MenuBarClockClock)? = nil) {
        self.preferences = preferences
        if let clock {
            self.clock = clock
        }
        installNotifications()
        reevaluate()
        observePreferences()
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: open/close popover via the formal button action path.
    func performClickForTesting() {
        guard handle != nil else { return }
        togglePopover()
    }

    func popoverContentViewForTesting() -> NSView? {
        popover?.contentViewController?.view
    }

    private func observePreferences() {
        guard let preferences else { return }
        isObserving = true
        withObservationTracking {
            _ = preferences.settings
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.refreshTitleImmediately()
                self.observePreferences()
            }
        }
    }

    private func reevaluate() {
        guard let preferences else { return }
        if preferences.settings.enabled {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
            }
            refreshTitleImmediately()
            restartTicker()
        } else {
            closePopover()
            stopTicker()
            if let handle {
                hosting.remove(handle)
                self.handle = nil
            }
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
    }

    @objc func togglePopover() {
        guard let handle else { return }
        if detailOpen {
            closePopover()
            return
        }
        let settings = preferences?.settings ?? .default
        calendarModel.resetToToday(settings: settings, now: clock.now())
        let root = MenuBarCalendarView(
            model: calendarModel,
            settings: settings,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                NSApp.activate(ignoringOtherApps: true)
                if #available(macOS 14.0, *) {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } else {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                }
            }
        )
        let hostingView = NSHostingView(rootView: root)
        let controller = NSViewController()
        controller.view = hostingView
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 280, height: 320)
        popover.contentViewController = controller
        popover.delegate = self
        self.popover = popover
        detailOpen = true
        if let button = (handle as? NSStatusItemHandle)?.item.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        } else {
            // Tests with FakeMenuStatusHandle: load the view tree without showing.
            _ = popover.contentViewController?.view
            hostingView.frame = NSRect(x: 0, y: 0, width: 280, height: 320)
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        detailOpen = false
    }

    private func refreshTitleImmediately() {
        guard let preferences, let handle else { return }
        handle.title = MenuBarClockFormat.render(
            clock.now(),
            settings: preferences.settings,
            timeZone: .current
        )
    }

    private func restartTicker() {
        stopTicker()
        guard let preferences, preferences.settings.enabled else { return }
        tickerTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard let preferences = self.preferences else { return }
                let now = self.clock.now()
                let next = MenuBarClockFormat.nextRefresh(after: now, settings: preferences.settings)
                do {
                    try await self.clock.sleep(until: next)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self.refreshTitleImmediately()
            }
        }
    }

    private func stopTicker() {
        tickerTask?.cancel()
        tickerTask = nil
    }

    private func installNotifications() {
        guard notificationObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSNotification.Name.NSSystemClockDidChange,
            .NSSystemTimeZoneDidChange,
            .NSCalendarDayChanged,
            NSLocale.currentLocaleDidChangeNotification,
            NSWorkspace.didWakeNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshTitleImmediately()
                    self?.restartTicker()
                    if let self, let preferences = self.preferences {
                        self.calendarModel.noteDayChanged(
                            settings: preferences.settings,
                            now: self.clock.now()
                        )
                    }
                }
            }
            notificationObservers.append(observer)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        detailOpen = false
    }
}
