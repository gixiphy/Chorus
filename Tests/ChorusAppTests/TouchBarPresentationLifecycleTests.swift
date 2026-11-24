import Foundation
import Testing
@testable import Chorus

/// Fake presentation session that counts private-invocation attempts the way a
/// verified ABI bridge would. Production bridge stays disabled (`abiVerified=false`).
@MainActor
private final class FakePresentationSession {
    private let invoker: RecordingPresentationInvoker
    private(set) var isPresenting = false
    private var ownedTouchBar: AnyObject?
    private var shutDown = false
    var requiredCapabilitiesPresent = true

    var invocationAttempts: Int { invoker.invocationAttempts }

    init(invoker: RecordingPresentationInvoker = RecordingPresentationInvoker()) {
        self.invoker = invoker
    }

    func present(touchBar: AnyObject) -> TouchBarPresentationOutcome {
        guard !shutDown else {
            return .refused(reason: "shutDown")
        }
        guard requiredCapabilitiesPresent else {
            return .refused(reason: "requiredCapabilitiesMissing")
        }
        invoker.presentSystemModal(touchBar: touchBar, placement: 0, systemTrayItemIdentifier: nil)
        isPresenting = true
        ownedTouchBar = touchBar
        return .presented
    }

    func dismiss() -> TouchBarPresentationOutcome {
        guard isPresenting, let touchBar = ownedTouchBar else {
            return .alreadyIdle
        }
        invoker.dismissSystemModal(touchBar: touchBar)
        isPresenting = false
        ownedTouchBar = nil
        return .dismissed
    }

    /// Session invalidation / rival host / lock: drop our presentation only.
    func invalidateSession() {
        _ = dismiss()
    }

    func shutdown() {
        _ = dismiss()
        shutDown = true
        isPresenting = false
        ownedTouchBar = nil
    }
}

@MainActor
private final class RecordingPresentationInvoker: TouchBarPrivateInvoking {
    private(set) var invocationAttempts = 0

    func presentSystemModal(
        touchBar: AnyObject,
        placement: Int64,
        systemTrayItemIdentifier: String?
    ) {
        invocationAttempts += 1
    }

    func dismissSystemModal(touchBar: AnyObject) {
        invocationAttempts += 1
    }
}

@Suite("TouchBarPresentationLifecycle")
@MainActor
struct TouchBarPresentationLifecycleTests {
    @Test("disabledProductionBridgeNeverInvokes")
    func disabledProductionBridgeNeverInvokes() {
        let invoker = RecordingPresentationInvoker()
        let bridge = TouchBarPrivateBridge(invoker: invoker)
        let outcome = bridge.present(touchBar: NSObject())
        #expect(outcome == .refused(reason: TouchBarPrivateBridge.presentationDisabledReason))
        #expect(invoker.invocationAttempts == 0)
        #expect(bridge.dismiss() == .alreadyIdle)
        bridge.shutdown()
        #expect(invoker.invocationAttempts == 0)
    }

    @Test("fakePresentDismissIncrementsAttempts")
    func fakePresentDismissIncrementsAttempts() {
        let session = FakePresentationSession()
        #expect(session.invocationAttempts == 0)
        #expect(session.present(touchBar: NSObject()) == .presented)
        #expect(session.invocationAttempts == 1)
        #expect(session.dismiss() == .dismissed)
        #expect(session.invocationAttempts == 2)
    }

    @Test("repeatedDismissIsIdempotent")
    func repeatedDismissIsIdempotent() {
        let session = FakePresentationSession()
        #expect(session.present(touchBar: NSObject()) == .presented)
        #expect(session.dismiss() == .dismissed)
        #expect(session.dismiss() == .alreadyIdle)
        #expect(session.dismiss() == .alreadyIdle)
        #expect(session.invocationAttempts == 2)
    }

    @Test("sessionInvalidationDismissesOwnedOnly")
    func sessionInvalidationDismissesOwnedOnly() {
        let session = FakePresentationSession()
        #expect(session.present(touchBar: NSObject()) == .presented)
        session.invalidateSession()
        #expect(!session.isPresenting)
        #expect(session.dismiss() == .alreadyIdle)
        #expect(session.invocationAttempts == 2)
    }

    @Test("rivalHostStartupClearsWithoutRepresent")
    func rivalHostStartupClearsWithoutRepresent() {
        let session = FakePresentationSession()
        #expect(session.present(touchBar: NSObject()) == .presented)
        // Rival host appeared — pause ourselves; no auto re-present timer.
        session.invalidateSession()
        #expect(!session.isPresenting)
        #expect(session.invocationAttempts == 2)
    }

    @Test("shutdownIsIdempotentAndBlocksLaterPresent")
    func shutdownIsIdempotentAndBlocksLaterPresent() {
        let session = FakePresentationSession()
        #expect(session.present(touchBar: NSObject()) == .presented)
        session.shutdown()
        session.shutdown()
        #expect(session.present(touchBar: NSObject()) == .refused(reason: "shutDown"))
        #expect(session.invocationAttempts == 2)
    }

    @Test("missingRequiredCapabilitiesNeverInvokes")
    func missingRequiredCapabilitiesNeverInvokes() {
        let session = FakePresentationSession()
        session.requiredCapabilitiesPresent = false
        #expect(session.present(touchBar: NSObject()) == .refused(reason: "requiredCapabilitiesMissing"))
        #expect(session.invocationAttempts == 0)
    }
}
