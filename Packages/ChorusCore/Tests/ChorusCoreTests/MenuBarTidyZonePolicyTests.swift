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
}
