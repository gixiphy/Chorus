import ApplicationServices
import Carbon.HIToolbox
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockOverlayKeySession")
@MainActor
struct DockOverlayKeySessionTests {
    /// Hardcoded Esc keyCode — must not read `DockOverlayKeySession.escapeKeyCode`.
    private let expectedEscapeKeyCode: UInt32 = 53

    @Test("keyCodesMatchCarbonANSIConstants")
    func keyCodesMatchCarbonANSIConstants() {
        let expected: [(String, Int)] = [
            ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4),
            ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8),
            ("9", kVK_ANSI_9), ("0", kVK_ANSI_0),
            ("q", kVK_ANSI_Q), ("w", kVK_ANSI_W), ("e", kVK_ANSI_E), ("r", kVK_ANSI_R),
            ("t", kVK_ANSI_T), ("y", kVK_ANSI_Y), ("u", kVK_ANSI_U), ("i", kVK_ANSI_I),
            ("o", kVK_ANSI_O), ("p", kVK_ANSI_P),
            ("a", kVK_ANSI_A), ("s", kVK_ANSI_S), ("d", kVK_ANSI_D), ("f", kVK_ANSI_F),
            ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K),
            ("l", kVK_ANSI_L),
            ("z", kVK_ANSI_Z), ("x", kVK_ANSI_X), ("c", kVK_ANSI_C), ("v", kVK_ANSI_V),
            ("b", kVK_ANSI_B), ("n", kVK_ANSI_N), ("m", kVK_ANSI_M),
        ]
        #expect(expected.count == 36)
        for (index, pair) in expected.enumerated() {
            let key = DockOverlayKeyboardOrder.keys[index]
            #expect(key.label == pair.0)
            #expect(key.keyCode == UInt32(pair.1))
        }
    }

    @Test("beginRegistersOnlyKeyCountPlusEscape")
    func beginRegistersOnlyKeyCountPlusEscape() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            onKey: { _ in },
            onEscape: {}
        )
        session.begin(keyCount: 10)
        let sessionCalls = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }
        #expect(sessionCalls.count == 11)
        #expect(sessionCalls.allSatisfy { $0.modifiers == 0 })
        #expect(sessionCalls.map(\.id) == Array(1...10) + [100])
        #expect(sessionCalls.last?.keyCode == expectedEscapeKeyCode)
        #expect(sessionCalls.last?.id == 100)
        for (index, call) in sessionCalls.prefix(10).enumerated() {
            #expect(call.keyCode == DockOverlayKeyboardOrder.keys[index].keyCode)
        }
        #expect(session.isActive)
        session.end()
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("endUnregistersEverythingItRegistered")
    func endUnregistersEverythingItRegistered() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            onKey: { _ in },
            onEscape: {}
        )
        session.begin(keyCount: 36)
        let registered = registrar.registeredRefs
        #expect(registered.count == 37)
        session.end()
        #expect(registrar.unregisterCount == registered.count)
        #expect(Set(registrar.unregisteredRefs) == Set(registered))
        #expect(!session.isActive)
        session.end() // idempotent
        #expect(registrar.unregisterCount == registered.count)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("partialRegistrationFailureStillEndsClean")
    func partialRegistrationFailureStillEndsClean() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        registrar.failIDs = [5]
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            onKey: { _ in },
            onEscape: {}
        )
        session.begin(keyCount: 12)
        #expect(session.failedIDs.keys.contains(5))
        #expect(session.sessionFailedFunctionKeys == [5])
        let successRefs = registrar.registeredRefs
        session.end()
        #expect(registrar.unregisterCount == successRefs.count)
        #expect(Set(registrar.unregisteredRefs) == Set(successRefs))
        #expect(!session.isActive)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("letterAndDigitHotKeysRegisteredOnlyWhileOpen")
    func letterAndDigitHotKeysRegisteredOnlyWhileOpen() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            onKey: { _ in },
            onEscape: {}
        )
        session.begin(keyCount: 0)
        let withoutKeys = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && $0.id != 100
        }
        #expect(withoutKeys.isEmpty)
        session.end()

        session.begin(keyCount: 36)
        let keyCalls = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && $0.id != 100
        }
        #expect(keyCalls.count == 36)
        #expect(keyCalls.map(\.keyCode) == DockOverlayKeyboardOrder.keys.map(\.keyCode))
        #expect(keyCalls.allSatisfy { $0.modifiers == 0 })
        let refsBeforeEnd = registrar.registeredRefs
        session.end()
        #expect(registrar.unregisterCount >= refsBeforeEnd.count)
        #expect(!session.isActive)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("noFunctionKeyHotKeysEverRegistered")
    func noFunctionKeyHotKeysEverRegistered() {
        let fKeyCodes: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            onKey: { _ in },
            onEscape: {}
        )
        session.begin(keyCount: 36)
        let sessionCalls = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }
        #expect(sessionCalls.allSatisfy { !fKeyCodes.contains($0.keyCode) })
        session.end()
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }
}

// MARK: - b148 formal Carbon registration / event path

