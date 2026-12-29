import ChorusCore
import Foundation
import SQLite3
import Synchronization
import Testing
@testable import Chorus

/// 掃描那一半（哪些檔算數、走到多深、mtime 怎麼讀）與兩層的合流。
/// 判定門檻本身在 `ChorusCoreTests/AgentActivityTests` 與
/// `AgentProcessActivityTests` 測，這裡只驗 App 端的組裝。
@MainActor
@Suite("AgentActivityMonitor")
struct AgentActivityMonitorTests {
    /// 腳本好的行程快照：每次 `snapshot` 吐一筆，用完之後重複最後一筆。
    private final class FakeProcessSampler: AgentProcessSampling {
        private let scripted: Mutex<[AgentProcessSnapshot]>
        private let seen = Mutex<[AgentProcessMatcher]>([])

        init(_ snapshots: [AgentProcessSnapshot]) {
            scripted = Mutex(snapshots)
        }

        /// 收到的 matcher（驗 `configureProcessDetection` 有把自訂名推下來）。
        var matchers: [AgentProcessMatcher] { seen.withLock { $0 } }

        func snapshot(matcher: AgentProcessMatcher) async -> AgentProcessSnapshot {
            seen.withLock { $0.append(matcher) }
            return scripted.withLock { queue in
                guard let first = queue.first else {
                    return AgentProcessSnapshot(samples: [], sampledAt: Date())
                }
                if queue.count > 1 { queue.removeFirst() }
                return first
            }
        }
    }

