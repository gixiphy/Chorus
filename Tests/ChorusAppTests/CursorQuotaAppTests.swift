import ChorusCore
import CommonCrypto
import CryptoKit
import Foundation
import SQLite3
import Synchronization
import Testing
@testable import Chorus

@MainActor
@Suite("Cursor 多列額度")
struct CursorQuotaAppTests {
    private static let user = "424242"
    private static let auth = "auth0|synth-cursor"
    private static let email = "synth.cursor@example.com"

    @Test("畫面列函式：總計、三列、缺列不出現")
    func displayRows() {
        let month = QuotaWindow(kind: .month, used: 30, resets: 4_102_444_800)
        let reading = QuotaReading(
            service: .cursor, capturedAt: 1, windows: [month],
            extras: [
                QuotaExtra(lane: .cursor, kind: .month, used: 40, resets: 4_102_444_800),
                QuotaExtra(lane: .grokBot, kind: .week, used: 70, resets: 4_102_444_800),
            ],
            isLocal: true
        )
        let rows = QuotaText.rows(reading)
        #expect(rows.map(\.label) == ["總計", "Cursor", "Grok Bot"])
        #expect(rows.map(\.window.used) == [30, 40, 70])
        #expect(!rows.map(\.label).contains("第三方"))

        let onlyExtras = QuotaReading(
            service: .cursor, capturedAt: 1, windows: [],
            extras: [QuotaExtra(lane: .thirdParty, kind: .month, used: 5)],
            isLocal: true
        )
        #expect(QuotaText.rows(onlyExtras).map(\.label) == ["第三方"])
        #expect(QuotaRingSelection.value(for: .cursor, readings: [onlyExtras], now: Date()) == nil)

        let week = QuotaReading(
            service: .cursor, capturedAt: 1,
            windows: [QuotaWindow(kind: .week, used: 70, resets: 4_102_444_800)],
            isLocal: true
        )
        #expect(QuotaText.rows(week).map(\.label) == ["每週"])
        #expect(QuotaText.rowLabel(service: .claude, kind: .month, lane: nil) == QuotaText.window(.month))
        #expect(QuotaText.usagePage(.cursor, localID: nil)?.absoluteString == "https://cursor.com/dashboard/billing")
    }

