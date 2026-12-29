import ChorusCore
import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Security
import SQLite3
import Synchronization

/// 一次更新裡 Heavy 與 Cursor 共用的 Chrome 登入讀取。金鑰只讀一次。
final class ChromeSharedLogins: Sendable {
    struct Bundle: Sendable {
        var grok: [Result<String, QuotaFailure>]
        var cursor: [Result<String, QuotaFailure>]
        var grokFailure: QuotaFailure?
    }

    let chromeRoot: URL
    let readPassword: @Sendable () -> Data?
    let retryDelay: useconds_t
    let now: @Sendable () -> Date

    private let cached = Mutex<Bundle?>(nil)
    private let lock = NSLock()

    init(
        chromeRoot: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory),
        readPassword: @escaping @Sendable () -> Data? = { ChromeSharedLogins.chromeSafeStorage() },
        retryDelay: useconds_t = 200_000,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.chromeRoot = chromeRoot
        self.readPassword = readPassword
        self.retryDelay = retryDelay
        self.now = now
    }

    func bundle() -> Bundle {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cached.withLock({ $0 }) { return cached }
        let loaded = read()
        cached.withLock { $0 = loaded }
        return loaded
    }

    func grokLogins() -> Result<GrokWebQuota.Logins, QuotaFailure> {
        let loaded = bundle()
        if let failure = loaded.grokFailure { return .failure(failure) }
        return .success(GrokWebQuota.Logins(profiles: loaded.grok))
    }

    private func read() -> Bundle {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: chromeRoot.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Bundle(grok: [], cursor: [], grokFailure: .notLoggedIn)
        } catch {
            return Bundle(grok: [], cursor: [], grokFailure: .commandFailed)
        }
        let numbered = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("Profile "), let number = Int(name.dropFirst("Profile ".count)) else { return nil }
            return (number, name)
        }.sorted { $0.0 < $1.0 }.map(\.1)
        let profiles = (names.contains("Default") ? ["Default"] : []) + numbered
        let date = now()
        var grokStores: [Result<GrokWebQuota.CookieStore, QuotaFailure>] = []
        var cursorStores: [Result<[GrokWebQuota.Cookie], QuotaFailure>] = []
        var version = 0
        for profile in profiles {
            let path = chromeRoot.appending(path: profile).appending(path: "Cookies").path
            var info = stat()
            if stat(path, &info) != 0, errno == ENOENT { continue }
            do {
                let snapshot = try snapshotWithRetry(path)
                let grok = try GrokWebQuota.cookies(in: snapshot, now: date)
                version = grok.version
                if !grok.cookies.isEmpty { grokStores.append(.success(grok)) }
                let cursor = try Self.cursorCookies(in: snapshot, now: date)
                if !cursor.isEmpty { cursorStores.append(.success(cursor)) }
            } catch {
                grokStores.append(.failure(.commandFailed))
                cursorStores.append(.failure(.commandFailed))
            }
        }
        let grokFound = grokStores.contains { if case .success = $0 { true } else { false } }
        let cursorFound = cursorStores.contains { if case .success = $0 { true } else { false } }
        guard grokFound || cursorFound else {
            let failure: QuotaFailure = grokStores.isEmpty && cursorStores.isEmpty ? .notLoggedIn : .commandFailed
            return Bundle(grok: [], cursor: [], grokFailure: failure)
        }
        guard let password = readPassword(), !password.isEmpty, let key = GrokWebQuota.deriveKey(password) else {
            return Bundle(
                grok: grokFound ? [.failure(.commandFailed)] : [],
                cursor: cursorFound ? [.failure(.commandFailed)] : [],
                grokFailure: grokFound ? nil : .notLoggedIn
            )
        }
        let grok = grokStores.map { entry in
            entry.flatMap { store in
                GrokWebQuota.cookieHeader(store, key: key).map { .success($0) } ?? .failure(.commandFailed)
            }
        }
        let cursor = cursorStores.map { entry in
            entry.flatMap { cookies in
                Self.cursorHeader(cookies, version: version, key: key).map { .success($0) } ?? .failure(.commandFailed)
            }
        }
        return Bundle(grok: grok, cursor: cursor, grokFailure: grokFound ? nil : .notLoggedIn)
    }

    private func snapshotWithRetry(_ path: String) throws -> [UInt8] {
        var attempt = 1
        while true {
            do {
                return try GrokWebQuota.snapshot(path)
            } catch {
                guard attempt < 5, error != .volume, error != .format else { throw error }
                attempt += 1
                usleep(retryDelay)
            }
        }
    }

    static func cursorCookies(in snapshot: [UInt8], now: Date) throws -> [GrokWebQuota.Cookie] {
        var buffer = snapshot
        return try buffer.withUnsafeMutableBufferPointer { memory in
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            let size = sqlite3_int64(memory.count)
            guard sqlite3_open(":memory:", &db) == SQLITE_OK,
                  sqlite3_deserialize(db, "main", memory.baseAddress, size, size, UInt32(SQLITE_DESERIALIZE_READONLY)) == SQLITE_OK
            else { throw GrokWebQuota.SnapshotError.format }
            var partitioned = false
            try query(db, "PRAGMA table_info(cookies)") { statement in
                if text(statement, 1) == "top_frame_site_key" { partitioned = true }
            }
            let chromeNow = Int64((now.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
            var cookies: [GrokWebQuota.Cookie] = []
            try query(db, """
                SELECT host_key, name, encrypted_value FROM cookies
                WHERE host_key IN ('cursor.com', '.cursor.com') AND name = 'WorkosCursorSessionToken'
                  AND (has_expires = 0 OR expires_utc > \(chromeNow))
                  \(partitioned ? "AND top_frame_site_key = ''" : "")
                """) { statement in
                let blob = sqlite3_column_blob(statement, 2).map {
                    Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, 2)))
                } ?? Data()
                cookies.append(GrokWebQuota.Cookie(host: text(statement, 0), name: text(statement, 1), encrypted: blob))
            }
            return cookies
        }
    }

    static func cursorHeader(_ cookies: [GrokWebQuota.Cookie], version: Int, key: Data) -> String? {
        guard cookies.count == 1, let cookie = cookies.first,
              let value = GrokWebQuota.decrypt(cookie, version: version, key: key)
        else { return nil }
        return "WorkosCursorSessionToken=\(value)"
    }

    private static func query(_ db: OpaquePointer?, _ sql: String, _ row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw GrokWebQuota.SnapshotError.format
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw GrokWebQuota.SnapshotError.format
            }
        }
    }

    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    static func chromeSafeStorage() -> Data? {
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
}

