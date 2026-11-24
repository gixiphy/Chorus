import AppKit
import Foundation

// Minimal offline presentation probe. Does NOT call private present/dismiss.
// Compile together with TouchBarCapability.swift + TouchBarPrivateBridge.swift
// using `-parse-as-library`.

@main
enum TouchBarPresentationProbeMain {
    static func main() {
        MainActor.assumeIsolated {
            let environment = TouchBarSystemEnvironment()
            let bridge = TouchBarPrivateBridge()
            defer { bridge.shutdown() }
            let report = TouchBarCapability.probe(environment: environment, runtime: bridge)
            let presentOutcome = bridge.present(touchBar: NSObject())
            let payload: [String: Any] = [
                "schemaVersion": report.schemaVersion,
                "model": report.model as Any,
                "hardware": report.hardware.rawValue,
                "service": report.service.rawValue,
                "framework": report.framework.rawValue,
                "abiVerified": report.abiVerified,
                "presentationAllowed": report.presentationAllowed,
                "bridgeAbiVerified": TouchBarPrivateBridge.abiVerified,
                "presentOutcome": String(describing: presentOutcome),
                "invocationAttempts": bridge.invocationAttempts,
                "reasons": report.reasons,
                "note": "Presentation stays disabled: no pinned private ABI; M1 gate deferred to Fi evening test.",
            ]
            guard JSONSerialization.isValidJSONObject(payload),
                  let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                  let text = String(data: data, encoding: .utf8)
            else {
                fputs("failed to encode presentation probe JSON\n", stderr)
                exit(1)
            }
            print(text)
            if case .refused = presentOutcome, bridge.invocationAttempts == 0, !TouchBarPrivateBridge.abiVerified {
                exit(0)
            }
            fputs("unexpected presentation probe state\n", stderr)
            exit(2)
        }
    }
}
