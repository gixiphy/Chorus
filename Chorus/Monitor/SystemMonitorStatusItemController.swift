import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

@MainActor
protocol StatusItemHandle: AnyObject {
    var title: String { get set }
    var buttonWindow: NSWindow? { get }
    var autosaveName: String? { get set }
    func setButtonAction(target: AnyObject?, action: Selector?)
    func performClick()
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
    var autosaveName: String? {
        get { item.autosaveName }
        set { item.autosaveName = newValue }
    }

    init(_ item: NSStatusItem) {
        self.item = item
    }

    func setButtonAction(target: AnyObject?, action: Selector?) {
        item.button?.target = target
        item.button?.action = action
        item.menu = nil
    }

    func performClick() {
        item.button?.performClick(nil)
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
final class SystemMonitorStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.monitor"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var preferences: SystemMonitorPreferences?
    private var store: SystemMonitorStore?
    private var observation: NSKeyValueObservation?
    private var snapshotTask: Task<Void, Never>?
    private var popover: NSPopover?
    private var detailOpen = false
    private var peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])? = nil
    ) {
        self.store = store
        self.preferences = preferences
        self.peerProvider = peerProvider
        reevaluate()
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: toggle the detail popover as if the status item button was clicked.
    func performClickForTesting() {
        guard handle != nil else { return }
        togglePopover()
    }

    private func reevaluate() {
        guard let preferences else { return }
        let shouldShow = preferences.enabled && preferences.statusItem.enabled
        if shouldShow {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
                observeOcclusion(created)
            }
            refreshTitle()
            reportVisibility()
        } else {
            closePopover()
            stopRefreshLoop()
            if let handle {
                observation?.invalidate()
                observation = nil
                hosting.remove(handle)
                self.handle = nil
            }
            store?.statusItemVisibilityChanged(visible: false, occluded: false)
            store?.statusItemDetailChanged(open: false)
        }
    }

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

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
    }

    @objc private func togglePopover() {
        if detailOpen {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let preferences, let store, let handle else { return }
        let content = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: preferences.configuration.enabledMetrics,
            snapshot: store.snapshot,
            smcEnabled: preferences.smcEnabled,
            smcUnavailable: store.smcUnavailable,
            smcUnavailableReason: store.snapshot?.smcUnavailable,
            showPeerSummaries: preferences.showPeerSummaries,
            peers: peerProvider?() ?? [],
            onToggleExpanded: nil
        )
        let footer = Button("系統狀態設定…") { [weak self] in
            guard let self else { return }
            self.openSettings()
        }
        .buttonStyle(.plain)
        .padding(.top, 8)

        let root = VStack(alignment: .leading, spacing: 8) {
            content
            Divider()
            footer
        }
        .padding(12)
        .frame(minWidth: 260)

        let hostingView = NSHostingView(rootView: root)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 280, height: 360)
        popover.contentViewController = NSViewController()
        popover.contentViewController?.view = hostingView
        self.popover = popover
        detailOpen = true
        store.statusItemDetailChanged(open: true)

        if let button = (handle as? NSStatusItemHandle)?.item.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        detailOpen = false
        store?.statusItemDetailChanged(open: false)
    }

    func popoverDidShow(_ notification: Notification) {
        detailOpen = true
        store?.statusItemDetailChanged(open: true)
    }

    func popoverDidClose(_ notification: Notification) {
        detailOpen = false
        store?.statusItemDetailChanged(open: false)
        popover = nil
    }

    @objc private func openSettings() {
        closePopover()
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
        let occluded: Bool
        if let window = handle?.buttonWindow {
            occluded = !window.occlusionState.contains(.visible)
        } else {
            occluded = false
        }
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
