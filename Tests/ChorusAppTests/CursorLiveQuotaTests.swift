import ChorusCore
import Foundation
import Testing
@testable import Chorus

/// 交件前的實機檢查。預設不跑；只有 `CHORUS_LIVE_CURSOR=1` 才讀本機登入。
/// 只印比對結果、狀態與額度列，不印 id、信箱、cookie 或權杖。
@Suite("Cursor 實機額度")
struct CursorLiveQuotaTests {
    @Test(
        "正式取數只印相符與額度列",
        .enabled(if: ProcessInfo.processInfo.environment["CHORUS_LIVE_CURSOR"] == "1")
    )
    func liveRows() async throws {
        let cli = try #require(grokCLI())
        let whoami = try await run(cli, ["whoami", "--format", "json"])
        let cliID = try #require(QuotaParser.identity(.cursor, stdout: whoami))
        let cliEmail = QuotaParser.cursorEmail(whoami)
        let config = CursorWebQuota.readConfig(
            FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cursor/cli-config.json")
        )
        let chrome = ChromeSharedLogins()
        let cookie = try #require(chrome.bundle().cursor.compactMap { try? $0.get() }.first)
        let quota = CursorWebQuota(chrome: chrome)
        let session = quota.makeSession()
        defer { session.invalidateAndCancel() }
        let me = await quota.send(CursorWebQuota.request(CursorWebQuota.meURL, cookie: cookie, method: "GET"), session: session)
        let summary = await quota.send(
            CursorWebQuota.request(CursorWebQuota.summaryURL, cookie: cookie, method: "GET"), session: session
        )
        let sand = await quota.send(
            CursorWebQuota.request(CursorWebQuota.sandURL, cookie: cookie, method: "POST"), session: session
        )
        print("auth/me: \(status(me))")
        print("usage-summary: \(status(summary))")
        print("get-sand-usage-status: \(status(sand))")

        let meObject = (try? me.get()).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let tokenSubject = CursorWebQuota.token(from: cookie).flatMap(CursorWebQuota.subject)
        let idMatch = CursorQuotaParser.sameSubject(tokenSubject, config.authID)
            || CursorQuotaParser.sameSubject(meObject?["sub"] as? String, config.authID)
        let emailMatch = CursorQuotaParser.sameEmail(cliEmail, meObject?["email"] as? String)
        print("id match: \(idMatch)")
        print("email match: \(emailMatch)")
        #expect(idMatch)
        #expect(emailMatch)
        _ = cliID

        let state = CursorQuotaParser.state(summary: try? summary.get(), sand: try? sand.get(), now: Date())
        #expect(state.total != .failed)
        #expect(state.cursor != .failed)
        #expect(state.thirdParty != .failed)
        #expect(state.grokBot != .failed)

        var fetcher = QuotaFetcher.live()
        fetcher.timeout = .seconds(30)
        let sample = try await fetcher.fetch(.cursor, target: .executable(cli)).get()
        let reading = QuotaReading(
            service: .cursor, capturedAt: Int64(Date().timeIntervalSince1970),
            windows: sample.windows, extras: sample.extras, isLocal: true
        )
        for row in QuotaText.rows(reading) {
            let reset = row.window.resets.map(String.init) ?? "unknown"
            print("\(row.label) used \(Int(row.window.used.rounded())) reset \(reset)")
        }
        #expect(!QuotaText.rows(reading).isEmpty)
    }

    private func status(_ result: Result<Data, QuotaFailure>) -> String {
        switch result {
        case .success: "200 json"
        case let .failure(reason): reason.rawValue
        }
    }

    private func grokCLI() -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in path.split(separator: ":") {
            let url = URL(fileURLWithPath: String(directory)).appending(path: "grok")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/grok")
        return FileManager.default.isExecutableFile(atPath: fallback.path) ? fallback : nil
    }

    private func run(_ executable: URL, _ arguments: [String]) async throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
