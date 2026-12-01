// Portions derived from CapyBar (https://github.com/stepn1k/CapyBar), commit 40288d32ae5459e88ab4285bfaeff3be9cca8c5f, MIT License, Copyright (c) 2026 stepn1k
import AppKit
import ApplicationServices
import Synchronization

public struct MenuBarItem: Sendable, Hashable, Identifiable {
    public let bundleID: String
    public let pid: pid_t
    /// Position among the app's own status items (AX child index).
    public let index: Int
    /// Best human-readable label: AX title, description, help or identifier.
    public let label: String?

    public var id: String { "\(bundleID)#\(pid)#\(index)" }

    public init(bundleID: String, pid: pid_t, index: Int, label: String?) {
        self.bundleID = bundleID
        self.pid = pid
        self.index = index
        self.label = label
    }
}

/// One scan: every status item found plus apps whose icon only MenuBarAgent knows of.
public struct MenuBarScan: Sendable {
    public let items: [MenuBarItem]
    /// Apps whose icon is folded behind macOS's overflow arrow; nil when MenuBarAgent did
    /// not answer in time, so the caller can keep what it knew.
    public let folded: Set<String>?
}

/// Reads other apps' status items through Accessibility (`AXExtrasMenuBar`).
///
/// All calls block on IPC to other processes, so they must run off the main thread.
/// Nothing here polls: callers scan when the panel or settings open, or an app launches.
public enum MenuBarScanner {

