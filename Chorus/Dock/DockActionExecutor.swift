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

/// Always unhide, then restore one minimized window when needed, then activate.
enum DockFronting {
    @discardableResult
    static func bringToFront(
        unhide: () -> Void,
        hasMinimizedWindows: () -> Bool,
        restoreMinimized: () -> Void,
        activate: () -> Bool
    ) -> Bool {
        unhide()
        if hasMinimizedWindows() {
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

    /// Restore one main (or first minimized) window — never batch-unminimize.
    static func restore(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        var mainObj: AnyObject?
        if AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &mainObj) == .success,
           let main = mainObj,
           CFGetTypeID(main as CFTypeRef) == AXUIElementGetTypeID() {
            let mainWindow = main as! AXUIElement
            if isMinimized(mainWindow) {
                AXUIElementSetAttributeValue(mainWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                return
            }
        }

        var windowsObj: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsObj) == .success,
              let windows = windowsObj as? [AXUIElement]
        else { return }
        for window in windows where isMinimized(window) {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            return
        }
    }

    static func setFrontmost(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        return AXUIElementSetAttributeValue(
            app,
            kAXFrontmostAttribute as CFString,
            kCFBooleanTrue
        ) == .success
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
    /// Family PIDs for a running menu-bar-only target (root first).
    var familyPIDs: (DockRunningAppRef) -> [pid_t]
    /// True only when Chorus itself already holds activation (rare for LSUIElement overlay).
    var isChorusActive: () -> Bool
    /// Yield then `activate(from:)` — only invoked when `isChorusActive` is true.
    var yieldAndActivate: (DockRunningAppRef) -> Bool
    var frontmostPID: () -> pid_t?
    /// Short frontmost poll for already-running apps (~300 ms).
    var awaitFrontmost: (pid_t) async -> Bool
    /// Cold-start only: wait until `isFinishedLaunching` (capped; returns false on timeout).
    var awaitFinishedLaunching: (pid_t) async -> Bool
    /// Cold-start frontmost poll after finished launching (~3 s).
    var awaitFrontmostCold: (pid_t) async -> Bool
    var axSetFrontmost: (pid_t) -> Bool
    /// Cold-start only: policy of the app just launched; nil when it already terminated.
    var launchedPolicy: (NSRunningApplication) -> NSApplication.ActivationPolicy?

    /// Compatibility initializer used by overlay tests: Void activate always reports success.
    /// Frontmost confirmation defaults to true so overlay harnesses keep their bookkeeping.
    init(
        openApplication: @escaping (URL) async throws -> NSRunningApplication,
        reopenRunning: ((URL) async throws -> NSRunningApplication)? = nil,
        runningApplications: @escaping () -> [NSRunningApplication],
        activate: @escaping (NSRunningApplication) -> Void,
        hasOnScreenWindow: @escaping (pid_t) -> Bool = { _ in true },
        pressExtrasMenuBar: @escaping (pid_t) -> Bool = { _ in false },
        familyPIDs: @escaping (DockRunningAppRef) -> [pid_t] = { [$0.processIdentifier] }
    ) {
        self.openApplication = openApplication
        // Overlay harnesses record "activated" via the Void activate closure. Prefer that
        // for already-running matches instead of routing through openApplication (which
        // those tests treat as cold launch).
        self.reopenRunning = reopenRunning ?? { url in
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleURL?.standardizedFileURL == url.standardizedFileURL
            }) {
                activate(app)
                return app
            }
            return try await openApplication(url)
        }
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
        self.familyPIDs = familyPIDs
        self.isChorusActive = { false }
        self.yieldAndActivate = { _ in false }
        self.frontmostPID = { nil }
        self.awaitFrontmost = { _ in true }
        self.awaitFinishedLaunching = { _ in true }
        self.awaitFrontmostCold = { _ in true }
        self.axSetFrontmost = { _ in false }
        self.launchedPolicy = { _ in .regular }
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
        familyPIDs: @escaping (DockRunningAppRef) -> [pid_t] = { [$0.processIdentifier] },
        hasMinimizedWindows: @escaping (DockRunningAppRef) -> Bool = { $0.hasMinimizedWindows },
        isChorusActive: @escaping () -> Bool = { false },
        yieldAndActivate: @escaping (DockRunningAppRef) -> Bool = { _ in false },
        frontmostPID: @escaping () -> pid_t? = { nil },
        awaitFrontmost: @escaping (pid_t) async -> Bool = { _ in false },
        awaitFinishedLaunching: @escaping (pid_t) async -> Bool = { _ in true },
        awaitFrontmostCold: @escaping (pid_t) async -> Bool = { _ in false },
        axSetFrontmost: @escaping (pid_t) -> Bool = { _ in false },
        launchedPolicy: @escaping (NSRunningApplication) -> NSApplication.ActivationPolicy? = { _ in .regular }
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
        self.familyPIDs = familyPIDs
        self.isChorusActive = isChorusActive
        self.yieldAndActivate = yieldAndActivate
        self.frontmostPID = frontmostPID
        self.awaitFrontmost = awaitFrontmost
        self.awaitFinishedLaunching = awaitFinishedLaunching
        self.awaitFrontmostCold = awaitFrontmostCold
        self.axSetFrontmost = axSetFrontmost
        self.launchedPolicy = launchedPolicy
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

    static func familyPIDs(for root: DockRunningAppRef, from running: [DockRunningAppRef]) -> [pid_t] {
        let rootID = root.bundleIdentifier
        let rootPath = root.appURL.path
        var pids: [pid_t] = [root.processIdentifier]
        for app in running where app.processIdentifier != root.processIdentifier {
            let sameID = app.bundleIdentifier == rootID
            let childID = app.bundleIdentifier.hasPrefix(rootID + ".")
            let nestedPath = app.appURL.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
            if sameID || childID || nestedPath {
                pids.append(app.processIdentifier)
            }
        }
        return pids
    }

    /// Press only extras items whose frame sits in the menu bar (same rules as ItemPresser).
    static func pressDrawnExtrasMenuBarItem(pid: pid_t) -> Bool {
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
              let items = children as? [AXUIElement]
        else { return false }
        for item in items {
            guard isInMenuBar(item) else { continue }
            if AXUIElementPerformAction(item, kAXPressAction as CFString) == .success {
                return true
            }
        }
        return false
    }

    private static func isInMenuBar(_ element: AXUIElement) -> Bool {
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success
        else { return false }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return false }
        guard size.width > 0, size.height > 0 else { return false }
        guard size.width <= 400, size.height <= 48 else { return false }
        let screens = NSScreen.screens
        return screens.contains { screen in
            abs(position.y - screen.frame.maxY) <= 8
                || abs(position.y - screen.frame.origin.y - screen.frame.height + size.height) <= 8
                || position.y >= screen.frame.maxY - 8 - size.height
                    && position.y <= screen.frame.maxY
        } || position.y <= 8
    }

