import AppKit
import ChorusCore
import Foundation

@MainActor
final class DockTouchBarController: NSObject, NSTouchBarDelegate {
    private let bridge: TouchBarPrivateBridge
    private let onActivate: (DockAppIdentity) -> Void
    private var touchBar: NSTouchBar?
    private(set) var isPresented = false
    private var entries: [DockAppEntry] = []

    /// True when the attached bridge has an injected presentation route.
    var isPresentationRouteAvailable: Bool { bridge.isPresentationRouteAvailable }

    /// Current computed Touch Bar entries (updated even when not presented).
    var entryCount: Int { entries.count }

    init(
        bridge: TouchBarPrivateBridge = TouchBarPrivateBridge(),
        onActivate: @escaping (DockAppIdentity) -> Void
    ) {
        self.bridge = bridge
        self.onActivate = onActivate
    }

    func update(snapshot: DockSnapshot, settings: DockSettings) {
        refreshEntries(snapshot: snapshot, settings: settings)
        guard isPresented, let touchBar else { return }
        // Refresh the live presentation once; do not call presentIfAllowed (avoids recursion).
        let outcome = bridge.present(touchBar: touchBar)
        isPresented = (outcome == .presented)
    }

    @discardableResult
    func presentIfAllowed(snapshot: DockSnapshot, settings: DockSettings) -> TouchBarPresentationOutcome {
        guard settings.touchBarEnabled else {
            dismiss()
            return .refused(reason: "touchBarDisabled")
        }
        guard bridge.isPresentationRouteAvailable else {
            dismiss()
            return .refused(reason: TouchBarPrivateBridge.presentationDisabledReason)
        }
        refreshEntries(snapshot: snapshot, settings: settings)
        guard let touchBar else {
            return .refused(reason: "touchBarUnavailable")
        }
        let outcome = bridge.present(touchBar: touchBar)
        isPresented = (outcome == .presented)
        return outcome
    }

    func dismiss() {
        _ = bridge.dismiss()
        isPresented = false
    }

    func shutdown() {
        dismiss()
        bridge.shutdown()
        touchBar = nil
        entries = []
    }

    private func refreshEntries(snapshot: DockSnapshot, settings: DockSettings) {
        var items = snapshot.pinned
        if settings.includeRunningApps {
            items.append(contentsOf: snapshot.running)
        }
        entries = items
        rebuildTouchBar()
    }

    private func rebuildTouchBar() {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = entries.map { .init($0.identity.bundleIdentifier + "|" + $0.identity.appURL.path) }
        touchBar = bar
    }

    func touchBar(
        _ touchBar: NSTouchBar,
        makeItemForIdentifier identifier: NSTouchBarItem.Identifier
    ) -> NSTouchBarItem? {
        guard let entry = entries.first(where: {
            NSTouchBarItem.Identifier($0.identity.bundleIdentifier + "|" + $0.identity.appURL.path) == identifier
        }) else {
            return nil
        }
        let item = NSCustomTouchBarItem(identifier: identifier)
        let button = NSButton(title: entry.displayName, target: self, action: #selector(activateEntry(_:)))
        button.image = NSWorkspace.shared.icon(forFile: entry.identity.appURL.path)
        button.imagePosition = .imageLeading
        button.setAccessibilityLabel(entry.displayName)
        button.identifier = NSUserInterfaceItemIdentifier(
            entry.identity.bundleIdentifier + "\n" + entry.identity.appURL.absoluteString
        )
        if entry.isFrontmost {
            button.bezelColor = .controlAccentColor
        }
        item.view = button
        return item
    }

    @objc private func activateEntry(_ sender: NSButton) {
        let parts = (sender.identifier?.rawValue ?? "").split(separator: "\n", maxSplits: 1).map(String.init)
        guard parts.count == 2, let url = URL(string: parts[1]) else { return }
        onActivate(DockAppIdentity(bundleIdentifier: parts[0], appURL: url))
    }
}
