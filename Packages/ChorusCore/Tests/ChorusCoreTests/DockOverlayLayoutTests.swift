import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayLayout")
struct DockOverlayLayoutTests {
    private func entry(
        _ name: String,
        bundle: String? = nil,
        pinned: Bool = true,
        running: Bool = false,
        availability: DockAppAvailability = .available
    ) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: bundle ?? "com.example.\(name)",
                appURL: URL(fileURLWithPath: "/Applications/\(name).app")
            ),
            displayName: name,
            isPinned: pinned,
            isRunning: running,
            availability: availability
        )
    }

    @Test("keyboardOrderIsExactly36InQWERTYRows")
    func keyboardOrderIsExactly36InQWERTYRows() {
        let keys = DockOverlayKeyboardOrder.keys
        #expect(keys.count == 36)
        #expect(keys.map(\.label).joined() == "1234567890qwertyuiopasdfghjklzxcvbnm")
        #expect(DockOverlayKeyboardOrder.rows.map(\.count) == [10, 10, 9, 7])
        #expect(Set(keys.map(\.label)).count == 36)
        #expect(Set(keys.map(\.keyCode)).count == 36)
        for (index, key) in keys.enumerated() {
            #expect(key.slot == index)
        }
    }

    @Test("assigns36ThenOverflowWithoutShortcut")
    func assigns36ThenOverflowWithoutShortcut() {
        let entries = (1...40).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.labeled.count == 36)
        #expect(layout.overflowCount == 4)
        #expect(layout.labeled[35].shortcut?.label == "m")
        #expect(layout.overflow.allSatisfy { $0.shortcut == nil })
        // Not alphabetical: 11th app is q, not a.
        #expect(layout.labeled[10].shortcut?.label == "q")
        #expect(layout.labeled[10].shortcut?.label != "a")
        #expect(layout.labeled[20].shortcut?.label == "a")
    }

    @Test("noFunctionKeysRemain")
    func noFunctionKeysRemain() {
        let entries = (1...36).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        for tile in layout.labeled {
            let label = tile.shortcut?.label ?? ""
            #expect(!label.hasPrefix("F") || label.count == 1)
            #expect(!(label.count > 1 && label.first == "F" && label.dropFirst().allSatisfy(\.isNumber)))
        }
    }

    @Test("labelsFirstRowInDockOrder")
    func labelsFirstRowInDockOrder() {
        let entries = (1...10).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 3)
        #expect(layout.labeled.count == 10)
        #expect(layout.overflow.isEmpty)
        #expect(layout.labeled.map { $0.shortcut?.label } == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
        #expect(layout.labeled.map(\.entry.displayName) == (1...10).map { "A\($0)" })
        #expect(layout.snapshotVersion == 3)
    }

    @Test("slotResolvesToMatchingApp")
    func slotResolvesToMatchingApp() {
        let entries = [entry("Finder"), entry("Safari"), entry("Notes")]
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.entry(slot: 0)?.displayName == "Finder")
        #expect(layout.entry(slot: 2)?.displayName == "Notes")
        #expect(layout.entry(slot: 9) == nil)
        #expect(layout.entry(slot: 99) == nil)
    }

    @Test("fewerThanMaxLeavesUpperKeysUnmapped")
    func fewerThanMaxLeavesUpperKeysUnmapped() {
        let layout = DockOverlayLayout(entries: [entry("Only")], snapshotVersion: 1)
        #expect(layout.labeled.count == 1)
        #expect(layout.entry(slot: 0)?.displayName == "Only")
        #expect(layout.entry(slot: 8) == nil)
    }

    @Test("pinnedBeforeRunningAndNoDuplicates")
    func pinnedBeforeRunningAndNoDuplicates() {
        let safari = entry("Safari", pinned: true, running: true)
        let notes = entry("Notes", pinned: false, running: true)
        let layout = DockOverlayLayout(
            entries: [safari, notes, safari],
            snapshotVersion: 2
        )
        #expect(layout.labeled.map(\.entry.displayName) == ["Safari", "Notes"])
        #expect(layout.labeled.count == 2)
    }

    @Test("unavailablePinnedAppKeepsItsSlot")
    func unavailablePinnedAppKeepsItsSlot() {
        let entries = [
            entry("Finder"),
            entry("Gone", availability: .unavailable),
            entry("Notes"),
        ]
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.labeled[1].shortcut?.label == "2")
        #expect(layout.labeled[1].entry.availability == .unavailable)
        #expect(layout.entry(slot: 1)?.displayName == "Gone")
    }
}
