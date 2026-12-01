import AppKit
import ApplicationServices
import ChorusCore
import Foundation

/// Testable snapshot of a running app for Dock fronting (no real launch required).
struct DockRunningAppRef: Equatable, Sendable {
    var bundleIdentifier: String
    var appURL: URL
    var processIdentifier: pid_t
    var activationPolicy: NSApplication.ActivationPolicy
    var isHidden: Bool
    var hasMinimizedWindows: Bool
}

/// Hidden → unhide then activate; minimized → restore then activate; windowless → activate.
enum DockFronting {
    @discardableResult
    static func bringToFront(
        isHidden: Bool,
        hasMinimizedWindows: Bool,
        unhide: () -> Void,
        restoreMinimized: () -> Void,
        activate: () -> Bool
    ) -> Bool {
        if isHidden {
            unhide()
        }
        if hasMinimizedWindows {
            restoreMinimized()
        }
        return activate()
    }
}

enum DockMinimizedWindows {
    static func hasMinimized(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        var windowsObj: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsObj) == .success,
              let windows = windowsObj as? [AXUIElement]
        else { return false }
        for window in windows {
            if isMinimized(window) { return true }
        }
        return false
    }

    static func restore(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        var windowsObj: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsObj) == .success,
              let windows = windowsObj as? [AXUIElement]
        else { return }
        for window in windows where isMinimized(window) {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
    }

    private static func isMinimized(_ window: AXUIElement) -> Bool {
        var minimized: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success
        else { return false }
        if let flag = minimized as? Bool { return flag }
        if let number = minimized as? NSNumber { return number.boolValue }
        return false
    }
}

@MainActor
struct DockWorkspaceLaunching {
    var openApplication: (URL) async throws -> NSRunningApplication
    var reopenRunning: (URL) async throws -> NSRunningApplication
    var runningApplications: () -> [DockRunningAppRef]
    var unhide: (DockRunningAppRef) -> Void
    var restoreMinimized: (DockRunningAppRef) -> Void
    /// Probe minimized windows for one already-matched target only — never during listing.
    var hasMinimizedWindows: (DockRunningAppRef) -> Bool
    var activate: (DockRunningAppRef) -> Bool
    var hasOnScreenWindow: (pid_t) -> Bool
    var pressExtrasMenuBar: (pid_t) -> Bool

    /// Compatibility initializer used by overlay tests: Void activate always reports success.
    init(
        openApplication: @escaping (URL) async throws -> NSRunningApplication,
        reopenRunning: ((URL) async throws -> NSRunningApplication)? = nil,
        runningApplications: @escaping () -> [NSRunningApplication],
        activate: @escaping (NSRunningApplication) -> Void,
        hasOnScreenWindow: @escaping (pid_t) -> Bool = { _ in true },
        pressExtrasMenuBar: @escaping (pid_t) -> Bool = { _ in false }
    ) {
        self.openApplication = openApplication
        self.reopenRunning = reopenRunning ?? openApplication
        self.runningApplications = {
            runningApplications().compactMap { Self.ref(from: $0) }
        }
        self.unhide = { ref in
            _ = NSRunningApplication(processIdentifier: ref.processIdentifier)?.unhide()
        }
        self.restoreMinimized = { ref in
            DockMinimizedWindows.restore(pid: ref.processIdentifier)
        }
        self.hasMinimizedWindows = { ref in
            DockMinimizedWindows.hasMinimized(pid: ref.processIdentifier)
        }
        self.activate = { ref in
            if let app = NSRunningApplication(processIdentifier: ref.processIdentifier) {
                activate(app)
            }
            return true
        }
        self.hasOnScreenWindow = hasOnScreenWindow
        self.pressExtrasMenuBar = pressExtrasMenuBar
    }

    init(
        openApplication: @escaping (URL) async throws -> NSRunningApplication,
        reopenRunning: @escaping (URL) async throws -> NSRunningApplication,
        runningApplications: @escaping () -> [DockRunningAppRef],
        unhide: @escaping (DockRunningAppRef) -> Void,
        restoreMinimized: @escaping (DockRunningAppRef) -> Void,
        activate: @escaping (DockRunningAppRef) -> Bool,
        hasOnScreenWindow: @escaping (pid_t) -> Bool,
        pressExtrasMenuBar: @escaping (pid_t) -> Bool,
        hasMinimizedWindows: @escaping (DockRunningAppRef) -> Bool = { $0.hasMinimizedWindows }
    ) {
        self.openApplication = openApplication
        self.reopenRunning = reopenRunning
        self.runningApplications = runningApplications
        self.unhide = unhide
        self.restoreMinimized = restoreMinimized
        self.hasMinimizedWindows = hasMinimizedWindows
        self.activate = activate
        self.hasOnScreenWindow = hasOnScreenWindow
        self.pressExtrasMenuBar = pressExtrasMenuBar
    }

