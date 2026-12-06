import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarTidyZonePolicy")
struct MenuBarTidyZonePolicyTests {
    private func zone(
        kind: MenuBarTidyActivationKind,
        path: String?,
        name: String,
        icon: Bool = false,
        hidden: Bool = false
    ) -> MenuBarTidyZone? {
        MenuBarTidyZonePolicy.zone(
            kind: kind, bundlePath: path, displayName: name,
            hasMenuBarIcon: icon, isHidden: hidden
        )
    }

    @Test func zoneHiddenRegularWithoutIconStaysInRegular() {
        for name in ["Google Chrome", "Grok Bot", "Orca", "Vivaldi"] {
            #expect(zone(kind: .regular, path: "/Applications/\(name).app", name: name, icon: false, hidden: true) == .regular)
        }
    }

    @Test func zoneUnhiddenRegularWithoutIconIsOmitted() {
        for name in ["Google Chrome", "Grok Bot", "Orca", "Vivaldi"] {
            #expect(zone(kind: .regular, path: "/Applications/\(name).app", name: name, icon: false, hidden: false) == nil)
        }
    }

    @Test func regularWithIconIsRegularAndWithoutIsOmitted() {
        #expect(zone(kind: .regular, path: "/Applications/LINE.app", name: "LINE", icon: true) == .regular)
        #expect(zone(kind: .regular, path: "/Applications/LINE.app", name: "LINE") == nil)
        #expect(zone(kind: .regular, path: "/Applications/Telegram.app", name: "Telegram", icon: true) == .regular)
        #expect(zone(kind: .regular, path: "/Applications/Telegram.app", name: "Telegram") == nil)
    }

    @Test func accessoryWithEvidenceIsMenuBarOnly() {
        #expect(zone(kind: .accessory, path: "/Applications/pCloud Drive.app", name: "pCloud Drive", icon: true) == .menuBarOnly)
        #expect(zone(kind: .accessory, path: "/Applications/Tailscale.app", name: "Tailscale", hidden: true) == .menuBarOnly)
        #expect(zone(kind: .accessory, path: "/Applications/Google Drive.app", name: "Google Drive", icon: true) == .menuBarOnly)
        #expect(zone(kind: .accessory, path: "/Applications/Sill.app", name: "Sill") == nil)
    }

    @Test func unknownWithoutEvidenceIsOmitted() {
        #expect(zone(kind: .unknown, path: "/Applications/Some.app", name: "Some") == nil)
        #expect(zone(kind: .unknown, path: "/Applications/Some.app", name: "Some", hidden: true) == .menuBarOnly)
        #expect(zone(kind: .unknown, path: nil, name: "Some") == nil)
    }

    @Test func helpersAreNotListedIndividually() {
        // Even with icon evidence, structurally excluded apps get no row.
        #expect(zone(kind: .regular, path: "/Applications/Hazel.app/Contents/Helpers/Hazel Notifier.app", name: "Hazel Notifier", icon: true) == nil)
        #expect(zone(kind: .regular, path: "/Applications/LINE.app/Contents/Frameworks/LineCall.app", name: "LineCall", icon: true) == nil)
        #expect(zone(kind: .regular, path: "/Users/u/Library/Caches/com.example/Updater.app", name: "Updater", icon: true) == nil)
        #expect(zone(kind: .regular, path: "/Applications/Orca.app/Contents/Resources/Orca Computer Use.app", name: "Orca Computer Use", icon: true) == nil)
        #expect(zone(kind: .accessory, path: "/Applications/Hazel.app/Contents/Library/LoginItems/Hazel Helper.app", name: "Hazel Helper", icon: true) == nil)
        #expect(zone(kind: .prohibited, path: "/Applications/Keka.app/Contents/PlugIns/KekaFinderIntegration.appex", name: "KekaFinderIntegration", icon: true) == nil)
    }

    @Test func notRunningAppexIsHelper() {
        let path = "/Applications/Keka.app/Contents/PlugIns/KekaFinderIntegration.appex"
        #expect(MenuBarTidyZonePolicy.isHelper(kind: .unknown, bundlePath: path, displayName: "KekaFinderIntegration"))
        #expect(zone(kind: .unknown, path: path, name: "KekaFinderIntegration", icon: true) == nil)
        #expect(MenuBarTidyZonePolicy.isHelper(kind: .unknown, bundlePath: "/Applications/AdGuard.app/Contents/PlugIns/AdGuard Assistant.appex", displayName: "AdGuard Assistant"))
        #expect(MenuBarTidyZonePolicy.isHelper(kind: .unknown, bundlePath: "/Applications/pCloud Drive.app/Contents/PlugIns/pCloudFinderExt.appex", displayName: "pCloudFinderExt"))
    }

