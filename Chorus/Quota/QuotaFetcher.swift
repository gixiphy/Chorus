import ChorusCore
import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3
import Synchronization

/// 用官方 CLI 查一次額度。原始輸出只在記憶體解析，不寫檔、不寫診斷紀錄。
struct QuotaFetcher: Sendable {
    enum Target: Sendable, Equatable {
        case executable(URL)
        case unavailable(QuotaFailure)
    }

    var timeout: Duration = .seconds(30)
    var fetchHeavy: @Sendable () async -> Result<QuotaSample, QuotaFailure> = { await GrokWebQuota().fetch() }
    /// 預設不查網頁，既有假 CLI 測試不會碰到真的登入。
    var fetchCursorWeb: (@Sendable (String, String?, Duration) async -> CursorWebQuotaState?)? = nil

    /// 正式更新才走這裡：Chrome 登入與 Heavy 共用一次讀取，並查 Cursor 網頁列。
    static func live() -> QuotaFetcher {
        let chrome = ChromeSharedLogins()
        var fetcher = QuotaFetcher()
        fetcher.fetchHeavy = {
            var quota = GrokWebQuota()
            quota.loadLogins = { chrome.grokLogins() }
            return await quota.fetch()
        }
        let web = CursorWebQuota(chrome: chrome)
        fetcher.fetchCursorWeb = { id, email, limit in
            await web.fetch(cliID: id, cliEmail: email, limit: limit)
        }
        return fetcher
    }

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
                if service == .heavy {
                    group.addTask { (service, await GrokWebQuota.limited(to: timeout, fetchHeavy)) }
                    continue
                }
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
        if service == .cursor, let fetchCursorWeb {
            return await fetchCursor(
                executable: executable, directory: directory, environment: invocation.environment, web: fetchCursorWeb
            )
        }
        let isCodex = service == .codex
        // 帳號指令失敗只是不顯示帳號；第一次失敗就不跑第二次。
        let beforeID = await identity(service, executable: executable, directory: directory, environment: invocation.environment)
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
            var parsed = QuotaParser.parse(service, stdout: output.stdout, now: Date())
            if isCodex, QuotaParser.codexResponseComplete(output.stdout) {
                return await attachIdentity(parsed, beforeID: beforeID, service: service, executable: executable,
                                            directory: directory, environment: invocation.environment)
            }
            if output.status != 0 { return .failure(Self.failure(for: output)) }
            parsed = await attachIdentity(parsed, beforeID: beforeID, service: service, executable: executable,
                                          directory: directory, environment: invocation.environment)
            return parsed
        } catch AdviceError.timedOut {
            return .failure(.timedOut)
        } catch {
            return .failure(.commandFailed)
        }
    }

    /// 第一次帳號查詢沒有答案就不查網頁。額度與網頁各有自己的期限。
    private func fetchCursor(
        executable: URL, directory: URL, environment: [String: String],
        web: @escaping @Sendable (String, String?, Duration) async -> CursorWebQuotaState?
    ) async -> Result<QuotaSample, QuotaFailure> {
        let before = await cursorWhoami(executable: executable, directory: directory, environment: environment)
        guard let before else {
            return await cliCursor(executable: executable, directory: directory, environment: environment, attach: false)
        }
        async let cli = cliCursor(executable: executable, directory: directory, environment: environment, attach: false)
        async let page = web(before.id, before.email, timeout)
        let (cliResult, webState) = await (cli, page)
        let after = await cursorWhoami(executable: executable, directory: directory, environment: environment)
        return CursorQuotaParser.assemble(
            cli: cliResult, firstID: before.id, secondID: after?.id, web: webState, now: Date()
        )
    }

    private func cliCursor(
        executable: URL, directory: URL, environment: [String: String], attach: Bool
    ) async -> Result<QuotaSample, QuotaFailure> {
        do {
            let output = try await CLIProcessRunner.run(
                executable: executable,
                arguments: Self.invocation(for: .cursor).arguments,
                stdin: nil,
                timeout: timeout,
                extraEnvironment: environment,
                session: AIMemoryMarker.Session(directory: directory, project: "chorus-quota"),
                isComplete: { AdviceOutputCodec.looksLikeCompleteJSONObject($0) }
            )
            let parsed = QuotaParser.parse(.cursor, stdout: output.stdout, now: Date())
            if output.status != 0 { return .failure(Self.failure(for: output)) }
            if attach {
                return await attachIdentity(parsed, beforeID: nil, service: .cursor, executable: executable,
                                            directory: directory, environment: environment)
            }
            return parsed
        } catch AdviceError.timedOut {
            return .failure(.timedOut)
        } catch {
            return .failure(.commandFailed)
        }
    }

    private func cursorWhoami(
        executable: URL, directory: URL, environment: [String: String]
    ) async -> (id: String, email: String?)? {
        do {
            let output = try await CLIProcessRunner.run(
                executable: executable,
                arguments: ["whoami", "--format", "json"],
                stdin: nil,
                timeout: .seconds(5),
                extraEnvironment: environment,
                session: AIMemoryMarker.Session(directory: directory, project: "chorus-quota"),
                isComplete: { AdviceOutputCodec.looksLikeCompleteJSONObject($0) }
            )
            guard output.status == 0, let id = QuotaParser.identity(.cursor, stdout: output.stdout) else { return nil }
            return (id, QuotaParser.cursorEmail(output.stdout))
        } catch {
            return nil
        }
    }

    /// 查額度前後各取一次 id，兩次相同才採用。
    private func attachIdentity(
        _ parsed: Result<QuotaSample, QuotaFailure>,
        beforeID: String?,
        service: QuotaService,
        executable: URL,
        directory: URL,
        environment: [String: String]
    ) async -> Result<QuotaSample, QuotaFailure> {
        guard case var .success(sample) = parsed, let beforeID else { return parsed }
        guard let afterID = await identity(service, executable: executable, directory: directory, environment: environment),
              afterID == beforeID
        else { return parsed }
        sample.account = QuotaAccount(id: beforeID)
        return .success(sample)
    }

    private func identity(
        _ service: QuotaService, executable: URL, directory: URL, environment: [String: String]
    ) async -> String? {
        guard let arguments = Self.identityArguments(for: service) else { return nil }
        do {
            let output = try await CLIProcessRunner.run(
                executable: executable,
                arguments: arguments,
                stdin: nil,
                timeout: .seconds(5),
                extraEnvironment: environment,
                session: AIMemoryMarker.Session(directory: directory, project: "chorus-quota"),
                isComplete: { AdviceOutputCodec.looksLikeCompleteJSONObject($0) }
            )
            guard output.status == 0 else { return nil }
            return QuotaParser.identity(service, stdout: output.stdout)
        } catch {
            return nil
        }
    }

    static func identityArguments(for service: QuotaService) -> [String]? {
        switch service {
        case .claude: ["auth", "status", "--json"]
        case .cursor: ["whoami", "--format", "json"]
        default: nil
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

// MARK: - SuperGrok Heavy

/// 用 Chrome 裡的 grok.com 登入查一次 Heavy。登入資料與金鑰只留在記憶體，不寫檔、不寫紀錄。
// shortcut: 只支援 Chrome、rollback journal 的 Cookies 與 APFS；其他瀏覽器、WAL 或非 APFS 一律不讀。
struct GrokWebQuota: Sendable {
    static let subscriptionsURL = URL(string: "https://grok.com/rest/subscriptions")!
    static let creditsURL = URL(string: "https://grok.com/grok_api_v2.GrokBuildBilling/GetGrokCreditsConfig")!
    private static let creditsBody = Data([0x00, 0x00, 0x00, 0x00, 0x02, 0x08, 0x00])

    /// AppState 每次更新都新建 QuotaFetcher，所以要放在 static 才記得住還卡著的授權視窗。
    static let worker = BackupIOWorker(
        files: CloudBackupFiles(location: .fixed(nil), deviceName: "quota", deviceID: "quota"), maxQueued: 1
    )

    struct Response: Sendable {
        var status: Int
        var grpcStatus: String?
        var body: Data
    }

    var chromeRoot = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
    var readPassword: @Sendable () -> Data? = { GrokWebQuota.chromeSafeStorage() }
    /// 正式更新與 Cursor 共用同一次 Chrome 讀取。測試不設，維持原本只讀 grok.com。
    var loadLogins: (@Sendable () -> Result<Logins, QuotaFailure>)? = nil
    var worker = GrokWebQuota.worker
    var readDeadline: Duration = .seconds(20)
    var retryDelay: useconds_t = 200_000
    var requestTimeout: TimeInterval = 8
    var configureSession: @Sendable (URLSessionConfiguration) -> Void = { _ in }
    var now: @Sendable () -> Date = { Date() }

    func fetch() async -> Result<QuotaSample, QuotaFailure> {
        guard worker.isIdle else { return .failure(.timedOut) }
        let quota = self
        let outcome = await worker.run(deadline: readDeadline) { _ in quota.loadLogins?() ?? quota.readLogins() }
        let logins: Logins
        switch outcome {
        case let .completed(.success(.success(found))): logins = found
        case let .completed(.success(.failure(reason))): return .failure(reason)
        case .completed(.failure): return .failure(.commandFailed)
        case .timedOut, .busy: return .failure(.timedOut)
        }

        let session = makeSession()
        defer { session.invalidateAndCancel() }
        var last = QuotaFailure.notLoggedIn
        for login in logins.profiles {
            if Task.isCancelled { return .failure(.timedOut) }
            let cookie: String
            switch login {
            case let .success(value): cookie = value
            case let .failure(reason):
                last = reason
                continue
            }
            let result = await query(cookie: cookie, session: session)
            switch result {
            case .success: return result
            case let .failure(reason): last = reason
            }
        }
        return .failure(last)
    }

    private func query(cookie: String, session: URLSession) async -> Result<QuotaSample, QuotaFailure> {
        async let subscriptions = send(Self.subscriptionsRequest(cookie: cookie), session: session)
        async let credits = send(Self.creditsRequest(cookie: cookie), session: session)
        let (plan, usage) = await (subscriptions, credits)
        for response in [plan, usage] {
            if case let .success(value) = response, value.status == 401 || value.status == 403 {
                return .failure(.notLoggedIn)
            }
        }
        switch (plan.flatMap(Self.accepted), usage.flatMap(Self.accepted)) {
        case let (.success(plan), .success(usage)):
            return QuotaParser.superGrok(subscriptions: plan.body, credits: usage.body, now: now(), grpcStatus: usage.grpcStatus)
        case let (.failure(reason), _), let (_, .failure(reason)):
            return .failure(reason)
        }
    }

    private static func accepted(_ response: Response) -> Result<Response, QuotaFailure> {
        response.status == 200 ? .success(response) : .failure(.commandFailed)
    }

    // MARK: 網路

    private static func request(_ url: URL, cookie: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("https://grok.com", forHTTPHeaderField: "Origin")
        request.setValue("https://grok.com/?_s=usage", forHTTPHeaderField: "Referer")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        return request
    }

    static func subscriptionsRequest(cookie: String) -> URLRequest {
        var request = request(subscriptionsURL, cookie: cookie)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func creditsRequest(cookie: String) -> URLRequest {
        var request = request(creditsURL, cookie: cookie)
        request.httpMethod = "POST"
        request.httpBody = creditsBody
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("application/grpc-web+proto", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "x-grpc-web")
        request.setValue("connect-es/2.1.1", forHTTPHeaderField: "x-user-agent")
        return request
    }

    func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configureSession(configuration)
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    func send(_ request: URLRequest, session: URLSession) async -> Result<Response, QuotaFailure> {
        guard request.url == Self.subscriptionsURL || request.url == Self.creditsURL else { return .failure(.commandFailed) }
        var request = request
        request.timeoutInterval = requestTimeout
        do {
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else { return .failure(.commandFailed) }
            return .success(Response(status: http.statusCode, grpcStatus: http.value(forHTTPHeaderField: "grpc-status"), body: body))
        } catch let error as URLError where error.code == .timedOut {
            return .failure(.timedOut)
        } catch {
            return .failure(.commandFailed)
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    /// 到期就回 `.timedOut`，不等待無法取消的工作。
    static func limited(
        to limit: Duration, _ work: @escaping @Sendable () async -> Result<QuotaSample, QuotaFailure>
    ) async -> Result<QuotaSample, QuotaFailure> {
        let gate = LimitGate()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.start(continuation, limit: limit, work)
            }
        } onCancel: {
            gate.finish(.failure(.timedOut))
        }
    }

    private final class LimitGate: Sendable {
        private struct State {
            var continuation: CheckedContinuation<Result<QuotaSample, QuotaFailure>, Never>?
            var tasks: [Task<Void, Never>] = []
            var done = false
        }
        private let state = Mutex(State())

        func start(
            _ continuation: CheckedContinuation<Result<QuotaSample, QuotaFailure>, Never>,
            limit: Duration, _ work: @escaping @Sendable () async -> Result<QuotaSample, QuotaFailure>
        ) {
            let cancelled = state.withLock { state in
                guard !state.done else { return true }
                state.continuation = continuation
                state.tasks = [
                    Task { self.finish(await work()) },
                    Task {
                        try? await Task.sleep(for: limit)
                        self.finish(.failure(.timedOut))
                    },
                ]
                return false
            }
            if cancelled { continuation.resume(returning: .failure(.timedOut)) }
        }

        func finish(_ result: Result<QuotaSample, QuotaFailure>) {
            let taken = state.withLock { state in
                defer { state = State(done: true) }
                return state
            }
            taken.tasks.forEach { $0.cancel() }
            taken.continuation?.resume(returning: result)
        }
    }

    // MARK: 登入

    struct Logins: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// 依設定檔順序；成功的是 Cookie 標頭。
        var profiles: [Result<String, QuotaFailure>]
        var description: String { "GrokWebQuota.Logins(<redacted>)" }
        var debugDescription: String { description }
    }

    func readLogins() -> Result<Logins, QuotaFailure> {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: chromeRoot.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .failure(.notLoggedIn)
        } catch {
            return .failure(.commandFailed)
        }
        let numbered = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("Profile "), let number = Int(name.dropFirst("Profile ".count)) else { return nil }
            return (number, name)
        }.sorted { $0.0 < $1.0 }.map(\.1)
        let profiles = (names.contains("Default") ? ["Default"] : []) + numbered

        let date = now()
        var found: [Result<CookieStore, QuotaFailure>] = []
        for profile in profiles {
            let path = chromeRoot.appending(path: profile).appending(path: "Cookies").path
            var info = stat()
            if stat(path, &info) != 0, errno == ENOENT { continue }
            do {
                let store = try Self.cookieStore(at: path, now: date, retryDelay: retryDelay)
                if !store.cookies.isEmpty { found.append(.success(store)) }
            } catch {
                found.append(.failure(.commandFailed))
            }
        }
        guard found.contains(where: { if case .success = $0 { true } else { false } }) else {
            return .failure(found.isEmpty ? .notLoggedIn : .commandFailed)
        }
        guard let password = readPassword(), !password.isEmpty, let key = Self.deriveKey(password) else {
            return .failure(.commandFailed)
        }
        return .success(Logins(profiles: found.map { entry in
            entry.flatMap { store in
                Self.cookieHeader(store, key: key).map { .success($0) } ?? .failure(.commandFailed)
            }
        }))
    }

    private static func chromeSafeStorage() -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Chrome Safe Storage",
            kSecAttrAccount: "Chrome",
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    static func deriveKey(_ password: Data) -> Data? {
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let status = password.withUnsafeBytes { raw in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), raw.baseAddress?.assumingMemoryBound(to: CChar.self), raw.count,
                salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count
            )
        }
        return status == kCCSuccess ? Data(key) : nil
    }

    static func decrypt(_ cookie: Cookie, version: Int, key: Data) -> String? {
        let prefix = Data("v10".utf8)
        guard cookie.encrypted.starts(with: prefix) else { return nil }
        let body = Data(cookie.encrypted.dropFirst(prefix.count))
        guard !body.isEmpty, body.count % kCCBlockSizeAES128 == 0, key.count == kCCKeySizeAES128 else { return nil }
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var output = [UInt8](repeating: 0, count: body.count + kCCBlockSizeAES128)
        var written = 0
        let capacity = output.count
        let status = key.withUnsafeBytes { keyBytes in
            body.withUnsafeBytes { input in
                CCCrypt(
                    CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                    keyBytes.baseAddress, keyBytes.count, iv, input.baseAddress, input.count,
                    &output, capacity, &written
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        var plain = output[..<written]
        if version >= 24 {
            let digest = Array(SHA256.hash(data: Data(cookie.host.utf8)))
            guard plain.starts(with: digest) else { return nil }
            plain = plain.dropFirst(digest.count)
        }
        // 只接受能直接放進 Cookie 標頭的字元。
        guard !plain.isEmpty, plain.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: ";") }) else { return nil }
        return String(decoding: plain, as: UTF8.self)
    }

    static func cookieHeader(_ store: CookieStore, key: Data) -> String? {
        var parts: [String] = []
        for name in ["sso", "sso-rw"] {
            let matches = store.cookies.filter { $0.name == name }
            guard let cookie = matches.first else { continue }
            // 同名兩筆時無法確定是哪個登入。
            guard matches.count == 1, let value = decrypt(cookie, version: store.version, key: key) else { return nil }
            parts.append("\(name)=\(value)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    // MARK: Cookies 資料庫

    struct Cookie: Sendable {
        var host: String
        var name: String
        var encrypted: Data
    }

    struct CookieStore: Sendable {
        var version: Int
        var cookies: [Cookie]
    }

    enum SnapshotError: Error, Equatable {
        case io, volume, journal, changed, format
    }

    enum SnapshotStage: CaseIterable, Sendable {
        case opened, checked, midRead, read
    }

    static func cookieStore(
        at path: String, now: Date, retryDelay: useconds_t = 200_000, hook: (SnapshotStage) -> Void = { _ in }
    ) throws(SnapshotError) -> CookieStore {
        var attempt = 1
        while true {
            do {
                return try cookies(in: try snapshot(path, hook: hook), now: now)
            } catch {
                // 非 APFS 與格式不符重讀也不會變。
                guard attempt < 5, error != .volume, error != .format else { throw error }
                attempt += 1
                usleep(retryDelay)
            }
        }
    }

    /// 不經過 SQLite 開檔，所以不拿任何資料庫鎖。有寫入跡象就丟掉。
    static func snapshot(_ path: String, hook: (SnapshotStage) -> Void = { _ in }) throws(SnapshotError) -> [UInt8] {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw .io }
        defer { close(fd) }
        // 複查靠奈秒級的修改時間，只有 APFS 夠細。
        var fs = statfs()
        guard fstatfs(fd, &fs) == 0 else { throw .io }
        let type = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard type == "apfs" else { throw .volume }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw .io }
        guard before.st_size >= 512, before.st_size <= 256 << 20 else { throw .format }
        hook(.opened)
        try requireEmptyJournal(path)
        hook(.checked)

        let size = Int(before.st_size)
        var bytes = [UInt8](repeating: 0, count: size)
        var offset = 0
        while offset < size {
            let want = offset == 0 ? size / 2 : size - offset
            let count = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + offset, want, off_t(offset)) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw .changed }
            if offset == 0 { hook(.midRead) }
            offset += count
        }
        hook(.read)

        try requireEmptyJournal(path)
        var after = stat()
        guard stat(path, &after) == 0,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec
        else { throw .changed }
        // 1 是 rollback journal，2 是 WAL。
        guard bytes.starts(with: Array("SQLite format 3\0".utf8)), bytes[18] == 1, bytes[19] == 1 else { throw .format }
        return bytes
    }

    private static func requireEmptyJournal(_ path: String) throws(SnapshotError) {
        var info = stat()
        if lstat(path + "-journal", &info) == 0 {
            guard info.st_size == 0 else { throw .journal }
        } else if errno != ENOENT {
            throw .io
        }
    }

    static func cookies(in snapshot: [UInt8], now: Date) throws(SnapshotError) -> CookieStore {
        var buffer = snapshot
        let result = buffer.withUnsafeMutableBufferPointer { memory -> Result<CookieStore, SnapshotError> in
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            let size = sqlite3_int64(memory.count)
            guard sqlite3_open(":memory:", &db) == SQLITE_OK,
                  sqlite3_deserialize(db, "main", memory.baseAddress, size, size, UInt32(SQLITE_DESERIALIZE_READONLY)) == SQLITE_OK
            else { return .failure(.format) }
            do {
                return .success(try read(db, now: now))
            } catch {
                return .failure(.format)
            }
        }
        return try result.get()
    }

    private static func read(_ db: OpaquePointer?, now: Date) throws(SnapshotError) -> CookieStore {
        func rows(_ sql: String, _ row: (OpaquePointer) -> Void) throws(SnapshotError) {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw .format }
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: row(statement)
                case SQLITE_DONE: return
                default: throw .format
                }
            }
        }
        func text(_ statement: OpaquePointer, _ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }

        var version: Int?
        try rows("SELECT value FROM meta WHERE key = 'version'") { version = Int(text($0, 0)) }
        guard let version else { throw .format }
        var partitioned = false
        try rows("PRAGMA table_info(cookies)") { if text($0, 1) == "top_frame_site_key" { partitioned = true } }
        // Chrome 的時間是 1601 年起算的微秒。
        let chromeNow = Int64((now.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
        var cookies: [Cookie] = []
        try rows("""
            SELECT host_key, name, encrypted_value FROM cookies
            WHERE host_key IN ('.grok.com', 'grok.com') AND name IN ('sso', 'sso-rw')
              AND (has_expires = 0 OR expires_utc > \(chromeNow))
              \(partitioned ? "AND top_frame_site_key = ''" : "")
            ORDER BY name
            """) { statement in
            let blob = sqlite3_column_blob(statement, 2).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, 2))) } ?? Data()
            cookies.append(Cookie(host: text(statement, 0), name: text(statement, 1), encrypted: blob))
        }
        return CookieStore(version: version, cookies: cookies)
    }
}