    private static func pollFrontmost(pid: pid_t, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                return true
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private static func pollFinishedLaunching(pid: pid_t, timeout: Duration = .seconds(10)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                return false
            }
            if app.isTerminated { return false }
            if app.isFinishedLaunching { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching == true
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
            Self.pressDrawnExtrasMenuBarItem(pid: pid)
        },
        familyPIDs: { root in
            Self.familyPIDs(for: root, from: NSWorkspace.shared.runningApplications.compactMap { ref(from: $0) })
        },
        hasMinimizedWindows: { ref in
            DockMinimizedWindows.hasMinimized(pid: ref.processIdentifier)
        },
        isChorusActive: { NSApp.isActive },
        yieldAndActivate: { ref in
            guard let app = NSRunningApplication(processIdentifier: ref.processIdentifier) else {
                return false
            }
            NSApp.yieldActivation(to: app)
            return app.activate(from: .current)
        },
        frontmostPID: {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        },
        awaitFrontmost: { pid in
            await pollFrontmost(pid: pid, timeout: .milliseconds(300))
        },
        awaitFinishedLaunching: { pid in
            await pollFinishedLaunching(pid: pid, timeout: .seconds(10))
        },
        awaitFrontmostCold: { pid in
            await pollFrontmost(pid: pid, timeout: .seconds(3))
        },
        axSetFrontmost: { pid in
            DockMinimizedWindows.setFrontmost(pid: pid)
        },
        launchedPolicy: { app in
            app.isTerminated ? nil : app.activationPolicy
        }
    )
}

enum MenuBarOnlyOutcome: Equatable, Sendable {
    case shownWindow
    case pressed
    case notPressed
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

