import AppKit
import Foundation

struct TouchBarConflictHost: Equatable, Sendable {
    var bundleIdentifier: String
    var displayName: String
}

/// Only hosts with verified bundle IDs are listed. Unknown tools are never claimed as detected.
enum TouchBarConflictDetector {
    /// Verified conflict hosts. Empty until Fi confirms Pock/MTMR bundle IDs on target OS.
    /// Do not invent IDs from memory.
    static let verifiedHosts: [TouchBarConflictHost] = []

    static func detect(
        runningBundleIdentifiers: [String],
        knownHosts: [TouchBarConflictHost] = verifiedHosts
    ) -> [TouchBarConflictHost] {
        let running = Set(runningBundleIdentifiers)
        return knownHosts.filter { running.contains($0.bundleIdentifier) }
    }

    static func detectFromWorkspace(
        apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
        knownHosts: [TouchBarConflictHost] = verifiedHosts
    ) -> [TouchBarConflictHost] {
        detect(
            runningBundleIdentifiers: apps.compactMap(\.bundleIdentifier),
            knownHosts: knownHosts
        )
    }
}
