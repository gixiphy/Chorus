import Foundation

// Offline Touch Bar capability probe. Emits one JSON report to stdout and
// always exits 0 when probing succeeds — including when capability is absent.
// Does not accept presentation or hardware-override flags, and does not start AppState.

MainActor.assumeIsolated {
    let runtime = TouchBarPrivateBridge()
    defer { runtime.shutdown() }

    let report = TouchBarCapability.probe(
        environment: TouchBarSystemEnvironment(),
        runtime: runtime
    )

    do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(report)
        if let json = String(data: data, encoding: .utf8) {
            print(json)
        } else {
            fputs("touchbar-probe: failed to encode UTF-8 JSON\n", stderr)
            exit(1)
        }
    } catch {
        fputs("touchbar-probe: \(error)\n", stderr)
        exit(1)
    }
}
