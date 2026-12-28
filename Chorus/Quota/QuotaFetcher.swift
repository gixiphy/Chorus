import ChorusCore
import Foundation

/// 用官方 CLI 查一次額度。原始輸出只在記憶體解析，不寫檔、不寫診斷紀錄。
struct QuotaFetcher: Sendable {
    enum Target: Sendable, Equatable {
        case executable(URL)
        case unavailable(QuotaFailure)
    }

    var timeout: Duration = .seconds(30)

    static func engineID(for service: QuotaService) -> String? {
        switch service {
        case .heavy: nil
        case .cursor: "grok"
        case .claude: "claude"
        case .codex: "codex"
        case .antigravity: "agy"
        case .opencode: "opencode"
        }
    }

    @MainActor
    static func targets(from registry: AdviceEngineRegistry) -> [QuotaService: Target] {
        var targets: [QuotaService: Target] = [:]
        for service in QuotaService.fetchable {
            guard let id = engineID(for: service) else { continue }
            if !registry.isEnabled(id) {
                targets[service] = .unavailable(.disabled)
            } else if let engine = registry.detected.first(where: { $0.id == id }) {
                targets[service] = .executable(engine.url)
            } else {
                targets[service] = .unavailable(.notInstalled)
            }
        }
        return targets
    }

    func fetchAll(_ targets: [QuotaService: Target]) async -> [QuotaService: Result<QuotaSample, QuotaFailure>] {
        await withTaskGroup(of: (QuotaService, Result<QuotaSample, QuotaFailure>).self) { group in
            for service in QuotaService.fetchable {
                let target = targets[service] ?? .unavailable(.notInstalled)
                group.addTask { (service, await fetch(service, target: target)) }
            }
            var results: [QuotaService: Result<QuotaSample, QuotaFailure>] = [:]
            for await (service, result) in group { results[service] = result }
            return results
        }
    }

    func fetch(_ service: QuotaService, target: Target) async -> Result<QuotaSample, QuotaFailure> {
        guard service != .heavy else { return .failure(.unsupported) }
        let executable: URL
        switch target {
        case let .unavailable(reason): return .failure(reason)
        case let .executable(url): executable = url
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chorus-quota-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return .failure(.commandFailed)
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let invocation = Self.invocation(for: service)
        let isCodex = service == .codex
        do {
            let output = try await CLIProcessRunner.run(
                executable: executable,
                arguments: invocation.arguments,
                stdin: isCodex ? QuotaParser.codexRequest : nil,
                timeout: timeout,
                extraEnvironment: invocation.environment,
                session: AIMemoryMarker.Session(directory: directory, project: "chorus-quota"),
                isComplete: { isCodex ? QuotaParser.codexResponseComplete($0) : AdviceOutputCodec.looksLikeCompleteJSONObject($0) },
                keepStdinOpen: isCodex
            )
            let parsed = QuotaParser.parse(service, stdout: output.stdout, now: Date())
            if isCodex, QuotaParser.codexResponseComplete(output.stdout) { return parsed }
            if output.status != 0 { return .failure(Self.failure(for: output)) }
            return parsed
        } catch AdviceError.timedOut {
            return .failure(.timedOut)
        } catch {
            return .failure(.commandFailed)
        }
    }

    static func invocation(for service: QuotaService) -> (arguments: [String], environment: [String: String]) {
        switch service {
        case .heavy: ([], [:])
        case .codex: (["app-server"], [:])
        case .claude:
            (["-p", "/usage", "--output-format", "json", "--setting-sources", "", "--strict-mcp-config",
              "--no-session-persistence", "--settings", #"{"disableAllHooks":true}"#], [:])
        case .antigravity: (["usage", "--json"], ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
        case .cursor: (["usage", "--json"], [:])
        case .opencode: (["api", "experimental.usage.limits"], [:])
        }
    }

    private static func failure(for output: CLIProcessRunner.Output) -> QuotaFailure {
        let text = (output.stderr + "\n" + output.stdout).lowercased()
        let markers = ["not logged in", "login", "log in", "sign in", "unauthorized", "authentication"]
        return markers.contains(where: text.contains) ? .notLoggedIn : .commandFailed
    }
}
