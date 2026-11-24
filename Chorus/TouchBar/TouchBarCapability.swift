import AppKit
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
        let apps = NSWorkspace.shared.runningApplications
        for app in apps {
            let names = [
                app.localizedName,
                app.executableURL?.deletingPathExtension().lastPathComponent,
                app.bundleURL?.deletingPathExtension().lastPathComponent,
            ].compactMap { $0 }
            if names.contains(where: { Self.candidateServiceNames.contains($0) }) {
                return .observed
            }
        }
        return .notObserved
    }
}

@MainActor
enum TouchBarCapability {
    private static let knownPresentModels: Set<String> = [
        "MacBookPro17,1",
    ]

    static func probe(
        environment: any TouchBarEnvironmentReading,
        runtime: any TouchBarRuntimeInspecting
    ) -> TouchBarProbeReport {
        let model = environment.modelIdentifier()
        let hardware = classifyHardware(model: model)
        let service = environment.serviceObservation()
        let framework = runtime.frameworkState()
        let symbols = runtime.inspectSymbols()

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

        reasons.append("abiUnverified")

        var uniqueReasons: [String] = []
        var seen = Set<String>()
        for reason in reasons where seen.insert(reason).inserted {
            uniqueReasons.append(reason)
        }

        return TouchBarProbeReport(
            schemaVersion: 1,
            model: model,
            hardware: hardware,
            service: service,
            framework: framework,
            symbols: symbols,
            abiVerified: false,
            presentationAllowed: false,
            reasons: uniqueReasons
        )
    }

    private static func classifyHardware(model: String?) -> TouchBarHardware {
        guard let model else { return .unknown }
        if knownPresentModels.contains(model) {
            return .present
        }
        return .unknown
    }
}
