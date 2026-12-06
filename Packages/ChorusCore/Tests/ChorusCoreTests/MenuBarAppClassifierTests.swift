import Foundation
import Testing
@testable import ChorusCore

@Suite("MenuBarAppClassifier")
struct MenuBarAppClassifierTests {
    private func candidate(
        _ bundleID: String,
        _ kind: MenuBarTidyActivationKind = .accessory,
        name: String,
        path: String? = nil,
        enclosing: EnclosingApp? = nil
    ) -> MenuBarAppCandidate {
        MenuBarAppCandidate(
            bundleID: bundleID, kind: kind, bundlePath: path,
            displayName: name, enclosingApp: enclosing
        )
    }

    private func poolDict(_ pool: [MenuBarAppCandidate]) -> [String: MenuBarAppCandidate] {
        Dictionary(uniqueKeysWithValues: pool.map { ($0.bundleID, $0) })
    }

    private func listed(
        _ verdicts: [String: MenuBarAppVerdict], _ id: String
    ) -> (zone: MenuBarTidyZone, members: Set<String>)? {
        if case .listed(let zone, let members) = verdicts[id] { return (zone, members) }
        return nil
    }

    // MARK: - H5 name rule (§8.1 table)

    @Test func helperOrAgentNameTable() {
        let yes = [
            "Helper", "Agent", "helper", "AGENT", "  Helper  ", "Helper (GPU)",
            "Box Helper", "Orca Helper (GPU)", "Foo agent",
            "AllMyBatteriesMacHelper", "SMCHelper", "Mac2Agent",
        ]
        for name in yes {
            #expect(MenuBarAppClassifier.nameEndsWithHelperOrAgent(name), "\(name) should match")
        }
        let no = ["Useragent", "Agent Smith", "Helpful Tools", "HelperTool", "Chelper", "Box", ""]
        for name in no {
            #expect(!MenuBarAppClassifier.nameEndsWithHelperOrAgent(name), "\(name) should not match")
        }
    }

    @Test func helperNameHasNoExemptions() {
        // regular Foo Helper: not listed.
        let regular = candidate(
            "com.example.foohelper", .regular, name: "Foo Helper", path: "/Applications/Foo Helper.app")
        var verdicts = MenuBarAppClassifier.classify(
            pool: [regular], evidence: MenuBarEvidence(iconIDs: ["com.example.foohelper"], hiddenIDs: []))
        #expect(listed(verdicts, "com.example.foohelper") == nil)

        // accessory with an icon but no parent: not listed.
        let standalone = candidate(
            "com.example.standalonehelper", .accessory, name: "Standalone Helper",
            path: "/Applications/Standalone Helper.app")
        verdicts = MenuBarAppClassifier.classify(
            pool: [standalone], evidence: MenuBarEvidence(iconIDs: ["com.example.standalonehelper"], hiddenIDs: []))
        #expect(listed(verdicts, "com.example.standalonehelper") == nil)

        // accessory FooHelper with an icon and a parent: no own row, but
        // the parent row is listed through the child's evidence.
        let parent = candidate("com.example.foo", .regular, name: "Foo", path: "/Applications/Foo.app")
        let child = candidate(
            "com.example.foo.helper", .accessory, name: "FooHelper", path: "/Applications/FooHelper.app")
        verdicts = MenuBarAppClassifier.classify(
            pool: [parent, child],
            evidence: MenuBarEvidence(iconIDs: ["com.example.foo.helper"], hiddenIDs: []))
        #expect(listed(verdicts, "com.example.foo.helper") == nil)
        #expect(listed(verdicts, "com.example.foo")?.zone == .regular)
        #expect(listed(verdicts, "com.example.foo")?.members == ["com.example.foo", "com.example.foo.helper"])
    }

    // MARK: - H1–H3 (each still excluded with icon evidence)