    @Test("月額度有無 extras 時外圈選值相同")
    func ringIgnoresExtras() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let window = QuotaWindow(kind: .month, used: 44, resets: 1_800_086_400)
        let plain = QuotaReading(service: .cursor, capturedAt: 1_799_990_000, windows: [window], isLocal: true)
        let extra = QuotaReading(
            service: .cursor, capturedAt: 1_799_990_000, windows: [window],
            extras: [QuotaExtra(lane: .grokBot, kind: .week, used: 90, resets: 1_800_086_400)],
            isLocal: true
        )
        #expect(QuotaRingSelection.value(for: .cursor, readings: [plain], now: now)?.used
            == QuotaRingSelection.value(for: .cursor, readings: [extra], now: now)?.used)
    }

    @Test("Chrome 只有 cursor 登入時四列出現，Heavy 仍未登入，金鑰只讀一次")
    func chromeOnlyCursor() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        let reads = Counter()
        env.chromeReads = { reads.increment(); return FakeChrome.password }
        let fetcher = env.fetcher()
        let sample = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.first?.used == 30)
        #expect(sample.extras?.map(\.lane) == [.cursor, .thirdParty, .grokBot])
        #expect(sample.account?.id == Self.user)
        var heavy = GrokWebQuota()
        heavy.loadLogins = { env.shared.grokLogins() }
        #expect(await heavy.fetch() == .failure(.notLoggedIn))
        #expect(reads.value == 1)
    }

    @Test("兩種登入都有時每次更新金鑰只讀一次")
    func sharedKeyOnce() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeBoth()
        try env.writeConfig()
        let reads = Counter()
        env.chromeReads = { reads.increment(); return FakeChrome.password }
        let fetcher = env.fetcher()
        _ = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        var heavy = GrokWebQuota()
        heavy.chromeRoot = env.chrome.root
        heavy.loadLogins = { env.shared.grokLogins() }
        heavy.configureSession = env.grok.install
        heavy.worker = env.worker
        _ = await heavy.fetch()
        #expect(reads.value == 1)
    }

    @Test("別的帳號即使重置時間相同也不送額度查詢")
    func otherAccountSkipped() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeProfiles(otherFirst: true)
        try env.writeConfig()
        let fetcher = env.fetcher()
        let sample = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.extras?.map(\.used) == [40, 5, 70])
        let quotaCalls = env.server.requests.filter {
            $0.url == CursorWebQuota.summaryURL || $0.url == CursorWebQuota.sandURL
        }
        #expect(quotaCalls.count == 2)
        #expect(quotaCalls.allSatisfy { ($0.value(forHTTPHeaderField: "Cookie") ?? "").contains("synth-cursor") })
    }

    @Test("設定檔可用時只接受對得上的 id；缺設定檔時比 email")
    func accountRules() async throws {
        do {
            let env = try Env()
            defer { env.remove() }
            try env.chromeCursor(token: env.jwt(sub: Self.auth))
            try env.writeConfig()
            let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
            #expect(sample.extras?.count == 3)
        }
        do {
            let env = try Env()
            defer { env.remove() }
            try env.chromeCursor(token: "not-a-jwt")
            try env.writeConfig()
            env.me = ["sub": Self.auth, "email": Self.email]
            let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
            #expect(sample.extras?.count == 3)
        }
        do {
            let env = try Env()
            defer { env.remove() }
            try env.chromeCursor(token: env.jwt(sub: "other|synth-cursor"))
            try env.writeConfig()
            env.me = ["sub": "other|nope", "email": Self.email]
            let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
            #expect(sample.windows.first?.used == 30)
            #expect(sample.extras == nil)
            #expect(!env.server.requests.contains { $0.url == CursorWebQuota.summaryURL })
        }
        do {
            let env = try Env()
            defer { env.remove() }
            try env.chromeCursor()
            env.me = ["sub": Self.auth, "email": "  SYNTH.CURSOR@example.com "]
            let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
            #expect(sample.extras?.count == 3)
        }
        do {
            let env = try Env()
            defer { env.remove() }
            try env.chromeCursor()
            env.meStatus = 204
            let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
            #expect(sample.extras == nil)
            #expect(!env.server.requests.contains { $0.url == CursorWebQuota.summaryURL })
        }
    }

    @Test("App 資料庫用複本讀 WAL，來源目錄不變")
    func appDatabaseClone() throws {
        let env = try Env()
        defer { env.remove() }
        try env.writeApp(token: env.jwt(sub: Self.auth), wal: true, dropSHM: true)
        let before = env.tree()
        let web = env.web()
        let cookie = try web.readAppCookie().get()
        #expect(cookie.contains("synth-cursor"))
        #expect(env.tree() == before)
        #expect(!FileManager.default.fileExists(atPath: env.database.path + "-shm") || env.tree().keys.contains("state.vscdb-shm"))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("chorus-cursor-app-") }
        #expect(leftovers.allSatisfy { name in
            let url = FileManager.default.temporaryDirectory.appending(path: name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return modified < Date().addingTimeInterval(-1)
        })
    }

    @Test("讀取途中寫入就重讀新值")
    func appDatabaseRace() throws {
        for stage in [CursorWebQuota.AppStage.checked, .mid, .cloned] {
            let env = try Env()
            defer { env.remove() }
            try env.writeApp(token: env.jwt(sub: Self.auth, marker: "old"), wal: true, dropSHM: false)
            var web = env.web()
            let once = Once()
            let replacement = env.jwt(sub: Self.auth, marker: "new")
            web.appHook = { current in
                guard current == stage, once.take() else { return }
                try? env.writeApp(token: replacement, wal: true, dropSHM: false)
            }
            let cookie = try web.readAppCookie().get()
            #expect(cookie.contains("new") || env.subjectMarker(cookie) == "new")
        }
    }

    @Test("缺重置時間時由下一個登入補上；補不到就保留百分比")
    func fillMissingReset() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        env.summaryEnd = nil
        try env.writeApp(token: env.jwt(sub: Self.auth), wal: false, dropSHM: true)
        env.appFill = true
        let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.extras?.first?.resets != nil)

        let stuck = try Env()
        defer { stuck.remove() }
        try stuck.chromeCursor()
        try stuck.writeConfig()
        stuck.summaryEnd = "bad"
        let partial = try await stuck.fetcher().fetch(.cursor, target: .executable(stuck.cli)).get()
        #expect(partial.extras?.first?.used == 40)
        #expect(partial.extras?.first?.resets == nil)
    }

    @Test("沒有登入或重新導向時只留總計")
    func webFailuresKeepTotal() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.writeConfig()
        env.redirect = true
        let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.first?.used == 30)
        #expect(sample.extras == nil)
    }

    @Test("App 金鑰允許後只讀一次，拒絕後不再問")
    func appKeyCache() throws {
        let env = try Env()
        defer { env.remove() }
        let encrypted = try env.encryptedToken(env.jwt(sub: Self.auth))
        try env.writeApp(token: encrypted, wal: false, dropSHM: true)
        let reads = Counter()
        let cache = CursorAppKeyCache()
        var web = env.web()
        web.appKeys = cache
        web.readAppPassword = { account in
            reads.increment()
            return account == "Cursor Key" ? .found(Data("cursor-app-password".utf8)) : .missing
        }
        _ = try web.readAppCookie().get()
        _ = try web.readAppCookie().get()
        #expect(reads.value == 1)

        let denied = CursorAppKeyCache()
        let denyReads = Counter()
        web.appKeys = denied
        web.readAppPassword = { _ in
            denyReads.increment()
            return .denied
        }
        #expect(web.readAppCookie() == .failure(.commandFailed))
        #expect(web.readAppCookie() == .failure(.commandFailed))
        #expect(denyReads.value == 1)
    }

    @Test("請求只帶 cursor.com 的 cookie，輸出檔不含登入資料")
    func requestIsolation() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeBoth()
        try env.writeConfig()
        let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
        #expect(env.server.requests.allSatisfy { $0.url?.host == "cursor.com" })
        #expect(env.server.requests.allSatisfy { ($0.value(forHTTPHeaderField: "Cookie") ?? "").contains("WorkosCursorSessionToken") })
        #expect(!env.server.requests.contains { ($0.value(forHTTPHeaderField: "Cookie") ?? "").contains("sso=") })
        let file = try QuotaMerge.update(
            QuotaSyncFile(), with: [.cursor: .success(sample)], at: 1_800_000_000,
            localID: "00000000-0000-4000-8000-00000000000A", localKey: nil, peers: []
        ).encoded()
        let text = String(decoding: file, as: UTF8.self)
        #expect(!text.contains(Self.email))
        #expect(!text.contains(Self.auth))
        #expect(!text.contains("WorkosCursorSessionToken"))
        #expect(!text.contains(Self.user))
    }

    @Test("Chrome 確認沒有 Grok Bot 且其他列完整時不讀 App")
    func chromeCompleteSkipsApp() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        env.sandAbsent = true
        try env.writeApp(token: env.jwt(sub: Self.auth), wal: false, dropSHM: true)
        let appReads = Counter()
        env.appReads = { appReads.increment() }
        let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.first?.used == 30)
        #expect(sample.extras?.map(\.lane) == [.cursor, .thirdParty])
        #expect(appReads.value == 0)
        #expect(!QuotaText.rows(QuotaReading(
            service: .cursor, capturedAt: 1, windows: sample.windows, extras: sample.extras, isLocal: true
        )).map(\.label).contains("Grok Bot"))
    }

    @Test("缺第三方百分比時該列不出現，也不補 0")
    func missingThirdPartyIsOmitted() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        env.omitAPI = true
        let sample = try await env.fetcher().fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.extras?.map(\.lane) == [.cursor, .grokBot])
        #expect(sample.extras?.contains { $0.lane == .thirdParty } != true)
        let rows = QuotaText.rows(QuotaReading(
            service: .cursor, capturedAt: 1, windows: sample.windows, extras: sample.extras, isLocal: true
        ))
        #expect(rows.map(\.label) == ["總計", "Cursor", "Grok Bot"])
        #expect(!rows.contains { $0.window.used == 0 && $0.lane == .thirdParty })
    }

    @Test("假 CLI：沒有總計時只顯示有值的列，並寫進快照與同步檔")
    func extrasWithoutTotal() async throws {
        let env = try Env(usageSleep: true)
        defer { env.remove() }
        let web: @Sendable (String, String?, Duration) async -> CursorWebQuotaState? = { _, _, _ in
            var state = CursorWebQuotaState(membershipType: "ultra")
            state.cursor = .complete(QuotaWindow(kind: .month, used: 40, resets: 4_102_444_800))
            state.thirdParty = .complete(QuotaWindow(kind: .month, used: 5, resets: 4_102_444_800))
            state.grokBot = .complete(QuotaWindow(kind: .week, used: 70, resets: 4_102_444_800))
            return state
        }
        var fetcher = QuotaFetcher(timeout: .seconds(2), fetchHeavy: { .failure(.unsupported) })
        fetcher.fetchCursorWeb = web
        let root = FileManager.default.temporaryDirectory.appending(path: "chorus-cursor-store-\(UUID().uuidString)")
        let suite = "cursor-quota-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = KeychainStore(service: "CursorQuota.\(UUID().uuidString)")
        defer {
            keychain.delete(account: QuotaKeyStorage.account)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let store = QuotaStore(
            settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
            files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: UUID().uuidString)
        ) {
            [.cursor: await fetcher.fetch(.cursor, target: .executable(env.cli))]
        }
        settings.quotaEnabled = true
        await store.updateActivation()?.value
        await store.refresh()
        let reading = try #require(store.readings[.cursor]?.first)
        #expect(reading.windows.isEmpty)
        #expect(QuotaText.rows(reading).map(\.label) == ["Cursor", "第三方", "Grok Bot"])
        #expect(reading.account?.id == Self.user)
        #expect(QuotaRingSelection.value(for: .cursor, readings: [reading], now: Date()) == nil)
        let snapshot = try #require(defaults.data(forKey: QuotaStore.snapshotKey))
        let decoded = try #require(QuotaSyncFile.decode(snapshot, now: Date()))
        #expect(decoded[.cursor]?.windows.isEmpty == true)
        #expect(decoded[.cursor]?.extras?.count == 3)
        #expect(try String(contentsOf: env.whoamiCount, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "2")
    }

    @Test("第二次帳號查詢逾時時不混入未確認的總計")
    func secondWhoamiTimeoutDropsCLI() async throws {
        let env = try Env(secondWhoami: .sleep)
        defer { env.remove() }
        let web: @Sendable (String, String?, Duration) async -> CursorWebQuotaState? = { _, _, _ in
            var state = CursorWebQuotaState(membershipType: "ultra")
            state.cursor = .complete(QuotaWindow(kind: .month, used: 40, resets: 4_102_444_800))
            state.thirdParty = .complete(QuotaWindow(kind: .month, used: 5, resets: 4_102_444_800))
            state.grokBot = .complete(QuotaWindow(kind: .week, used: 70, resets: 4_102_444_800))
            return state
        }
        var fetcher = QuotaFetcher(timeout: .seconds(8), fetchHeavy: { .failure(.unsupported) })
        fetcher.fetchCursorWeb = web
        let sample = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.isEmpty)
        #expect(sample.extras?.map(\.used) == [40, 5, 70])
        #expect(sample.account == nil)

        let root = FileManager.default.temporaryDirectory.appending(path: "chorus-cursor-mix-\(UUID().uuidString)")
        let suite = "cursor-mix-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = KeychainStore(service: "CursorMix.\(UUID().uuidString)")
        defer {
            keychain.delete(account: QuotaKeyStorage.account)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let previous = QuotaMerge.update(
            QuotaSyncFile(),
            with: [.cursor: .success(QuotaSample(windows: [QuotaWindow(kind: .month, used: 25, resets: 4_102_444_800)],
                                                 account: QuotaAccount(id: Self.user)))],
            at: 1_700_000_000, localID: "00000000-0000-4000-8000-00000000000A", localKey: nil, peers: []
        )
        defaults.set(try previous.encoded(), forKey: QuotaStore.snapshotKey)
        let store = QuotaStore(
            settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
            files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: "00000000-0000-4000-8000-00000000000A")
        ) {
            [.cursor: .success(sample)]
        }
        settings.quotaEnabled = true
        await store.updateActivation()?.value
        await store.refresh()
        let reading = try #require(store.readings[.cursor]?.first)
        #expect(reading.windows.isEmpty)
        #expect(QuotaText.rows(reading).map(\.window.used) == [40, 5, 70])
        #expect(reading.account == nil)
        let raw = try #require(defaults.data(forKey: QuotaStore.snapshotKey))
        let text = String(decoding: raw, as: UTF8.self)
        #expect(!text.contains("\"used\":30") && !text.contains("\"used\":25"))
        #expect(!text.contains("account"))
        let decoded = try #require(QuotaSyncFile.decode(raw, now: Date()))
        #expect(decoded[.cursor]?.windows.isEmpty == true)
        #expect(decoded[.cursor]?.extras?.count == 3)
        #expect(QuotaRingSelection.value(for: .cursor, readings: [reading], now: Date()) == nil)
    }

    @Test("末次帳號核對失敗時不把未確認總計和網頁列混在一起")
    func mixAccountCases() async throws {
        let rows: @Sendable (Bool, String) -> CursorWebQuotaState = { includeTotal, plan in
            var state = CursorWebQuotaState(membershipType: plan)
            if includeTotal { state.total = .complete(QuotaWindow(kind: .month, used: 31, resets: 4_102_444_800)) }
            state.cursor = .complete(QuotaWindow(kind: .month, used: 40, resets: 4_102_444_800))
            state.thirdParty = .complete(QuotaWindow(kind: .month, used: 5, resets: 4_102_444_800))
            state.grokBot = .complete(QuotaWindow(kind: .week, used: 70, resets: 4_102_444_800))
            return state
        }
        func fetch(
            second: Env.Whoami = .ok, first: Env.Whoami = .ok, usageSleep: Bool = false,
            web: CursorWebQuotaState?
        ) async throws -> QuotaSample {
            let env = try Env(usageSleep: usageSleep, firstWhoami: first, secondWhoami: second)
            defer { env.remove() }
            var fetcher = QuotaFetcher(timeout: .seconds(2), fetchHeavy: { .failure(.unsupported) })
            fetcher.fetchCursorWeb = { _, _, _ in web }
            return try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        }

        let failed = try await fetch(second: .fail, web: rows(false, "ultra"))
        #expect(failed.windows.isEmpty)
        #expect(failed.extras?.map(\.used) == [40, 5, 70])
        #expect(failed.account == nil)

        let webTotal = try await fetch(second: .sleep, web: rows(true, "ultra"))
        #expect(webTotal.windows.first?.used == 31)
        #expect(webTotal.extras?.map(\.used) == [40, 5, 70])
        #expect(webTotal.account == nil)

        let noRows = try await fetch(second: .sleep, web: CursorWebQuotaState())
        #expect(noRows.windows.first?.used == 30)
        #expect(noRows.extras == nil)
        #expect(noRows.account == nil)

        let pro = try await fetch(second: .sleep, web: rows(false, "pro"))
        #expect(pro.windows.first?.used == 30)
        #expect(pro.extras == nil)
        #expect(pro.account == nil)

        let usageLate = try await fetch(second: .sleep, usageSleep: true, web: rows(false, "ultra"))
        #expect(usageLate.windows.isEmpty)
        #expect(usageLate.extras?.map(\.used) == [40, 5, 70])
        #expect(usageLate.account == nil)

        let switched = try await fetch(second: .other, web: rows(false, "ultra"))
        #expect(switched.windows.first?.used == 30)
        #expect(switched.extras == nil)
        #expect(switched.account == nil)

        let env = try Env(firstWhoami: .sleep)
        defer { env.remove() }
        let calls = Counter()
        var fetcher = QuotaFetcher(timeout: .seconds(2), fetchHeavy: { .failure(.unsupported) })
        fetcher.fetchCursorWeb = { _, _, _ in
            calls.increment()
            return rows(false, "ultra")
        }
        let firstLate = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(firstLate.windows.first?.used == 30)
        #expect(firstLate.extras == nil)
        #expect(firstLate.account == nil)
        #expect(calls.value == 0)
    }

    @Test("Grok Bot 拖過期限時總計與月額度列仍在")
    func sandStallKeepsMonthlyRows() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        env.sandHang = true
        var fetcher = env.fetcher()
        fetcher.timeout = .seconds(2)
        let sample = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.first?.used == 30)
        #expect(sample.extras?.map(\.lane) == [.cursor, .thirdParty])
    }

    @Test("App 鑰匙圈卡住時總計與 Chrome 的列仍在")
    func appKeyStallKeepsChromeRows() async throws {
        let env = try Env()
        defer { env.remove() }
        try env.chromeCursor()
        try env.writeConfig()
        env.summaryEnd = nil
        try env.writeApp(token: env.encryptedToken(env.jwt(sub: Self.auth)), wal: false, dropSHM: true)
        env.appPassword = {
            Thread.sleep(forTimeInterval: 8)
            return .found(Data("cursor-app-password".utf8))
        }
        var fetcher = env.fetcher()
        fetcher.timeout = .seconds(2)
        let sample = try await fetcher.fetch(.cursor, target: .executable(env.cli)).get()
        #expect(sample.windows.first?.used == 30)
        #expect(sample.extras?.map(\.used) == [40, 5, 70])
        #expect(sample.extras?.first { $0.lane == .cursor }?.resets == nil)
        #expect(sample.extras?.first { $0.lane == .thirdParty }?.resets == nil)
    }
}

