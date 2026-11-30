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
        let catalog = DockCatalog()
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
