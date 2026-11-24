import Foundation
import Testing
@testable import ChorusCore

@Suite("DockShortcutMapping")
struct DockShortcutMappingTests {
    private func pinnedSnapshot(count: Int, version: UInt64 = 1) -> DockSnapshot {
        var pinned: [DockAppEntry] = [
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: DockCatalogPolicy.finderBundleIdentifier,
                    appURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                ),
                displayName: "Finder",
                isFinder: true,
                isPinned: true
            )
        ]
        if count > 1 {
            for i in 1..<count {
                pinned.append(
                    DockAppEntry(
                        identity: DockAppIdentity(
                            bundleIdentifier: "com.example.app\(i)",
                            appURL: URL(fileURLWithPath: "/Applications/App\(i).app")
                        ),
                        displayName: "App\(i)",
                        isPinned: true
                    )
                )
            }
        }
        return DockSnapshot(version: version, pinned: Array(pinned.prefix(count)), running: [])
    }

    @Test("pageCountEdgeCases")
    func pageCountEdgeCases() {
        #expect(DockShortcutMapping.pageCount(itemCount: 0) == 0)
        #expect(DockShortcutMapping.pageCount(itemCount: 1) == 1)
        #expect(DockShortcutMapping.pageCount(itemCount: 12) == 1)
        #expect(DockShortcutMapping.pageCount(itemCount: 13) == 2)
        #expect(DockShortcutMapping.pageCount(itemCount: 24) == 2)
        #expect(DockShortcutMapping.pageCount(itemCount: 25) == 3)
    }

    @Test("f1IsFinderOnFirstPage")
    func f1IsFinderOnFirstPage() {
        let snapshot = pinnedSnapshot(count: 3)
        let (pages, active) = DockShortcutMapping.pages(from: snapshot)
        #expect(active == 0)
        #expect(pages.count == 1)
        #expect(pages[0].entries[0]?.isFinder == true)
        #expect(pages[0].entries[0]?.identity.bundleIdentifier == DockCatalogPolicy.finderBundleIdentifier)
    }

    @Test("unavailableStillOccupiesSlot")
    func unavailableStillOccupiesSlot() {
        var snapshot = pinnedSnapshot(count: 2)
        snapshot.pinned[1] = DockCatalogPolicy.markUnavailable(snapshot.pinned[1])
        let (pages, _) = DockShortcutMapping.pages(from: snapshot)
        #expect(pages[0].entries.count >= 2)
        #expect(pages[0].entries[1]?.availability == .unavailable)
    }

    @Test("secondPageStartsAt13")
    func secondPageStartsAt13() {
        let snapshot = pinnedSnapshot(count: 13)
        let (pages, _) = DockShortcutMapping.pages(from: snapshot)
        #expect(pages.count == 2)
        #expect(pages[0].entries.count == 12)
        #expect(pages[1].entries.count == 1)
        #expect(pages[1].entries[0]?.displayName == "App12")
    }

    @Test("versionMismatchReturnsNil")
    func versionMismatchReturnsNil() {
        let snapshot = pinnedSnapshot(count: 2, version: 5)
        let slot = DockShortcutMapping.slot(snapshotVersion: 4, pageIndex: 0, slotIndex: 0)
        #expect(DockShortcutMapping.entry(in: snapshot, slot: slot) == nil)
        let ok = DockShortcutMapping.slot(snapshotVersion: 5, pageIndex: 0, slotIndex: 0)
        #expect(DockShortcutMapping.entry(in: snapshot, slot: ok)?.isFinder == true)
    }

    @Test("pendingPageClamped")
    func pendingPageClamped() {
        let snapshot = pinnedSnapshot(count: 13)
        let (_, active) = DockShortcutMapping.pages(from: snapshot, pendingPageIndex: 99)
        #expect(active == 1)
    }
}
