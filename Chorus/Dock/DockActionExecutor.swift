import AppKit
import ApplicationServices
import ChorusCore
import Foundation

@MainActor
struct DockWorkspaceLaunching {
    var openApplication: (URL) async throws -> NSRunningApplication
    var reopenRunning: (URL) async throws -> NSRunningApplication
    var runningApplications: () -> [NSRunningApplication]
    var activate: (NSRunningApplication) -> Bool
    var hasOnScreenWindow: (pid_t) -> Bool
    var pressExtrasMenuBar: (pid_t) -> Bool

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
        self.runningApplications = runningApplications
        self.activate = { app in
            activate(app)
            return true
        }
        self.hasOnScreenWindow = hasOnScreenWindow
        self.pressExtrasMenuBar = pressExtrasMenuBar
    }

    init(
        openApplication: @escaping (URL) async throws -> NSRunningApplication,
        reopenRunning: @escaping (URL) async throws -> NSRunningApplication,
        runningApplications: @escaping () -> [NSRunningApplication],
        activate: @escaping (NSRunningApplication) -> Bool,
        hasOnScreenWindow: @escaping (pid_t) -> Bool,
        pressExtrasMenuBar: @escaping (pid_t) -> Bool
    ) {
        self.openApplication = openApplication
        self.reopenRunning = reopenRunning
        self.runningApplications = runningApplications
        self.activate = activate
        self.hasOnScreenWindow = hasOnScreenWindow
        self.pressExtrasMenuBar = pressExtrasMenuBar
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
        runningApplications: { NSWorkspace.shared.runningApplications },
        activate: { app in
            app.unhide()
            // LSUIElement callers need cooperative handoff on macOS 14+;
            // bare activate() alone often does not front the target.
            NSApp.yieldActivation(to: app)
            if app.activate(from: .current, options: [.activateAllWindows]) {
                return true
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
                && $0.bundleURL?.standardizedFileURL == identity.appURL
        }
        if let running {
            if entry.isMenuBarOnly || running.activationPolicy == .accessory {
                do {
                    _ = try await launcher.reopenRunning(identity.appURL)
                } catch {
                    // Still try activate / AX fallback below.
                }
                _ = launcher.activate(running)
                let pid = running.processIdentifier
                try? await Task.sleep(for: .milliseconds(300))
                if !launcher.hasOnScreenWindow(pid) {
                    _ = launcher.pressExtrasMenuBar(pid)
                }
                return .activated
            }
            // Regular running apps: activate only (no reopen). Honor the Bool —
            // reporting .activated when the system declined fronts nothing and
            // skips the OSD (overlay already closed).
            let activated = launcher.activate(running)
            return activated ? .activated : .failed
        }
        do {
            // Cold-start openApplication with activates=true succeeds for System
            // Settings (window observed); do not pretend it throws. Best-effort
            // activate afterward for LSUIElement handoff without failing launch.
            let launched = try await launcher.openApplication(identity.appURL)
            _ = launcher.activate(launched)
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
}
