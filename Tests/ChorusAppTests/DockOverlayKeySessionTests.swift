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

    @Test("beginRegistersTwelveFunctionKeysAndEscapeWithoutModifiers")
    func beginRegistersTwelveFunctionKeysAndEscapeWithoutModifiers() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let tap = FakeEventTapInstalling()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            tapInstaller: tap,
            onFunctionKey: { _ in },
            onEscape: {},
            onMediaKey: { _ in }
        )
        session.begin(route: .carbonHotKeys)
        let sessionCalls = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
        }
        #expect(sessionCalls.count == 13)
        #expect(sessionCalls.allSatisfy { $0.modifiers == 0 })
        #expect(sessionCalls.map(\.id) == Array(1...13))

        // Hardcoded F1–F12 hardware key codes — swapping F2↔F3 must fail.
        let expectedFKeys = DockOverlayFixtures.functionKeyCodesF1ThroughF12
        #expect(expectedFKeys.count == 12)
        #expect(expectedFKeys[1] == 120) // F2
        #expect(expectedFKeys[2] == 99) // F3
        for (index, call) in sessionCalls.prefix(12).enumerated() {
            #expect(call.keyCode == expectedFKeys[index])
        }
        // F2 must not accidentally receive F3's key code.
        #expect(sessionCalls[1].keyCode != 99)
        #expect(sessionCalls[1].keyCode == 120)
        #expect(sessionCalls.last?.keyCode == expectedEscapeKeyCode)
        #expect(session.isActive)
        session.end()
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("endUnregistersEverythingItRegistered")
    func endUnregistersEverythingItRegistered() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let tap = FakeEventTapInstalling()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            tapInstaller: tap,
            onFunctionKey: { _ in },
            onEscape: {},
            onMediaKey: { _ in }
        )
        session.begin(route: .carbonHotKeys)
        let registered = registrar.registeredRefs
        #expect(registered.count == 13)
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
        let tap = FakeEventTapInstalling()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            tapInstaller: tap,
            onFunctionKey: { _ in },
            onEscape: {},
            onMediaKey: { _ in }
        )
        session.begin(route: .carbonHotKeys)
        #expect(session.failedIDs.keys.contains(5))
        #expect(session.sessionFailedFunctionKeys == [5])
        let successRefs = registrar.registeredRefs
        session.end()
        #expect(registrar.unregisterCount == successRefs.count)
        #expect(Set(registrar.unregisteredRefs) == Set(successRefs))
        #expect(!session.isActive)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("mediaRouteInstallsTapOnlyWhileOpen")
    func mediaRouteInstallsTapOnlyWhileOpen() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let tap = FakeEventTapInstalling()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            tapInstaller: tap,
            onFunctionKey: { _ in },
            onEscape: {},
            onMediaKey: { _ in }
        )
        session.begin(route: .carbonHotKeys)
        #expect(tap.installCount == 0)
        session.end()
        session.begin(route: .carbonPlusMediaKeyTap)
        #expect(tap.installCount == 1)
        #expect(tap.isInstalled)
        session.end()
        #expect(tap.removeCount == 1)
        #expect(!tap.isInstalled)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }

    @Test("digitHotKeysRegisteredOnlyWhileOpen")
    func digitHotKeysRegisteredOnlyWhileOpen() {
        let center = HotKeyCenter()
        let registrar = RecordingDockHotKeyRegistrar()
        let tap = FakeEventTapInstalling()
        let session = DockOverlayKeySession(
            center: center,
            registrar: registrar.make(),
            tapInstaller: tap,
            onFunctionKey: { _ in },
            onEscape: {},
            onMediaKey: { _ in }
        )
        // Default digitCount=0 must NOT register digits — call site must pass count.
        session.begin(route: .carbonHotKeys)
        let withoutDigits = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && DockOverlayKeyCodes.digitKeyCodes.contains($0.keyCode)
        }
        #expect(withoutDigits.isEmpty)
        session.end()

        session.begin(route: .carbonHotKeys, digitCount: 10)
        let digitCalls = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && DockOverlayKeyCodes.digitKeyCodes.contains($0.keyCode)
        }
        #expect(digitCalls.count == 10)
        #expect(digitCalls.map(\.keyCode) == DockOverlayKeyCodes.digitKeyCodes)
        #expect(digitCalls.allSatisfy { $0.modifiers == 0 })
        let refsBeforeEnd = registrar.registeredRefs
        session.end()
        #expect(registrar.unregisterCount >= refsBeforeEnd.count)
        #expect(!session.isActive)
        let afterEnd = registrar.registerCalls.filter {
            $0.signature == HotKeyCenter.dockOverlaySessionSignature
                && DockOverlayKeyCodes.digitKeyCodes.contains($0.keyCode)
        }
        // No new digit registrations after end — only the ones from begin.
        #expect(afterEnd.count == 10)
        center.unregisterClient(signature: DockOverlayKeySession.signature)
    }
}
