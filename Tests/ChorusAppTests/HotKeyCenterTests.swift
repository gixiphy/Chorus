import Carbon.HIToolbox
import Foundation
import Testing
@testable import Chorus

@Suite("HotKeyCenter")
@MainActor
struct HotKeyCenterTests {
    @Test("sameIDDifferentSignaturesDispatchSeparately")
    func sameIDDifferentSignaturesDispatchSeparately() {
        let center = HotKeyCenter()
        var windowHits = 0
        var dockHits = 0
        center.registerClient(signature: HotKeyCenter.windowSignature) { id in
            if id.id == 1 { windowHits += 1 }
        }
        center.registerClient(signature: HotKeyCenter.dockSignature) { id in
            if id.id == 1 { dockHits += 1 }
        }

        let windowEvent = HotKeyCenterID(
            signature: HotKeyCenter.windowSignature,
            id: 1,
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let dockEvent = HotKeyCenterID(
            signature: HotKeyCenter.dockSignature,
            id: 1,
            eventKind: UInt32(kEventHotKeyPressed)
        )
        #expect(center.dispatch(windowEvent) == noErr)
        #expect(center.dispatch(dockEvent) == noErr)
        #expect(windowHits == 1)
        #expect(dockHits == 1)
        #expect(
            center.dispatch(
                HotKeyCenterID(signature: 0xDEAD_BEEF, id: 1, eventKind: UInt32(kEventHotKeyPressed))
            ) == OSStatus(eventNotHandledErr)
        )
        center.unregisterClient(signature: HotKeyCenter.windowSignature)
        #expect(center.isInstalled)
        center.unregisterClient(signature: HotKeyCenter.dockSignature)
        #expect(!center.isInstalled)
    }

    @Test("stoppingOneClientKeepsTheOther")
    func stoppingOneClientKeepsTheOther() {
        let center = HotKeyCenter()
        center.registerClient(signature: HotKeyCenter.windowSignature) { _ in }
        center.registerClient(signature: HotKeyCenter.dockSignature) { _ in }
        center.unregisterClient(signature: HotKeyCenter.windowSignature)
        #expect(center.isInstalled)
        center.unregisterClient(signature: HotKeyCenter.dockSignature)
        #expect(!center.isInstalled)
    }

    @Test("signaturesAreDistinct")
    func signaturesAreDistinct() {
        #expect(HotKeyCenter.windowSignature == 0x4348_574D)
        #expect(HotKeyCenter.dockSignature == 0x4348_444B)
        #expect(HotKeyCenter.dockOverlayTriggerSignature == 0x4348_4454) // 'CHDT'
        #expect(HotKeyCenter.dockOverlaySessionSignature == 0x4348_4453) // 'CHDS'
        let all = [
            HotKeyCenter.windowSignature,
            HotKeyCenter.dockSignature,
            HotKeyCenter.dockOverlayTriggerSignature,
            HotKeyCenter.dockOverlaySessionSignature,
        ]
        #expect(Set(all).count == all.count)
    }
}
