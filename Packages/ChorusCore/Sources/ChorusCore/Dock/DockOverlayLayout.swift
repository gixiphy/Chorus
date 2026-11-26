import Foundation

/// One of the 36 QWERTY-position overlay hotkeys (physical keyCode, fixed QWERTY badge).
public struct DockOverlayKey: Hashable, Sendable {
    public let slot: Int
    public let label: String
    public let keyCode: UInt32

    public init(slot: Int, label: String, keyCode: UInt32) {
        self.slot = slot
        self.label = label
        self.keyCode = keyCode
    }

    public var badgeLabel: String { label }
}

/// Physical QWERTY row order: 1234567890 / qwertyuiop / asdfghjkl / zxcvbnm.
/// keyCode values are Carbon `kVK_ANSI_*` (hardcoded; Core does not import Carbon).
public enum DockOverlayKeyboardOrder {
    public static let keys: [DockOverlayKey] = [
        // Digit row
        .init(slot: 0, label: "1", keyCode: 18),
        .init(slot: 1, label: "2", keyCode: 19),
        .init(slot: 2, label: "3", keyCode: 20),
        .init(slot: 3, label: "4", keyCode: 21),
        .init(slot: 4, label: "5", keyCode: 23),
        .init(slot: 5, label: "6", keyCode: 22),
        .init(slot: 6, label: "7", keyCode: 26),
        .init(slot: 7, label: "8", keyCode: 28),
        .init(slot: 8, label: "9", keyCode: 25),
        .init(slot: 9, label: "0", keyCode: 29),
        // Top letter row
        .init(slot: 10, label: "q", keyCode: 12),
        .init(slot: 11, label: "w", keyCode: 13),
        .init(slot: 12, label: "e", keyCode: 14),
        .init(slot: 13, label: "r", keyCode: 15),
        .init(slot: 14, label: "t", keyCode: 17),
        .init(slot: 15, label: "y", keyCode: 16),
        .init(slot: 16, label: "u", keyCode: 32),
        .init(slot: 17, label: "i", keyCode: 34),
        .init(slot: 18, label: "o", keyCode: 31),
        .init(slot: 19, label: "p", keyCode: 35),
        // Home letter row
        .init(slot: 20, label: "a", keyCode: 0),
        .init(slot: 21, label: "s", keyCode: 1),
        .init(slot: 22, label: "d", keyCode: 2),
        .init(slot: 23, label: "f", keyCode: 3),
        .init(slot: 24, label: "g", keyCode: 5),
        .init(slot: 25, label: "h", keyCode: 4),
        .init(slot: 26, label: "j", keyCode: 38),
        .init(slot: 27, label: "k", keyCode: 40),
        .init(slot: 28, label: "l", keyCode: 37),
        // Bottom letter row
        .init(slot: 29, label: "z", keyCode: 6),
        .init(slot: 30, label: "x", keyCode: 7),
        .init(slot: 31, label: "c", keyCode: 8),
        .init(slot: 32, label: "v", keyCode: 9),
        .init(slot: 33, label: "b", keyCode: 11),
        .init(slot: 34, label: "n", keyCode: 45),
        .init(slot: 35, label: "m", keyCode: 46),
    ]

    public static let rows: [Range<Int>] = [0..<10, 10..<20, 20..<29, 29..<36]
}

public struct DockOverlayTile: Hashable, Sendable {
    public var entry: DockAppEntry
    public var shortcut: DockOverlayKey?

    public init(entry: DockAppEntry, shortcut: DockOverlayKey?) {
        self.entry = entry
        self.shortcut = shortcut
    }
}

public struct DockOverlayLayout: Hashable, Sendable {
    public static let maxLabeled = 36

    public var snapshotVersion: UInt64
    public var labeled: [DockOverlayTile]
    public var overflow: [DockOverlayTile]

    public var overflowCount: Int { overflow.count }

    public init(entries: [DockAppEntry], snapshotVersion: UInt64) {
        self.snapshotVersion = snapshotVersion
        var seen = Set<DockAppIdentity>()
        var ordered: [DockAppEntry] = []
        for entry in entries {
            guard seen.insert(entry.identity).inserted else { continue }
            ordered.append(entry)
        }
        var labeled: [DockOverlayTile] = []
        var overflow: [DockOverlayTile] = []
        for (index, entry) in ordered.enumerated() {
            let shortcut: DockOverlayKey? =
                index < Self.maxLabeled ? DockOverlayKeyboardOrder.keys[index] : nil
            let tile = DockOverlayTile(entry: entry, shortcut: shortcut)
            if index < Self.maxLabeled {
                labeled.append(tile)
            } else {
                overflow.append(tile)
            }
        }
        self.labeled = labeled
        self.overflow = overflow
    }

    public func entry(for key: DockOverlayKey) -> DockAppEntry? {
        labeled.first { $0.shortcut == key }?.entry
            ?? overflow.first { $0.shortcut == key }?.entry
    }

    public func entry(slot: Int) -> DockAppEntry? {
        guard slot >= 0, slot < DockOverlayKeyboardOrder.keys.count else { return nil }
        return entry(for: DockOverlayKeyboardOrder.keys[slot])
    }
}
