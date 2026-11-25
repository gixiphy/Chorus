import Foundation

public struct DockOverlayTile: Hashable, Sendable {
    public var entry: DockAppEntry
    public var functionKeyNumber: Int? // 1...12; nil from the 13th onward

    public init(entry: DockAppEntry, functionKeyNumber: Int?) {
        self.entry = entry
        self.functionKeyNumber = functionKeyNumber
    }
}

public struct DockOverlayLayout: Hashable, Sendable {
    public static let maxLabeled = 12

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
            if index < Self.maxLabeled {
                labeled.append(DockOverlayTile(entry: entry, functionKeyNumber: index + 1))
            } else {
                overflow.append(DockOverlayTile(entry: entry, functionKeyNumber: nil))
            }
        }
        self.labeled = labeled
        self.overflow = overflow
    }

    public func entry(functionKeyNumber: Int) -> DockAppEntry? {
        guard (1...Self.maxLabeled).contains(functionKeyNumber) else { return nil }
        return labeled.first { $0.functionKeyNumber == functionKeyNumber }?.entry
    }
}
