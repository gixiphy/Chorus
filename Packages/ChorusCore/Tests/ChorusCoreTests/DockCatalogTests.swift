import Foundation
import Testing
@testable import ChorusCore

@Suite("DockCatalogPolicy")
struct DockCatalogTests {
    private func entry(
        bundle: String,
        path: String,
        name: String,
        pinned: Bool = false,
        running: Bool = false
    ) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(bundleIdentifier: bundle, appURL: URL(fileURLWithPath: path)),
            displayName: name,
            isPinned: pinned,
            isRunning: running
        )
    }

    @Test("finderAlwaysFirstAndDeduped")
    func finderAlwaysFirstAndDeduped() {
        let finder = entry(
            bundle: DockCatalogPolicy.finderBundleIdentifier,
            path: "/System/Library/CoreServices/Finder.app",
            name: "Finder",
            pinned: true
        )
        let safari = entry(
            bundle: "com.apple.Safari",
            path: "/Applications/Safari.app",
            name: "Safari",
            pinned: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [safari, finder],
            runningCandidates: [],
            snapshotVersion: 1
        )
        #expect(snapshot.pinned.count == 2)
        #expect(snapshot.pinned[0].isFinder)
        #expect(snapshot.pinned[0].identity.bundleIdentifier == DockCatalogPolicy.finderBundleIdentifier)
        #expect(snapshot.pinned[1].identity.bundleIdentifier == "com.apple.Safari")
    }

    @Test("runningExcludesPinnedAndExcluded")
    func runningExcludesPinnedAndExcluded() {
        let safari = entry(
            bundle: "com.apple.Safari",
            path: "/Applications/Safari.app",
            name: "Safari",
            pinned: true
        )
        let mail = entry(
            bundle: "com.apple.mail",
            path: "/System/Applications/Mail.app",
            name: "Mail",
            running: true
        )
        let chorus = entry(
            bundle: "com.hermes.Chorus",
            path: "/Applications/Chorus.app",
            name: "Chorus",
            running: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [safari],
            runningCandidates: [mail, safari, chorus],
            excludedBundleIDs: ["com.hermes.Chorus"],
            snapshotVersion: 3
        )
        #expect(snapshot.running.map(\.identity.bundleIdentifier) == ["com.apple.mail"])
        #expect(snapshot.version == 3)
    }

    @Test("sameBundleDifferentURLsKeptSeparate")
    func sameBundleDifferentURLsKeptSeparate() {
        let a = entry(
            bundle: "com.example.App",
            path: "/Applications/App.app",
            name: "App",
            pinned: true
        )
        let b = entry(
            bundle: "com.example.App",
            path: "/Volumes/Other/App.app",
            name: "App",
            pinned: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [a, b],
            runningCandidates: [],
            snapshotVersion: 1
        )
        #expect(snapshot.pinned.filter { $0.identity.bundleIdentifier == "com.example.App" }.count == 2)
    }

    @Test("unavailableKeepsSlot")
    func unavailableKeepsSlot() {
        let safari = entry(
            bundle: "com.apple.Safari",
            path: "/Applications/Safari.app",
            name: "Safari",
            pinned: true
        )
        let marked = DockCatalogPolicy.markUnavailable(safari)
        #expect(marked.availability == .unavailable)
        #expect(marked.identity == safari.identity)
        #expect(!marked.isRunning)
    }

    @Test("previousRunningOrderPreservedThenAppend")
    func previousRunningOrderPreservedThenAppend() {
        let mail = entry(
            bundle: "com.apple.mail",
            path: "/System/Applications/Mail.app",
            name: "Mail",
            running: true
        )
        let notes = entry(
            bundle: "com.apple.Notes",
            path: "/System/Applications/Notes.app",
            name: "Notes",
            running: true
        )
        let first = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [notes, mail],
            snapshotVersion: 1
        )
        #expect(first.running.map(\.identity.bundleIdentifier) == ["com.apple.Notes", "com.apple.mail"].sorted())

        let calendar = entry(
            bundle: "com.apple.iCal",
            path: "/System/Applications/Calendar.app",
            name: "Calendar",
            running: true
        )
        let second = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [calendar, mail, notes],
            previousRunningOrder: first.running.map(\.identity),
            snapshotVersion: 2
        )
        #expect(second.running.map(\.identity.bundleIdentifier).last == "com.apple.iCal")
        #expect(second.running.prefix(2).map(\.identity) == first.running.map(\.identity))
    }

    @Test("duplicateIdentityDistinctPIDsSingleSlotKeepsFirst")
    func duplicateIdentityDistinctPIDsSingleSlotKeepsFirst() {
        let identity = DockAppIdentity(
            bundleIdentifier: "local.test.dup",
            appURL: URL(fileURLWithPath: "/tmp/Dup.app")
        )
        let first = DockAppEntry(
            identity: identity,
            displayName: "Dup",
            isRunning: true,
            processIdentifier: 101
        )
        let second = DockAppEntry(
            identity: identity,
            displayName: "Dup",
            isRunning: true,
            processIdentifier: 102
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [first, second],
            snapshotVersion: 1
        )
        #expect(snapshot.running.count == 1)
        #expect(snapshot.running[0].identity == identity)
        #expect(snapshot.running[0].processIdentifier == 101)
    }

    @Test("duplicateIdentityPreservesPreviousOrderAndRepresentative")
    func duplicateIdentityPreservesPreviousOrderAndRepresentative() {
        let mail = entry(
            bundle: "com.apple.mail",
            path: "/System/Applications/Mail.app",
            name: "Mail",
            running: true
        )
        let notesIdentity = DockAppIdentity(
            bundleIdentifier: "com.apple.Notes",
            appURL: URL(fileURLWithPath: "/System/Applications/Notes.app")
        )
        let notesFirst = DockAppEntry(
            identity: notesIdentity,
            displayName: "Notes",
            isRunning: true,
            processIdentifier: 201
        )
        let first = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [notesFirst, mail],
            snapshotVersion: 1
        )
        let notesAgain = DockAppEntry(
            identity: notesIdentity,
            displayName: "Notes",
            isRunning: true,
            processIdentifier: 201
        )
        let notesDup = DockAppEntry(
            identity: notesIdentity,
            displayName: "Notes",
            isRunning: true,
            processIdentifier: 202
        )
        let second = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [notesDup, mail, notesAgain],
            previousRunningOrder: first.running.map(\.identity),
            snapshotVersion: 2
        )
        #expect(second.running.map(\.identity) == first.running.map(\.identity))
        #expect(second.running.count == 2)
        let notesSlot = second.running.first { $0.identity == notesIdentity }
        #expect(notesSlot?.processIdentifier == 202)
    }

    @Test("sameBundleDifferentURLsRemainTwoRunningSlots")
    func sameBundleDifferentURLsRemainTwoRunningSlots() {
        let a = entry(
            bundle: "com.example.App",
            path: "/Applications/App.app",
            name: "App",
            running: true
        )
        let b = entry(
            bundle: "com.example.App",
            path: "/Volumes/Other/App.app",
            name: "App",
            running: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [a, b],
            snapshotVersion: 1
        )
        #expect(snapshot.running.count == 2)
        #expect(Set(snapshot.running.map(\.identity.appURL.path)).count == 2)
    }

    @Test("duplicateIdentityAlreadyPinnedOrExcludedDoesNotTrapOrAdd")
    func duplicateIdentityAlreadyPinnedOrExcludedDoesNotTrapOrAdd() {
        let safari = entry(
            bundle: "com.apple.Safari",
            path: "/Applications/Safari.app",
            name: "Safari",
            pinned: true
        )
        let safariRunningA = DockAppEntry(
            identity: safari.identity,
            displayName: "Safari",
            isRunning: true,
            processIdentifier: 301
        )
        let safariRunningB = DockAppEntry(
            identity: safari.identity,
            displayName: "Safari",
            isRunning: true,
            processIdentifier: 302
        )
        let chorusA = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.hermes.Chorus",
                appURL: URL(fileURLWithPath: "/Applications/Chorus.app")
            ),
            displayName: "Chorus",
            isRunning: true,
            processIdentifier: 401
        )
        let chorusB = DockAppEntry(
            identity: chorusA.identity,
            displayName: "Chorus",
            isRunning: true,
            processIdentifier: 402
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [safari],
            runningCandidates: [safariRunningA, safariRunningB, chorusA, chorusB],
            excludedBundleIDs: ["com.hermes.Chorus"],
            snapshotVersion: 1
        )
        #expect(snapshot.running.isEmpty)
        #expect(snapshot.pinned.filter { $0.identity == safari.identity }.count == 1)
    }

    @Test("duplicateFinderCandidatesStayOnlyInFirstPinnedSlot")
    func duplicateFinderCandidatesStayOnlyInFirstPinnedSlot() {
        let finderPath = "/System/Library/CoreServices/Finder.app"
        let finderA = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: DockCatalogPolicy.finderBundleIdentifier,
                appURL: URL(fileURLWithPath: finderPath)
            ),
            displayName: "Finder",
            isRunning: true,
            processIdentifier: 501
        )
        let finderB = DockAppEntry(
            identity: finderA.identity,
            displayName: "Finder",
            isRunning: true,
            processIdentifier: 502
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [finderA, finderB],
            runningCandidates: [finderA, finderB],
            snapshotVersion: 1
        )
        #expect(snapshot.pinned.count == 1)
        #expect(snapshot.pinned[0].isFinder)
        #expect(snapshot.pinned[0].identity.bundleIdentifier == DockCatalogPolicy.finderBundleIdentifier)
        #expect(snapshot.running.isEmpty)
    }
}