private final class Once: @unchecked Sendable {
    private var fired = false
    func take() -> Bool {
        guard !fired else { return false }
        fired = true
        return true
    }
}

private final class Env: @unchecked Sendable {
    enum Whoami { case ok, sleep, fail, other }

    let chrome: FakeChrome
    let cli: URL
    let directory: URL
    let database: URL
    let config: URL
    let whoamiCount: URL
    let worker = BackupIOWorker(files: CloudBackupFiles(location: .fixed(nil), deviceName: "Test", deviceID: "test"))
    private let reads = ReadBox()
    var chromeReads: @Sendable () -> Data? {
        get { reads.chrome }
        set { reads.chrome = newValue }
    }
    var appReads: @Sendable () -> Void {
        get { reads.app }
        set { reads.app = newValue }
    }
    var me: [String: String] = ["sub": "auth0|synth-cursor", "email": "synth.cursor@example.com"]
    var meStatus = 200
    var summaryEnd: String? = "2030-01-01T00:00:00Z"
    var appFill = false
    var sandAbsent = false
    var omitAPI = false
    var sandHang = false
    var redirect = false
    var appPassword: @Sendable () -> CursorAppKeyCache.Outcome = { .missing }
    let grok = FakeGrok { _ in .init(body: FakeGrok.plan(heavy: true)) }
    let server: FakeGrok
    let shared: ChromeSharedLogins
    private let box: Box