/// App 登入金鑰只留在記憶體。拒絕後這次執行不再問。
final class CursorAppKeyCache: Sendable {
    enum Outcome: Sendable {
        case found(Data)
        case missing
        case denied
    }

    private struct State {
        var key: Data?
        var denied = false
    }

    private let state = Mutex(State())

    func password(read: (String) -> Outcome) -> Data? {
        if let key = state.withLock({ $0.key }) { return key }
        if state.withLock({ $0.denied }) { return nil }
        switch read("Cursor Key") {
        case let .found(data):
            state.withLock { $0.key = data }
            return data
        case .denied:
            state.withLock { $0.denied = true }
            return nil
        case .missing:
            break
        }
        switch read("Cursor") {
        case let .found(data):
            state.withLock { $0.key = data }
            return data
        case .denied:
            state.withLock { $0.denied = true }
            return nil
        case .missing:
            return nil
        }
    }

    static let shared = CursorAppKeyCache()

    static func keychain(_ account: String) -> Outcome {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Cursor Safe Storage",
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data, !data.isEmpty else { return .missing }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        default:
            return .denied
        }
    }
}

/// 用 Chrome 與 Cursor App 的登入補上三列。登入資料只留在記憶體。
struct CursorWebQuota: Sendable {
    static let summaryURL = URL(string: "https://cursor.com/api/usage-summary")!
    static let sandURL = URL(string: "https://cursor.com/api/dashboard/get-sand-usage-status")!
    static let meURL = URL(string: "https://cursor.com/api/auth/me")!
    private static let allowed: Set<URL> = [summaryURL, sandURL, meURL]
    private static let envelope = "cursor-safe-storage:v1:"

