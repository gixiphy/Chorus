import AppKit
import Foundation

/// Detects the upstream CapyBar app so Chorus can pause its own assertion.
@MainActor
public final class UpstreamCapyBarWatch {
    public static let upstreamBundleID = "app.capybar.CapyBar"

    public private(set) var isUpstreamRunning: Bool
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private let onChange: @MainActor (Bool) -> Void

    public init(
        runningNow: Bool? = nil,
        onChange: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.onChange = onChange
        if let runningNow {
            isUpstreamRunning = runningNow
        } else {
            isUpstreamRunning = !NSRunningApplication
                .runningApplications(withBundleIdentifier: Self.upstreamBundleID)
                .filter { !$0.isTerminated }
                .isEmpty
        }
    }

    /// Starts workspace observers. Safe to call more than once.
    public func start() {
        guard launchObserver == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        let upstreamID = Self.upstreamBundleID
        launchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier
            Task { @MainActor in
                guard bundleID == upstreamID else { return }
                self?.setRunning(true)
            }
        }
        terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier
            Task { @MainActor in
                guard bundleID == upstreamID else { return }
                let stillRunning = !NSRunningApplication
                    .runningApplications(withBundleIdentifier: upstreamID)
                    .filter { !$0.isTerminated }
                    .isEmpty
                self?.setRunning(stillRunning)
            }
        }
    }

    public func stop() {
        let center = NSWorkspace.shared.notificationCenter
        if let launchObserver {
            center.removeObserver(launchObserver)
            self.launchObserver = nil
        }
        if let terminateObserver {
            center.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
    }

    /// Test seam: inject a launch/terminate for a bundle ID.
    public func observeBundleID(_ bundleID: String, running: Bool) {
        guard bundleID == Self.upstreamBundleID else { return }
        setRunning(running)
    }

    private func setRunning(_ running: Bool) {
        guard isUpstreamRunning != running else { return }
        isUpstreamRunning = running
        onChange(running)
    }
}
