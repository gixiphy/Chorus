import AppKit
import ChorusCore
import Foundation

@MainActor
struct DockWorkspaceLaunching {
    var openApplication: (URL) async throws -> NSRunningApplication
    var runningApplications: () -> [NSRunningApplication]
    var activate: (NSRunningApplication) -> Void

    static let sharedWorkspace = DockWorkspaceLaunching(
        openApplication: { url in
            try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        },
        runningApplications: { NSWorkspace.shared.runningApplications },
        activate: { app in
            app.unhide()
            app.activate()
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
        guard availability == .available else { return .unavailable }
        let running = launcher.runningApplications().first {
            $0.bundleIdentifier == identity.bundleIdentifier
                && $0.bundleURL?.standardizedFileURL == identity.appURL
        }
        if let running {
            launcher.activate(running)
            return .activated
        }
        do {
            _ = try await launcher.openApplication(identity.appURL)
            return .launched
        } catch {
            return .failed
        }
    }
}