    static let worker = BackupIOWorker(
        files: CloudBackupFiles(location: .fixed(nil), deviceName: "quota", deviceID: "quota"), maxQueued: 1
    )

    var chrome: ChromeSharedLogins
    var configURL: URL
    var databaseURL: URL
    var readAppPassword: @Sendable (String) -> CursorAppKeyCache.Outcome
    var appKeys: CursorAppKeyCache
    var worker = CursorWebQuota.worker
    var readDeadline: Duration = .seconds(20)
    var retryDelay: useconds_t = 200_000
    var requestTimeout: TimeInterval = 8
    var configureSession: @Sendable (URLSessionConfiguration) -> Void = { _ in }
    var now: @Sendable () -> Date = { Date() }
    var appHook: @Sendable (AppStage) -> Void = { _ in }

    enum AppStage: Sendable { case checked, mid, cloned }

    init(
        chrome: ChromeSharedLogins = ChromeSharedLogins(),
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cursor/cli-config.json"),
        databaseURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Cursor/User/globalStorage/state.vscdb"),
        readAppPassword: @escaping @Sendable (String) -> CursorAppKeyCache.Outcome = { CursorAppKeyCache.keychain($0) },
        appKeys: CursorAppKeyCache = .shared
    ) {
        self.chrome = chrome
        self.configURL = configURL
        self.databaseURL = databaseURL
        self.readAppPassword = readAppPassword
        self.appKeys = appKeys
    }