    @Test func plugInsPathIsHelper() {
        #expect(MenuBarTidyZonePolicy.isHelper(kind: .unknown, bundlePath: "/Applications/Foo.app/Contents/PlugIns/Foo.bundle", displayName: "Foo"))
    }

    @Test func appexWithTrailingSlashIsHelper() {
        #expect(MenuBarTidyZonePolicy.isHelper(kind: .unknown, bundlePath: "/Applications/Foo.app/Contents/PlugIns/X.appex/", displayName: "X"))
    }

    @Test func plistFlagAcceptsBoolAndString() {
        #expect(MenuBarTidyZonePolicy.plistFlag(true))
        #expect(MenuBarTidyZonePolicy.plistFlag(NSNumber(1)))
        #expect(MenuBarTidyZonePolicy.plistFlag("1"))
        #expect(MenuBarTidyZonePolicy.plistFlag("true"))
        #expect(MenuBarTidyZonePolicy.plistFlag(" YES "))
        #expect(!MenuBarTidyZonePolicy.plistFlag(false))
        #expect(!MenuBarTidyZonePolicy.plistFlag(NSNumber(0)))
        #expect(!MenuBarTidyZonePolicy.plistFlag("0"))
        #expect(!MenuBarTidyZonePolicy.plistFlag("no"))
        #expect(!MenuBarTidyZonePolicy.plistFlag("2.5"))
        #expect(!MenuBarTidyZonePolicy.plistFlag(nil))
    }

