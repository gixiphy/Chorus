import Carbon.HIToolbox
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockOverlayKeySession")
@MainActor
struct DockOverlayKeySessionTests {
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
        #expect(sessionCalls.last?.keyCode == DockOverlayKeySession.escapeKeyCode)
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
        let registered = registrar.registerCalls.count
        session.end()
        #expect(registrar.unregisterCount == registered)
        #expect(!session.isActive)
        session.end() // idempotent
        #expect(registrar.unregisterCount == registered)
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
        let successCount = registrar.registerCalls.count - 1 // one failed still appended
        session.end()
        #expect(registrar.unregisterCount == successCount)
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
}
