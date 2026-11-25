import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayPermissionPolicy")
struct DockOverlayPermissionPolicyTests {
    @Test("carbonRouteNeedsNoPermission")
    func carbonRouteNeedsNoPermission() {
        let decision = DockOverlayPermissionPolicy.decide(
            route: .carbonHotKeys,
            accessibilityTrusted: false
        )
        #expect(decision.required.isEmpty)
        #expect(decision.missing.isEmpty)
        #expect(decision.canOpen)
    }

    @Test("mediaKeyRouteRequiresAccessibility")
    func mediaKeyRouteRequiresAccessibility() {
        let decision = DockOverlayPermissionPolicy.decide(
            route: .carbonPlusMediaKeyTap,
            accessibilityTrusted: true
        )
        #expect(decision.required == [.accessibility])
        #expect(decision.missing.isEmpty)
        #expect(decision.canOpen)
    }

    @Test("missingPermissionBlocksOpen")
    func missingPermissionBlocksOpen() {
        let decision = DockOverlayPermissionPolicy.decide(
            route: .carbonPlusMediaKeyTap,
            accessibilityTrusted: false
        )
        #expect(decision.missing == [.accessibility])
        #expect(!decision.canOpen)
    }

    @Test("grantedPermissionAllowsOpen")
    func grantedPermissionAllowsOpen() {
        let decision = DockOverlayPermissionPolicy.decide(
            route: .carbonPlusMediaKeyTap,
            accessibilityTrusted: true,
            tapCreationFailed: false
        )
        #expect(decision.canOpen)

        let failed = DockOverlayPermissionPolicy.decide(
            route: .carbonPlusMediaKeyTap,
            accessibilityTrusted: true,
            tapCreationFailed: true
        )
        #expect(failed.missing.contains(.inputMonitoring))
        #expect(!failed.canOpen)
    }

    @Test("fnTriggerRequiresAccessibilityEvenOnCarbonRoute")
    func fnTriggerRequiresAccessibilityEvenOnCarbonRoute() {
        let missing = DockOverlayPermissionPolicy.decide(
            route: .carbonHotKeys,
            accessibilityTrusted: false,
            triggerRequiresAccessibility: true
        )
        #expect(missing.required == [.accessibility])
        #expect(missing.missing == [.accessibility])
        #expect(!missing.canOpen)

        let granted = DockOverlayPermissionPolicy.decide(
            route: .carbonHotKeys,
            accessibilityTrusted: true,
            triggerRequiresAccessibility: true
        )
        #expect(granted.canOpen)
    }
}
