import ChorusCore
import Foundation
import Observation
import Security
import Synchronization

/// 本機私鑰的存放處。正式用 `KeychainStore`，測試可換成不可用的版本。
struct QuotaKeyStorage: Sendable {
    static let account = "quota.accountKey"

    var status: @Sendable () -> OSStatus
    var read: @Sendable () -> Data?
    var write: @Sendable (Data) -> Bool

    init(keychain: KeychainStore) {
        status = { keychain.itemStatus(forAccount: Self.account) }
        read = { keychain.data(forAccount: Self.account) }
        write = { keychain.set($0, forAccount: Self.account) }
    }

    init(status: @escaping @Sendable () -> OSStatus, read: @escaping @Sendable () -> Data?, write: @escaping @Sendable (Data) -> Bool) {
        self.status = status
        self.read = read
        self.write = write
    }

    /// 只有確定不存在才產生新私鑰；讀不到或存不進去就不用金鑰。
    func loadOrCreate() -> Data? {
        switch status() {
        case errSecSuccess:
            guard let data = read(), QuotaAccountCrypto.publicKey(for: data) != nil else { return nil }
            return data
        case errSecItemNotFound:
            let fresh = QuotaAccountCrypto.makePrivateKey()
            return write(fresh) ? fresh : nil
        default:
            return nil
        }
    }
}

/// 關閉開關時讓排在 I/O worker 上的寫入作廢。
private final class QuotaWriteGate: Sendable {
    private let generation = Mutex(0)

    func advance() -> Int {
        generation.withLock { $0 += 1; return $0 }
    }

    func isCurrent(_ value: Int) -> Bool {
        generation.withLock { $0 == value }
    }
}

/// 額度的本機快照、手動更新與 iCloud 讀寫。閒置不查；CLI 收工後由既有掃描觸發一次更新。
@MainActor
@Observable
final class QuotaStore {
    typealias Fetch = @MainActor () async -> [QuotaService: Result<QuotaSample, QuotaFailure>]

    static let snapshotKey = "chorus.quota.snapshot"

    private(set) var readings: [QuotaService: [QuotaReading]] = [:]
    /// 合併前本機各服務的帳號 id。用量頁只用這裡的值，不拿其他 Mac 的 id。
    private(set) var localAccounts: [QuotaService: String] = [:]
    private(set) var failures: [QuotaService: QuotaFailure] = [:]
    private(set) var isRefreshing = false
    /// nil 表示還沒確認。
    private(set) var isSynced: Bool?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keys: QuotaKeyStorage
    @ObservationIgnored private let worker: BackupIOWorker
    @ObservationIgnored private let deviceID: String
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let active: Bool
    @ObservationIgnored private let gate = QuotaWriteGate()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var privateKey: Data?
    @ObservationIgnored private var snapshot = QuotaSyncFile()
    @ObservationIgnored private var peers: [QuotaPeerFile] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private weak var workHub: KeepAwakeSourceHub?
    @ObservationIgnored private var workTracker: QuotaWorkTracker?
    @ObservationIgnored private var autoRefreshTask: Task<Void, Never>?

    init(
        settings: SettingsStore,
        defaults: UserDefaults,
        keys: QuotaKeyStorage,
        files: CloudBackupFiles,
        active: Bool = true,
        now: @escaping @Sendable () -> Date = { Date() },
        fetch: @escaping Fetch
    ) {
        self.settings = settings
        self.defaults = defaults
        self.keys = keys
        worker = BackupIOWorker(files: files)
        deviceID = QuotaSyncFile.deviceID(files.deviceID) ?? files.deviceID
        self.active = active
        self.now = now
        self.fetch = fetch
    }

    private var enabled: Bool { isOn && settings.quotaEnabled }

    private func isCurrent(_ value: Int) -> Bool { enabled && value == generation }

    /// 接上既有工作來源。測試主機 `active` 為 false 時不啟動掃描。
    func follow(_ hub: KeepAwakeSourceHub) {
        guard active else { return }
        workHub = hub
        if isOn { startFollowing() }
    }

    /// 啟動或切換開關後呼叫。
    @discardableResult
    func updateActivation() -> Task<Void, Never>? {
        guard active else { return nil }
        guard settings.quotaEnabled != isOn else { return syncTask }
        generation = gate.advance()
        refreshTask?.cancel()
        refreshTask = nil
        syncTask?.cancel()
        syncTask = nil
        isRefreshing = false
        failures = [:]
        peers = []
        isSynced = nil
        isOn = settings.quotaEnabled
        guard isOn else {
            stopFollowing()
            privateKey = nil
            snapshot = QuotaSyncFile()
            readings = [:]
            localAccounts = [:]
            return nil
        }
        startFollowing()
        privateKey = keys.loadOrCreate()
        snapshot = defaults.data(forKey: Self.snapshotKey).flatMap { QuotaSyncFile.decode($0, now: now()) } ?? QuotaSyncFile()
        snapshot.key = publicKey?.base64EncodedString()
        if privateKey == nil {
            for service in QuotaService.fetchable { snapshot[service]?.account = nil }
        }
        publish()
        let current = generation
        syncTask = Task { [weak self] in await self?.announce(current) }
        return syncTask
    }

    private var publicKey: Data? { privateKey.flatMap(QuotaAccountCrypto.publicKey(for:)) }