    final class ReadBox: @unchecked Sendable {
        var chrome: @Sendable () -> Data? = { FakeChrome.password }
        var app: @Sendable () -> Void = {}
    }

    final class Box: @unchecked Sendable {
        var me: [String: String]
        var meStatus: Int
        var summaryEnd: String?
        var appFill: Bool
        var sandAbsent: Bool
        var omitAPI: Bool
        var sandHang: Bool
        var redirect: Bool
        init(
            me: [String: String], meStatus: Int, summaryEnd: String?,
            appFill: Bool, sandAbsent: Bool, omitAPI: Bool, sandHang: Bool, redirect: Bool
        ) {
            self.me = me
            self.meStatus = meStatus
            self.summaryEnd = summaryEnd
            self.appFill = appFill
            self.sandAbsent = sandAbsent
            self.omitAPI = omitAPI
            self.sandHang = sandHang
            self.redirect = redirect
        }
    }

    init(usageSleep: Bool = false, firstWhoami: Whoami = .ok, secondWhoami: Whoami = .ok) throws {
        chrome = try FakeChrome()
        directory = FileManager.default.temporaryDirectory.appending(path: "chorus-cursor-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = directory.appending(path: "state.vscdb")
        config = directory.appending(path: "cli-config.json")
        whoamiCount = directory.appending(path: "whoami-count")
        let usage = usageSleep
            ? "exec sleep 30"
            : #"echo '{"status":"ok","plan":"Ultra","period":"monthly","usedPercent":30,"resetsAt":"2030-01-01T00:00:00Z"}'"#
        func whoamiBody(_ mode: Whoami) -> String {
            switch mode {
            case .ok:
                #"echo '{"isAuthenticated":true,"userInfo":{"userId":424242,"email":"synth.cursor@example.com"}}'"#
            case .sleep:
                "exec sleep 8"
            case .fail:
                "exit 1"
            case .other:
                #"echo '{"isAuthenticated":true,"userInfo":{"userId":434343,"email":"other.cursor@example.com"}}'"#
            }
        }
        let script = """
            #!/bin/sh
            if [ "$1" = "whoami" ]; then
              n=0
              [ -f '\(whoamiCount.path)' ] && n=$(cat '\(whoamiCount.path)')
              echo $((n+1)) > '\(whoamiCount.path)'
              if [ "$n" = "0" ]; then
                \(whoamiBody(firstWhoami))
              else
                \(whoamiBody(secondWhoami))
              fi
              exit 0
            fi
            \(usage)
            """
        cli = directory.appending(path: "grok")
        try script.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        let box = Box(
            me: me, meStatus: 200, summaryEnd: summaryEnd,
            appFill: false, sandAbsent: false, omitAPI: false, sandHang: false, redirect: false
        )
        self.box = box
        let reads = self.reads
        shared = ChromeSharedLogins(
            chromeRoot: chrome.root, readPassword: { reads.chrome() }, retryDelay: 1_000
        )
        server = FakeGrok { request in
            if box.redirect { return .init(status: 302, location: "https://example.com/elsewhere") }
            let path = request.url?.path ?? ""
            let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let fromApp = cookie.contains("%3A%3A")
            if path.hasSuffix("/auth/me") {
                if box.meStatus != 200 { return .init(status: box.meStatus, body: Data()) }
                var identity = box.me
                if cookie.contains("other") {
                    identity = ["sub": "auth0|other-user", "email": "other.cursor@example.com"]
                }
                let data = try! JSONSerialization.data(withJSONObject: identity)
                return .init(body: data)
            }
            if path.hasSuffix("/usage-summary") {
                var end = ""
                let value = fromApp && box.appFill ? "2030-01-01T00:00:00Z" : box.summaryEnd
                if let value { end = ",\"billingCycleEnd\":\"\(value)\"" }
                let api = box.omitAPI ? "" : #","apiPercentUsed":5"#
                let body = #"{"membershipType":"ultra","individualUsage":{"plan":{"totalPercentUsed":31,"autoPercentUsed":40\#(api)}}\#(end)}"#
                return .init(body: Data(body.utf8))
            }
            if path.hasSuffix("/get-sand-usage-status") {
                if box.sandHang { Thread.sleep(forTimeInterval: 8) }
                if box.sandAbsent {
                    return .init(body: Data(#"{"includedLimitZero":true,"usagePercent":70}"#.utf8))
                }
                return .init(body: Data(#"{"includedLimitZero":false,"usagePercent":70,"nextResetTimestampUtc":"2030-01-08T00:00:00Z"}"#.utf8))
            }
            return .init(status: 404)
        }
    }

    func remove() {
        chrome.remove()
        try? FileManager.default.removeItem(at: directory)
    }

    func syncBox() {
        box.me = me
        box.meStatus = meStatus
        box.summaryEnd = summaryEnd
        box.appFill = appFill
        box.sandAbsent = sandAbsent
        box.omitAPI = omitAPI
        box.sandHang = sandHang
        box.redirect = redirect
    }

    func fetcher() -> QuotaFetcher {
        syncBox()
        var fetcher = QuotaFetcher(timeout: .seconds(8), fetchHeavy: { .failure(.unsupported) })
        let web = web()
        fetcher.fetchCursorWeb = { id, email, limit in
            await web.fetch(cliID: id, cliEmail: email, limit: limit)
        }
        return fetcher
    }

    func web() -> CursorWebQuota {
        syncBox()
        let reads = self.reads
        var quota = CursorWebQuota(
            chrome: shared,
            configURL: config,
            databaseURL: database,
            readAppPassword: { _ in self.appPassword() },
            appKeys: CursorAppKeyCache()
        )
        quota.worker = worker
        quota.retryDelay = 1_000
        quota.configureSession = server.install
        quota.appHook = { _ in reads.app() }
        return quota
    }

    func writeConfig() throws {
        let json = #"{"authInfo":{"userId":424242,"authId":"auth0|synth-cursor","email":"synth.cursor@example.com"}}"#
        try json.write(to: config, atomically: true, encoding: .utf8)
    }

    func jwt(sub: String, marker: String = "tok") -> String {
        func b64(_ text: String) -> String {
            Data(text.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        let exp = Int(Date().timeIntervalSince1970) + 3_600
        return "\(b64(#"{"alg":"none"}"#)).\(b64(#"{"sub":"\#(sub)","exp":\#(exp),"mark":"\#(marker)"}"#)).sig"
    }

    func subjectMarker(_ cookie: String) -> String? {
        guard let token = CursorWebQuota.token(from: cookie), let json = CursorWebQuota.jwtPayload(token) else { return nil }
        return json["mark"] as? String
    }

    func chromeCursor(token: String? = nil) throws {
        let value = "synth-cursor::\(token ?? jwt(sub: "auth0|synth-cursor"))"
        try chrome.profile("Default", cookies: [
            .init(host: ".cursor.com", name: "WorkosCursorSessionToken", value: value),
        ])
    }

    func chromeBoth() throws {
        let value = "synth-cursor::\(jwt(sub: "auth0|synth-cursor"))"
        try chrome.profile("Default", cookies: [
            .init(value: "synthetic-sso"),
            .init(host: ".cursor.com", name: "WorkosCursorSessionToken", value: value),
        ])
    }

    func chromeProfiles(otherFirst: Bool) throws {
        let other = "other::\(jwt(sub: "auth0|other-user"))"
        let same = "synth-cursor::\(jwt(sub: "auth0|synth-cursor"))"
        try chrome.profile("Default", cookies: [
            .init(host: ".cursor.com", name: "WorkosCursorSessionToken", value: otherFirst ? other : same),
        ])
        try chrome.profile("Profile 1", cookies: [
            .init(host: ".cursor.com", name: "WorkosCursorSessionToken", value: same),
        ])
    }

    func writeApp(token: String, wal: Bool, dropSHM: Bool) throws {
        let path = database.path
        if !FileManager.default.fileExists(atPath: path) {
            try FakeChrome.sqlite(path, """
                PRAGMA journal_mode=\(wal ? "WAL" : "DELETE");
                CREATE TABLE ItemTable(key TEXT PRIMARY KEY, value TEXT);
                """)
        }
        let escaped = token.replacingOccurrences(of: "'", with: "''")
        try FakeChrome.sqlite(path, "INSERT OR REPLACE INTO ItemTable VALUES ('cursorAuth/accessToken', '\(escaped)');")
        if dropSHM {
            try? FileManager.default.removeItem(atPath: path + "-shm")
        }
    }

    func encryptedToken(_ token: String) throws -> String {
        let password = Data("cursor-app-password".utf8)
        let key = try #require(GrokWebQuota.deriveKey(password))
        let plain = Data(token.utf8)
        let iv = [UInt8](repeating: 0x20, count: 16)
        var output = [UInt8](repeating: 0, count: plain.count + 16)
        var written = 0
        let capacity = output.count
        let status = key.withUnsafeBytes { keyBytes in
            plain.withUnsafeBytes { input in
                CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, keyBytes.count, iv, input.baseAddress, input.count, &output, capacity, &written)
            }
        }
        try #require(status == kCCSuccess)
        let blob = Data("v10".utf8) + Data(output[..<written])
        return "cursor-safe-storage:v1:" + blob.base64EncodedString()
    }

    struct Stamp: Equatable {
        var size: Int
        var inode: UInt64
        var mtime: Date
    }

    func tree() -> [String: Stamp] {
        let root = database.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var result: [String: Stamp] = [:]
        for name in names where name.hasPrefix("state.vscdb") {
            let url = root.appending(path: name)
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey])
            let inode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64) ?? 0
            result[name] = Stamp(size: values?.fileSize ?? -1, inode: inode, mtime: values?.contentModificationDate ?? .distantPast)
        }
        return result
    }
}

private final class Counter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func increment() { count.withLock { $0 += 1 } }
}

/// 合成的 Chrome 設定檔，放在 APFS 的系統暫存目錄。
private struct FakeChrome {
    static let password = Data("synthetic-safe-storage".utf8)

    struct Cookie {
        var host = ".grok.com"
        var name = "sso"
        var value: String
        var expires = Date(timeIntervalSinceNow: 86_400)
        var partition = ""
    }

    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "chorus-fake-chrome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var fs = statfs()
        try #require(statfs(root.path, &fs) == 0)
        let type = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        try #require(type == "apfs")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func quota(_ server: FakeGrok) -> GrokWebQuota {
        var quota = GrokWebQuota()
        quota.chromeRoot = root
        quota.readPassword = { Self.password }
        quota.worker = BackupIOWorker(files: CloudBackupFiles(location: .fixed(nil), deviceName: "Test", deviceID: "test"))
        quota.retryDelay = 1_000
        quota.configureSession = server.install
        return quota
    }

    @discardableResult
    func profile(_ name: String, cookies: [Cookie]) throws -> String {
        let directory = root.appending(path: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appending(path: "Cookies").path
        var sql = """
            PRAGMA journal_mode=TRUNCATE;
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
            INSERT INTO meta VALUES ('version', '24');
            CREATE TABLE cookies(host_key TEXT, name TEXT, encrypted_value BLOB, has_expires INTEGER, expires_utc INTEGER, top_frame_site_key TEXT);
            """
        for cookie in cookies {
            let blob = Self.hex(try Self.encrypt(cookie.value, host: cookie.host))
            let expires = Int64((cookie.expires.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
            sql += "INSERT INTO cookies VALUES ('\(cookie.host)', '\(cookie.name)', X'\(blob)', 1, \(expires), '\(cookie.partition)');"
        }
        try Self.sqlite(path, sql)
        return path
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }

    static func encrypt(_ value: String, host: String = ".grok.com") throws -> Data {
        let key = try #require(GrokWebQuota.deriveKey(password))
        let plain = Data(SHA256.hash(data: Data(host.utf8))) + Data(value.utf8)
        let iv = [UInt8](repeating: 0x20, count: 16)
        var output = [UInt8](repeating: 0, count: plain.count + 16)
        let capacity = output.count
        var written = 0
        let status = key.withUnsafeBytes { keyBytes in
            plain.withUnsafeBytes { input in
                CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, keyBytes.count, iv, input.baseAddress, input.count, &output, capacity, &written)
            }
        }
        try #require(status == kCCSuccess)
        return Data("v10".utf8) + Data(output[..<written])
    }

    /// 寫入一律交給另一個行程。
    static func run(_ path: String, _ sql: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-bail", path, sql]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func sqlite(_ path: String, _ sql: String) throws {
        try #require(run(path, sql) == 0)
    }

    struct Holder {
        let process: Process
        let input: FileHandle

        func finish(_ sql: String) -> Int32 {
            input.write(Data((sql + "\n").utf8))
            try? input.close()
            process.waitUntilExit()
            return process.terminationStatus
        }

        func kill() {
            Darwin.kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
    }

    static func hold(_ path: String, _ sql: String) throws -> Holder {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-bail", path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data((sql + "\n.print held\n").utf8))
        var seen = ""
        while !seen.contains("held") {
            let chunk = output.fileHandleForReading.availableData
            try #require(!chunk.isEmpty)
            seen += String(decoding: chunk, as: UTF8.self)
        }
        return Holder(process: process, input: input.fileHandleForWriting)
    }
}

/// 攔截 URLSession 請求的假 grok.com。
private final class FakeGrok: Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data()
        var location: String?
        var grpcStatus: String?
    }

    private let id = UUID().uuidString
    private let reply: @Sendable (URLRequest) -> Reply
    private let seen = Mutex<[URLRequest]>([])
    var requests: [URLRequest] { seen.withLock { $0 } }

    init(_ reply: @escaping @Sendable (URLRequest) -> Reply) {
        self.reply = reply
        FakeGrokProtocol.servers.withLock { $0[id] = self }
    }

    var install: @Sendable (URLSessionConfiguration) -> Void {
        let id = id
        return { configuration in
            configuration.protocolClasses = [FakeGrokProtocol.self]
            configuration.httpAdditionalHeaders = [FakeGrokProtocol.header: id]
        }
    }

    func handle(_ request: URLRequest) -> Reply {
        seen.withLock { $0.append(request) }
        return reply(request)
    }

    static func plan(heavy: Bool) -> Data {
        let tier = heavy ? "SUBSCRIPTION_TIER_SUPER_GROK_PRO" : "SUBSCRIPTION_TIER_GROK_PRO"
        return Data(#"{"subscriptions":[{"tier":"\#(tier)","status":"SUBSCRIPTION_STATUS_ACTIVE","billingSystem":"BILLING_SYSTEM_LEGACY"}]}"#.utf8)
    }

    static func credits(_ used: Float) -> Data {
        func varint(_ value: UInt64) -> [UInt8] {
            var rest = value, out: [UInt8] = []
            while rest >= 0x80 { out.append(UInt8(rest & 0x7F) | 0x80); rest >>= 7 }
            return out + [UInt8(rest)]
        }
        func message(_ field: UInt8, _ body: [UInt8]) -> [UInt8] { [field << 3 | 2] + varint(UInt64(body.count)) + body }
        let start = UInt64(Date().timeIntervalSince1970) - 86_400
        let period = message(2, [0x08] + varint(start)) + message(3, [0x08] + varint(start + 7 * 86_400))
        let float = [0x0D] + (0..<4).map { UInt8(truncatingIfNeeded: used.bitPattern >> ($0 * 8)) }
        let body = message(1, float + message(8, period))
        return Data([0, 0, 0, 0, UInt8(body.count)] + body)
    }
}

private final class FakeGrokProtocol: URLProtocol {
    static let header = "X-Fake-Grok"
    static let servers = Mutex<[String: FakeGrok]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.header),
              let server = Self.servers.withLock({ $0[id] }), let url = request.url
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let reply = server.handle(request)
        var headers: [String: String] = [:]
        headers["Location"] = reply.location
        headers["grpc-status"] = reply.grpcStatus
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        if let location = reply.location.flatMap(URL.init(string:)) {
            var next = request
            next.url = location
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
