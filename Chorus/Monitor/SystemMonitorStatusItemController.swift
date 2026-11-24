import AppKit
import ChorusCore
import Foundation
import Observation

@MainActor
protocol StatusItemHandle: AnyObject {
    var title: String { get set }
    var buttonWindow: NSWindow? { get }
}

@MainActor
protocol StatusItemHosting: AnyObject {
    func make() -> StatusItemHandle
    func remove(_ handle: StatusItemHandle)
}

final class NSStatusItemHandle: StatusItemHandle {
    let item: NSStatusItem
    var title: String {
        get { item.button?.title ?? "" }
        set { item.button?.title = newValue }
    }
    var buttonWindow: NSWindow? { item.button?.window }

    init(_ item: NSStatusItem) {
        self.item = item
    }
}

final class NSStatusBarHosting: StatusItemHosting {
    func make() -> StatusItemHandle {
        NSStatusItemHandle(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
    }

    func remove(_ handle: StatusItemHandle) {
        guard let real = handle as? NSStatusItemHandle else { return }
        NSStatusBar.system.removeStatusItem(real.item)
    }
}

@MainActor
final class SystemMonitorStatusItemController: NSObject {
    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var preferences: SystemMonitorPreferences?
    private var store: SystemMonitorStore?
    private var observation: NSKeyValueObservation?
    private var snapshotTask: Task<Void, Never>?

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(store: SystemMonitorStore, preferences: SystemMonitorPreferences) {
        self.store = store
        self.preferences = preferences
        reevaluate()
    }

    func preferencesChanged() {
        reevaluate()
    }

    private func reevaluate() {
        guard let preferences else { return }
        // Default off: no NSStatusItem, no refresh loop (M2-6).
        let shouldShow = preferences.enabled && preferences.statusItem.enabled
        if shouldShow {
            if handle == nil {
                let created = hosting.make()
                handle = created
                configureMenu(created)
                observeOcclusion(created)
            }
            refreshTitle()
            reportVisibility()
        } else {
            // Default off / toggled off: never leave a status item or refresh loop running.
            stopRefreshLoop()
            if let handle {
                observation?.invalidate()
                observation = nil
                hosting.remove(handle)
                self.handle = nil
            }
            store?.statusItemVisibilityChanged(visible: false, occluded: false)
        }
    }

    /// Title refresh only while the item is enabled and visible (someone can see it).
    private func startRefreshLoop() {
        guard snapshotTask == nil else { return }
        snapshotTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshTitle()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func stopRefreshLoop() {
        snapshotTask?.cancel()
        snapshotTask = nil
    }

    private func configureMenu(_ handle: StatusItemHandle) {
        guard let real = handle as? NSStatusItemHandle else { return }
        let menu = NSMenu()
        let item = NSMenuItem(
            title: "系統狀態設定…",
            action: #selector(openSettings),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
        real.item.menu = menu
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14.0, *) {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        } else {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    private func observeOcclusion(_ handle: StatusItemHandle) {
        observation?.invalidate()
        guard let window = handle.buttonWindow else {
            reportVisibility()
            return
        }
        observation = window.observe(\.occlusionState, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.reportVisibility()
            }
        }
    }

    private func reportVisibility() {
        guard handle != nil else {
            stopRefreshLoop()
            store?.statusItemVisibilityChanged(visible: false, occluded: false)
            return
        }
        // Item exists ⇒ visible to cadence. Occlusion only applies when a button window exists.
        let occluded: Bool
        if let window = handle?.buttonWindow {
            occluded = !window.occlusionState.contains(.visible)
        } else {
            occluded = false
        }
        // Refresh loop only while enabled item is visible (being looked at).
        if occluded {
            stopRefreshLoop()
        } else {
            startRefreshLoop()
        }
        store?.statusItemVisibilityChanged(visible: true, occluded: occluded)
    }

    private func refreshTitle() {
        guard let preferences, let handle else { return }
        handle.title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: store?.snapshot,
            configuration: preferences.statusItem
        )
    }
}