    /// 開啟時先放出自己的公鑰，別台下次更新才會加密給這台。
    private func announce(_ current: Int) async {
        guard let files = await scan(current), isCurrent(current) else { return }
        let own = files.first { $0.deviceID == deviceID }?.file
        if let own, snapshot.services.isEmpty, !own.services.isEmpty {
            snapshot.services = own.services
            if privateKey == nil {
                for service in QuotaService.fetchable { snapshot[service]?.account = nil }
            }
            publish()
        }
        if own == snapshot {
            if defaults.data(forKey: Self.snapshotKey) == nil, let data = try? snapshot.encoded() {
                defaults.set(data, forKey: Self.snapshotKey)
            }
            isSynced = true
            return
        }
        guard !isRefreshing, let data = try? snapshot.encoded() else { return }
        defaults.set(data, forKey: Self.snapshotKey)
        await write(data, current)
    }

    /// 打開選單時只重讀已有的檔。
    func reload() async {
        guard enabled, !isRefreshing else { return }
        _ = await scan(generation)
    }

    func refresh() async {
        guard enabled, !isRefreshing else { return }
        isRefreshing = true
        let current = generation
        let task = Task { [weak self] in
            guard let self else { return }
            await performRefresh(current)
        }
        refreshTask = task
        await task.value
    }

    private func performRefresh(_ current: Int) async {
        defer {
            if current == generation {
                isRefreshing = false
                refreshTask = nil
            }
        }
        await syncTask?.value
        guard isCurrent(current) else { return }
        let results = await fetch()
        guard isCurrent(current) else { return }
        let files = await scan(current)
        guard isCurrent(current) else { return }

        var nextFailures: [QuotaService: QuotaFailure] = [:]
        for (service, result) in results {
            if case let .failure(reason) = result { nextFailures[service] = reason }
        }
        // 只拿到 Claude 時，Gemini 舊數字仍在，但要讓使用者看得出這次沒更新。
        if case let .success(sample)? = results[.antigravity], sample.windows.isEmpty, !sample.claudeWindows.isEmpty {
            nextFailures[.antigravity] = .geminiUnreadable
        }
        failures = nextFailures
        snapshot = QuotaMerge.update(
            snapshot, with: results, at: Int64(now().timeIntervalSince1970),
            localID: deviceID, localKey: publicKey, peers: files == nil ? [] : peers
        )
        publish()
        guard let data = try? snapshot.encoded() else { return }
        defaults.set(data, forKey: Self.snapshotKey)
        if files != nil { await write(data, current) }
    }

    /// nil 表示 iCloud 不可用或讀取逾時。
    private func scan(_ current: Int) async -> [QuotaPeerFile]? {
        let date = now()
        let outcome = await worker.run(deadline: .seconds(15)) { files -> [QuotaPeerFile]? in
            files.probeAvailability() ? files.scanQuota(now: date) : nil
        }
        guard isCurrent(current) else { return nil }
        guard case let .completed(.success(found?)) = outcome else {
            isSynced = false
            return nil
        }
        peers = found.filter { $0.deviceID != deviceID }
        publish()
        return found
    }

    private func write(_ data: Data, _ current: Int) async {
        guard isCurrent(current) else { return }
        let gate = gate
        let outcome = await worker.run(deadline: .seconds(15)) { files -> Bool in
            guard gate.isCurrent(current) else { return false }
            try files.writeQuota(data)
            return true
        }
        guard isCurrent(current) else { return }
        if case .completed(.success(true)) = outcome { isSynced = true } else { isSynced = false }
    }

    private func publish() {
        let local = QuotaMerge.readings(
            from: [QuotaPeerFile(deviceID: deviceID, file: snapshot)],
            localID: deviceID, privateKey: privateKey
        )
        var accounts: [QuotaService: String] = [:]
        for reading in local {
            if let id = reading.account?.id { accounts[reading.service] = id }
        }
        localAccounts = accounts
        let files = [QuotaPeerFile(deviceID: deviceID, file: snapshot)] + peers
        readings = QuotaMerge.merge(QuotaMerge.readings(from: files, localID: deviceID, privateKey: privateKey))
    }

    private func startFollowing() {
        guard active, let hub = workHub else { return }
        workTracker = QuotaWorkTracker(start: now())
        hub.setWorkObserved(true)
        hub.agentActivity.onScan = { [weak self] scan in
            self?.handleWorkScan(scan)
        }
    }

    private func stopFollowing() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        workHub?.agentActivity.onScan = nil
        workHub?.setWorkObserved(false)
        workTracker = nil
    }

    private func handleWorkScan(_ scan: AgentWorkScan) {
        guard enabled, var tracker = workTracker, let hub = workHub else { return }
        let fire = tracker.scan(
            logs: scan.logs,
            commits: scan.commits,
            terminals: scan.terminals,
            orca: hub.orca.workingEngines,
            held: hub.orca.isWorkingNow || hub.leases.hasOpenWork,
            isRefreshing: isRefreshing,
            at: scan.at
        )
        workTracker = tracker
        guard fire, !isRefreshing else { return }
        autoRefreshTask?.cancel()
        autoRefreshTask = Task { [weak self] in
            guard let self else { return }
            await self.refresh()
            guard self.enabled else { return }
            self.workTracker?.refreshed(at: self.now())
        }
    }
}
