import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockCoordinator")
@MainActor
struct DockCoordinatorTests {
    @Test("reloadRecordsFiltersAccessory")
    func reloadRecordsFiltersAccessory() {
        // Foo/Bar carry icon evidence; the nested Helper does too, and
        // must still be structurally excluded (§6.3).
        let catalog = DockCatalog(menuBarEvidence: {
            (
                MenuBarEvidence(
                    iconIDs: ["com.example.foo", "com.example.bar", "com.example.helper"],
                    hiddenIDs: []
                ),
                pool: []
            )
        })
        let records: [DockRunningAppRecord] = [
            DockRunningAppRecord(
                bundleIdentifier: "com.example.foo",
                bundleURL: URL(fileURLWithPath: "/Applications/Foo.app"),
                localizedName: "Foo",
                activationPolicy: .accessory,
                processIdentifier: 11
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.example.bar",
                bundleURL: URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Bar.app"),
                localizedName: "Bar",
                activationPolicy: .accessory,
                processIdentifier: 12
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.apple.controlcenter",
                bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/ControlCenter.app"),
                localizedName: "Control Center",
                activationPolicy: .accessory,
                processIdentifier: 13
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.example.helper",
                bundleURL: URL(fileURLWithPath: "/Applications/Big.app/Contents/Library/LoginItems/Helper.app"),
                localizedName: "Helper",
                activationPolicy: .accessory,
                processIdentifier: 14
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.example.bg",
                bundleURL: URL(fileURLWithPath: "/Applications/Bg.app"),
                localizedName: "Bg",
                activationPolicy: .prohibited,
                processIdentifier: 15
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.hermes.Chorus",
                bundleURL: URL(fileURLWithPath: "/Applications/Chorus.app"),
                localizedName: "Chorus",
                activationPolicy: .accessory,
                processIdentifier: 16
            ),
        ]
        let snapshot = catalog.reload(records: records)
        #expect(Set(snapshot.menuBarOnly.map(\.identity.bundleIdentifier)) == [
            "com.example.foo", "com.example.bar",
        ])
    }

    @Test("accessoryMacHelperNotInMenuBarOnly")
    func accessoryMacHelperNotInMenuBarOnly() {
        let parent = MenuBarAppCandidate(
            bundleID: "com.lagagggggg.MyBatteries", kind: .regular,
            bundlePath: "/Applications/AllMyBatteries.app", displayName: "AllMyBatteries")
        let catalog = DockCatalog(menuBarEvidence: {
            (
                MenuBarEvidence(
                    iconIDs: ["com.lagagggggg.MyBatteries.MacHelper"], hiddenIDs: []),
                pool: [parent]
            )
        })
        let snapshot = catalog.reload(records: [
            DockRunningAppRecord(
                bundleIdentifier: "com.lagagggggg.MyBatteries.MacHelper",
                bundleURL: URL(fileURLWithPath: "/Applications/AllMyBatteriesHelper.app"),
                localizedName: "AllMyBatteriesMacHelper",
                activationPolicy: .accessory,
                processIdentifier: 21
            ),
        ])
        #expect(snapshot.menuBarOnly.isEmpty)
        #expect(snapshot.running.isEmpty)
    }

    @Test("emptyIconRecordKeepsOnlyHiddenAccessories")
    func emptyIconRecordKeepsOnlyHiddenAccessories() {
        let evidence = MenuBarEvidence(iconIDs: [], hiddenIDs: ["com.example.hidden"])
        let hiddenCandidate = MenuBarAppCandidate(
            bundleID: "com.example.hidden", kind: .accessory,
            bundlePath: "/Applications/Hidden.app", displayName: "Hidden")
        let plainCandidate = MenuBarAppCandidate(
            bundleID: "com.example.plain", kind: .accessory,
            bundlePath: "/Applications/Plain.app", displayName: "Plain")
        let catalog = DockCatalog(menuBarEvidence: { (evidence, pool: [hiddenCandidate, plainCandidate]) })
        let snapshot = catalog.reload(records: [
            DockRunningAppRecord(
                bundleIdentifier: "com.example.hidden",
                bundleURL: URL(fileURLWithPath: "/Applications/Hidden.app"),
                localizedName: "Hidden",
                activationPolicy: .accessory,
                processIdentifier: 22
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.example.plain",
                bundleURL: URL(fileURLWithPath: "/Applications/Plain.app"),
                localizedName: "Plain",
                activationPolicy: .accessory,
                processIdentifier: 23
            ),
        ])
        #expect(snapshot.menuBarOnly.map(\.identity.bundleIdentifier) == ["com.example.hidden"])
        // The settings classifier gives the same answer for the same input.
        let verdicts = MenuBarAppClassifier.classify(
            pool: [hiddenCandidate, plainCandidate], evidence: evidence)
        var settingsListed: Set<String> = []
        for (id, verdict) in verdicts {
            if case .listed = verdict { settingsListed.insert(id) }
        }
        #expect(settingsListed == Set(snapshot.menuBarOnly.map(\.identity.bundleIdentifier)))
    }

    @Test("regularAppexAndGluedAgentNotInRunning")
    func regularAppexAndGluedAgentNotInRunning() {
        let catalog = DockCatalog(menuBarEvidence: {
            (MenuBarEvidence(iconIDs: [], hiddenIDs: []), pool: [])
        })
        let snapshot = catalog.reload(records: [
            DockRunningAppRecord(
                bundleIdentifier: "com.example.fooext",
                bundleURL: URL(fileURLWithPath: "/Applications/Foo.app/Contents/PlugIns/FooExt.appex"),
                localizedName: "FooExt",
                activationPolicy: .regular,
                processIdentifier: 24
            ),
            DockRunningAppRecord(
                bundleIdentifier: "com.example.fooagent",
                bundleURL: URL(fileURLWithPath: "/Applications/FooAgent.app"),
                localizedName: "FooAgent",
                activationPolicy: .regular,
                processIdentifier: 25
            ),
        ])
        #expect(snapshot.running.isEmpty)
        #expect(snapshot.menuBarOnly.isEmpty)
    }

    @Test("overlayEntriesAppendMenuBarOnly")
    func overlayEntriesAppendMenuBarOnly() {
        let coordinator = DockCoordinator()
        let pinned = (0..<5).map { i in
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: "com.pin.\(i)",
                    appURL: URL(fileURLWithPath: "/Applications/P\(i).app")
                ),
                displayName: "P\(i)",
                isPinned: true
            )
        }
        let menu = DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: "com.menu.only",
                appURL: URL(fileURLWithPath: "/Applications/MenuOnly.app")
            ),
            displayName: "MenuOnly",
            isRunning: true,
            isMenuBarOnly: true
        )
        coordinator.catalog.freezeSnapshotForTesting(
            DockSnapshot(version: 1, pinned: pinned, running: [], menuBarOnly: [menu])
        )
        #expect(coordinator.overlayEntries.count == 6)
        #expect(coordinator.overlayEntries.prefix(5).map(\.identity) == pinned.map(\.identity))
        #expect(coordinator.overlayEntries.last?.isMenuBarOnly == true)
        #expect(coordinator.catalog.snapshot.allEntries.count == 5)
    }

    @Test("nonPrimaryDisablesOverlayApply")
    func nonPrimaryDisablesOverlayApply() {
        let registrar = RecordingRegistrar()
        let center = HotKeyCenter()
        let presenter = DockOverlayPanelPresenter()
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.asRegistering,
            presenter: presenter,
            fnTriggerInstaller: FakeFnTriggerInstalling(),
            entriesProvider: { ([], 0) },
            perform: { _ in .failed },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        let coordinator = DockCoordinator()
        coordinator.attach(overlayController: controller)
        coordinator.isPrimaryInstance = false
        var settings = DockSettings.default
        settings.overlayEnabled = true
        coordinator.applySettings(settings)
        #expect(controller.triggerStatus == .notPrimaryInstance)
    }

    @Test("noCarbonFKeyHotKeysRegisteredAtRest")
    func noCarbonFKeyHotKeysRegisteredAtRest() {
        let registrar = RecordingRegistrar()
        let center = HotKeyCenter()
        let presenter = DockOverlayPanelPresenter()
        let controller = DockOverlayController(
            center: center,
            registrar: registrar.asRegistering,
            presenter: presenter,
            fnTriggerInstaller: FakeFnTriggerInstalling(),
            entriesProvider: { ([], 0) },
            perform: { _ in .failed },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        var settings = DockSettings.default
        settings.overlayEnabled = true
        controller.apply(settings: settings, isPrimaryInstance: true)
        #expect(controller.sessionIsActive == false)
        #expect(registrar.registeredKeyCodes.filter { (96...122).contains($0) }.isEmpty)
    }
}

@MainActor
private final class RecordingRegistrar {
    private(set) var registeredKeyCodes: [UInt32] = []
    var asRegistering: DockHotKeyRegistering {
        DockHotKeyRegistering(
            register: { [weak self] keyCode, _, _ in
                self?.registeredKeyCodes.append(keyCode)
                return (OSStatus(paramErr), nil)
            },
            unregister: { _ in }
        )
    }
}
