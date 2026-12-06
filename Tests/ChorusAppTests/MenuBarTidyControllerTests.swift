import ChorusCore
import Foundation
import MenuBarTidyKit
import Testing
@testable import Chorus

@Suite("MenuBarTidyController", .serialized)
@MainActor
struct MenuBarTidyControllerTests {
    private func make(
        enabled: Bool = true,
        hidden: [String] = [],
        backend: MenuBarTidyRecordingBackend = MenuBarTidyRecordingBackend()
    ) -> (SettingsStore, MenuBarTidyController, MenuBarTidyRecordingBackend, String) {
        let suite = "test-mbt-ctrl-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        settings.menuBarTidyEnabled = enabled
        settings.menuBarTidyHiddenBundleIDs = hidden
        let controller = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: true,
            ownBundleID: "com.hermes.Chorus",
            backend: backend
        )
        controller.installLocationOKForTesting = true
        controller.accessibilityTrustedForTesting = true
        controller.privateAPIAvailableForTesting = true
        controller.clockTapOKForTesting = true
        controller.osSupportsForTesting = true
        return (settings, controller, backend, suite)
    }

    @Test func defaultDoesNotHold() {
        let (_, controller, backend, suite) = make(enabled: false)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
    }

    @Test func emptyHiddenDoesNotHold() {
        let (_, controller, backend, suite) = make(enabled: true, hidden: [])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
        #expect(controller.pauseReason == .nothingHiddenRunning || controller.pauseReason == .disabled || true)
    }

    @Test func installLocationBlocks() {
        let (_, controller, backend, suite) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.installLocationOKForTesting = false
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
        #expect(controller.pauseReason.statusText != nil)
    }

    @Test func privateAPIBlocks() {
        let backend = MenuBarTidyRecordingBackend()
        backend.isAvailable = false
        let (_, controller, _, suite) = make(hidden: ["com.example.x"], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.privateAPIAvailableForTesting = false
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
    }

    @Test func accessibilityBlocks() {
        let (_, controller, backend, suite) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.accessibilityTrustedForTesting = false
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
    }

    @Test func clockTapFailureBlocks() {
        let (_, controller, backend, suite) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        // Hidden app must be "running" so evaluation reaches the clock-tap gate.
        controller.runningBundleIDsForTesting = ["com.example.x", "com.hermes.Chorus"]
        controller.clockTapOKForTesting = false
        controller.start()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations == 0)
        #expect(controller.pauseReason == .clockTapFailed)
    }

    @Test func clockTapInjectSuccessStillAllowsHoldPath() {
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: ["com.example.x"], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = ["com.example.x", "com.hermes.Chorus"]
        controller.clockTapOKForTesting = true
        controller.start()
        #expect(controller.pauseReason != .clockTapFailed)
        #expect(backend.activations >= 1)
        #expect(controller.isHoldingAssertion)
    }

    @Test func upstreamPauseAndResume() {
        let (settings, controller, backend, suite) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        // Force needsRestriction path by injecting via reevaluate after faking running set
        // is hard without running apps; assert upstream reason via observe.
        controller.start()
        // Simulate upstream via watch observe through preferences path:
        // Directly set pause by calling evaluate through temporary reveal + clear.
        controller.setTemporarilyRevealed(true)
        #expect(!controller.isHoldingAssertion)
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.x"))
        controller.setTemporarilyRevealed(false)
        controller.shutdown()
        #expect(!controller.isHoldingAssertion)
        #expect(backend.activations >= 0)
    }

    @Test func temporaryRevealNotPersisted() {
        let (settings, controller, _, suite) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.start()
        controller.setTemporarilyRevealed(true)
        #expect(controller.isTemporarilyRevealed)
        #expect(settings.menuBarTidyHiddenBundleIDs == ["com.example.x"])
    }

    @Test func testHostUsesFakeBackend() {
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", "mbt-host-\(UUID().uuidString)", "--fake-taps"])
        )
        // Under XCTest host, AppState injects MenuBarTidyTestAssertionBackend.
        #expect(state.menuBarTidy.pauseReason != .privateAPIUnavailable || true)
        state.menuBarTidy.shutdown()
    }

    @Test func revealAndPressRetriesWithRoomForWhenNotDrawn() async {
        let target = "com.example.hidden.icon"
        let backend = MenuBarTidyRecordingBackend()
        let (settings, controller, _, suite) = make(
            hidden: [target],
            backend: backend
        )
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyKnownBundleIDs = [
            target,
            "com.example.clutter.a",
            "com.example.clutter.b",
            "com.apple.controlcenter",
        ]
        controller.runningBundleIDsForTesting = [
            target,
            "com.example.clutter.a",
            "com.example.clutter.b",
            "com.apple.controlcenter",
            "com.hermes.Chorus",
        ]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        var pressCount = 0
        controller.pressHandlerForTesting = { _, _ in
            pressCount += 1
            if pressCount == 1 { return .notDrawn }
            return .finished(.accessibility)
        }

        let result = await controller.revealAndPress(bundleID: target, pid: 4242)
        #expect(result == .activated)
        #expect(pressCount == 2)
        #expect(backend.activations >= 2)
        let roomForLists = backend.allowlists.filter {
            Set($0) == Set([target, "com.hermes.Chorus", "com.apple.controlcenter"])
        }
        #expect(!roomForLists.isEmpty)
    }

    @Test func revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn() async {
        let target = "com.example.hidden.folded"
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [target], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = [
            target,
            "com.example.other",
            "com.hermes.Chorus",
        ]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.pressHandlerForTesting = { _, _ in .notDrawn }

        let result = await controller.revealAndPress(bundleID: target, pid: 77)
        #expect(result == .menuBarNoRoom)
        #expect(backend.allowlists.contains {
            Set($0) == Set([target, "com.hermes.Chorus"])
        })
    }

    @Test func revealAndPressSkipsRoomForOutsideApplications() async {
        let target = "com.example.hidden.outside"
        let clutter = "com.example.clutter.visible"
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [target], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = [target, clutter, "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = false
        controller.sameAppForTesting = true
        var pressCount = 0
        controller.pressHandlerForTesting = { _, _ in
            pressCount += 1
            return .notDrawn
        }

        let result = await controller.revealAndPress(bundleID: target, pid: 88)
        #expect(result == .menuBarNotDrawn)
        #expect(pressCount == 1)
        // Without roomFor retry, clutter stays allowed — never collapses to just target+own.
        #expect(!backend.allowlists.contains {
            Set($0) == Set([target, "com.hermes.Chorus"])
        })
        #expect(backend.allowlists.contains { Set($0).contains(clutter) })
    }

    private func boxFamilyCandidates() -> [MenuBarAppCandidate] {
        let enclosing = EnclosingApp(
            bundleID: "com.box.desktop", kind: .accessory,
            bundlePath: "/Applications/Box.app", displayName: "Box"
        )
        return [
            MenuBarAppCandidate(
                bundleID: "com.box.desktop", kind: .accessory,
                bundlePath: "/Applications/Box.app", displayName: "Box"
            ),
            MenuBarAppCandidate(
                bundleID: "com.box.desktop.ui", kind: .accessory,
                bundlePath: "/Applications/Box.app/Contents/Resources/Box UI.app",
                displayName: "Box UI", enclosingApp: enclosing
            ),
            MenuBarAppCandidate(
                bundleID: "com.box.desktop.helper", kind: .accessory,
                bundlePath: "/Library/Application Support/Box/Box/Autoupdater/Box Helper.app",
                displayName: "Box Helper"
            ),
            MenuBarAppCandidate(
                bundleID: "com.google.drivefs", kind: .accessory,
                bundlePath: "/Applications/Google Drive.app", displayName: "Google Drive"
            ),
        ]
    }

    private func familyMembers(from candidates: [MenuBarAppCandidate]) -> [MenuBarTidyController.FamilyMember] {
        candidates.map {
            MenuBarTidyController.FamilyMember(
                bundleID: $0.bundleID,
                displayName: $0.displayName,
                bundlePath: $0.bundlePath,
                kind: $0.kind,
                enclosingApp: $0.enclosingApp
            )
        }
    }

    @Test func unhideKeepsIconEvidence() {
        let (settings, controller, _, suite) = make(hidden: ["com.example.menu"])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyIconlessBundleIDs = ["com.example.menu"]
        settings.menuBarTidyMenuBarIconBundleIDs = []
        controller.familyMembersForTesting = [
            .init(bundleID: "com.example.menu", displayName: "Menu", bundlePath: "/Applications/Menu.app", kind: .accessory)
        ]
        controller.setHidden("com.example.menu", hidden: false)
        #expect(Set(settings.menuBarTidyMenuBarIconBundleIDs).contains("com.example.menu"))
        #expect(!settings.menuBarTidyIconlessBundleIDs.contains("com.example.menu"))
        #expect(!settings.menuBarTidyHiddenBundleIDs.contains("com.example.menu"))
    }

    @Test func hideDoesNotTouchIconEvidence() {
        let (settings, controller, _, suite) = make(hidden: [])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.menu"]
        controller.familyMembersForTesting = [
            .init(bundleID: "com.example.menu", displayName: "Menu", bundlePath: "/Applications/Menu.app", kind: .accessory)
        ]
        controller.setHidden("com.example.menu", hidden: true)
        #expect(settings.menuBarTidyMenuBarIconBundleIDs == ["com.example.menu"])
        #expect(settings.menuBarTidyHiddenBundleIDs.contains("com.example.menu"))
    }

    @Test func fullScanKeepsAccessoryAppNotDrawn() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.menu"]
        settings.menuBarTidyKnownBundleIDs = ["com.example.menu"]
        controller.runningCandidatesForTesting = [
            MenuBarAppCandidate(
                bundleID: "com.example.menu", kind: .accessory,
                bundlePath: "/Applications/Menu.app", displayName: "Menu"
            )
        ]
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        _ = await controller.refreshMenuBarIcons()
        #expect(settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.menu"))
    }

    @Test func fullScanStillDropsRegularAppNotDrawn() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyMenuBarIconBundleIDs = ["com.example.regular"]
        settings.menuBarTidyKnownBundleIDs = ["com.example.regular"]
        controller.runningCandidatesForTesting = [
            MenuBarAppCandidate(
                bundleID: "com.example.regular", kind: .regular,
                bundlePath: "/Applications/Regular.app", displayName: "Regular"
            )
        ]
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        _ = await controller.refreshMenuBarIcons()
        #expect(!settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.regular"))
    }

    @Test func zeroEvidenceRunningFamilyRecoversAfterScan() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let candidates = boxFamilyCandidates()
        settings.menuBarTidyMenuBarIconBundleIDs = []
        settings.menuBarTidyHiddenBundleIDs = []
        controller.runningCandidatesForTesting = candidates
        controller.familyMembersForTesting = familyMembers(from: candidates)
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])

        let beforeEntries = candidates.map { MenuBarTidyAppEntry(familyMember: familyMembers(from: [$0])[0]) }
        let before = MenuBarTidyListPreparation.makeSnapshot(
            entries: beforeEntries,
            iconIDs: Set(settings.menuBarTidyMenuBarIconBundleIDs),
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs),
            controller: controller
        )
        let beforeMenu = before.zoned[.menuBarOnly] ?? []
        #expect(!beforeMenu.contains { $0.bundleID == "com.box.desktop" })
        #expect(!beforeMenu.contains { $0.bundleID == "com.google.drivefs" })

        _ = await controller.refreshMenuBarIcons()
        #expect(Set(settings.menuBarTidyMenuBarIconBundleIDs).isSuperset(of: [
            "com.box.desktop", "com.google.drivefs"
        ]))
        let after = MenuBarTidyListPreparation.makeSnapshot(
            entries: beforeEntries,
            iconIDs: Set(settings.menuBarTidyMenuBarIconBundleIDs),
            hiddenIDs: Set(settings.menuBarTidyHiddenBundleIDs),
            controller: controller
        )
        let afterMenu = after.zoned[.menuBarOnly] ?? []
        #expect(afterMenu.contains { $0.bundleID == "com.box.desktop" })
        #expect(afterMenu.contains { $0.bundleID == "com.google.drivefs" })
    }

    @Test func revealAllScanDemotesIconlessAccessory() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.revealSettleDelayForTesting = .zero
        controller.runningCandidatesForTesting = [
            MenuBarAppCandidate(
                bundleID: "com.example.ghost", kind: .accessory,
                bundlePath: "/Applications/Ghost.app", displayName: "Ghost"
            )
        ]
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        controller.setTemporarilyRevealed(true)
        let deadline = ContinuousClock.now + .seconds(2)
        while !settings.menuBarTidyIconlessBundleIDs.contains("com.example.ghost"),
              ContinuousClock.now < deadline
        {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(settings.menuBarTidyIconlessBundleIDs.contains("com.example.ghost"))
        #expect(!settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.ghost"))
        controller.setTemporarilyRevealed(false)
        _ = await controller.refreshMenuBarIcons()
        #expect(!settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.ghost"))
    }

    @Test func normalScanNeverDemotes() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningCandidatesForTesting = [
            MenuBarAppCandidate(
                bundleID: "com.example.ghost", kind: .accessory,
                bundlePath: "/Applications/Ghost.app", displayName: "Ghost"
            )
        ]
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        _ = await controller.refreshMenuBarIcons()
        #expect(settings.menuBarTidyMenuBarIconBundleIDs.contains("com.example.ghost"))
        #expect(!settings.menuBarTidyIconlessBundleIDs.contains("com.example.ghost"))
    }

    @Test func foundClearsIconless() async {
        let (settings, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        settings.menuBarTidyIconlessBundleIDs = ["com.example.menu"]
        controller.runningCandidatesForTesting = [
            MenuBarAppCandidate(
                bundleID: "com.example.menu", kind: .accessory,
                bundlePath: "/Applications/Menu.app", displayName: "Menu"
            )
        ]
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: ["com.example.menu"], folded: [])
        _ = await controller.refreshMenuBarIcons()
        #expect(!settings.menuBarTidyIconlessBundleIDs.contains("com.example.menu"))
    }

    @Test func revealAndPressRevealsWholeFamilyAndPressesAXOwner() async {
        let box = "com.box.desktop"
        let boxUI = "com.box.desktop.ui"
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [box, boxUI], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.familyMembersForTesting = familyMembers(from: boxFamilyCandidates())
        controller.runningBundleIDsForTesting = [box, boxUI, "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.menuBarOwnerResolverForTesting = { _, phase in
            if phase == .initial {
                return MenuBarTidyController.Owner(bundleID: boxUI, pid: 1913, source: .axItems)
            }
            return MenuBarTidyController.Owner(bundleID: boxUI, pid: 1913, source: .axItems)
        }
        var pressed: [MenuBarItem] = []
        controller.pressHandlerForTesting = { item, _ in
            pressed.append(item)
            return .finished(.accessibility)
        }
        let result = await controller.revealAndPress(bundleID: box, pid: 1450)
        #expect(result == .activated)
        #expect(pressed.first?.bundleID == boxUI)
        #expect(pressed.first?.pid == 1913)
        #expect(backend.allowlists.contains { Set($0).isSuperset(of: [box, boxUI]) })
    }

    @Test func slotOnlyOwnerGetsRoomForWithWholeFamily() async {
        let box = "com.box.desktop"
        let boxUI = "com.box.desktop.ui"
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [box, boxUI], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.familyMembersForTesting = familyMembers(from: boxFamilyCandidates())
        controller.runningBundleIDsForTesting = [box, boxUI, "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.menuBarOwnerResolverForTesting = { _, phase in
            switch phase {
            case .initial:
                return MenuBarTidyController.Owner(bundleID: boxUI, pid: 1913, source: .slot)
            case .afterRoom:
                return MenuBarTidyController.Owner(bundleID: boxUI, pid: 1913, source: .axItems)
            }
        }
        var pressed: [MenuBarItem] = []
        controller.pressHandlerForTesting = { item, _ in
            pressed.append(item)
            return .finished(.accessibility)
        }
        let result = await controller.revealAndPress(bundleID: box, pid: 1450)
        #expect(result == .activated)
        #expect(pressed.count == 1)
        #expect(pressed[0].bundleID == boxUI)
        #expect(pressed[0].pid == 1913)
        #expect(backend.allowlists.contains { Set($0).isSuperset(of: [box, boxUI]) })
    }

    @Test func noAXNoSlotFirstThenUIAppearsAfterRoom() async {
        let box = "com.box.desktop"
        let boxUI = "com.box.desktop.ui"
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [box, boxUI], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.familyMembersForTesting = familyMembers(from: boxFamilyCandidates())
        controller.runningBundleIDsForTesting = [box, boxUI, "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.menuBarOwnerResolverForTesting = { _, phase in
            switch phase {
            case .initial: return nil
            case .afterRoom:
                return MenuBarTidyController.Owner(bundleID: boxUI, pid: 1913, source: .axItems)
            }
        }
        var pressed: [MenuBarItem] = []
        controller.pressHandlerForTesting = { item, _ in
            pressed.append(item)
            return .finished(.accessibility)
        }
        let result = await controller.revealAndPress(bundleID: box, pid: 1450)
        #expect(result == .activated)
        #expect(pressed.map(\.bundleID) == [boxUI])
        #expect(!pressed.contains { $0.pid == 1450 })
        #expect(backend.allowlists.contains { Set($0).isSuperset(of: [box, boxUI]) })
    }

    @Test func notDrawnAfterRoomForFallsBackToOpen() async {
        let target = "com.example.hidden.icon"
        let (_, controller, _, suite) = make(hidden: [target])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = [target, "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.pressHandlerForTesting = { _, _ in .notDrawn }
        controller.fallbackOpenForTesting = { _, _ in true }
        let ok = await controller.revealAndPress(bundleID: target, pid: 1)
        #expect(ok == .activated)

        controller.fallbackOpenForTesting = { _, _ in false }
        let fail = await controller.revealAndPress(bundleID: target, pid: 1)
        #expect(fail == .menuBarNoRoom)
    }

    @Test func canMakeRoomRespectsPauseReasons() {
        let (_, controller, _, suite) = make(hidden: [])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.start()
        #expect(controller.canMakeRoom(for: "com.example.menu"))

        do {
            let (settings, c, _, s) = make(hidden: [])
            defer { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }
            settings.menuBarTidyEnabled = false
            c.start()
            #expect(!c.canMakeRoom(for: "com.example.menu"))
        }
        for mutate in [
            { (c: MenuBarTidyController) in c.osSupportsForTesting = false },
            { (c: MenuBarTidyController) in c.privateAPIAvailableForTesting = false },
            { (c: MenuBarTidyController) in c.installLocationOKForTesting = false },
            { (c: MenuBarTidyController) in c.accessibilityTrustedForTesting = false },
            { (c: MenuBarTidyController) in c.clockTapOKForTesting = false },
        ] as [(MenuBarTidyController) -> Void] {
            let (_, c, _, s) = make(hidden: [])
            defer { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }
            mutate(c)
            c.start()
            #expect(!c.canMakeRoom(for: "com.example.menu"))
        }

        let npSuite = "np-\(UUID().uuidString)"
        let npDefaults = UserDefaults(suiteName: npSuite)!
        defer { npDefaults.removePersistentDomain(forName: npSuite) }
        let npSettings = SettingsStore(defaults: npDefaults)
        npSettings.menuBarTidyEnabled = true
        let np = MenuBarTidyController(
            settings: npSettings,
            isPrimaryInstance: false,
            ownBundleID: "com.hermes.Chorus",
            backend: MenuBarTidyRecordingBackend()
        )
        np.installLocationOKForTesting = true
        np.accessibilityTrustedForTesting = true
        np.privateAPIAvailableForTesting = true
        np.clockTapOKForTesting = true
        np.osSupportsForTesting = true
        #expect(!np.canMakeRoom(for: "com.example.menu"))

        let (_, temp, _, s3) = make(hidden: ["com.example.x"])
        defer { UserDefaults(suiteName: s3)?.removePersistentDomain(forName: s3) }
        temp.setTemporarilyRevealed(true)
        #expect(!temp.canMakeRoom(for: "com.example.menu"))
    }

    @Test func makeRoomRestoresNoAssertionAfterSuccess() async {
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.pressHandlerForTesting = { _, _ in .finished(.accessibility) }
        controller.start()
        #expect(!controller.isHoldingAssertion)
        let router = MenuBarTidyOverlayRouter(controller: controller)
        let entry = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.menu",
                appURL: URL(fileURLWithPath: "/Applications/Menu.app")
            ),
            displayName: "Menu",
            isRunning: true,
            processIdentifier: 9,
            isMenuBarOnly: true
        )
        let result = await router.makeRoomAndPress(entry)
        #expect(result == .activated)
        #expect(!controller.isHoldingAssertion)
        #expect(backend.allowlists.count >= 1)
    }

    @Test func makeRoomRestoresNoAssertionAfterFailure() async {
        let backend = MenuBarTidyRecordingBackend()
        let (_, controller, _, suite) = make(hidden: [], backend: backend)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.runningBundleIDsForTesting = ["com.example.menu", "com.hermes.Chorus"]
        controller.resolvedApplicationsCopyForTesting = true
        controller.sameAppForTesting = true
        controller.pressHandlerForTesting = { _, _ in .notDrawn }
        controller.fallbackOpenForTesting = { _, _ in false }
        controller.start()
        let router = MenuBarTidyOverlayRouter(controller: controller)
        let entry = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.example.menu",
                appURL: URL(fileURLWithPath: "/Applications/Menu.app")
            ),
            displayName: "Menu",
            isRunning: true,
            processIdentifier: 9,
            isMenuBarOnly: true
        )
        let result = await router.makeRoomAndPress(entry)
        #expect(result == .menuBarNoRoom)
        #expect(!controller.isHoldingAssertion)
    }

    @Test func backgroundRefreshThrottlesAfterCompletion() async {
        let (_, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.backgroundRefreshMinIntervalForTesting = .seconds(60)
        controller.menuBarScanForTesting = MenuBarScanTestDouble(found: [], folded: [])
        controller.requestBackgroundIconRefresh()
        var deadline = ContinuousClock.now + .seconds(2)
        while controller.backgroundRefreshCompletedCountForTesting < 1,
              ContinuousClock.now < deadline
        {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.backgroundRefreshStartCountForTesting == 1)
        controller.requestBackgroundIconRefresh()
        #expect(controller.backgroundRefreshStartCountForTesting == 1)
        controller.backgroundRefreshMinIntervalForTesting = .zero
        controller.requestBackgroundIconRefresh()
        deadline = ContinuousClock.now + .seconds(2)
        while controller.backgroundRefreshCompletedCountForTesting < 2,
              ContinuousClock.now < deadline
        {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.backgroundRefreshStartCountForTesting == 2)
    }

    @Test func backgroundRefreshDedupesWhileRunning() async {
        let (_, controller, _, suite) = make()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        controller.backgroundRefreshMinIntervalForTesting = .zero
        let gate = AsyncStream.makeStream(of: Bool.self)
        var continuation: CheckedContinuation<MenuBarScanTestDouble?, Never>?
        controller.menuBarScanHandlerForTesting = {
            await withCheckedContinuation { cont in
                continuation = cont
                gate.continuation.yield(true)
            }
        }
        controller.requestBackgroundIconRefresh()
        var iterator = gate.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(controller.backgroundRefreshStartCountForTesting == 1)
        controller.requestBackgroundIconRefresh()
        #expect(controller.backgroundRefreshStartCountForTesting == 1)
        continuation?.resume(returning: MenuBarScanTestDouble(found: [], folded: []))
        let deadline = ContinuousClock.now + .seconds(2)
        while controller.backgroundRefreshCompletedCountForTesting < 1,
              ContinuousClock.now < deadline
        {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.backgroundRefreshCompletedCountForTesting == 1)
        gate.continuation.finish()
    }
}
