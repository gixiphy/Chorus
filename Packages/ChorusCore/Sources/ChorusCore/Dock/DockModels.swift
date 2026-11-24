import Foundation

/// Stable identity for a Dock app entry (bundle ID + standardized file URL).
public struct DockAppIdentity: Hashable, Codable, Sendable, Equatable {
    public var bundleIdentifier: String
    public var appURL: URL

    public init(bundleIdentifier: String, appURL: URL) {
        self.bundleIdentifier = bundleIdentifier
        self.appURL = appURL.standardizedFileURL
    }
}

public enum DockAppAvailability: String, Codable, Sendable, Equatable {
    case available
    case unavailable
}

public struct DockAppEntry: Hashable, Codable, Sendable, Equatable {
    public var identity: DockAppIdentity
    public var displayName: String
    public var isFinder: Bool
    public var isPinned: Bool
    public var isRunning: Bool
    public var isFrontmost: Bool
    public var availability: DockAppAvailability
    /// Ephemeral; not part of persistent identity.
    public var processIdentifier: pid_t?

    public init(
        identity: DockAppIdentity,
        displayName: String,
        isFinder: Bool = false,
        isPinned: Bool = false,
        isRunning: Bool = false,
        isFrontmost: Bool = false,
        availability: DockAppAvailability = .available,
        processIdentifier: pid_t? = nil
    ) {
        self.identity = identity
        self.displayName = displayName
        self.isFinder = isFinder
        self.isPinned = isPinned
        self.isRunning = isRunning
        self.isFrontmost = isFrontmost
        self.availability = availability
        self.processIdentifier = processIdentifier
    }
}

public struct DockSnapshot: Hashable, Codable, Sendable, Equatable {
    public var version: UInt64
    public var pinned: [DockAppEntry]
    public var running: [DockAppEntry]

    public init(version: UInt64, pinned: [DockAppEntry], running: [DockAppEntry]) {
        self.version = version
        self.pinned = pinned
        self.running = running
    }

    public var allEntries: [DockAppEntry] { pinned + running }
}

/// Slot addressing a specific page/index under a snapshot version.
public struct DockSlot: Hashable, Codable, Sendable, Equatable {
    public var snapshotVersion: UInt64
    public var pageIndex: Int
    public var slotIndex: Int

    public init(snapshotVersion: UInt64, pageIndex: Int, slotIndex: Int) {
        self.snapshotVersion = snapshotVersion
        self.pageIndex = pageIndex
        self.slotIndex = slotIndex
    }
}

public enum DockActionResult: String, Codable, Sendable, Equatable {
    case launched
    case activated
    case unavailable
    case failed
}

public enum DockPreferencesReadStatus: String, Codable, Sendable, Equatable {
    case ok
    case failed
    case usingCachedSnapshot
}