    /// Per-element IPC timeout. Unresponsive helper processes would otherwise stall a
    /// sweep for the default 6 s each.
    static let messagingTimeout: Float = 0.25
    /// Apps read in parallel, so a few hung apps cost one timeout, not one each.
    static let sweepWidth = 8
    /// The longest MenuBarAgent's windows are read in one scan. MenuBarAgent stops
    /// answering while it applies a new allowlist, and its lane must not hold up the
    /// sweep for one timeout per element. A healthy read takes about 15 ms.
    static let slotBudget: Duration = .milliseconds(500)

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    public static func requestTrust() {
        // A literal instead of `kAXTrustedCheckOptionPrompt`: that global is a mutable
        // `var` in the SDK, which Swift 6 rejects as shared mutable state.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Status items of every given app plus the apps whose icon is folded behind the
    /// overflow arrow, or nil when Accessibility is not granted. MenuBarAgent is read on
    /// a lane of its own while the apps are swept, so it adds no time unless it is the
    /// slowest lane.
    public static func scan(_ apps: [(pid: pid_t, bundleID: String)]) -> MenuBarScan? {
        guard isTrusted else { return nil }
        let slots = Mutex([[MenuBarItem]](repeating: [], count: apps.count))
        let agentPIDs = Mutex<Set<pid_t>?>(nil)
        DispatchQueue.concurrentPerform(iterations: sweepWidth + 1) { lane in
            guard lane < sweepWidth else {
                let found = agentSlotPIDs()
                agentPIDs.withLock { $0 = found }
                return
            }
            for index in stride(from: lane, to: apps.count, by: sweepWidth) {
                let found = items(pid: apps[index].pid, bundleID: apps[index].bundleID)
                slots.withLock { $0[index] = found }
            }
        }
        let swept = slots.withLock { $0.flatMap { $0 } }
        let folded = agentPIDs.withLock { $0 }.map { foldedOwners(slotPIDs: $0, apps: apps, scanned: swept) }
        return MenuBarScan(items: swept, folded: folded)
    }

    /// Apps with a place in MenuBarAgent's bar but no status item in the sweep: icons
    /// macOS folded behind its overflow arrow, whose apps publish no extras bar until the
    /// icon is drawn. Matched by pid, so an app that quit and came back is not confused
    /// with its old process, and only apps the caller asked about count.
    package static func foldedOwners(
        slotPIDs: Set<pid_t>, apps: [(pid: pid_t, bundleID: String)], scanned: [MenuBarItem]
    ) -> Set<String> {
        let found = Set(scanned.map(\.bundleID))
        let folded = apps.lazy.filter { slotPIDs.contains($0.pid) && !found.contains($0.bundleID) }
        return Set(folded.map(\.bundleID))
    }

    /// Levels below a MenuBarAgent window where an app's element sits (two wrapping
    /// groups on macOS 27.2). Searching no deeper keeps out the apps' own menus.
    package static let slotDepth = 3

    /// Whether the app has a place in MenuBarAgent's bar right now, drawn or folded
    /// behind the overflow arrow. False also when MenuBarAgent does not answer.
    public static func hasSlot(pid: pid_t) -> Bool {
        guard isTrusted else { return false }
        return agentSlotPIDs()?.contains(pid) ?? false
    }

    /// Processes owning an element in MenuBarAgent's windows (one per display), or nil
    /// when MenuBarAgent is not running, does not answer or runs out of `slotBudget`.
    static func agentSlotPIDs() -> Set<pid_t>? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: MenuBarAgentWatch.bundleID)
        guard let agent = running.first(where: { !$0.isTerminated }) else { return nil }
        let agentPID = agent.processIdentifier
        let root = AXUIElementCreateApplication(agentPID)
        AXUIElementSetMessagingTimeout(root, messagingTimeout)
        // MenuBarAgent always has a window per display: none means it did not answer.
        let windows = elementsAttribute(root, kAXWindowsAttribute)
        guard !windows.isEmpty else { return nil }
        let deadline = ContinuousClock.now + slotBudget
        return slotPIDs(
            windows: windows,
            agentPID: agentPID,
            isExpired: { ContinuousClock.now >= deadline },
            children: { element in
                AXUIElementSetMessagingTimeout(element, messagingTimeout)
                return elementsAttribute(element, kAXChildrenAttribute)
            },
            pid: { element in
                var pid: pid_t = 0
                return AXUIElementGetPid(element, &pid) == .success ? pid : nil
            })
    }

    /// Walks MenuBarAgent's windows down to `depth` levels. MenuBarAgent's own elements
    /// (wrapping groups, system items, the overflow arrow) are opened; an element of any
    /// other process is recorded and not opened, so an app's menus are never read.
    /// Nil when `isExpired` turns true before the walk ends: a partial list would make
    /// apps vanish.
    package static func slotPIDs<Node>(
        windows: [Node],
        agentPID: pid_t,
        depth limit: Int = slotDepth,
        isExpired: () -> Bool = { false },
        children: (Node) -> [Node],
        pid: (Node) -> pid_t?
    ) -> Set<pid_t>? {
        var found = Set<pid_t>()
        var pending = windows.map { ($0, 0) }
        while let (node, depth) = pending.popLast() {
            if isExpired() { return nil }
            for kid in children(node) {
                guard let owner = pid(kid) else { continue }
                if owner != agentPID {
                    found.insert(owner)
                } else if depth + 1 < limit {
                    pending.append((kid, depth + 1))
                }
            }
        }
        return found
    }

    /// Status items of one app; empty when it has none or does not answer. Reads only
    /// labels: the press re-reads geometry when it needs it, so frames are not fetched.
    static func items(pid: pid_t, bundleID: String) -> [MenuBarItem] {
        children(pid: pid).enumerated().map { index, element in
            MenuBarItem(bundleID: bundleID, pid: pid, index: index, label: label(of: element))
        }
    }

    /// Polls one app until it publishes status items or `timeout` passes. An app whose
    /// item was created while hidden publishes it only once MenuBarAgent lays it out.
    public static func waitForItems(pid: pid_t, bundleID: String, timeout: TimeInterval) -> [MenuBarItem] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let found = items(pid: pid, bundleID: bundleID)
            if !found.isEmpty || Date() >= deadline { return found }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    static func children(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let bar = elementAttribute(app, "AXExtrasMenuBar") else { return [] }
        AXUIElementSetMessagingTimeout(bar, messagingTimeout)
        let kids = elementsAttribute(bar, kAXChildrenAttribute)
        for kid in kids { AXUIElementSetMessagingTimeout(kid, messagingTimeout) }
        return kids
    }

    static func label(of element: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute] {
            if let text = stringAttribute(element, name), !text.isEmpty { return text }
        }
        return nil
    }

    /// Global frame, top-left origin (the same space as CGEvent).
    static func frame(of element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = valueAttribute(element, kAXPositionAttribute),
            let extent = valueAttribute(element, kAXSizeAttribute),
            AXValueGetValue(position, .cgPoint, &origin),
            AXValueGetValue(extent, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    // MARK: - Typed attribute reads (CF type IDs checked: another app controls the values)

    static func rawAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = rawAttribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func valueAttribute(_ element: AXUIElement, _ name: String) -> AXValue? {
        guard let value = rawAttribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }

    static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        rawAttribute(element, name) as? String
    }

    static func elementsAttribute(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let value = rawAttribute(element, name), CFGetTypeID(value) == CFArrayGetTypeID(),
            let array = value as? [CFTypeRef]
        else { return [] }
        return array.compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? unsafeDowncast(item, to: AXUIElement.self) : nil
        }
    }
}