    /// Honest menu-bar-only path used by DockCoordinator (F7). Nil when this entry
    /// is not a running menu-bar-only / accessory app.
    func performMenuBarOnly(_ entry: DockAppEntry) async -> MenuBarOnlyOutcome? {
        guard entry.availability == .available else { return nil }
        let identity = entry.identity
        let running = launcher.runningApplications().first {
            $0.bundleIdentifier == identity.bundleIdentifier
                && $0.appURL == identity.appURL
        }
        guard let running else { return nil }
        guard entry.isMenuBarOnly || running.activationPolicy == .accessory else { return nil }

        do {
            _ = try await launcher.reopenRunning(identity.appURL)
        } catch {
            // Still try activate / press below.
        }
        _ = bringMenuBarRunningToFront(running)
        try? await Task.sleep(for: .milliseconds(300))

        let family = launcher.familyPIDs(running)
        if family.contains(where: { launcher.hasOnScreenWindow($0) }) {
            return .shownWindow
        }
        for pid in family {
            if launcher.pressExtrasMenuBar(pid) {
                return .pressed
            }
        }
        return .notPressed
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
                _ = bringMenuBarRunningToFront(running)
                let pid = running.processIdentifier
                try? await Task.sleep(for: .milliseconds(300))
                if !launcher.hasOnScreenWindow(pid) {
                    _ = launcher.pressExtrasMenuBar(pid)
                }
                return .activated
            }
            let activated = await bringRegularRunningToFront(running, appURL: identity.appURL)
            return activated ? .activated : .failed
        }
        do {
            let launched = try await launcher.openApplication(identity.appURL)
            // macOS 27.3 Apps launcher is a trampoline: open succeeds, then the process exits.
            // Success is the open itself — do not wait for finished launching or frontmost.
            if identity.bundleIdentifier == "com.apple.apps.launcher" {
                return .launched
            }
            let pid = launched.processIdentifier
            let finished = await launcher.awaitFinishedLaunching(pid)
            // Other accessory apps show windows without becoming frontmost, only while still running.
            if launcher.launchedPolicy(launched) == .accessory {
                return .launched
            }
            if !finished {
                // Timed out waiting to finish launching: one frontmost check, no AX.
                if launcher.frontmostPID() == pid {
                    return .launched
                }
                let front = launcher.frontmostPID().map(String.init) ?? "nil"
                DiagnosticLog.shared.write(
                    level: .error,
                    category: "dock-overlay",
                    message: "cold-start unfinished launch pid=\(pid) bundle=\(identity.bundleIdentifier) frontmost=\(front)"
                )
                return .failed
            }
            if await confirmFrontmost(
                pid: pid,
                context: "cold-start",
                bundle: identity.bundleIdentifier,
                awaitFrontmost: launcher.awaitFrontmostCold
            ) {
                return .launched
            }
            return .failed
        } catch {
            DiagnosticLog.shared.write(
                level: .error,
                category: "dock-overlay",
                message: "openApplication failed: \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)"
            )
            return .failed
        }
    }

    /// Menu-bar / accessory path: keep prior unhide → restore → activate order.
    private func bringMenuBarRunningToFront(_ running: DockRunningAppRef) -> Bool {
        DockFronting.bringToFront(
            unhide: { launcher.unhide(running) },
            hasMinimizedWindows: { launcher.hasMinimizedWindows(running) },
            restoreMinimized: { launcher.restoreMinimized(running) },
            activate: { launcher.activate(running) }
        )
    }

    /// Regular running apps: always unhide, restore one window, reopen via Launch Services,
    /// optional yield when Chorus is already active, then confirm frontmost (AX once).
    private func bringRegularRunningToFront(_ running: DockRunningAppRef, appURL: URL) async -> Bool {
        launcher.unhide(running)
        if launcher.hasMinimizedWindows(running) {
            launcher.restoreMinimized(running)
        }

        if launcher.frontmostPID() == running.processIdentifier {
            return true
        }

        do {
            _ = try await launcher.reopenRunning(appURL)
        } catch {
            DiagnosticLog.shared.write(
                level: .error,
                category: "dock-overlay",
                message: "reopenRunning failed pid=\(running.processIdentifier): \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)"
            )
        }

        if launcher.isChorusActive() {
            _ = launcher.yieldAndActivate(running)
        }

        return await confirmFrontmost(
            pid: running.processIdentifier,
            context: "running",
            bundle: running.bundleIdentifier,
            awaitFrontmost: launcher.awaitFrontmost
        )
    }

    private func confirmFrontmost(
        pid: pid_t,
        context: String,
        bundle: String,
        awaitFrontmost: (pid_t) async -> Bool
    ) async -> Bool {
        if await awaitFrontmost(pid) {
            return true
        }
        let axOK = launcher.axSetFrontmost(pid)
        if await awaitFrontmost(pid) {
            return true
        }
        let front = launcher.frontmostPID().map(String.init) ?? "nil"
        DiagnosticLog.shared.write(
            level: .error,
            category: "dock-overlay",
            message: "frontmost confirm failed context=\(context) bundle=\(bundle) pid=\(pid) frontmost=\(front) axSetFrontmost=\(axOK)"
        )
        return false
    }
}