    @Test func updatedIconSetAddsFound() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: [], found: ["com.example.a"], folded: [], evaluated: ["com.example.a"], hidden: [])
        #expect(result == ["com.example.a"])
    }

    @Test func updatedIconSetRemovesEvaluatedNotFound() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.a"], found: [], folded: [], evaluated: ["com.example.a"], hidden: [])
        #expect(result.isEmpty)
    }

    @Test func updatedIconSetKeepsHidden() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.a"], found: [], folded: [], evaluated: ["com.example.a"], hidden: ["com.example.a"])
        #expect(result == ["com.example.a"])
    }

    @Test func updatedIconSetKeepsNotEvaluated() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.a"], found: [], folded: [], evaluated: ["com.example.b"], hidden: [])
        #expect(result == ["com.example.a"])
    }

    @Test func nilFoldedOnlyAdds() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["LINE"], found: ["Telegram"], folded: nil, evaluated: ["LINE", "Telegram"], hidden: [])
        #expect(result == ["LINE", "Telegram"])
    }

    @Test func partialScanLeavesOtherRunningAppsUntouched() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["LINE", "Telegram"], found: [], folded: [], evaluated: ["Vivaldi"], hidden: [])
        #expect(result == ["LINE", "Telegram"])
    }

    @Test func partialScanRemovesOnlyTheEvaluatedApp() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["LINE", "Vivaldi"], found: [], folded: [], evaluated: ["Vivaldi"], hidden: [])
        #expect(result == ["LINE"])
    }

    @Test func partialScanAddsLaunchedApp() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["LINE"], found: ["Telegram"], folded: [], evaluated: ["Telegram"], hidden: [])
        #expect(result == ["LINE", "Telegram"])
    }

    @Test func foldedCountsAsIcon() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: [], found: [], folded: ["com.example.a"], evaluated: ["com.example.a"], hidden: [])
        #expect(result == ["com.example.a"])
    }

    @Test func keepIfMissingKeepsMenuBarOnlyApp() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.menu"],
            found: [],
            folded: [],
            evaluated: ["com.example.menu"],
            hidden: [],
            keepIfMissing: ["com.example.menu"]
        )
        #expect(result == ["com.example.menu"])
    }

    @Test func keepIfMissingDoesNotProtectRegularApp() {
        // keepIfMissing is empty for regular apps — they still drop.
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.regular"],
            found: [],
            folded: [],
            evaluated: ["com.example.regular"],
            hidden: [],
            keepIfMissing: []
        )
        #expect(result.isEmpty)
    }

    @Test func keepIfMissingStillAddsFound() {
        let result = MenuBarTidyZonePolicy.updatedIconSet(
            previous: ["com.example.old"],
            found: ["com.example.new"],
            folded: [],
            evaluated: ["com.example.old", "com.example.new"],
            hidden: [],
            keepIfMissing: ["com.example.old"]
        )
        #expect(result == ["com.example.old", "com.example.new"])
    }

    @Test func iconSetAfterUnhideKeepsEvidence() {
        let result = MenuBarTidyZonePolicy.iconSetAfterUnhide(
            previous: ["com.example.a"],
            unhidden: ["com.example.b", "com.example.a"]
        )
        #expect(result == ["com.example.a", "com.example.b"])
    }

    @Test func seedsRunningAccessoryRootFromZeroEvidence() {
        let box = MenuBarAppCandidate(
            bundleID: "com.box.desktop", kind: .accessory,
            bundlePath: "/Applications/Box.app", displayName: "Box"
        )
        let boxUI = MenuBarAppCandidate(
            bundleID: "com.box.desktop.ui", kind: .accessory,
            bundlePath: "/Applications/Box.app/Contents/Resources/Box UI.app",
            displayName: "Box UI",
            enclosingApp: EnclosingApp(
                bundleID: "com.box.desktop", kind: .accessory,
                bundlePath: "/Applications/Box.app", displayName: "Box"
            )
        )
        let boxHelper = MenuBarAppCandidate(
            bundleID: "com.box.desktop.helper", kind: .accessory,
            bundlePath: "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app",
            displayName: "Box Helper"
        )
        let drive = MenuBarAppCandidate(
            bundleID: "com.google.drivefs", kind: .accessory,
            bundlePath: "/Applications/Google Drive.app", displayName: "Google Drive"
        )
        let finderSync = MenuBarAppCandidate(
            bundleID: "com.google.drivefs.finderhelper.findersync", kind: .prohibited,
            bundlePath: "/Applications/Google Drive.app/Contents/Applications/FinderHelper.app/Contents/PlugIns/FinderSyncExtension.appex",
            displayName: "Google Drive"
        )
        let seeded = MenuBarTidyZonePolicy.seededAccessoryIDs(
            running: [box, boxUI, boxHelper, drive, finderSync],
            iconless: [],
            ownBundleID: "com.hermes.Chorus"
        )
        #expect(seeded == ["com.box.desktop", "com.google.drivefs"])
    }

    @Test func seedSkipsIconlessRegularHelperAndOwn() {
        let iconless = MenuBarAppCandidate(
            bundleID: "com.example.iconless", kind: .accessory,
            bundlePath: "/Applications/Iconless.app", displayName: "Iconless"
        )
        let regular = MenuBarAppCandidate(
            bundleID: "com.example.regular", kind: .regular,
            bundlePath: "/Applications/Regular.app", displayName: "Regular"
        )
        let helper = MenuBarAppCandidate(
            bundleID: "com.example.helper", kind: .accessory,
            bundlePath: "/Applications/Foo Helper.app", displayName: "Foo Helper"
        )
        let own = MenuBarAppCandidate(
            bundleID: "com.hermes.Chorus", kind: .accessory,
            bundlePath: "/Applications/Chorus.app", displayName: "Chorus"
        )
        let apple = MenuBarAppCandidate(
            bundleID: "com.apple.controlcenter", kind: .accessory,
            bundlePath: "/System/Library/CoreServices/ControlCenter.app", displayName: "Control Center"
        )
        let ok = MenuBarAppCandidate(
            bundleID: "com.example.ok", kind: .accessory,
            bundlePath: "/Applications/OK.app", displayName: "OK"
        )
        let seeded = MenuBarTidyZonePolicy.seededAccessoryIDs(
            running: [iconless, regular, helper, own, apple, ok],
            iconless: ["com.example.iconless"],
            ownBundleID: "com.hermes.Chorus"
        )
        #expect(seeded == ["com.example.ok"])
    }

    @Test func seedSkipsNonApplicationsPath() {
        let grok = MenuBarAppCandidate(
            bundleID: "com.example.grokbot", kind: .accessory,
            bundlePath: "/Users/u/.grokbot/Grok Bot Computer Use.app",
            displayName: "Grok Bot Computer Use"
        )
        let seeded = MenuBarTidyZonePolicy.seededAccessoryIDs(
            running: [grok],
            iconless: [],
            ownBundleID: "com.hermes.Chorus"
        )
        #expect(seeded.isEmpty)
    }

    @Test func demotesOnlyWhenAgentAnswered() {
        let seeded: Set<String> = ["com.box.desktop", "com.google.drivefs"]
        let evaluated = seeded
        #expect(
            MenuBarTidyZonePolicy.demotedAccessoryIDs(
                seeded: seeded, evaluated: evaluated, found: [], folded: nil, hidden: []
            ).isEmpty
        )
        let demoted = MenuBarTidyZonePolicy.demotedAccessoryIDs(
            seeded: seeded, evaluated: evaluated, found: [], folded: [], hidden: ["com.google.drivefs"]
        )
        #expect(demoted == ["com.box.desktop"])
    }
}