    /// 建一個假的 session log 根目錄。
    private func makeRoot() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "chorus-agent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ relativePath: String, in root: URL, agoSeconds: Double) throws {
        let url = root.appending(path: relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("{}\n".utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-agoSeconds)], ofItemAtPath: url.path
        )
    }

    private func monitor(
        _ sources: [ResolvedAgentLogSource],
        sampler: (any AgentProcessSampling)? = nil,
        graceSeconds: Double = 300
    ) -> AgentActivityMonitor {
        let monitor = AgentActivityMonitor(
            sources: sources, processSampler: sampler, graceSeconds: graceSeconds
        )
        // 單元測試不掃本機 Chrome，避免環境偶發變紅。
        monitor.chromiumThrottleWarningOverride = false
        return monitor
    }

    // MARK: - 第一層：session log

    @Test("Fresh session logs count, cold ones and non-jsonl files don't")
    func picksFreshLogs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // Codex 的 rollout 檔埋在 年/月/日 底下，走訪必須是遞迴的
        try write("2026/09/09/rollout-busy.jsonl", in: root, agoSeconds: 5)
        try write("cold.jsonl", in: root, agoSeconds: 3_600)
        try write("notes.md", in: root, agoSeconds: 5)

        let monitor = monitor([ResolvedAgentLogSource(engine: "Codex", root: root)])
        await monitor.refresh()

        #expect(monitor.isWorking)
        #expect(monitor.working.map { URL(fileURLWithPath: $0.id).lastPathComponent }
            == ["rollout-busy.jsonl"])
        #expect(monitor.engines == ["Codex"])
    }

    @Test("A root that doesn't exist is not an error, just no agents")
    func missingRootIsQuiet() async throws {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "chorus-agent-absent-\(UUID().uuidString)")
        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: missing)])
        await monitor.refresh()
        #expect(!monitor.isWorking)
    }

    @Test("The working/idle flip is what fires the callback, not membership churn")
    func notifiesOnlyOnFlip() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("a.jsonl", in: root, agoSeconds: 5)

        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: root)])
        var flips = 0
        monitor.onWorkingChanged = { flips += 1 }

        await monitor.refresh()
        #expect(flips == 1) // 收工 → 工作中
        try write("b.jsonl", in: root, agoSeconds: 5)
        await monitor.refresh()
        #expect(monitor.working.count == 2)
        #expect(flips == 1) // 多一個 session 不是翻面

        try FileManager.default.removeItem(at: root.appending(path: "a.jsonl"))
        try FileManager.default.removeItem(at: root.appending(path: "b.jsonl"))
        await monitor.refresh()
        #expect(!monitor.isWorking)
        #expect(flips == 2) // 工作中 → 收工
    }

    @Test("Stopping clears the state without firing the callback")
    func stopIsSilent() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("a.jsonl", in: root, agoSeconds: 5)

        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: root)])
        await monitor.refresh()
        var flips = 0
        monitor.onWorkingChanged = { flips += 1 }
        monitor.stop()
        #expect(!monitor.isWorking)
        #expect(flips == 0)
    }

    @Test("Skipped directories are not evidence — memory/ and node_modules/ get touched by other things")
    func skipsNoisyDirectories() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("memory/fresh.jsonl", in: root, agoSeconds: 5)
        try write("node_modules/pkg/fresh.jsonl", in: root, agoSeconds: 5)
        try write("real.jsonl", in: root, agoSeconds: 5)

        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: root)])
        await monitor.refresh()
        #expect(monitor.working.map { URL(fileURLWithPath: $0.id).lastPathComponent } == ["real.jsonl"])
    }

    @Test("maxDepth stops the walk — deep files cost IO every 30 seconds and are always stale")
    func honoursMaxDepth() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("top.jsonl", in: root, agoSeconds: 5)
        try write("a/deep.jsonl", in: root, agoSeconds: 5)

        let source = AgentLogSource(defaultPath: root.path, extensions: ["jsonl"], maxDepth: 1)
        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: root, source: source)])
        await monitor.refresh()
        #expect(monitor.working.map { URL(fileURLWithPath: $0.id).lastPathComponent } == ["top.jsonl"])
    }

    @Test("maxEntries caps the walk")
    func honoursMaxEntries() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<10 { try write("f\(index).jsonl", in: root, agoSeconds: 5) }

        let source = AgentLogSource(
            defaultPath: root.path, extensions: ["jsonl"], maxDepth: 3, maxEntries: 4
        )
        let monitor = monitor([ResolvedAgentLogSource(engine: "Claude Code", root: root, source: source)])
        await monitor.refresh()
        #expect(monitor.working.count == 4)
    }

    @Test("SQLite agents read db-wal only — db-shm mtime moves when any read-only tool polls it")
    func sqliteReadsWALOnly() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("state.db-wal", in: root, agoSeconds: 5)
        try write("state.db-shm", in: root, agoSeconds: 5)
        try write("state.db", in: root, agoSeconds: 5)

        let source = AgentLogSource(defaultPath: root.path, extensions: ["db-wal"], maxDepth: 1)
        let monitor = monitor([ResolvedAgentLogSource(engine: "Hermes", root: root, source: source)])
        await monitor.refresh()
        #expect(monitor.working.map { URL(fileURLWithPath: $0.id).lastPathComponent } == ["state.db-wal"])
    }

    // MARK: - 第二層：行程樹

    private func snapshot(
        _ samples: [AgentProcessSample], at date: Date = Date()
    ) -> AgentProcessSnapshot {
        AgentProcessSnapshot(samples: samples, sampledAt: date)
    }

    @Test("A process tree with no log evidence still counts, identified by pid")
    func processSamplesCount() async throws {
        let sampler = FakeProcessSampler([
            snapshot([
                AgentProcessSample(pid: 4_132, engine: "Cursor", agentID: "cursor", treeCPUSeconds: 1),
            ]),
        ])
        let monitor = monitor([], sampler: sampler)
        await monitor.refresh()
        #expect(monitor.engines == ["Cursor"])
        #expect(monitor.working.map(\.id) == ["pid:4132"])
    }

    @Test("A tree that stops burning CPU stays working until the grace runs out")
    func idleTreeRidesOutTheGrace() async throws {
        // 兩輪之間 CPU 完全沒長：第一次見到就算活動，接下來由 grace 收尾。
        let first = Date().addingTimeInterval(-60)
        let sampler = FakeProcessSampler([
            snapshot(
                [AgentProcessSample(pid: 4_132, engine: "Cursor", agentID: "cursor", treeCPUSeconds: 1)],
                at: first
            ),
            snapshot(
                [AgentProcessSample(pid: 4_132, engine: "Cursor", agentID: "cursor", treeCPUSeconds: 1)],
                at: Date()
            ),
        ])
        let monitor = monitor([], sampler: sampler)
        await monitor.refresh()
        await monitor.refresh()
        #expect(monitor.isWorking)
        #expect(monitor.working.map(\.lastWrite) == [first])
    }

    @Test("Turning process detection off drops the pid samples and the custom names reach the matcher")
    func configureProcessDetection() async throws {
        let sampler = FakeProcessSampler([
            snapshot([
                AgentProcessSample(pid: 4_132, engine: "Cursor", agentID: "cursor", treeCPUSeconds: 1),
            ]),
        ])
        let monitor = monitor([], sampler: sampler)
        monitor.configureProcessDetection(enabled: true, customProcessNames: ["yes"])
        await monitor.refresh()
        #expect(monitor.isWorking)
        #expect(sampler.matchers.last == AgentProcessMatcher(customProcessNames: ["yes"]))

        monitor.configureProcessDetection(enabled: false, customProcessNames: ["yes"])
        await monitor.refresh()
        #expect(!monitor.isWorking)
        #expect(sampler.matchers.count == 1) // 關掉之後不再去問
    }

    @Test("A Claude log and a Claude pid are one agent, not two")
    func dedupesAcrossLayers() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("a.jsonl", in: root, agoSeconds: 5)

        let sampler = FakeProcessSampler([
            snapshot([
                AgentProcessSample(pid: 4_132, engine: "Claude Code", agentID: "claude", treeCPUSeconds: 1),
            ]),
        ])
        let monitor = monitor(
            [ResolvedAgentLogSource(engine: "Claude Code", root: root)], sampler: sampler
        )
        await monitor.refresh()
        #expect(monitor.working.count == 1)
        #expect(monitor.working.map { URL(fileURLWithPath: $0.id).lastPathComponent } == ["a.jsonl"])
    }

    @Test("Chromium throttle warning updates on refresh and clears on stop")
    func chromiumThrottleWarningLifecycle() async {
        let monitor = AgentActivityMonitor(sources: [], processSampler: nil)
        monitor.chromiumThrottleWarningOverride = true
        await monitor.refresh()
        #expect(monitor.chromiumThrottleWarning)

        monitor.chromiumThrottleWarningOverride = false
        await monitor.refresh()
        #expect(!monitor.chromiumThrottleWarning)

        monitor.chromiumThrottleWarningOverride = true
        await monitor.refresh()
        #expect(monitor.chromiumThrottleWarning)
        monitor.stop()
        #expect(!monitor.chromiumThrottleWarning)
    }

    @Test("C7-2 stop/configure discard an existing monitor's suspended scan")
    func suspendedMonitorLifecycle() async {
        for stop in [false, true] {
            let gate = AsyncTestGate()
            let sampler = GatedMonitorSampler(gate: gate)
            let instant = Date(timeIntervalSince1970: 8_000_000)
            let monitor = AgentActivityMonitor(sources: [], processSampler: sampler, now: { instant })
            monitor.chromiumThrottleWarningOverride = false
            var notifications = 0
            monitor.onWorkingChanged = { notifications += 1 }
            let task = Task { await monitor.refresh() }
            await gate.waitUntilEntered()
            if stop { monitor.stop() } else {
                monitor.configureProcessDetection(enabled: false, customProcessNames: [])
            }
            await gate.open()
            await task.value
            #expect(monitor.working.isEmpty)
            #expect(notifications == 0)
            monitor.stop()
        }
    }

    // MARK: - C07 sourceReport()

    @Test("C7-10 agents adapter cannot renew 600 unchanged live future samples")
    func largeFutureSampleSet() async {
        let first = Date(timeIntervalSince1970: 8_100_000)
        let samples = (1...600).map {
            AgentProcessSample(pid: Int32($0), engine: "Codex", agentID: "codex", treeCPUSeconds: 1)
        }
        let sampler = FakeProcessSampler([
            snapshot(samples, at: first.addingTimeInterval(3_600))
        ])
        let monitor = AgentActivityMonitor(sources: [], processSampler: sampler, now: { first })
        monitor.chromiumThrottleWarningOverride = false
        await monitor.refresh()
        #expect(monitor.working.count == 600)
        let initial = monitor.sourceReport(now: first)
        #expect(initial?.lastWorkingAt == first)
        for second in [30, 299, 300, 600] {
            let instant = first.addingTimeInterval(Double(second))
            let report = monitor.sourceReport(now: instant)
            #expect(report?.lastWorkingAt == first)
            let state = KeepAwakeBusyAggregator.evaluate(report.map { [$0] } ?? [], now: instant)
            #expect(state.isBusy == (second < 300))
            #expect(state.releaseAt == (second < 300 ? first.addingTimeInterval(300) : nil))
        }
        // Existing agents detector can still list future samples; the adapter expires them.
        #expect(monitor.isWorking)
        monitor.stop()
    }

    @Test("sourceReport returns nil when working is empty")
    func sourceReportNilWhenIdle() {
        let monitor = monitor([])
        #expect(monitor.sourceReport() == nil)
    }

    @Test("sourceReport isWorkingNow false; lastWorkingAt is max lastWrite")
    func sourceReportMaxLastWrite() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("old.jsonl", in: root, agoSeconds: 60)
        try write("new.jsonl", in: root, agoSeconds: 5)

        let monitor = monitor([ResolvedAgentLogSource(engine: "Codex", root: root)])
        await monitor.refresh()
        let report = monitor.sourceReport()
        #expect(report != nil)
        #expect(report?.id == "agents")
        #expect(report?.isWorkingNow == false)
        #expect(report?.kind == .agentActivity)
        let newest = monitor.working.map(\.lastWrite).max()
        #expect(report?.lastWorkingAt == newest)
    }

    @Test("sourceReport stable-clamps identical future mtime across calls")
    func sourceReportFutureClampStable() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "future.jsonl")
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("{}\n".utf8).write(to: file)
        let now = Date()
        let future = now.addingTimeInterval(3_600)
        try FileManager.default.setAttributes(
            [.modificationDate: future], ofItemAtPath: file.path
        )

        var clock = now
        let monitor = AgentActivityMonitor(
            sources: [ResolvedAgentLogSource(engine: "Codex", root: root)],
            processSampler: nil,
            now: { clock }
        )
        monitor.chromiumThrottleWarningOverride = false
        await monitor.refresh()
        let first = monitor.sourceReport(now: clock)?.lastWorkingAt
        #expect(first == now)

        clock = now.addingTimeInterval(30)
        let second = monitor.sourceReport(now: clock)?.lastWorkingAt
        #expect(second == first)
    }

    @Test("db-wal 交易數：大寫入 1 筆、小寫入 12 筆、沒有 shm 讀不到、沒人訂閱不讀")
    func walCommitCounts() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appending(path: "state.db")
        let wal = root.appending(path: "state.db-wal")
        var handle: OpaquePointer?
        #expect(sqlite3_open(db.path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        func exec(_ sql: String) {
            #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        }
        exec("PRAGMA journal_mode=WAL")
        exec("CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT)")
        exec("CREATE TABLE m(id INTEGER PRIMARY KEY, t TEXT)")

        let source = ResolvedAgentLogSource(
            engine: "OpenCode",
            root: root,
            source: AgentLogSource(defaultPath: root.path, extensions: ["db-wal"], maxDepth: 1)
        )
        let monitor = monitor([source])
        await monitor.refresh()
        #expect(monitor.shmReadCount == 0)

        var seen: [AgentWorkScan] = []
        monitor.onScan = { seen.append($0) }
        await monitor.refresh()
        // 目錄列舉會把 /var 解成 /private/var，計數要以掃描交出的路徑為準。
        let walKey = try #require(seen.last?.logs.first { $0.id.hasSuffix("state.db-wal") }?.id)
        let before = seen.last?.commits[walKey]
        #expect(before != nil)

        let blob = String(repeating: "x", count: 890_000)
        exec("INSERT OR REPLACE INTO kv VALUES('catalog', '\(blob)')")
        await monitor.refresh()
        let afterBig = try #require(seen.last?.commits[walKey])
        #expect(afterBig &- (before ?? 0) == 1)

        for index in 0..<12 {
            exec("INSERT INTO m(t) VALUES('row-\(index)')")
        }
        await monitor.refresh()
        let afterSmall = try #require(seen.last?.commits[walKey])
        #expect(afterSmall &- afterBig == 12)

        monitor.onScan = nil
        let reads = monitor.shmReadCount
        await monitor.refresh()
        #expect(monitor.shmReadCount == reads)

        sqlite3_close(handle)
        handle = nil
        try? FileManager.default.removeItem(at: root.appending(path: "state.db-shm"))
        monitor.onScan = { seen.append($0) }
        // 關閉連線後 wal 可能還在；沒有 shm 時不應交出計數。
        if FileManager.default.fileExists(atPath: wal.path) {
            await monitor.refresh()
            #expect(seen.last?.commits[walKey] == nil)
        } else {
            #expect(AgentActivityMonitor.walCommitCount(walPath: wal.path) == nil)
        }
    }
}

struct GatedMonitorSampler: AgentProcessSampling {
    let gate: AsyncTestGate
    func snapshot(matcher: AgentProcessMatcher) async -> AgentProcessSnapshot {
        await gate.wait()
        return AgentProcessSnapshot(samples: [
            AgentProcessSample(pid: 42, engine: "Codex", agentID: "codex", treeCPUSeconds: 1)
        ], sampledAt: Date(timeIntervalSince1970: 8_000_000))
    }
}
