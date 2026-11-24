import Foundation

public struct DockShortcutPage: Hashable, Codable, Sendable, Equatable {
    public var pageIndex: Int
    /// Up to 12 entries; index 0 on page 0 is always Finder when mapping pinned catalog.
    public var entries: [DockAppEntry?]

    public init(pageIndex: Int, entries: [DockAppEntry?]) {
        self.pageIndex = pageIndex
        self.entries = entries
    }
}

public enum DockShortcutMapping {
    public static let slotsPerPage = 12

    /// Pure page-count helper (0 allowed for unit tests of paging math).
    public static func pageCount(itemCount: Int, slotsPerPage: Int = slotsPerPage) -> Int {
        guard slotsPerPage > 0, itemCount > 0 else { return 0 }
        return (itemCount + slotsPerPage - 1) / slotsPerPage
    }

    /// Map pinned catalog to pages. Finder occupies F1 on page 0 only (not repeated).
    /// Missing/unavailable entries still occupy slots.
    public static func pages(
        from snapshot: DockSnapshot,
        pendingPageIndex: Int? = nil
    ) -> (pages: [DockShortcutPage], activePageIndex: Int) {
        let items = snapshot.pinned
        let count = pageCount(itemCount: items.count)
        guard count > 0 else {
            return ([], 0)
        }
        var result: [DockShortcutPage] = []
        for page in 0..<count {
            let start = page * slotsPerPage
            let end = min(start + slotsPerPage, items.count)
            // Only include slots that exist; unavailable apps still occupy a slot
            // because they remain in `items`. Do not pad the final short page.
            let slots: [DockAppEntry?] = items[start..<end].map { Optional($0) }
            result.append(DockShortcutPage(pageIndex: page, entries: slots))
        }
        let active = min(max(pendingPageIndex ?? 0, 0), count - 1)
        return (result, active)
    }

    public static func slot(
        snapshotVersion: UInt64,
        pageIndex: Int,
        slotIndex: Int
    ) -> DockSlot {
        DockSlot(snapshotVersion: snapshotVersion, pageIndex: pageIndex, slotIndex: slotIndex)
    }

    /// Resolve a slot against a fixed snapshot; nil when version mismatches or out of range.
    public static func entry(in snapshot: DockSnapshot, slot: DockSlot) -> DockAppEntry? {
        guard slot.snapshotVersion == snapshot.version else { return nil }
        let (pages, _) = pages(from: snapshot)
        guard pages.indices.contains(slot.pageIndex) else { return nil }
        let page = pages[slot.pageIndex]
        guard page.entries.indices.contains(slot.slotIndex) else { return nil }
        return page.entries[slot.slotIndex]
    }
}
