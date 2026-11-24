import AppKit
import ChorusCore
import Foundation

enum TouchBarHardware: String, Codable, Sendable {
    case present
    case absent
    case unknown
}

enum TouchBarService: String, Codable, Sendable {
    case observed
    case notObserved
    case unknown
}

enum TouchBarProbeState: String, Codable, Sendable {
    case present
    case missing
    case unknown
}

struct TouchBarSymbolObservation: Codable, Equatable, Sendable {
    var name: String
    var required: Bool
    var state: TouchBarProbeState
    var typeEncoding: String?
}

struct TouchBarProbeReport: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var model: String?
    var hardware: TouchBarHardware
    var service: TouchBarService
    var framework: TouchBarProbeState
    var symbols: [TouchBarSymbolObservation]
    var abiVerified: Bool
    var presentationAllowed: Bool
    var reasons: [String]
}

protocol TouchBarEnvironmentReading {
    func modelIdentifier() -> String?
    func serviceObservation() -> TouchBarService
}

/// Fallible running-application name source for service observation.
/// Production wraps `NSWorkspace`; tests inject failures so `.unknown` is reachable.
protocol TouchBarRunningApplicationReading {
    /// Returns candidate process/app names. Throws when the underlying read fails.
    func runningApplicationNames() throws -> [String]
}

enum TouchBarRunningApplicationReadError: Error, Equatable {
    case enumerationFailed
}

struct TouchBarWorkspaceRunningApps: TouchBarRunningApplicationReading {
    func runningApplicationNames() throws -> [String] {
        // `NSWorkspace.runningApplications` itself does not throw today; keep this
        // seam so a future/platform failure maps to `.unknown` instead of crashing.
        let apps = NSWorkspace.shared.runningApplications
        var names: [String] = []
        names.reserveCapacity(apps.count * 3)
        for app in apps {
            if let localized = app.localizedName {
                names.append(localized)
            }
            if let executable = app.executableURL?.deletingPathExtension().lastPathComponent {
                names.append(executable)
            }
            if let bundle = app.bundleURL?.deletingPathExtension().lastPathComponent {
                names.append(bundle)
            }
        }
        return names
    }
}

@MainActor
protocol TouchBarRuntimeInspecting {
    func frameworkState() -> TouchBarProbeState
    func inspectSymbols() -> [TouchBarSymbolObservation]
    func shutdown()
}

/// Production environment reader for offline probe / diagnostics.
struct TouchBarSystemEnvironment: TouchBarEnvironmentReading {
    private static let candidateServiceNames: Set<String> = [
        "TouchBarServer",
        "ControlStrip",
    ]

    var runningApplications: any TouchBarRunningApplicationReading

    init(runningApplications: any TouchBarRunningApplicationReading = TouchBarWorkspaceRunningApps()) {
        self.runningApplications = runningApplications
    }

    func modelIdentifier() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return nil
        }
        return String(cString: buffer)
    }

    func serviceObservation() -> TouchBarService {
        let names: [String]
        do {
            names = try runningApplications.runningApplicationNames()
        } catch {
            return .unknown
        }
        if names.contains(where: { Self.candidateServiceNames.contains($0) }) {
            return .observed
        }
        return .notObserved
    }
}

enum TouchBarPresentationPolicy {
    /// Presentation requires hardware + framework + required symbols + an injected route.
    static func allows(
        hardware: TouchBarHardware,
        framework: TouchBarProbeState,
        requiredSymbolsOK: Bool,
        route: TouchBarABIRoute?
    ) -> Bool {
        hardware == .present
            && framework == .present
            && requiredSymbolsOK
            && route != nil
    }
}

@MainActor
enum TouchBarCapability {
    private static let knownPresentModels: Set<String> = [
        "MacBookPro17,1",
    ]

    static func probe(
        environment: any TouchBarEnvironmentReading,
        runtime: any TouchBarRuntimeInspecting,
        route: TouchBarABIRoute? = nil,
        hardwareOverride: DockHardwareOverride = .automatic
    ) -> TouchBarProbeReport {
        let model = environment.modelIdentifier()
        let hardware = classifyHardware(model: model, override: hardwareOverride)
        let service = environment.serviceObservation()
        let framework = runtime.frameworkState()
        let symbols = runtime.inspectSymbols()
        let requiredOK = symbols.filter(\.required).allSatisfy { $0.state == .present }

        var reasons: [String] = []
        switch hardware {
        case .absent:
            reasons.append("hardwareAbsent")
        case .unknown:
            reasons.append("hardwareUnknown")
        case .present:
            break
        }

        switch service {
        case .notObserved:
            reasons.append("serviceNotObserved")
        case .unknown:
            reasons.append("serviceUnknown")
        case .observed:
            break
        }

        switch framework {
        case .missing:
            reasons.append("frameworkMissing")
        case .unknown:
            reasons.append("frameworkUnknown")
        case .present:
            break
        }

        for symbol in symbols where symbol.required {
            switch symbol.state {
            case .missing:
                reasons.append("missing:\(symbol.name)")
            case .unknown:
                reasons.append("unknown:\(symbol.name)")
            case .present:
                break
            }
        }

        if route == nil {
            reasons.append("abiUnverified")
        }

        var uniqueReasons: [String] = []
        var seen = Set<String>()
        for reason in reasons where seen.insert(reason).inserted {
            uniqueReasons.append(reason)
        }

        let presentationAllowed = TouchBarPresentationPolicy.allows(
            hardware: hardware,
            framework: framework,
            requiredSymbolsOK: requiredOK,
            route: route
        )

        return TouchBarProbeReport(
            schemaVersion: 1,
            model: model,
            hardware: hardware,
            service: service,
            framework: framework,
            symbols: symbols,
            abiVerified: route != nil,
            presentationAllowed: presentationAllowed,
            reasons: uniqueReasons
        )
    }

    private static func classifyHardware(
        model: String?,
        override: DockHardwareOverride
    ) -> TouchBarHardware {
        switch override {
        case .treatAsPresent:
            return .present
        case .treatAsAbsent:
            return .absent
        case .automatic:
            guard let model else { return .unknown }
            if knownPresentModels.contains(model) {
                return .present
            }
            return .unknown
        }
    }
}
