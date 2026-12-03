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

    @Test("sameBundleDifferentURLsCollapseToOnePinned")
    func sameBundleDifferentURLsCollapseToOnePinned() {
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
        #expect(snapshot.pinned.filter { $0.identity.bundleIdentifier == "com.example.App" }.count == 1)
        #expect(snapshot.pinned.contains(where: { $0.identity.appURL.path == "/Applications/App.app" }))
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

    @Test("sameBundleDifferentURLsCollapseToOneRunningSlot")
    func sameBundleDifferentURLsCollapseToOneRunningSlot() {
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
        #expect(snapshot.running.count == 1)
        #expect(snapshot.running[0].identity.appURL.path == "/Applications/App.app")
    }

    @Test("boxAndTeamsFamilyDuplicatesCollapse")
    func boxAndTeamsFamilyDuplicatesCollapse() {
        let box = entry(
            bundle: "com.box.desktop",
            path: "/Applications/Box.app",
            name: "Box",
            running: true
        )
        let boxUI = entry(
            bundle: "com.box.desktop.ui",
            path: "/Applications/Box.app/Contents/Resources/Box UI.app",
            name: "Box UI",
            running: true
        )
        let boxHelper = entry(
            bundle: "com.box.desktop.helper",
            path: "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app",
            name: "Box Helper",
            running: true
        )
        let teams = entry(
            bundle: "com.microsoft.teams2",
            path: "/Applications/Microsoft Teams.app",
            name: "Microsoft Teams",
            running: true
        )
        let teamsNC = entry(
            bundle: "com.microsoft.teams2.notificationcenter",
            path: "/Applications/Microsoft Teams (Notification Center).app",
            name: "Microsoft Teams (Notification Center)",
            running: true
        )
        let teamsWeb = entry(
            bundle: "com.microsoft.teams2.webview",
            path: "/Applications/Microsoft Teams.app/Contents/Helpers/Microsoft Teams WebView.app",
            name: "Microsoft Teams WebView",
            running: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [box, boxUI, boxHelper, teams, teamsNC, teamsWeb],
            snapshotVersion: 1
        )
        let names = Set(snapshot.running.map(\.displayName))
        #expect(names == ["Box", "Microsoft Teams"])
        #expect(!names.contains("Box UI"))
        #expect(!names.contains("Box Helper"))
        #expect(!names.contains("Microsoft Teams WebView"))
        #expect(!names.contains("Microsoft Teams (Notification Center)"))
    }

    @Test("dedupePolicyOmitsNestedAndHelperStandalone")
    func dedupePolicyOmitsNestedAndHelperStandalone() {
        #expect(
            DockAppDedupePolicy.shouldOmitStandalone(
                displayName: "Box UI",
                appPath: "/Applications/Box.app/Contents/Resources/Box UI.app"
            )
        )
        #expect(
            DockAppDedupePolicy.shouldOmitStandalone(
                displayName: "Box Helper",
                appPath: "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app"
            )
        )
        #expect(
            !DockAppDedupePolicy.shouldOmitStandalone(
                displayName: "Box",
                appPath: "/Applications/Box.app"
            )
        )
        #expect(DockAppDedupePolicy.familyKey(displayName: "Box UI") == "box")
        #expect(DockAppDedupePolicy.familyKey(displayName: "Microsoft Teams WebView") == "microsoft teams")
    }

    @Test("settingsListCollapsingOmitStandaloneFalseKeepsOneBoxRow")
    func settingsListCollapsingOmitStandaloneFalseKeepsOneBoxRow() {
        let box = entry(
            bundle: "com.box.desktop",
            path: "/Applications/Box.app",
            name: "Box",
            running: true
        )
        let boxUI = entry(
            bundle: "com.box.desktop.ui",
            path: "/Applications/Box.app/Contents/Resources/Box UI.app",
            name: "Box UI",
            running: true
        )
        let collapsed = DockAppDedupePolicy.collapsing([box, boxUI], omitStandalone: false)
        #expect(collapsed.count == 1)
        #expect(collapsed[0].displayName == "Box")
        #expect(collapsed[0].identity.bundleIdentifier == "com.box.desktop")
    }

    @Test("nameLooksLikeHelperOnlyAtEndAndPinnedIgnoresName")
    func nameLooksLikeHelperOnlyAtEndAndPinnedIgnoresName() {
        #expect(DockAppDedupePolicy.nameLooksLikeHelper("Box Helper"))
        #expect(DockAppDedupePolicy.nameLooksLikeHelper("Orca Helper (GPU)"))
        #expect(!DockAppDedupePolicy.nameLooksLikeHelper("Agent Smith"))
        #expect(!DockAppDedupePolicy.nameLooksLikeHelper("Helpful Tools"))
        #expect(
            !DockAppDedupePolicy.shouldOmitPinned(
                displayName: "Agent Desktop",
                appPath: "/Applications/Agent Desktop.app"
            )
        )
        #expect(
            DockAppDedupePolicy.shouldOmitPinned(
                displayName: "Anything",
                appPath: "/Applications/Big.app/Contents/Helpers/Thing.app"
            )
        )
    }

    @Test("mergeKeepsPinnedFooHelperAndFooAgentByPathOnly")
    func mergeKeepsPinnedFooHelperAndFooAgentByPathOnly() {
        let helper = entry(
            bundle: "com.example.foo.helper",
            path: "/Applications/Foo Helper.app",
            name: "Foo Helper",
            pinned: true
        )
        let agent = entry(
            bundle: "com.example.foo.agent",
            path: "/Applications/Foo Agent.app",
            name: "Foo Agent",
            pinned: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [helper, agent],
            runningCandidates: [],
            snapshotVersion: 42
        )
        let pinnedIDs = Set(snapshot.pinned.map(\.identity.bundleIdentifier))
        #expect(pinnedIDs.contains("com.example.foo.helper"))
        #expect(pinnedIDs.contains("com.example.foo.agent"))
        #expect(
            snapshot.pinned.contains(where: {
                $0.identity.bundleIdentifier == "com.example.foo.helper"
                    && $0.displayName == "Foo Helper"
            })
        )
        #expect(
            snapshot.pinned.contains(where: {
                $0.identity.bundleIdentifier == "com.example.foo.agent"
                    && $0.displayName == "Foo Agent"
            })
        )
    }

    @Test("mergeKeepsPinnedBareHelperAndMacHelperByPathOnly")
    func mergeKeepsPinnedBareHelperAndMacHelperByPathOnly() {
        // §6.1: pinned tiles are judged by path only, never by name —
        // H5 must not reach them.
        let bare = entry(
            bundle: "com.example.barehelper",
            path: "/Applications/Helper.app",
            name: "Helper",
            pinned: true
        )
        let macHelper = entry(
            bundle: "com.lagagggggg.MyBatteries.MacHelper",
            path: "/Applications/AllMyBatteriesHelper.app",
            name: "AllMyBatteriesMacHelper",
            pinned: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [bare, macHelper],
            runningCandidates: [],
            snapshotVersion: 7
        )
        let pinnedIDs = Set(snapshot.pinned.map(\.identity.bundleIdentifier))
        #expect(pinnedIDs.contains("com.example.barehelper"))
        #expect(pinnedIDs.contains("com.lagagggggg.MyBatteries.MacHelper"))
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

    @Test("menuBarOnlyAppendedAfterRunning")
    func menuBarOnlyAppendedAfterRunning() {
        // Finder is always prepended by merge; 19 extras → 20 pinned + 10 running = 30 Dock slots.
        let pinned = (0..<19).map { i in
            entry(bundle: "com.pin.\(i)", path: "/Applications/P\(i).app", name: "P\(i)", pinned: true)
        }
        let running = (0..<10).map { i in
            entry(bundle: "com.run.\(i)", path: "/Applications/R\(i).app", name: "R\(i)", running: true)
        }
        let menu = (0..<10).map { i in
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: "com.menu.\(i)",
                    appURL: URL(fileURLWithPath: "/Applications/M\(i).app")
                ),
                displayName: "M\(i)",
                isRunning: true,
                isMenuBarOnly: true
            )
        }
        let without = DockCatalogPolicy.merge(
            pinnedFromDock: pinned,
            runningCandidates: running,
            snapshotVersion: 1
        )
        let with = DockCatalogPolicy.merge(
            pinnedFromDock: pinned,
            runningCandidates: running,
            menuBarCandidates: menu,
            snapshotVersion: 2
        )
        let overlayWithout = without.pinned + without.running
        let overlayWith = with.pinned + with.running + with.menuBarOnly
        #expect(overlayWithout.count == 30)
        #expect(Array(overlayWith.prefix(30).map(\.identity)) == overlayWithout.map(\.identity))
        #expect(with.menuBarOnly.count == 10)
        #expect(with.allEntries.count == 30)
        #expect(with.allEntries.allSatisfy { !$0.isMenuBarOnly })
    }

    @Test("menuBarDedupedAgainstDock")
    func menuBarDedupedAgainstDock() {
        let pinned = entry(
            bundle: "com.same",
            path: "/Applications/Same.app",
            name: "Same",
            pinned: true
        )
        let menuSameIdentity = DockAppEntry(
            identity: pinned.identity,
            displayName: "Same",
            isRunning: true,
            isMenuBarOnly: true
        )
        let menuSameBundle = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.same",
                appURL: URL(fileURLWithPath: "/Users/me/Applications/Same.app")
            ),
            displayName: "Same copy",
            isRunning: true,
            isMenuBarOnly: true
        )
        let menuDupPID = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.only",
                appURL: URL(fileURLWithPath: "/Applications/Only.app")
            ),
            displayName: "Only",
            isRunning: true,
            processIdentifier: 1,
            isMenuBarOnly: true
        )
        let menuDupPID2 = DockAppEntry(
            identity: menuDupPID.identity,
            displayName: "Only",
            isRunning: true,
            processIdentifier: 2,
            isMenuBarOnly: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [pinned],
            runningCandidates: [],
            menuBarCandidates: [menuSameIdentity, menuSameBundle, menuDupPID, menuDupPID2],
            snapshotVersion: 1
        )
        #expect(snapshot.menuBarOnly.map(\.identity.bundleIdentifier) == ["com.menu.only"])
    }

    @Test("menuBarOrderStableAcrossReloads")
    func menuBarOrderStableAcrossReloads() {
        let first = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.a",
                appURL: URL(fileURLWithPath: "/Applications/A.app")
            ),
            displayName: "A",
            isRunning: true,
            isMenuBarOnly: true
        )
        let second = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.b",
                appURL: URL(fileURLWithPath: "/Applications/B.app")
            ),
            displayName: "B",
            isRunning: true,
            isMenuBarOnly: true
        )
        let third = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.c",
                appURL: URL(fileURLWithPath: "/Applications/C.app")
            ),
            displayName: "C",
            isRunning: true,
            isMenuBarOnly: true
        )
        let round1 = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [],
            menuBarCandidates: [second, first],
            snapshotVersion: 1
        )
        #expect(round1.menuBarOnly.map(\.identity.bundleIdentifier) == ["com.menu.a", "com.menu.b"])
        let round2 = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [],
            menuBarCandidates: [third, first, second],
            previousMenuBarOrder: round1.menuBarOnly.map(\.identity),
            snapshotVersion: 2
        )
        #expect(round2.menuBarOnly.map(\.identity.bundleIdentifier) == [
            "com.menu.a", "com.menu.b", "com.menu.c",
        ])
    }

    @Test("menuBarOnlyNotInAllEntries")
    func menuBarOnlyNotInAllEntries() {
        let menu = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.x",
                appURL: URL(fileURLWithPath: "/Applications/X.app")
            ),
            displayName: "X",
            isRunning: true,
            isMenuBarOnly: true
        )
        let snapshot = DockCatalogPolicy.merge(
            pinnedFromDock: [],
            runningCandidates: [],
            menuBarCandidates: [menu],
            snapshotVersion: 1
        )
        #expect(snapshot.menuBarOnly.count == 1)
        #expect(snapshot.allEntries.isEmpty || snapshot.allEntries.allSatisfy { !$0.isMenuBarOnly })
        #expect(!snapshot.allEntries.contains(where: { $0.identity.bundleIdentifier == "com.menu.x" }))
    }
}
