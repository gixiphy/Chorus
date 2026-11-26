import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayPermissionPolicy")
struct DockOverlayPermissionPolicyTests {
    @Test("carbonRouteNeedsNoPermission")
    func carbonRouteNeedsNoPermission() {
        let decision = DockOverlayPermissionPolicy.decide(
            accessibilityTrusted: false
        )
        #expect(decision.required.isEmpty)
        #expect(decision.missing.isEmpty)
        #expect(decision.canOpen)
    }

    @Test("fnTriggerRequiresAccessibility")
    func fnTriggerRequiresAccessibility() {
        let missing = DockOverlayPermissionPolicy.decide(
            accessibilityTrusted: false,
            triggerRequiresAccessibility: true
        )
        #expect(missing.required == [.accessibility])
        #expect(missing.missing == [.accessibility])
        #expect(!missing.canOpen)

        let granted = DockOverlayPermissionPolicy.decide(
            accessibilityTrusted: true,
            triggerRequiresAccessibility: true
        )
        #expect(granted.canOpen)
    }

    @Test("tapCreationFailedRequiresInputMonitoring")
    func tapCreationFailedRequiresInputMonitoring() {
        let failed = DockOverlayPermissionPolicy.decide(
            accessibilityTrusted: true,
            tapCreationFailed: true,
            triggerRequiresAccessibility: true
        )
        #expect(failed.missing.contains(.inputMonitoring))
        #expect(!failed.canOpen)
    }
}
