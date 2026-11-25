import Foundation

public enum DockOverlayKeyRoute: String, Codable, Sendable {
    case carbonHotKeys
    case carbonPlusMediaKeyTap
}

public enum DockOverlayPermission: String, Sendable, Hashable {
    case accessibility
    case inputMonitoring
}

public struct DockOverlayPermissionDecision: Equatable, Sendable {
    public var required: Set<DockOverlayPermission>
    public var missing: Set<DockOverlayPermission>

    public var canOpen: Bool { missing.isEmpty }

    public init(required: Set<DockOverlayPermission>, missing: Set<DockOverlayPermission>) {
        self.required = required
        self.missing = missing
    }
}

public enum DockOverlayPermissionPolicy {
    public static func decide(
        route: DockOverlayKeyRoute,
        accessibilityTrusted: Bool,
        tapCreationFailed: Bool = false,
        triggerRequiresAccessibility: Bool = false
    ) -> DockOverlayPermissionDecision {
        var required: Set<DockOverlayPermission> = []
        var missing: Set<DockOverlayPermission> = []

        if triggerRequiresAccessibility {
            required.insert(.accessibility)
            if !accessibilityTrusted {
                missing.insert(.accessibility)
            }
        }

        switch route {
        case .carbonHotKeys:
            break
        case .carbonPlusMediaKeyTap:
            required.insert(.accessibility)
            if !accessibilityTrusted {
                missing.insert(.accessibility)
            }
            if tapCreationFailed {
                required.insert(.inputMonitoring)
                missing.insert(.inputMonitoring)
            }
        }

        return DockOverlayPermissionDecision(required: required, missing: missing)
    }
}