    @Test func structuralRulesExcludeEvenWithIcon() {
        let cases: [(MenuBarAppCandidate, ExclusionReason)] = [
            (candidate("com.example.prohibited", .prohibited, name: "Prohibited", path: "/Applications/Prohibited.app"), .prohibited),
            (candidate("com.example.ext", .unknown, name: "Ext", path: "/Applications/Foo.app/Contents/PlugIns/Ext.appex"), .appExtensionOrService),
            (candidate("com.example.xpc", .accessory, name: "Xpc", path: "/Applications/Foo.app/Contents/XPCServices/Xpc.xpc"), .appExtensionOrService),
            (candidate("com.example.insvc", .accessory, name: "InSvc", path: "/Applications/Foo.app/Contents/XPCServices/InSvc.app"), .appExtensionOrService),
            (candidate("com.example.nested", .accessory, name: "Nested", path: "/Applications/Foo.app/Contents/Resources/Nested.app"), .nestedOrBackgroundInstall),
            (candidate("com.example.login", .accessory, name: "Login", path: "/Applications/Foo.app/Contents/Library/LoginItems/Login.app"), .nestedOrBackgroundInstall),
            (candidate("com.example.cache", .accessory, name: "Cache", path: "/Users/u/Library/Caches/com.example/Cache.app"), .nestedOrBackgroundInstall),
        ]
        for (item, reason) in cases {
            let pool = poolDict([item])
            #expect(
                MenuBarAppClassifier.structuralExclusion(item, pool: pool) == reason,
                "\(item.bundleID) should be \(reason)")
            let verdicts = MenuBarAppClassifier.classify(
                pool: [item], evidence: MenuBarEvidence(iconIDs: [item.bundleID], hiddenIDs: []))
            #expect(listed(verdicts, item.bundleID) == nil, "\(item.bundleID) must not be listed")
        }
    }

    // MARK: - H4

    @Test func bundleIDChildRules() {
        let parent = candidate(
            "com.lagagggggg.MyBatteries", .regular, name: "AllMyBatteries",
            path: "/Applications/AllMyBatteries.app")
        let child = candidate(
            "com.lagagggggg.MyBatteries.MacHelper", .accessory, name: "AllMyBatteriesMacHelper",
            path: "/Applications/AllMyBatteriesHelper.app")
        #expect(
            MenuBarAppClassifier.structuralExclusion(child, pool: poolDict([parent, child]))
                == .bundleIDChild)
        // Parent not in pool: H4 does not apply (H5 still catches the name).
        #expect(
            MenuBarAppClassifier.structuralExclusion(child, pool: poolDict([child]))
                == .helperOrAgentName)
        // Parent itself excluded (helper name): H4 does not apply.
        let badParent = candidate(
            "com.example.foo", .accessory, name: "Foo Helper", path: "/Applications/Foo Helper.app")
        let sub = candidate(
            "com.example.foo.bar", .accessory, name: "Bar", path: "/Applications/Bar.app")
        #expect(
            MenuBarAppClassifier.structuralExclusion(sub, pool: poolDict([badParent, sub])) == nil)
        #expect(MenuBarAppClassifier.structuralExclusion(sub, pool: poolDict([sub])) == nil)
        // Regular child sharing a prefix is an independent app.
        let chrome = candidate(
            "com.google.Chrome", .regular, name: "Google Chrome", path: "/Applications/Google Chrome.app")
        let canary = candidate(
            "com.google.Chrome.canary", .regular, name: "Google Chrome Canary",
            path: "/Applications/Google Chrome Canary.app")
        #expect(
            MenuBarAppClassifier.structuralExclusion(canary, pool: poolDict([chrome, canary])) == nil)
        // Longest parent wins.
        let mid = candidate("com.example.foo", .regular, name: "Foo", path: "/Applications/Foo.app")
        let top = candidate("com.example", .regular, name: "Example", path: "/Applications/Example.app")
        let leaf = candidate(
            "com.example.foo.bar", .accessory, name: "Bar", path: "/Applications/Bar.app")
        let verdicts = MenuBarAppClassifier.classify(
            pool: [top, mid, leaf], evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: []))
        if case .excluded(_, let parentID) = verdicts["com.example.foo.bar"] {
            #expect(parentID == "com.example.foo")
        } else {
            Issue.record("leaf should be excluded with the longest parent")
        }
    }

    // MARK: - P1

    @Test func pathParentRules() {
        // Outermost .app wins (supplied via enclosingApp).
        let outer = EnclosingApp(
            bundleID: "com.example.outer", kind: .regular,
            bundlePath: "/Applications/Outer.app", displayName: "Outer")
        let deep = candidate(
            "com.example.deep", .accessory, name: "Deep",
            path: "/Applications/Outer.app/Contents/Resources/Inner.app/Contents/Helpers/Deep.app",
            enclosing: outer)
        var verdicts = MenuBarAppClassifier.classify(
            pool: [deep], evidence: MenuBarEvidence(iconIDs: ["com.example.deep"], hiddenIDs: []))
        if case .excluded(_, let parentID) = verdicts["com.example.deep"] {
            #expect(parentID == "com.example.outer")
        } else {
            Issue.record("deep child should be excluded to its path parent")
        }
        // Parent not in the pool is synthesized and listed from child evidence.
        #expect(listed(verdicts, "com.example.outer")?.zone == .regular)
        #expect(listed(verdicts, "com.example.outer")?.members == ["com.example.outer", "com.example.deep"])

        // Parent under /Library/Caches/: no assignment, no synthesized row.
        let cacheParent = EnclosingApp(
            bundleID: "com.example.cacheparent", kind: .regular,
            bundlePath: "/Users/u/Library/Caches/com.example/Parent.app", displayName: "Parent")
        let cacheChild = candidate(
            "com.example.cachechild", .accessory, name: "CacheChild",
            path: "/Users/u/Library/Caches/com.example/Parent.app/Contents/Helpers/CacheChild.app",
            enclosing: cacheParent)
        verdicts = MenuBarAppClassifier.classify(
            pool: [cacheChild],
            evidence: MenuBarEvidence(iconIDs: ["com.example.cachechild"], hiddenIDs: []))
        if case .excluded(_, let parentID) = verdicts["com.example.cachechild"] {
            #expect(parentID == nil)
        } else {
            Issue.record("cache child should be excluded without a parent")
        }
        #expect(verdicts["com.example.cacheparent"] == nil)
    }

    // MARK: - Step 2 evidence

    @Test func evidenceGate() {
        let unknown = candidate(
            "com.microsoft.Outlook.CalendarWidget", .unknown, name: "CalendarWidget", path: nil)
        var verdicts = MenuBarAppClassifier.classify(
            pool: [unknown], evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: []))
        #expect(listed(verdicts, unknown.bundleID) == nil)
        verdicts = MenuBarAppClassifier.classify(
            pool: [unknown], evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: [unknown.bundleID]))
        #expect(listed(verdicts, unknown.bundleID)?.zone == .menuBarOnly)

        // Icon record empty, hidden list non-empty: only hidden rows list.
        let hiddenApp = candidate("com.example.hidden", .accessory, name: "Hidden", path: "/Applications/Hidden.app")
        let plainApp = candidate("com.example.plain", .accessory, name: "Plain", path: "/Applications/Plain.app")
        verdicts = MenuBarAppClassifier.classify(
            pool: [hiddenApp, plainApp],
            evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: ["com.example.hidden"]))
        #expect(listed(verdicts, "com.example.hidden") != nil)
        #expect(listed(verdicts, "com.example.plain") == nil)

        // Both empty: nothing lists.
        verdicts = MenuBarAppClassifier.classify(
            pool: [hiddenApp, plainApp], evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: []))
        #expect(listed(verdicts, "com.example.hidden") == nil)
        #expect(listed(verdicts, "com.example.plain") == nil)
    }

    @Test func classifyDoesNotMutateEvidence() {
        let evidence = MenuBarEvidence(
            iconIDs: ["com.example.a"], hiddenIDs: ["com.example.b", "com.example.gone"])
        let app = candidate("com.example.a", .accessory, name: "A", path: "/Applications/A.app")
        _ = MenuBarAppClassifier.classify(pool: [app], evidence: evidence)
        #expect(evidence.hiddenIDs == ["com.example.b", "com.example.gone"])
        #expect(evidence.iconIDs == ["com.example.a"])
    }

    // MARK: - M5 fixture (probe-candidates-m5-2026-12-03.tsv)

    private func m5Candidate(
        _ bundleID: String, _ kind: MenuBarTidyActivationKind, _ name: String, _ path: String?
    ) -> MenuBarAppCandidate {
        candidate(bundleID, kind, name: name, path: path)
    }

    private func m5Pool() -> [MenuBarAppCandidate] {
        let raw: [MenuBarAppCandidate] = [
            m5Candidate("86Z3GCJ4MF.com.noodlesoft.HazelHelper", .accessory, "Hazel Helper", "/Applications/Hazel.app/Contents/Library/LoginItems/86Z3GCJ4MF.com.noodlesoft.HazelHelper.app"),
            m5Candidate("co.anysphere.grok-bot-computer-use", .accessory, "Grok Bot Computer Use", "/Users/wuxianyou/.grokbot/computer-use/Grok Bot Computer Use.app"),
            m5Candidate("com.adguard.mac.adguard", .accessory, "AdGuard", "/Applications/Adguard.app"),
            m5Candidate("com.anysphere.sand", .regular, "Grok Bot", "/Applications/Grok Bot.app"),
            m5Candidate("com.anysphere.sand.electron-helper", .accessory, "Grok Bot Helper", "/Applications/Grok Bot.app/Contents/Frameworks/Grok Bot Helper.app"),
            m5Candidate("com.apphousekitchen.aldente-pro", .accessory, "AlDente", "/Applications/AlDente.app"),
            m5Candidate("com.box.desktop", .accessory, "Box", "/Applications/Box.app"),
            m5Candidate("com.box.desktop.helper", .accessory, "Box Helper", "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app"),
            m5Candidate("com.box.desktop.ui", .accessory, "Box UI", "/Applications/Box.app/Contents/Resources/Box UI.app"),
            m5Candidate("com.daisydiskapp.DaisyDiskStandAlone", .regular, "DaisyDisk", "/Applications/DaisyDisk.app"),
            m5Candidate("com.google.Chrome", .regular, "Google Chrome", "/Applications/Google Chrome.app"),
            m5Candidate("com.google.Chrome.helper", .accessory, "Google Chrome Helper (Aperitif)", "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/158.0.8127.89/Helpers/Google Chrome Helper (Aperitif).app"),
            m5Candidate("com.google.drivefs", .accessory, "Google Drive", "/Applications/Google Drive.app"),
            m5Candidate("com.google.drivefs.finderhelper.findersync", .prohibited, "Google Drive", "/Applications/Google Drive.app/Contents/Applications/FinderHelper.app/Contents/PlugIns/FinderSyncExtension.appex"),
            m5Candidate("com.hermes.Chorus.debug", .accessory, "Chorus", "/Users/wuxianyou/Library/Caches/DevBuild/Chorus_cpu167_20261202/DerivedData/Build/Products/Debug/Chorus.app"),
            m5Candidate("com.lagagggggg.MyBatteries", .regular, "AllMyBatteries", "/Applications/AllMyBatteries.app"),
            m5Candidate("com.lagagggggg.MyBatteries.AllMyBatteriesWidgets", .prohibited, "AllMyBatteriesWidgets", "/Applications/AllMyBatteries.app/Contents/PlugIns/AllMyBatteriesWidgetsExtension.appex"),
            m5Candidate("com.lagagggggg.MyBatteries.MacHelper", .accessory, "AllMyBatteriesMacHelper", "/Applications/AllMyBatteriesHelper.app"),
            m5Candidate("com.lagagggggg.MyBatteries.MacStatusBar", .accessory, "AllMyBatteriesStatusBar", "/Applications/AllMyBatteries.app/Contents/Library/LoginItems/AllMyBatteriesStatusBar.app"),
            m5Candidate("com.microsoft.Outlook.CalendarWidget", .unknown, "CalendarWidget", nil),
            m5Candidate("com.microsoft.Word", .regular, "Microsoft Word", "/Applications/Microsoft Word.app"),
            m5Candidate("com.microsoft.autoupdate.fba", .accessory, "Microsoft Update Assistant", "/Library/Application Support/Microsoft/MAU2.0/Microsoft AutoUpdate.app/Contents/MacOS/Microsoft Update Assistant.app"),
            m5Candidate("com.microsoft.teams2", .regular, "Microsoft Teams", "/Applications/Microsoft Teams.app"),
            m5Candidate("com.microsoft.teams2.helper", .accessory, "Microsoft Teams WebView", "/Applications/Microsoft Teams.app/Contents/Helpers/Microsoft Teams WebView.app"),
            m5Candidate("com.microsoft.teams2.modulehost", .prohibited, "Microsoft Teams ModuleHost", "/Applications/Microsoft Teams.app/Contents/Helpers/Microsoft Teams ModuleHost.app"),
            m5Candidate("com.microsoft.teams2.notificationcenter", .accessory, "Microsoft Teams (Notification Center)", "/Applications/Microsoft Teams.app/Contents/XPCServices/com.microsoft.teams2.notificationcenter.xpc"),
            m5Candidate("com.noodlesoft.HazelFinderSyncExtension", .prohibited, "HazelFinderSyncExtension", "/Applications/Hazel.app/Contents/PlugIns/HazelFinderSyncExtension.appex"),
            m5Candidate("com.noodlesoft.HazelNotifier.HazelNotifier", .accessory, "Hazel Notifier", "/Applications/Hazel.app/Contents/Helpers/Hazel Notifier.app"),
            m5Candidate("com.stablyai.orca", .regular, "Orca", "/Applications/Orca.app"),
            m5Candidate("com.stablyai.orca.computer-use", .accessory, "Orca Computer Use", "/Applications/Orca.app/Contents/Resources/Orca Computer Use.app"),
            m5Candidate("com.steipete.codexbar", .accessory, "CodexBar", "/Applications/CodexBar.app"),
            m5Candidate("com.torusknot.SourceTreeNotMAS", .regular, "Sourcetree", "/Applications/Sourcetree.app"),
            m5Candidate("com.vivaldi.Vivaldi", .regular, "Vivaldi", "/Applications/Vivaldi.app"),
            m5Candidate("com.vivaldi.Vivaldi.helper", .accessory, "Vivaldi Helper", "/Applications/Vivaldi.app/Contents/Frameworks/Vivaldi Framework.framework/Versions/8.3.4191.47/Helpers/Vivaldi Helper.app"),
            m5Candidate("com.webcatalog.switchbar", .accessory, "Switchbar", "/Applications/Switchbar.app"),
            m5Candidate("io.tailscale.ipn.macsys", .accessory, "Tailscale", "/Applications/Tailscale.app"),
            m5Candidate("me.saffer.sill.mac", .accessory, "Sill", "/Applications/Sill.app"),
            m5Candidate("org.sparkle-project.Sparkle.Updater", .accessory, "Updater", "/Applications/Vivaldi.app/Contents/Frameworks/Sparkle.framework/Updater.app"),
        ]
        // App layer equivalent: outermost .app enclosing each candidate.
        return raw.map { item in
            var copy = item
            copy.enclosingApp = Self.enclosing(for: item, in: raw)
            return copy
        }
    }

    private static func enclosing(
        for item: MenuBarAppCandidate, in pool: [MenuBarAppCandidate]
    ) -> EnclosingApp? {
        guard let path = item.bundlePath else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = components.firstIndex(where: { $0.hasSuffix(".app") }) else {
            return nil
        }
        let enclosingPath = "/" + components[...index].joined(separator: "/")
        var trimmed = path
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard enclosingPath != trimmed else { return nil }
        if let parent = pool.first(where: { $0.bundlePath == enclosingPath }) {
            return EnclosingApp(
                bundleID: parent.bundleID, kind: parent.kind,
                bundlePath: enclosingPath, displayName: parent.displayName)
        }
        switch enclosingPath {
        case "/Applications/Hazel.app":
            return EnclosingApp(
                bundleID: "com.noodlesoft.Hazel", kind: .regular,
                bundlePath: enclosingPath, displayName: "Hazel")
        case "/Library/Application Support/Microsoft/MAU2.0/Microsoft AutoUpdate.app":
            return EnclosingApp(
                bundleID: "com.microsoft.autoupdate", kind: .regular,
                bundlePath: enclosingPath, displayName: "Microsoft AutoUpdate")
        default:
            return nil
        }
    }

    private var m5Evidence: MenuBarEvidence {
        MenuBarEvidence(
            iconIDs: [
                "86Z3GCJ4MF.com.noodlesoft.HazelHelper", "com.adguard.mac.adguard",
                "com.anysphere.sand", "com.apphousekitchen.aldente-pro",
                "com.box.desktop.ui", "com.google.drivefs",
                "com.lagagggggg.MyBatteries.MacStatusBar", "com.microsoft.teams2",
                "com.stablyai.orca", "com.steipete.codexbar",
                "com.webcatalog.switchbar", "io.tailscale.ipn.macsys", "me.saffer.sill.mac",
            ],
            hiddenIDs: [
                "com.adguard.mac.adguard", "com.anysphere.sand", "com.box.desktop",
                "com.box.desktop.ui", "com.google.drivefs", "com.microsoft.teams2",
                "com.microsoft.teams2.helper", "com.microsoft.teams2.notificationcenter",
                "com.stablyai.orca", "com.torusknot.SourceTreeNotMAS",
                "com.webcatalog.switchbar", "io.tailscale.ipn.macsys", "me.saffer.sill.mac",
            ]
        )
    }

    @Test func m5FixtureMatchesMoveTable() {
        let verdicts = MenuBarAppClassifier.classify(pool: m5Pool(), evidence: m5Evidence)
        var regular: Set<String> = []
        var menuBarOnly: Set<String> = []
        for (id, verdict) in verdicts {
            if case .listed(let zone, _) = verdict {
                if zone == .regular { regular.insert(id) } else { menuBarOnly.insert(id) }
            }
        }
        #expect(regular == [
            "com.lagagggggg.MyBatteries", "com.anysphere.sand", "com.noodlesoft.Hazel",
            "com.microsoft.teams2", "com.stablyai.orca", "com.torusknot.SourceTreeNotMAS",
        ])
        #expect(menuBarOnly == [
            "com.adguard.mac.adguard", "com.apphousekitchen.aldente-pro", "com.box.desktop",
            "com.steipete.codexbar", "com.google.drivefs", "me.saffer.sill.mac",
            "com.webcatalog.switchbar", "io.tailscale.ipn.macsys",
        ])
        // Members a hide toggle must write for the parent rows.
        #expect(listed(verdicts, "com.lagagggggg.MyBatteries")?.members == [
            "com.lagagggggg.MyBatteries", "com.lagagggggg.MyBatteries.MacStatusBar",
            "com.lagagggggg.MyBatteries.AllMyBatteriesWidgets",
            "com.lagagggggg.MyBatteries.MacHelper",
        ])
        #expect(listed(verdicts, "com.noodlesoft.Hazel")?.members == [
            "com.noodlesoft.Hazel", "86Z3GCJ4MF.com.noodlesoft.HazelHelper",
            "com.noodlesoft.HazelNotifier.HazelNotifier",
            "com.noodlesoft.HazelFinderSyncExtension",
        ])
        #expect(listed(verdicts, "com.box.desktop")?.members == [
            "com.box.desktop", "com.box.desktop.ui", "com.box.desktop.helper",
        ])
        #expect(listed(verdicts, "com.microsoft.teams2")?.members == [
            "com.microsoft.teams2", "com.microsoft.teams2.helper",
            "com.microsoft.teams2.modulehost", "com.microsoft.teams2.notificationcenter",
        ])
        // Gone entirely.
        for gone in [
            "com.lagagggggg.MyBatteries.MacHelper", "com.microsoft.Outlook.CalendarWidget",
            "co.anysphere.grok-bot-computer-use", "com.hermes.Chorus.debug",
        ] {
            #expect(listed(verdicts, gone) == nil, "\(gone) must not be listed")
        }
        if case .excluded(_, let parentID) = verdicts["com.lagagggggg.MyBatteries.MacHelper"] {
            #expect(parentID == "com.lagagggggg.MyBatteries")
        } else {
            Issue.record("MacHelper should be excluded to AllMyBatteries")
        }
    }

    @Test func m5WithEmptyIconRecordKeepsOnlyHiddenRows() {
        var evidence = m5Evidence
        evidence.iconIDs = []
        let verdicts = MenuBarAppClassifier.classify(pool: m5Pool(), evidence: evidence)
        // Rows surviving on hidden-list membership alone, including members:
        // Teams survives via its own hidden ID; Box via itself + UI member.
        #expect(listed(verdicts, "com.microsoft.teams2") != nil)
        #expect(listed(verdicts, "com.box.desktop") != nil)
        #expect(listed(verdicts, "com.torusknot.SourceTreeNotMAS") != nil)
        // Icon-only rows disappear when the icon record is empty.
        #expect(listed(verdicts, "com.apphousekitchen.aldente-pro") == nil)
        #expect(listed(verdicts, "com.steipete.codexbar") == nil)
        #expect(listed(verdicts, "com.noodlesoft.Hazel") == nil)
        #expect(listed(verdicts, "com.lagagggggg.MyBatteries") == nil)
    }

    @Test func boxFamilyListedFromUIChildEvidence() {
        let pool = m5Pool().filter {
            $0.bundleID.hasPrefix("com.box.desktop")
        }
        let verdicts = MenuBarAppClassifier.classify(
            pool: pool,
            evidence: MenuBarEvidence(iconIDs: ["com.box.desktop.ui"], hiddenIDs: [])
        )
        #expect(listed(verdicts, "com.box.desktop")?.zone == .menuBarOnly)
        #expect(listed(verdicts, "com.box.desktop")?.members == [
            "com.box.desktop", "com.box.desktop.ui", "com.box.desktop.helper",
        ])
    }

    @Test func boxFamilyListedFromSeededRootEvidence() {
        let pool = m5Pool().filter {
            $0.bundleID.hasPrefix("com.box.desktop")
        }
        let verdicts = MenuBarAppClassifier.classify(
            pool: pool,
            evidence: MenuBarEvidence(iconIDs: ["com.box.desktop"], hiddenIDs: [])
        )
        #expect(listed(verdicts, "com.box.desktop")?.zone == .menuBarOnly)
        #expect(listed(verdicts, "com.box.desktop")?.members == [
            "com.box.desktop", "com.box.desktop.ui", "com.box.desktop.helper",
        ])
    }

    @Test func boxFamilyDisappearsWithoutEvidence() {
        let pool = m5Pool().filter {
            $0.bundleID.hasPrefix("com.box.desktop")
        }
        let verdicts = MenuBarAppClassifier.classify(
            pool: pool,
            evidence: MenuBarEvidence(iconIDs: [], hiddenIDs: [])
        )
        #expect(listed(verdicts, "com.box.desktop") == nil)
    }

    @Test func googleDriveListedWithOwnEvidence() {
        let pool = m5Pool().filter {
            $0.bundleID.hasPrefix("com.google.drivefs")
        }
        let verdicts = MenuBarAppClassifier.classify(
            pool: pool,
            evidence: MenuBarEvidence(iconIDs: ["com.google.drivefs"], hiddenIDs: [])
        )
        #expect(listed(verdicts, "com.google.drivefs")?.zone == .menuBarOnly)
    }
}