    func fetch(cliID: String, cliEmail: String?, limit: Duration) async -> CursorWebQuotaState? {
        let box = WebBox()
        let quota = self
        let work = Task {
            await quota.collect(cliID: cliID, cliEmail: cliEmail, box: box)
        }
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await work.value
                return true
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return false
            }
            let done = await group.next() ?? false
            group.cancelAll()
            return done
        }
        if !finished { work.cancel() }
        return box.snapshot()
    }

    private func collect(cliID: String, cliEmail: String?, box: WebBox) async {
        let config = Self.readConfig(configURL)
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        for login in chrome.bundle().cursor {
            if Task.isCancelled || box.snapshot().settled { return }
            guard case let .success(cookie) = login else { continue }
            guard await accepted(cookie: cookie, cliID: cliID, cliEmail: cliEmail, config: config, session: session) else { continue }
            await query(cookie: cookie, session: session, box: box)
        }
        if Task.isCancelled || box.snapshot().settled { return }
        guard worker.isIdle else { return }
        let quota = self
        let outcome = await worker.run(deadline: readDeadline) { _ in quota.readAppCookie() }
        guard case let .completed(.success(.success(cookie))) = outcome else { return }
        guard await accepted(cookie: cookie, cliID: cliID, cliEmail: cliEmail, config: config, session: session) else { return }
        await query(cookie: cookie, session: session, box: box)
    }

    private func accepted(
        cookie: String, cliID: String, cliEmail: String?, config: Config, session: URLSession
    ) async -> Bool {
        let token = Self.token(from: cookie)
        let subject = token.flatMap(Self.subject)
        if let userID = config.userID, userID == cliID, let authID = config.authID, !authID.isEmpty {
            if CursorQuotaParser.sameSubject(subject, authID) { return true }
            guard let me = await me(cookie: cookie, session: session) else { return false }
            return CursorQuotaParser.acceptsLogin(
                cliID: cliID, cliEmail: cliEmail, configUserID: userID, configAuthID: authID,
                tokenSubject: subject, meSubject: me.sub, meEmail: me.email
            )
        }
        guard let me = await me(cookie: cookie, session: session) else { return false }
        return CursorQuotaParser.acceptsLogin(
            cliID: cliID, cliEmail: cliEmail, configUserID: config.userID, configAuthID: config.authID,
            tokenSubject: subject, meSubject: me.sub, meEmail: me.email
        )
    }

    private func me(cookie: String, session: URLSession) async -> (sub: String?, email: String?)? {
        guard case let .success(data) = await send(Self.request(Self.meURL, cookie: cookie, method: "GET"), session: session),
              let object = Self.jsonObject(data)
        else { return nil }
        return (object["sub"] as? String, object["email"] as? String)
    }

    private func query(cookie: String, session: URLSession, box: WebBox) async {
        let quota = self
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let result = await quota.send(Self.request(Self.summaryURL, cookie: cookie, method: "GET"), session: session)
                if case let .success(data) = result {
                    box.merge(CursorQuotaParser.parseSummary(data, now: quota.now()))
                }
            }
            group.addTask {
                let result = await quota.send(Self.request(Self.sandURL, cookie: cookie, method: "POST"), session: session)
                if case let .success(data) = result {
                    box.merge(CursorQuotaParser.parseSand(data, now: quota.now()))
                }
            }
        }
    }

    // MARK: 網路

    static func request(_ url: URL, cookie: String, method: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("https://cursor.com", forHTTPHeaderField: "Origin")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }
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

    func send(_ request: URLRequest, session: URLSession) async -> Result<Data, QuotaFailure> {
        guard let url = request.url, Self.allowed.contains(url), url.host == "cursor.com" else { return .failure(.commandFailed) }
        var request = request
        request.timeoutInterval = requestTimeout
        do {
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url, http.statusCode == 200,
                  Self.jsonObject(body) != nil
            else { return .failure(.commandFailed) }
            return .success(body)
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

    // MARK: App

    func readAppCookie() -> Result<String, QuotaFailure> {
        Self.sweepTemps()
        guard let raw = try? readToken() else { return .failure(.notLoggedIn) }
        let token: String
        if raw.hasPrefix(Self.envelope) {
            guard let encrypted = Self.envelopeData(raw) else { return .failure(.commandFailed) }
            guard let password = appKeys.password(read: readAppPassword), let key = GrokWebQuota.deriveKey(password),
                  let plain = Self.decryptApp(encrypted, key: key)
            else { return .failure(.commandFailed) }
            token = plain
        } else if raw.hasPrefix("cursor-safe-storage:") {
            return .failure(.commandFailed)
        } else {
            token = raw
        }
        guard let cookie = Self.appCookie(token: token, now: now()) else { return .failure(.notLoggedIn) }
        return .success(cookie)
    }

    private func readToken() throws -> String {
        var attempt = 1
        while true {
            do {
                return try cloneToken()
            } catch {
                guard attempt < 5 else { throw error }
                attempt += 1
                usleep(retryDelay)
            }
        }
    }

    private func cloneToken() throws -> String {
        let path = databaseURL.path
        let before = try Self.signature(path)
        try Self.requireEmptyJournal(path)
        appHook(.checked)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "chorus-cursor-app-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appending(path: "state.vscdb").path
        guard clonefile(path, copy, 0) == 0 else { throw QuotaFailure.unreadable }
        appHook(.mid)
        if before.wal != nil {
            guard clonefile(path + "-wal", copy + "-wal", 0) == 0 else { throw QuotaFailure.commandFailed }
        }
        appHook(.cloned)
        guard try Self.signature(path) == before else { throw QuotaFailure.commandFailed }
        try Self.requireEmptyJournal(path)
        return try Self.tokenValue(at: copy)
    }

    private static func tokenValue(at path: String) throws -> String {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw QuotaFailure.unreadable }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1", -1, &statement, nil) == SQLITE_OK,
              let statement, sqlite3_step(statement) == SQLITE_ROW
        else { throw QuotaFailure.notLoggedIn }
        let value: String
        if sqlite3_column_type(statement, 0) == SQLITE_BLOB, let bytes = sqlite3_column_blob(statement, 0) {
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            value = String(data: data, encoding: .utf8) ?? ""
        } else {
            value = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QuotaFailure.notLoggedIn }
        return trimmed
    }

    private struct Signature: Equatable {
        struct File: Equatable {
            var dev: dev_t
            var ino: ino_t
            var size: off_t
            var mtime: timespec
            var ctime: timespec
            static func == (lhs: File, rhs: File) -> Bool {
                lhs.dev == rhs.dev && lhs.ino == rhs.ino && lhs.size == rhs.size
                    && lhs.mtime.tv_sec == rhs.mtime.tv_sec && lhs.mtime.tv_nsec == rhs.mtime.tv_nsec
                    && lhs.ctime.tv_sec == rhs.ctime.tv_sec && lhs.ctime.tv_nsec == rhs.ctime.tv_nsec
            }
        }
        var main: File
        var wal: File?
    }

    private static func signature(_ path: String) throws -> Signature {
        Signature(main: try file(path), wal: optionalFile(path + "-wal"))
    }

    private static func file(_ path: String) throws -> Signature.File {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw QuotaFailure.notLoggedIn }
        return Signature.File(dev: info.st_dev, ino: info.st_ino, size: info.st_size, mtime: info.st_mtimespec, ctime: info.st_ctimespec)
    }

    private static func optionalFile(_ path: String) -> Signature.File? {
        try? file(path)
    }

    private static func requireEmptyJournal(_ path: String) throws {
        var info = stat()
        if lstat(path + "-journal", &info) == 0 {
            guard info.st_size == 0 else { throw QuotaFailure.commandFailed }
        } else if errno != ENOENT {
            throw QuotaFailure.commandFailed
        }
    }

    static func sweepTemps() {
        let root = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let cutoff = Date().addingTimeInterval(-60)
        for name in names where name.hasPrefix("chorus-cursor-app-") {
            let url = root.appending(path: name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }

    static func envelopeData(_ raw: String) -> Data? {
        guard raw.hasPrefix(envelope), let encrypted = Data(base64Encoded: String(raw.dropFirst(envelope.count))),
              encrypted.starts(with: Data("v10".utf8)), encrypted.count > 3, (encrypted.count - 3).isMultiple(of: 16)
        else { return nil }
        return encrypted
    }

    static func decryptApp(_ encrypted: Data, key: Data) -> String? {
        let body = Data(encrypted.dropFirst(3))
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
        let plain = output[..<written]
        guard !plain.isEmpty, let text = String(bytes: plain, encoding: .utf8) else { return nil }
        return text
    }

    static func appCookie(token: String, now: Date) -> String? {
        guard let json = jwtPayload(token), let subject = json["sub"] as? String,
              let userID = subject.split(separator: "|").last.map(String.init),
              userID.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-")).contains($0) }),
              let exp = (json["exp"] as? NSNumber)?.doubleValue,
              exp - now.timeIntervalSince1970 >= 60
        else { return nil }
        return "WorkosCursorSessionToken=\(userID)%3A%3A\(token)"
    }

    // MARK: 設定與權杖

    struct Config: Sendable {
        var userID: String?
        var authID: String?
    }

    static func readConfig(_ url: URL) -> Config {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = object["authInfo"] as? [String: Any]
        else { return Config() }
        return Config(userID: idText(auth["userId"]), authID: (auth["authId"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    private static func idText(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           let id = Int64(exactly: number.doubleValue), id > 0 {
            return String(id)
        }
        return nil
    }

    static func token(from cookie: String) -> String? {
        let value = cookie.split(separator: "=", maxSplits: 1).last.map(String.init) ?? cookie
        let decoded = value.removingPercentEncoding ?? value
        let parts = decoded.components(separatedBy: "::")
        guard let token = parts.last, token.split(separator: ".").count >= 2 else { return nil }
        return token
    }

    static func subject(_ token: String) -> String? {
        jwtPayload(token)?["sub"] as? String
    }

    static func jwtPayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

private final class WebBox: Sendable {
    private let state = Mutex(CursorWebQuotaState())

    func merge(_ other: CursorWebQuotaState) {
        state.withLock { $0.merge(other) }
    }

    func snapshot() -> CursorWebQuotaState { state.withLock { $0 } }
}
