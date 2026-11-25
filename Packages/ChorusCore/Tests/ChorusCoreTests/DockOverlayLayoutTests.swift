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

    @Test("labelsFirstTwelveInDockOrder")
    func labelsFirstTwelveInDockOrder() {
        let entries = (1...12).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 3)
        #expect(layout.labeled.count == 12)
        #expect(layout.overflow.isEmpty)
        #expect(layout.labeled.map(\.functionKeyNumber) == Array(1...12))
        #expect(layout.labeled.map(\.entry.displayName) == (1...12).map { "A\($0)" })
        #expect(layout.snapshotVersion == 3)
    }

    @Test("overflowBeyondTwelveKeptUnlabeledWithCount")
    func overflowBeyondTwelveKeptUnlabeledWithCount() {
        let entries = (1...20).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.labeled.count == 20)
        #expect(layout.overflowCount == 0)
        #expect(layout.labeled[12].shortcut == .digit(1))
        #expect(layout.entry(for: .digit(1))?.displayName == "A13")
    }

    @Test("assignsF1toF12ThenDigitsThenNone")
    func assignsF1toF12ThenDigitsThenNone() {
        let entries = (1...25).map { entry("A\($0)") }
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.labeled.count == 22)
        #expect(layout.overflowCount == 3)
        #expect(layout.labeled.prefix(12).map(\.shortcut) == (1...12).map { .function($0) })
        #expect(
            Array(layout.labeled.dropFirst(12)).map(\.shortcut)
                == DockOverlayLayout.digitSequence.map { .digit($0) }
        )
        #expect(layout.overflow.allSatisfy { $0.shortcut == nil })
        #expect(layout.entry(for: .digit(0))?.displayName == "A22")
        #expect(layout.entry(functionKeyNumber: 13) == nil)
    }

    @Test("functionKeyIndexResolvesToMatchingApp")
    func functionKeyIndexResolvesToMatchingApp() {
        let entries = [entry("Finder"), entry("Safari"), entry("Notes")]
        let layout = DockOverlayLayout(entries: entries, snapshotVersion: 1)
        #expect(layout.entry(functionKeyNumber: 1)?.displayName == "Finder")
        #expect(layout.entry(functionKeyNumber: 3)?.displayName == "Notes")
        #expect(layout.entry(functionKeyNumber: 0) == nil)
        #expect(layout.entry(functionKeyNumber: 99) == nil)
    }

    @Test("fewerThanTwelveLeavesUpperKeysUnmapped")
    func fewerThanTwelveLeavesUpperKeysUnmapped() {
        let layout = DockOverlayLayout(entries: [entry("Only")], snapshotVersion: 1)
        #expect(layout.labeled.count == 1)
        #expect(layout.entry(functionKeyNumber: 1)?.displayName == "Only")
        #expect(layout.entry(functionKeyNumber: 9) == nil)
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
        #expect(layout.labeled[1].functionKeyNumber == 2)
        #expect(layout.labeled[1].entry.availability == .unavailable)
        #expect(layout.entry(functionKeyNumber: 2)?.displayName == "Gone")
    }
}
