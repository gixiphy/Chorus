import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarTidyExtrasAndSettingsUI", .serialized)
@MainActor
struct MenuBarTidyExtrasAndSettingsUITests {
    @Test func installerOrderDefaultAndWhenEnabled() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let dockHost = RecordingStatusHosting(label: "dock") { _ in }
        let tidyHost = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost,
            dockHosting: dockHost,
            menuBarTidyHosting: tidyHost
        )
        let suite = "test-mbt-extras-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let clockPreferences = MenuBarClockPreferences(defaults: defaults)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "extras-mbt-\(UUID().uuidString)", "--fake-taps"])
        )
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        #expect(installer.makeOrder == ["monitor", "clock"])

        state.settings.menuBarTidyEnabled = true
        state.settings.menuBarTidyStatusItemVisible = true
        installer.menuBarTidyController.attach(
            appState: state,
            settings: state.settings,
            controller: state.menuBarTidy,
            isPrimaryInstance: true
        )
        // Dedicated tidy status item removed; enabling the feature must not append it.
        #expect(!installer.makeOrder.contains("menuBarTidy"))
        #expect(installer.makeOrder == ["monitor", "clock"])
    }

    @Test func temporaryLiftDoesNotRecreateOtherStatusItems() {
        let monitorHost = RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = RecordingStatusHosting(label: "windowArrangement") { _ in }
        let dockHost = RecordingStatusHosting(label: "dock") { _ in }
        let tidyHost = RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let installer = MenuBarExtrasInstaller(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost,
            dockHosting: dockHost,
            menuBarTidyHosting: tidyHost
        )
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "lift-\(UUID().uuidString)", "--fake-taps"])
        )
        let suite = "test-mbt-lift-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        let clockPreferences = MenuBarClockPreferences(defaults: defaults)
        let store = SystemMonitorStore(preferences: preferences, sampler: FakeSystemMonitorSampler())
        installer.install(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            clockPreferences: clockPreferences,
            appState: state,
            settings: state.settings
        )
        let createdBefore = monitorHost.created + clockHost.created + windowHost.created + dockHost.created
        state.menuBarTidy.setTemporarilyRevealed(true)
        let createdAfter = monitorHost.created + clockHost.created + windowHost.created + dockHost.created
        #expect(createdAfter == createdBefore)
    }

    @Test func statusItemToggleRemovedFeatureStaysInDockSettings() throws {
        let source = try SourceText.load(repoRelative: "Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift")
        let active = SourceText.withoutComments(source)
        #expect(active.contains("啟用選單列整理"))
        #expect(active.contains("preferencesChanged()"))
        #expect(active.contains("暫時顯示全部圖示"))
        #expect(active.contains("恢復隱藏"))
        #expect(active.contains("menubar-tidy-temporary-reveal"))
        // Binding reads the prepared snapshot, not a fresh family walk on each get.
        #expect(active.contains("listSnapshot.isFamilyHidden"))
        #expect(active.contains("relatedByBundleID"))
        #expect(!active.contains("menubar-tidy-status-item-toggle"))
        #expect(!active.contains("在選單列顯示『選單列整理』圖示"))
        #expect(!active.contains("MenuBarTidyStatusItemToggle"))
        let dock = try SourceText.load(repoRelative: "Chorus/UI/DockSettingsView.swift")
        #expect(SourceText.withoutComments(dock).contains("MenuBarTidySettingsSection()"))
    }

    @Test func preparedRowsKeepFamilyHiddenSemantics() {
        let suite = "test-mbt-prepared-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        // P1 parent + nested child, H4 helper child, same-name family, pathless standalone.
        let members: [MenuBarTidyController.FamilyMember] = [
            .init(
                bundleID: "com.example.parent",
                displayName: "Parent",
                bundlePath: "/Applications/Parent.app",
                kind: .regular
            ),
            .init(
                bundleID: "com.example.parent.helper",
                displayName: "Parent Helper",
                bundlePath: "/Applications/Parent.app/Contents/Library/LoginItems/Parent Helper.app",
                kind: .accessory
            ),
            .init(
                bundleID: "com.example.parent.MacHelper",
                displayName: "ParentMacHelper",
                bundlePath: "/Applications/ParentMacHelper.app",
                kind: .accessory
            ),
            .init(
                bundleID: "com.example.twin.a",
                displayName: "Twin",
                bundlePath: "/Applications/TwinA.app",
                kind: .regular
            ),
            .init(
                bundleID: "com.example.twin.b",
                displayName: "Twin",
                bundlePath: "/Applications/TwinB.app",
                kind: .regular
            ),
            .init(
                bundleID: "com.example.solo",
                displayName: "Solo",
                bundlePath: nil,
                kind: .accessory
            ),
        ]
        controller.familyMembersForTesting = members
        settings.menuBarTidyKnownBundleIDs = members.map(\.bundleID)
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.parent.helper"]
        settings.menuBarTidyHiddenBundleIDs = ["com.example.parent.helper"]

        let beforeMeta = MenuBarTidyAppEntryTesting.metadataResolutionCount
        let entries = MenuBarTidyListPreparation.entriesFromFamilyMembers(members)
        let snapshot = MenuBarTidyListPreparation.makeSnapshot(
            entries: entries,
            iconIDs: Set(settings.menuBarTidyMenuBarIconBundleIDs),
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs),
            controller: controller
        )
        let afterBuild = MenuBarTidyAppEntryTesting.metadataResolutionCount
        #expect(afterBuild == beforeMeta)

        for bundleID in snapshot.relatedByBundleID.keys {
            let fromSnapshot = snapshot.relatedByBundleID[bundleID]!
            let fromController = controller.relatedBundleIDs(for: bundleID)
            #expect(fromSnapshot == fromController)
        }

        #expect(snapshot.isFamilyHidden(
            "com.example.parent",
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs)
        ))
        for _ in 0..<12 {
            _ = snapshot.isFamilyHidden(
                "com.example.parent",
                hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs)
            )
            _ = snapshot.isFamilyHidden(
                "com.example.solo",
                hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs)
            )
        }
        #expect(MenuBarTidyAppEntryTesting.metadataResolutionCount == afterBuild)

        controller.setHidden("com.example.parent", hidden: false)
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.parent"))
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.parent.helper"))
        #expect(!snapshot.isFamilyHidden(
            "com.example.parent",
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs)
        ))
    }

    @Test func cancelledRefreshDoesNotWriteIconEvidence() async {
        let (settings, controller, suite) = makeScanController()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = ["com.example.a"]
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.a"]
        settings.menuBarTidyHiddenBundleIDs = ["com.example.a"]
        controller.runningBundleIDsForTesting = ["com.example.a"]

        actor Gate {
            private var waiting = false
            private var resume: CheckedContinuation<Void, Never>?

            func wait() async {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    waiting = true
                    resume = cont
                }
            }

            func waitUntilWaiting() async {
                for _ in 0..<200 {
                    if waiting { return }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }

            func release() {
                let cont = resume
                resume = nil
                waiting = false
                cont?.resume()
            }
        }

        let gate = Gate()
        controller.menuBarScanHandlerForTesting = {
            await gate.wait()
            return .init(found: ["com.example.b"], folded: [])
        }

        let task = Task { await controller.refreshMenuBarIcons() }
        await gate.waitUntilWaiting()
        task.cancel()
        await gate.release()
        _ = await task.value
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
        #expect(settings.menuBarTidyHiddenBundleIDs == ["com.example.a"])
        #expect(controller.lastScanRequestForTesting == ["com.example.a"])

        let gate2 = Gate()
        controller.menuBarScanHandlerForTesting = {
            await gate2.wait()
            return .init(found: ["com.example.b"], folded: [])
        }
        let disableTask = Task { await controller.refreshMenuBarIcons() }
        await gate2.waitUntilWaiting()
        settings.menuBarTidyEnabled = false
        await gate2.release()
        _ = await disableTask.value
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
        #expect(settings.menuBarTidyHiddenBundleIDs == ["com.example.a"])

        settings.menuBarTidyEnabled = true
        controller.menuBarScanHandlerForTesting = nil
        controller.menuBarScanForTesting = .init(found: [], folded: [])
        await controller.refreshMenuBarIcons()
        #expect(controller.lastScanRequestForTesting == ["com.example.a"])
        // Empty found with non-nil folded keeps hidden IDs out of removable set.
        #expect(settings.menuBarTidyHiddenBundleIDs == ["com.example.a"])

        let afterEmpty = settings.menuBarTidyMenuBarIconBundleIDs
        controller.menuBarScanForTesting = .init(
            found: Set(afterEmpty),
            folded: []
        )
        let writesBeforeEqual = controller.iconEvidenceWriteCountForTesting
        await controller.refreshMenuBarIcons()
        #expect(controller.iconEvidenceWriteCountForTesting == writesBeforeEqual)
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == afterEmpty)
    }

    @Test func setHiddenExpandsToFamilySatellites() {
        let suite = "test-mbt-family-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        // Injected names/paths — do not require Box (or any real app) on the machine.
        controller.familyMembersForTesting = [
            .init(
                bundleID: "com.example.foo",
                displayName: "Foo",
                bundlePath: "/Applications/Foo.app"
            ),
            .init(
                bundleID: "com.example.foo.ui",
                displayName: "Foo UI",
                bundlePath: "/Applications/Foo.app/Contents/Resources/Foo UI.app"
            ),
        ]
        settings.menuBarTidyKnownBundleIDs = ["com.example.foo", "com.example.foo.ui"]
        settings.menuBarTidyHiddenBundleIDs = ["com.example.foo.ui"]
        #expect(controller.isFamilyHidden("com.example.foo"))
        controller.setHidden("com.example.foo", hidden: false)
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo"))
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo.ui"))
        controller.setHidden("com.example.foo", hidden: true)
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo"))
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.foo.ui"))
    }

    @Test func setHiddenAllMyBatteriesRowWritesAllFourIDs() {
        let suite = "test-mbt-amb-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults)
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        // §4: the AllMyBatteries row writes its own ID plus StatusBar
        // (path child), Widgets (path child), and MacHelper (H4 child at
        // a standalone path with a glued Helper name).
        controller.familyMembersForTesting = [
            .init(
                bundleID: "com.lagagggggg.MyBatteries",
                displayName: "AllMyBatteries",
                bundlePath: "/Applications/AllMyBatteries.app",
                kind: .regular
            ),
            .init(
                bundleID: "com.lagagggggg.MyBatteries.MacStatusBar",
                displayName: "AllMyBatteriesStatusBar",
                bundlePath: "/Applications/AllMyBatteries.app/Contents/Library/LoginItems/AllMyBatteriesStatusBar.app",
                kind: .accessory
            ),
            .init(
                bundleID: "com.lagagggggg.MyBatteries.AllMyBatteriesWidgets",
                displayName: "AllMyBatteriesWidgets",
                bundlePath: "/Applications/AllMyBatteries.app/Contents/PlugIns/AllMyBatteriesWidgetsExtension.appex",
                kind: .prohibited
            ),
            .init(
                bundleID: "com.lagagggggg.MyBatteries.MacHelper",
                displayName: "AllMyBatteriesMacHelper",
                bundlePath: "/Applications/AllMyBatteriesHelper.app",
                kind: .accessory
            ),
        ]
        settings.menuBarTidyKnownBundleIDs = (controller.familyMembersForTesting ?? []).map(\.bundleID)
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.lagagggggg.MyBatteries.MacStatusBar"]
        controller.setHidden("com.lagagggggg.MyBatteries", hidden: true)
        #expect(Set(settings.menuBarTidyHiddenBundleIDs) == [
            "com.lagagggggg.MyBatteries",
            "com.lagagggggg.MyBatteries.MacStatusBar",
            "com.lagagggggg.MyBatteries.AllMyBatteriesWidgets",
            "com.lagagggggg.MyBatteries.MacHelper",
        ])
        controller.setHidden("com.lagagggggg.MyBatteries", hidden: false)
        #expect(settings.menuBarTidyHiddenBundleIDs.isEmpty)
    }

    @Test func settingsListShowsAppNameNotBundleIDAsTitle() throws {
        let source = try SourceText.load(repoRelative: "Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift")
        let active = SourceText.withoutComments(source)
        #expect(active.contains("Text(entry.name)"))
        #expect(active.contains("Image(nsImage: entry.icon)"))
        // Plan B: only two zones; the helpers group is gone entirely.
        #expect(!active.contains("輔助程式（"))
        #expect(!active.contains("menubar-tidy-helpers-group"))
        #expect(active.contains("menubar-tidy-zone-regular"))
        #expect(active.contains("menubar-tidy-zone-menubar-only"))
        #expect(!active.contains("Toggle(\n                            bundleID"))
        #expect(active.contains("isBackgroundHelper("))
        #expect(active.contains(".prohibited"))
        #expect(active.contains(#"\bHelper\b"#) || active.contains("nameLooksLikeHelper"))
        #expect(!active.contains("activationPolicy != .regular"))
        #expect(!active.contains("需有選單列圖示"))
        #expect(!active.contains("未驗證"))
        // Structural rules live in the shared ChorusCore classifier.
        let core = try SourceText.load(
            repoRelative: "Packages/ChorusCore/Sources/ChorusCore/MenuBarTidy/MenuBarAppClassifier.swift")
        let coreActive = SourceText.withoutComments(core)
        #expect(coreActive.contains("isBackgroundInstallPath"))
        #expect(coreActive.contains(".appex"))
        #expect(coreActive.contains("/Contents/PlugIns/"))
        #expect(coreActive.contains("/XPCServices/"))
        // Three zone sections live inside the master-toggle gate.
        if let gate = active.range(of: "if settings.menuBarTidyEnabled"),
           let regular = active.range(of: "Section(\"一般 App\")"),
           let menuBarOnly = active.range(of: "Section(\"僅選單列\")") {
            #expect(gate.lowerBound < regular.lowerBound)
            #expect(gate.lowerBound < menuBarOnly.lowerBound)
        } else {
            Issue.record("zone sections or master-toggle gate missing")
        }
        // Only setHidden may write the hidden list.
        let controllerSource = try SourceText.load(
            repoRelative: "Chorus/MenuBarTidy/MenuBarTidyController.swift")
        let controllerActive = SourceText.withoutComments(controllerSource)
        #expect(controllerActive.components(separatedBy: "menuBarTidyHiddenBundleIDs =").count - 1 == 1)
        #expect(active.components(separatedBy: "menuBarTidyHiddenBundleIDs =").count - 1 == 0)
    }

    @Test func menuBarAccessoryStaysPrimaryHelpersGoSecondary() {
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .regular,
            bundlePath: "/Applications/Safari.app",
            displayName: "Safari"
        ))
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/Stats.app",
            displayName: "Stats"
        ))
        #expect(!MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Applications/Bartender 5.app",
            displayName: "Bartender 5"
        ))

        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .prohibited,
            bundlePath: "/Applications/Bg.app",
            displayName: "Bg"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/Big.app/Contents/Library/LoginItems/Helper.app",
            displayName: "Launch Agent"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Library/LoginItems/Something.app",
            displayName: "Something"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .accessory,
            bundlePath: "/Applications/X.app",
            displayName: "X Helper"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: .regular,
            bundlePath: "/Applications/Y.app",
            displayName: "Helper"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Applications/X.app/Contents/Helpers/Y.app",
            displayName: "Y"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Applications/X.app/Contents/Frameworks/LineCall.app",
            displayName: "LineCall"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Users/u/Library/Caches/com.example/Updater.app",
            displayName: "Updater"
        ))
        #expect(MenuBarTidyAppEntry.isBackgroundHelper(
            activationPolicy: nil,
            bundlePath: "/Applications/Keka.app/Contents/PlugIns/KekaFinderIntegration.appex",
            displayName: "KekaFinderIntegration"
        ))
    }

    private func makeScanController(
        enabled: Bool = true
    ) -> (SettingsStore, MenuBarTidyController, String) {
        let suite = "test-mbt-scan-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = enabled
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        return (settings, controller, suite)
    }

    @Test func launchScanSendsOnlyLaunchedApp() async {
        let (settings, controller, suite) = makeScanController()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = ["com.example.a", "com.example.b"]
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.a"]
        controller.runningBundleIDsForTesting = ["com.example.a", "com.example.b"]
        controller.menuBarScanForTesting = .init(found: [], folded: [])
        await controller.refreshMenuBarIcons(only: "com.example.b")
        #expect(controller.lastScanRequestForTesting == ["com.example.b"])
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
    }

    @Test func noAccessibilityWritesNothing() async {
        let (settings, controller, suite) = makeScanController()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = ["com.example.a"]
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.a"]
        controller.runningBundleIDsForTesting = ["com.example.a"]
        controller.accessibilityTrustedForTesting = false
        controller.menuBarScanForTesting = .init(found: ["com.example.b"], folded: [])
        await controller.refreshMenuBarIcons()
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
    }

    @Test func disabledMasterToggleSkipsScan() async {
        let (settings, controller, suite) = makeScanController(enabled: false)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = ["com.example.a"]
        controller.runningBundleIDsForTesting = ["com.example.a"]
        controller.menuBarScanForTesting = .init(found: ["com.example.a"], folded: [])
        await controller.refreshMenuBarIcons()
        #expect(controller.lastScanRequestForTesting == nil)
        #expect(settings.menuBarTidyMenuBarIconBundleIDs.isEmpty)
    }

    @Test func scanNeverWritesHiddenList() async {
        let (settings, controller, suite) = makeScanController()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyHiddenBundleIDs = ["com.example.a"]
        settings.menuBarTidyKnownBundleIDs = ["com.example.a", "com.example.b"]
        controller.runningBundleIDsForTesting = ["com.example.a", "com.example.b"]
        controller.menuBarScanForTesting = .init(found: ["com.example.b"], folded: [])
        await controller.refreshMenuBarIcons()
        #expect(settings.menuBarTidyHiddenBundleIDs == ["com.example.a"])
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.b"])
    }

    @Test func revealScanWaitsAndSkipsIfRestored() async {
        let (settings, controller, suite) = makeScanController()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = ["com.example.a"]
        controller.runningBundleIDsForTesting = ["com.example.a"]
        controller.menuBarScanForTesting = .init(found: ["com.example.a"], folded: [])
        controller.revealSettleDelayForTesting = .zero
        controller.setTemporarilyRevealed(true)
        for _ in 0..<100 where controller.lastScanRequestForTesting == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.lastScanRequestForTesting == ["com.example.a"])
        controller.setTemporarilyRevealed(false)
        controller.shutdown()

        let (settings2, controller2, suite2) = makeScanController()
        defer { UserDefaults(suiteName: suite2)?.removePersistentDomain(forName: suite2) }
        settings2.menuBarTidyKnownBundleIDs = ["com.example.a"]
        controller2.runningBundleIDsForTesting = ["com.example.a"]
        controller2.menuBarScanForTesting = .init(found: ["com.example.a"], folded: [])
        controller2.revealSettleDelayForTesting = .milliseconds(300)
        controller2.setTemporarilyRevealed(true)
        controller2.setTemporarilyRevealed(false)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(controller2.lastScanRequestForTesting == nil)
        controller2.shutdown()
    }

    @Test func hostedTidySectionWritesIconsOnFirstEntry() async throws {
        guard #available(macOS 27, *) else {
            Issue.record("hosted ScanKey tests require macOS 27+")
            return
        }
        let gate = ScanPauseGate()
        let harness = makeHostedTidyHarness(accessibilityTrusted: true) { await gate.wait() }
        defer { harness.window.close() }

        #expect(await gate.waitUntilWaiting(timeoutSeconds: 2))
        // Pump a few frames so a buggy ScanKey(axTrusted:) would cancel mid-scan.
        for _ in 0..<10 {
            await Task.yield()
            harness.hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        await gate.release()

        let wrote = await waitUntil(timeoutSeconds: 2) {
            harness.hosting.layoutSubtreeIfNeeded()
            return harness.state.settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"]
        }
        #expect(wrote)
        #expect(harness.state.settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
    }

    @Test func hostedTidySectionWritesIconsWhenAccessibilityBecomesTrusted() async throws {
        guard #available(macOS 27, *) else {
            Issue.record("hosted ScanKey tests require macOS 27+")
            return
        }
        let harness = makeHostedTidyHarness(accessibilityTrusted: false)
        defer { harness.window.close() }

        let sawUntrusted = await waitUntil(timeoutSeconds: 3) {
            harness.hosting.layoutSubtreeIfNeeded()
            return harness.sink.tokens.contains("menubar-tidy-accessibility:waiting")
        }
        #expect(sawUntrusted)
        #expect(harness.controller.lastScanRequestForTesting == nil)
        #expect(harness.state.settings.menuBarTidyMenuBarIconBundleIDs.isEmpty)

        let gate = ScanPauseGate()
        harness.controller.menuBarScanHandlerForTesting = {
            await gate.wait()
            return .init(found: ["com.example.a"], folded: [])
        }
        harness.controller.accessibilityTrustedForTesting = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)

        #expect(await gate.waitUntilWaiting(timeoutSeconds: 2))
        for _ in 0..<10 {
            await Task.yield()
            harness.hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        await gate.release()

        let wrote = await waitUntil(timeoutSeconds: 2) {
            harness.hosting.layoutSubtreeIfNeeded()
            return harness.state.settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"]
        }
        #expect(wrote)
        #expect(harness.state.settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.a"])
    }

    private struct HostedTidyHarness {
        var state: AppState
        var controller: MenuBarTidyController
        var hosting: NSHostingView<AnyView>
        var window: NSWindow
        var sink: ChorusRenderProbeSink
    }

    private func makeHostedTidyHarness(
        accessibilityTrusted: Bool,
        pauseScan: (() async -> Void)? = nil
    ) -> HostedTidyHarness {
        let name = "mbt-hosted-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.settingsSelectedTab = .dock
        state.settings.menuBarTidyEnabled = true
        state.settings.menuBarTidyKnownBundleIDs = ["com.example.a"]
        state.settings.menuBarTidyMenuBarIconBundleIDs = []
        let controller = state.menuBarTidy
        controller.accessibilityTrustedForTesting = accessibilityTrusted
        controller.runningBundleIDsForTesting = ["com.example.a"]
        controller.installLocationOKForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        if let pauseScan {
            controller.menuBarScanHandlerForTesting = {
                await pauseScan()
                return .init(found: ["com.example.a"], folded: [])
            }
        }
        let hosted = hostTidySection(state: state)
        return HostedTidyHarness(
            state: state,
            controller: controller,
            hosting: hosted.hosting,
            window: hosted.window,
            sink: hosted.sink
        )
    }

    private func hostTidySection(
        state: AppState
    ) -> (hosting: NSHostingView<AnyView>, window: NSWindow, sink: ChorusRenderProbeSink) {
        let sink = ChorusRenderProbeSink()
        let hosting = NSHostingView(
            rootView: AnyView(
                ChorusRenderProbeHost(
                    sink: sink,
                    content: Form { MenuBarTidySettingsSection() }.environment(state)
                )
            )
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 560, height: 720)
        )
        return (hosting, window, sink)
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() { return true }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private actor ScanPauseGate {
        private var waiting = false
        private var resume: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                waiting = true
                resume = cont
            }
        }

        func waitUntilWaiting(timeoutSeconds: TimeInterval) async -> Bool {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while Date() < deadline {
                if waiting { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return waiting
        }

        func release() {
            let cont = resume
            resume = nil
            waiting = false
            cont?.resume()
        }
    }
}
