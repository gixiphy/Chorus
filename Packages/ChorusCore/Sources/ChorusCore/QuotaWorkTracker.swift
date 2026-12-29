import Foundation

/// 判斷「CLI 都收工了，該更新一次額度」。純邏輯，時間由外部傳入；每次既有掃描後呼叫一次。
public struct QuotaWorkTracker: Sendable {
    /// 終端機與 Orca 裡的 CLI 安靜多久算收工。
    static let shortWait: Double = 60
    /// 看不出在哪裡跑的 CLI 安靜多久算收工。
    static let longWait: Double = 180
    /// 掃描與 Orca 查詢都是 30 秒一次，差一輪內算同時。
    static let sameTime: Double = 45
    /// 自動更新後多久內的 `db-wal` 寫入可能是查詢造成的。
    static let ownWrites: Double = 30

    private var logsFrom: Date
    private var databasesFrom: Date
    private var commits: [String: UInt32] = [:]
    private var activeAt: [String: Date] = [:]
    private var quietAt = Date.distantPast
    /// 有工作還沒更新過額度。手動更新不會清掉它，所以更新途中才收工的工作不會漏。
    private var pending = false

    public init(start: Date) {
        logsFrom = start
        databasesFrom = start
    }

    /// - commits: `db-wal` 路徑 → 累計交易數。
    /// - terminals: 終端機行程樣本，`lastWrite` 是最後一次有活動的時間。
    /// - orca: Orca 回報工作中的 CLI。
    /// - held: Orca 或租約還在工作。
    /// - Returns: 現在該不該更新。回 true 時這筆工作就算處理過了。
    public mutating func scan(
        logs: [AgentSessionSample],
        commits latest: [String: UInt32],
        terminals: [AgentSessionSample],
        orca: Set<String>,
        held: Bool,
        isRefreshing: Bool,
        at now: Date
    ) -> Bool {
        for sample in terminals {
            activeAt[sample.engine] = max(activeAt[sample.engine] ?? .distantPast, sample.lastWrite)
        }
        for engine in orca { activeAt[engine] = now }

        for log in logs where log.lastWrite <= now {
            if let total = latest[log.id] {
                // OpenCode 閒置時每 5 分鐘更新一次模型目錄，只有 1 筆交易，不是工作。
                guard log.lastWrite > databasesFrom, total &- (commits[log.id] ?? 0) >= 2 else { continue }
            } else {
                guard log.lastWrite > logsFrom else { continue }
            }
            let near = activeAt[log.engine].map { $0 >= log.lastWrite - Self.sameTime } ?? false
            quietAt = max(quietAt, log.lastWrite + (near ? Self.shortWait : Self.longWait))
            pending = true
        }
        commits = latest
        if held { pending = true }
        if let active = terminals.map(\.lastWrite).max() { quietAt = max(quietAt, active + Self.shortWait) }

        guard pending, !held, !isRefreshing, now >= quietAt else { return false }
        pending = false
        logsFrom = now
        databasesFrom = .distantFuture
        return true
    }

    /// 自動更新完成後呼叫。
    public mutating func refreshed(at now: Date) { databasesFrom = now + Self.ownWrites }
}