@Suite("DockOverlayKeySession.Carbon")
@MainActor
struct DockOverlayKeySessionCarbonTests {
    private let fKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
    ]

    @Test("realCarbonRegistrationForAll36WhileOpenOnly")
    func realCarbonRegistrationForAll36WhileOpenOnly() throws {
        let center = HotKeyCenter()
        let session = DockOverlayKeySession(
            center: center,
            registrar: .carbon,
            onKey: { _ in },
            onEscape: {}
        )
        defer {
            session.end()
            center.unregisterClient(signature: DockOverlayKeySession.signature)
        }

        #expect(session.begin(keyCount: 36))
        #expect(session.failedIDs.isEmpty)
        #expect(session.isActive)
        session.end()
        #expect(!session.isActive)

        // After end, the same keyCodes must be free to register again.
        var refs: [EventHotKeyRef] = []
        defer {
            for ref in refs { UnregisterEventHotKey(ref) }
        }
        for key in DockOverlayKeyboardOrder.keys {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5445_5354, id: UInt32(key.slot + 1))
            let status = RegisterEventHotKey(
                key.keyCode,
                0,
                id,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            #expect(status == noErr, "key \(key.label) status=\(status)")
            if status == noErr, let ref {
                refs.append(ref)
            }
        }
    }

    @Test(
        "carbonHotKeyEventThroughInstalledHandlerActivatesSlot",
        arguments: [0, 9, 10, 19, 20, 28, 29, 35]
    )
    func carbonHotKeyEventThroughInstalledHandlerActivatesSlot(slot: Int) async throws {
        let entries = DockOverlayFixtures.manyEntries(36)
        var performed: [DockAppEntry] = []
        let center = HotKeyCenter()
        let presenter = FakeDockOverlayPresenter()
        let fnTrigger = FakeFnTriggerInstalling()
        let controller = DockOverlayController(
            center: center,
            registrar: .carbon,
            presenter: presenter,
            clock: ManualOverlayClock(),
            permissions: FakePermissionChecking(trusted: true),
            fnTriggerInstaller: fnTrigger,
            entriesProvider: { (entries, 1) },
            perform: { entry in
                performed.append(entry)
                return .activated
            },
            notice: { _ in }
        )
        defer { controller.shutdown() }
        controller.apply(settings: .default, isPrimaryInstance: true)

        // Closed: formal event must not perform.
        try sendHotKeyPressed(signature: DockOverlayKeySession.signature, id: UInt32(slot + 1))
        await Task.yield()
        #expect(performed.isEmpty)

        fnTrigger.emit()
        #expect(controller.sessionIsActive)
        #expect(presenter.isVisible)

        try sendHotKeyPressed(signature: DockOverlayKeySession.signature, id: UInt32(slot + 1))
        for _ in 0..<50 {
            if !performed.isEmpty { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(performed.count == 1)
        #expect(performed.first?.displayName == entries[slot].displayName)
    }

    @Test("noFunctionKeyHotKeysEverRegisteredOnCarbon")
    func noFunctionKeyHotKeysEverRegisteredOnCarbon() {
        let center = HotKeyCenter()
        let wrapped = RecordingForwardingRegistrar()
        let session = DockOverlayKeySession(
            center: center,
            registrar: wrapped.make(),
            onKey: { _ in },
            onEscape: {}
        )
        defer {
            session.end()
            center.unregisterClient(signature: DockOverlayKeySession.signature)
        }
        session.begin(keyCount: 36)
        #expect(wrapped.registerCalls.allSatisfy { !fKeyCodes.contains($0.keyCode) })
        #expect(session.failedIDs.isEmpty)
        session.end()
    }

    @Test(
        "postedKeyDownTriggersSessionHotKey",
        .enabled(if: AXIsProcessTrusted() && ProcessInfo.processInfo.environment["CHORUS_TEST_POST_KEYS"] == "1")
    )
    func postedKeyDownTriggersSessionHotKey() async throws {
        var hit = false
        let center = HotKeyCenter()
        let session = DockOverlayKeySession(
            center: center,
            registrar: .carbon,
            onKey: { slot in if slot == 10 { hit = true } },
            onEscape: {}
        )
        defer {
            session.end()
            center.unregisterClient(signature: DockOverlayKeySession.signature)
        }
        session.begin(keyCount: 36)
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(kVK_ANSI_Q),
            keyDown: true
        )
        keyDown?.post(tap: .cghidEventTap)
        for _ in 0..<100 {
            if hit { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(hit)
    }

    private func sendHotKeyPressed(signature: OSType, id: UInt32) throws {
        var event: EventRef?
        let status = CreateEvent(
            nil,
            OSType(kEventClassKeyboard),
            UInt32(kEventHotKeyPressed),
            0,
            EventAttributes(0),
            &event
        )
        try #require(status == noErr)
        let eventRef = try #require(event)
        var hotKeyID = EventHotKeyID(signature: signature, id: id)
        let setStatus = SetEventParameter(
            eventRef,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size,
            &hotKeyID
        )
        try #require(setStatus == noErr)
        let sendStatus = SendEventToEventTarget(eventRef, GetEventDispatcherTarget())
        ReleaseEvent(eventRef)
        try #require(sendStatus == noErr || sendStatus == OSStatus(eventNotHandledErr) || sendStatus == noErr)
        _ = sendStatus
    }
}

@MainActor
final class RecordingForwardingRegistrar {
    struct Call: Equatable {
        var keyCode: UInt32
        var modifiers: UInt32
        var signature: OSType
        var id: UInt32
    }

    var registerCalls: [Call] = []

    func make() -> DockHotKeyRegistering {
        DockHotKeyRegistering(
            register: { [self] keyCode, modifiers, id in
                registerCalls.append(
                    Call(keyCode: keyCode, modifiers: modifiers, signature: id.signature, id: id.id)
                )
                return DockHotKeyRegistering.carbon.register(keyCode, modifiers, id)
            },
            unregister: { ref in
                DockHotKeyRegistering.carbon.unregister(ref)
            }
        )
    }
}
