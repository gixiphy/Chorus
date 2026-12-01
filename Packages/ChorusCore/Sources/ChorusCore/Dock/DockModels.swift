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
    /// Running LSUIElement / accessory app shown only in the menu bar.
    public var isMenuBarOnly: Bool

    public init(
        identity: DockAppIdentity,
        displayName: String,
        isFinder: Bool = false,
        isPinned: Bool = false,
        isRunning: Bool = false,
        isFrontmost: Bool = false,
        availability: DockAppAvailability = .available,
        processIdentifier: pid_t? = nil,
        isMenuBarOnly: Bool = false
    ) {
        self.identity = identity
        self.displayName = displayName
        self.isFinder = isFinder
        self.isPinned = isPinned
        self.isRunning = isRunning
        self.isFrontmost = isFrontmost
        self.availability = availability
        self.processIdentifier = processIdentifier
        self.isMenuBarOnly = isMenuBarOnly
    }

    private enum CodingKeys: String, CodingKey {
        case identity, displayName, isFinder, isPinned, isRunning, isFrontmost
        case availability, processIdentifier, isMenuBarOnly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identity = try container.decode(DockAppIdentity.self, forKey: .identity)
        displayName = try container.decode(String.self, forKey: .displayName)
        isFinder = try container.decodeIfPresent(Bool.self, forKey: .isFinder) ?? false
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isRunning = try container.decodeIfPresent(Bool.self, forKey: .isRunning) ?? false
        isFrontmost = try container.decodeIfPresent(Bool.self, forKey: .isFrontmost) ?? false
        availability = try container.decodeIfPresent(DockAppAvailability.self, forKey: .availability)
            ?? .available
        processIdentifier = try container.decodeIfPresent(Int32.self, forKey: .processIdentifier)
        isMenuBarOnly = try container.decodeIfPresent(Bool.self, forKey: .isMenuBarOnly) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(identity, forKey: .identity)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(isFinder, forKey: .isFinder)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encode(isRunning, forKey: .isRunning)
        try container.encode(isFrontmost, forKey: .isFrontmost)
        try container.encode(availability, forKey: .availability)
        try container.encodeIfPresent(processIdentifier, forKey: .processIdentifier)
        try container.encode(isMenuBarOnly, forKey: .isMenuBarOnly)
    }
}

public struct DockSnapshot: Hashable, Codable, Sendable, Equatable {
    public var version: UInt64
    public var pinned: [DockAppEntry]
    public var running: [DockAppEntry]
    public var menuBarOnly: [DockAppEntry]

    public init(
        version: UInt64,
        pinned: [DockAppEntry],
        running: [DockAppEntry],
        menuBarOnly: [DockAppEntry] = []
    ) {
        self.version = version
        self.pinned = pinned
        self.running = running
        self.menuBarOnly = menuBarOnly
    }

    private enum CodingKeys: String, CodingKey {
        case version, pinned, running, menuBarOnly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(UInt64.self, forKey: .version)
        pinned = try container.decode([DockAppEntry].self, forKey: .pinned)
        running = try container.decode([DockAppEntry].self, forKey: .running)
        menuBarOnly = try container.decodeIfPresent([DockAppEntry].self, forKey: .menuBarOnly) ?? []
    }

    /// Pinned＋running (no menu-bar-only).
    public var allEntries: [DockAppEntry] { pinned + running }
}

public enum DockActionResult: String, Codable, Sendable, Equatable {
    case launched
    case activated
    case unavailable
    case failed
    case menuBarNotDrawn
    case menuBarNoResponse
    case menuBarNoRoom
    case menuBarBusy
}

public enum DockPreferencesReadStatus: String, Codable, Sendable, Equatable {
    case ok
    case failed
    case usingCachedSnapshot
}
