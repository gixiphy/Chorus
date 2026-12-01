import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("Allowlist")
struct AllowlistTests {
    let own = "com.hermes.Chorus"

    @Test func alwaysIncludesOwnBundleID() {
        let result = Allowlist.compute(
            running: ["a", "b"],
            hidden: ["b", own],
            ownBundleID: own
        )
        #expect(result.contains(own))
        #expect(!result.contains("b"))
        #expect(result.contains("a"))
    }

    @Test func neverHidesAppleProcesses() {
        #expect(Allowlist.isAppleProcess("com.apple.MenuBarAgent"))
        #expect(!Allowlist.isAppleProcess("com.applepie.app"))
        let room = Allowlist.compute(
            running: ["a", "com.apple.controlcenter", "b"],
            known: ["c"],
            hidden: ["a", "b", "c"],
            roomFor: "target.app",
            ownBundleID: own
        )
        #expect(room == Set(["com.apple.controlcenter", "target.app", own]))
    }

    @Test func roomForKeepsOnlyAppleOwnAndTarget() {
        let room = Allowlist.compute(
            running: ["x", "y", "com.apple.finder"],
            known: ["z"],
            hidden: ["x"],
            roomFor: "hidden.app",
            ownBundleID: own
        )
        #expect(room == Set(["com.apple.finder", "hidden.app", own]))
    }

    @Test func knownOnlyGrowsViaCaller() {
        let first = Allowlist.compute(
            running: ["a"],
            known: ["a"],
            hidden: [],
            ownBundleID: own
        )
        let afterQuit = Allowlist.compute(
            running: [],
            known: ["a"],
            hidden: [],
            ownBundleID: own
        )
        #expect(first == afterQuit)
    }

    @Test func needsRestrictionFalseWhenNoHiddenRunning() {
        #expect(
            !Allowlist.needsRestriction(
                running: ["a"],
                hidden: ["b"],
                ownBundleID: own
            )
        )
        #expect(
            Allowlist.needsRestriction(
                running: ["a", "b"],
                hidden: ["b"],
                ownBundleID: own
            )
        )
        #expect(
            !Allowlist.needsRestriction(
                running: [own],
                hidden: [own],
                ownBundleID: own
            )
        )
    }
}
