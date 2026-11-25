import Foundation

public enum DockOverlayShortcut: Hashable, Sendable, Equatable {
    case function(Int) // 1...12
    case digit(Int) // 1...9 or 0

    public var badgeLabel: String {
        switch self {
        case .function(let n): return "F\(n)"
        case .digit(let n): return "\(n)"
        }
    }
}

public struct DockOverlayTile: Hashable, Sendable {
    public var entry: DockAppEntry
    public var shortcut: DockOverlayShortcut?
    /// Legacy accessor: F1–F12 number, or nil.
    public var functionKeyNumber: Int? {
        if case .function(let n) = shortcut { return n }
        return nil
    }

    public init(entry: DockAppEntry, functionKeyNumber: Int?) {
        self.entry = entry
        if let functionKeyNumber, (1...12).contains(functionKeyNumber) {
            self.shortcut = .function(functionKeyNumber)
        } else {
            self.shortcut = nil
        }
    }

    public init(entry: DockAppEntry, shortcut: DockOverlayShortcut?) {
        self.entry = entry
        self.shortcut = shortcut
    }
}

public struct DockOverlayLayout: Hashable, Sendable {
    /// F1–F12 plus digit 1–9,0.
    public static let maxLabeled = 22

    public var snapshotVersion: UInt64
    public var labeled: [DockOverlayTile]
    public var overflow: [DockOverlayTile]

    public var overflowCount: Int { overflow.count }

    /// Digit order after F12: 1,2,…,9,0.
    public static let digitSequence: [Int] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 0]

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
            let shortcut: DockOverlayShortcut?
            if index < 12 {
                shortcut = .function(index + 1)
            } else if index < Self.maxLabeled {
                shortcut = .digit(Self.digitSequence[index - 12])
            } else {
                shortcut = nil
            }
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

    public func entry(functionKeyNumber: Int) -> DockAppEntry? {
        entry(for: .function(functionKeyNumber))
    }

    public func entry(for shortcut: DockOverlayShortcut) -> DockAppEntry? {
        labeled.first { $0.shortcut == shortcut }?.entry
            ?? overflow.first { $0.shortcut == shortcut }?.entry
    }
}

/// Carbon virtual key codes for overlay session hotkeys.
public enum DockOverlayKeyCodes {
    /// F1–F12.
    public static let functionKeyCodes: [UInt32] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
    ]

    /// Digit keys 1–9, 0 (same order as `DockOverlayLayout.digitSequence`).
    public static let digitKeyCodes: [UInt32] = [
        18, 19, 20, 21, 23, 22, 26, 28, 25, 29,
    ]

    public static func functionKeyCode(slotIndex: Int) -> UInt32 {
        functionKeyCodes[min(max(slotIndex, 0), functionKeyCodes.count - 1)]
    }

    public static func digitKeyCode(slotIndex: Int) -> UInt32 {
        digitKeyCodes[min(max(slotIndex, 0), digitKeyCodes.count - 1)]
    }
}
