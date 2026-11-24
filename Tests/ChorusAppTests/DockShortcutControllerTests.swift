import Carbon.HIToolbox
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockShortcutController")
@MainActor
struct DockShortcutControllerTests {
    private func snapshot(count: Int, version: UInt64 = 1) -> DockSnapshot {
        var pinned: [DockAppEntry] = [
            DockAppEntry(
                identity: DockAppIdentity(
                    bundleIdentifier: DockCatalogPolicy.finderBundleIdentifier,
                    appURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                ),
                displayName: "Finder",
                isFinder: true,
                isPinned: true
            )
        ]
        for i in 1..<count {
            pinned.append(
                DockAppEntry(
                    identity: DockAppIdentity(
                        bundleIdentifier: "com.example.\(i)",
                        appURL: URL(fileURLWithPath: "/Applications/A\(i).app")
                    ),
                    displayName: "A\(i)",
                    isPinned: true
                )
            )
        }
        return DockSnapshot(version: version, pinned: pinned, running: [])
    }

    private func fakeRegistrar(
        failIDs: Set<UInt32> = [],
        registerCalls: UnsafeMutablePointer<[UInt32]>,
        unregisterCount: UnsafeMutablePointer<Int>
    ) -> DockHotKeyRegistering {
        var nextRefBit: UInt = 0x1000
        return DockHotKeyRegistering(
            register: { _, _, id in
                registerCalls.pointee.append(id.id)
                if failIDs.contains(id.id) {
                    return (OSStatus(paramErr), nil)
                }
                nextRefBit += 1
                return (noErr, OpaquePointer(bitPattern: nextRefBit))
            },
            unregister: { _ in
                unregisterCount.pointee += 1
            }
        )
    }

    @Test("registersExactlyTwoModifiersAndF1Finder")
    func registersExactlyTwoModifiersAndF1Finder() {
        let center = HotKeyCenter()
        var registerCalls: [UInt32] = []
        var unregisterCount = 0
        let registrar = fakeRegistrar(
            registerCalls: &registerCalls,
            unregisterCount: &unregisterCount
        )
        let controller = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in }
        )
        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        controller.apply(snapshot: snapshot(count: 3), settings: settings, pageIndex: 0)
        #expect(controller.lastResult.registeredIDs == [1, 2, 3])
        #expect(controller.lastResult.failedIDs.isEmpty)
        #expect(registerCalls.first == 1)
        controller.stop()
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("partialFailureRollsBackAndRestoresPrevious")
    func partialFailureRollsBackAndRestoresPrevious() {
        final class FailBox: @unchecked Sendable {
            var ids: Set<UInt32> = []
            var nextRefBit: UInt = 0x2000
        }
        let center = HotKeyCenter()
        let box = FailBox()
        var unregisterCount = 0
        let registrar = DockHotKeyRegistering(
            register: { _, _, id in
                if box.ids.contains(id.id) {
                    return (OSStatus(paramErr), nil)
                }
                box.nextRefBit += 1
                return (noErr, OpaquePointer(bitPattern: box.nextRefBit))
            },
            unregister: { _ in unregisterCount += 1 }
        )
        let controller = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in }
        )
        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        controller.apply(snapshot: snapshot(count: 2), settings: settings, pageIndex: 0)
        #expect(controller.lastResult.registeredIDs.count == 2)

        // Fail only the new third slot so previous F1/F2 can still restore.
        box.ids = [3]
        controller.apply(snapshot: snapshot(count: 3, version: 2), settings: settings, pageIndex: 0)
        #expect(controller.lastResult.rolledBack)
        #expect(controller.lastResult.restoredPrevious)
        #expect(!controller.lastResult.disabled)
        controller.stop()
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("restoreFailureDisablesEntry")
    func restoreFailureDisablesEntry() {
        let center = HotKeyCenter()
        var unregisterCount = 0
        let registrar = DockHotKeyRegistering(
            register: { _, _, _ in (OSStatus(paramErr), nil) },
            unregister: { _ in unregisterCount += 1 }
        )
        let controller = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in }
        )
        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        controller.apply(snapshot: snapshot(count: 1), settings: settings, pageIndex: 0)
        #expect(controller.lastResult.disabled)
        #expect(controller.lastResult.rolledBack)
        #expect(!controller.lastResult.restoredPrevious)
        controller.stop()
        center.unregisterClient(signature: DockShortcutController.signature)
    }

    @Test("pressIsNotRepeatedUntilRelease")
    func pressIsNotRepeatedUntilRelease() {
        let center = HotKeyCenter()
        var nextRefBit: UInt = 0x3000
        let registrar = DockHotKeyRegistering(
            register: { _, _, _ in
                nextRefBit += 1
                return (noErr, OpaquePointer(bitPattern: nextRefBit))
            },
            unregister: { _ in }
        )
        var count = 0
        let controller = DockShortcutController(
            center: center,
            registrar: registrar,
            onPressed: { _ in count += 1 }
        )
        var settings = DockSettings.default
        settings.shortcutsEnabled = true
        controller.apply(snapshot: snapshot(count: 1), settings: settings, pageIndex: 0)

        let pressed = HotKeyCenterID(
            signature: DockShortcutController.signature,
            id: 1,
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let released = HotKeyCenterID(
            signature: DockShortcutController.signature,
            id: 1,
            eventKind: UInt32(kEventHotKeyReleased)
        )
        #expect(center.dispatch(pressed) == noErr)
        #expect(center.dispatch(pressed) == noErr)
        #expect(count == 1)
        #expect(center.dispatch(released) == noErr)
        #expect(center.dispatch(pressed) == noErr)
        #expect(count == 2)
        controller.stop()
        center.unregisterClient(signature: DockShortcutController.signature)
    }
}