    /// Listing snapshot only — no AX. Minimized state is probed later for the matched target.
    static func ref(from app: NSRunningApplication) -> DockRunningAppRef? {
        guard let bundleIdentifier = app.bundleIdentifier,
              let appURL = app.bundleURL?.standardizedFileURL
        else { return nil }
        return DockRunningAppRef(
            bundleIdentifier: bundleIdentifier,
            appURL: appURL,
            processIdentifier: app.processIdentifier,
            activationPolicy: app.activationPolicy,
            isHidden: app.isHidden,
            hasMinimizedWindows: false
        )
    }

    static let sharedWorkspace = DockWorkspaceLaunching(
        openApplication: { url in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            return try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        },
        reopenRunning: { url in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            return try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        },
        runningApplications: {
            NSWorkspace.shared.runningApplications.compactMap { ref(from: $0) }
        },
        unhide: { ref in
            _ = NSRunningApplication(processIdentifier: ref.processIdentifier)?.unhide()
        },
        restoreMinimized: { ref in
            DockMinimizedWindows.restore(pid: ref.processIdentifier)
        },
        activate: { ref in
            guard let app = NSRunningApplication(processIdentifier: ref.processIdentifier) else {
                return false
            }
            return app.activate()
        },
        hasOnScreenWindow: { pid in
            guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
            else { return false }
            return info.contains { entry in
                guard let owner = entry[kCGWindowOwnerPID as String] as? pid_t, owner == pid else {
                    return false
                }
                let layer = entry[kCGWindowLayer as String] as? Int ?? -1
                return layer == 0
            }
        },
        pressExtrasMenuBar: { pid in
            guard AXIsProcessTrusted() else { return false }
            let app = AXUIElementCreateApplication(pid)
            var extras: AnyObject?
            let extrasAttr = "AXExtrasMenuBar" as CFString
            guard AXUIElementCopyAttributeValue(app, extrasAttr, &extras) == .success,
                  let extrasElement = extras
            else { return false }
            var children: AnyObject?
            guard AXUIElementCopyAttributeValue(
                extrasElement as! AXUIElement,
                kAXChildrenAttribute as CFString,
                &children
            ) == .success,
                  let items = children as? [AXUIElement],
                  let first = items.first
            else { return false }
            return AXUIElementPerformAction(first, kAXPressAction as CFString) == .success
        },
        hasMinimizedWindows: { ref in
            DockMinimizedWindows.hasMinimized(pid: ref.processIdentifier)
        }
    )
}

@MainActor
final class DockActionExecutor {
    private var launcher: DockWorkspaceLaunching

    init(launcher: DockWorkspaceLaunching = .sharedWorkspace) {
        self.launcher = launcher
    }

    /// Test seam so AppState's formal `perform` closure still drives launches.
    func replaceLauncherForTesting(_ launcher: DockWorkspaceLaunching) {
        self.launcher = launcher
    }

    func perform(_ identity: DockAppIdentity, availability: DockAppAvailability) async -> DockActionResult {
        await perform(
            DockAppEntry(
                identity: identity,
                displayName: identity.bundleIdentifier,
                availability: availability
            )
        )
    }

    func perform(_ entry: DockAppEntry) async -> DockActionResult {
        guard entry.availability == .available else { return .unavailable }
        let identity = entry.identity
        let running = launcher.runningApplications().first {
            $0.bundleIdentifier == identity.bundleIdentifier
                && $0.appURL == identity.appURL
        }
        if let running {
            if entry.isMenuBarOnly || running.activationPolicy == .accessory {
                do {
                    _ = try await launcher.reopenRunning(identity.appURL)
                } catch {
                    // Still try activate / AX fallback below.
                }
                _ = bringRunningToFront(running)
                let pid = running.processIdentifier
                try? await Task.sleep(for: .milliseconds(300))
                if !launcher.hasOnScreenWindow(pid) {
                    _ = launcher.pressExtrasMenuBar(pid)
                }
                return .activated
            }
            // Regular running apps: unhide / restore / activate. Honor the Bool —
            // reporting .activated when the system declined fronts nothing and
            // skips the OSD (overlay already closed).
            let activated = bringRunningToFront(running)
            return activated ? .activated : .failed
        }
        do {
            // Cold-start openApplication with activates=true succeeds for System
            // Settings (window observed); do not pretend it throws.
            _ = try await launcher.openApplication(identity.appURL)
            return .launched
        } catch {
            DiagnosticLog.shared.write(
                level: .error,
                category: "dock-overlay",
                message: "openApplication failed: \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)"
            )
            return .failed
        }
    }

    private func bringRunningToFront(_ running: DockRunningAppRef) -> Bool {
        DockFronting.bringToFront(
            isHidden: running.isHidden,
            hasMinimizedWindows: launcher.hasMinimizedWindows(running),
            unhide: { launcher.unhide(running) },
            restoreMinimized: { launcher.restoreMinimized(running) },
            activate: { launcher.activate(running) }
        )
    }
}
