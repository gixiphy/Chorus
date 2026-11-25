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
        tapCreationFailed: Bool = false
    ) -> DockOverlayPermissionDecision {
        switch route {
        case .carbonHotKeys:
            return DockOverlayPermissionDecision(required: [], missing: [])
        case .carbonPlusMediaKeyTap:
            var required: Set<DockOverlayPermission> = [.accessibility]
            var missing: Set<DockOverlayPermission> = []
            if !accessibilityTrusted {
                missing.insert(.accessibility)
            }
            if tapCreationFailed {
                required.insert(.inputMonitoring)
                missing.insert(.inputMonitoring)
            }
            return DockOverlayPermissionDecision(required: required, missing: missing)
        }
    }
}
