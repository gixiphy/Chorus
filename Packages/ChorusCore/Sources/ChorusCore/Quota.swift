import Foundation

/// 額度區的六個服務。rawValue 是同步檔裡的服務代號。
public enum QuotaService: String, CaseIterable, Codable, Sendable {
    case heavy, cursor, claude, codex, antigravity, opencode

    /// 這次會查、會合併也會同步的服務。Heavy 由本機 Chrome 登入查詢，其餘用官方 CLI。
    public static let fetchable: [QuotaService] = [.heavy, .cursor, .claude, .codex, .antigravity, .opencode]

    /// 這次抓取可能帶回帳號資訊的服務。Antigravity 與尚未確認帳號的 Heavy 不帶。
    public var carriesAccount: Bool { self != .antigravity && self != .heavy }
}

public enum QuotaWindowKind: String, CaseIterable, Codable, Sendable {
    case fiveHours = "5h"
    case day = "1d"
    case week = "7d"
    case month = "30d"

    public var duration: Int64 {
        switch self {
        case .fiveHours: 5 * 3_600
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        }
    }

    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

public struct QuotaWindow: Equatable, Codable, Sendable {
    public var kind: QuotaWindowKind
    /// 已用百分比，0–100。
    public var used: Double
    /// 重置時間（Unix 秒）。
    public var resets: Int64?

    public init(kind: QuotaWindowKind, used: Double, resets: Int64? = nil) {
        self.kind = kind
        self.used = used
        self.resets = resets
    }

    /// 有重置時間看重置時間；沒有就看擷取後是否已超過視窗長度。
    public func isExpired(capturedAt: Int64, now: Date) -> Bool {
        let deadline = resets ?? capturedAt + kind.duration
        return now.timeIntervalSince1970 >= Double(deadline)
    }
}

/// Cursor 月額度以外的三列。rawValue 是同步檔裡的列代號。
public enum QuotaExtraLane: String, CaseIterable, Codable, Sendable {
    case cursor, thirdParty, grokBot

    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// 不放進 `windows` 的額度列。三列都可能是每月視窗，不能用 `kind` 去重。
public struct QuotaExtra: Equatable, Codable, Sendable {
    public var lane: QuotaExtraLane
    public var kind: QuotaWindowKind
    /// 已用百分比，0–100。
    public var used: Double
    /// 重置時間（Unix 秒）。
    public var resets: Int64?

    public init(lane: QuotaExtraLane, kind: QuotaWindowKind, used: Double, resets: Int64? = nil) {
        self.lane = lane
        self.kind = kind
        self.used = used
        self.resets = resets
    }

    public init(lane: QuotaExtraLane, window: QuotaWindow) {
        self.init(lane: lane, kind: window.kind, used: window.used, resets: window.resets)
    }

    public var window: QuotaWindow { QuotaWindow(kind: kind, used: used, resets: resets) }
}

/// 帳號明文。只存在記憶體，不直接編碼進任何檔案。
public struct QuotaAccount: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: String
    public let name: String?

    public init(id: String, name: String? = nil) {
        self.id = id
        self.name = name
    }

    public var description: String { "QuotaAccount(<redacted>)" }
    public var debugDescription: String { description }
}

public enum QuotaFailure: String, Error, Equatable, Sendable {
    case notInstalled, disabled, timedOut, notLoggedIn, commandFailed, unreadable, unrecognizedPlan, unsupported
    /// Antigravity 這次只讀到 Claude 組，Gemini 沒有可讀額度。
    case geminiUnreadable
}

/// 一次成功抓取的結果。
public struct QuotaSample: Equatable, Sendable {
    public var windows: [QuotaWindow]
    /// Antigravity 的 Claude 組；其他服務為空。
    public var claudeWindows: [QuotaWindow]
    public var extras: [QuotaExtra]?
    public var account: QuotaAccount?

    public init(
        windows: [QuotaWindow], claudeWindows: [QuotaWindow] = [], extras: [QuotaExtra]? = nil, account: QuotaAccount? = nil
    ) {
        self.windows = windows
        self.claudeWindows = claudeWindows
        self.extras = extras?.isEmpty == true ? nil : extras
        self.account = account
    }
}

// MARK: - 解析

public enum QuotaParser {
    public static let codexRequestID = 2

    public static let codexRequest = """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"chorus","version":"1"}}}
        {"method":"initialized"}
        {"id":2,"method":"account/rateLimits/read"}

        """

    public static func parse(_ service: QuotaService, stdout: String, now: Date) -> Result<QuotaSample, QuotaFailure> {
        switch service {
        case .heavy: .failure(.unsupported)
        case .codex: codex(stdout)
        case .claude: claude(stdout, now: now)
        case .antigravity: antigravity(stdout)
        case .cursor: grok(stdout)
        case .opencode: opencode(stdout)
        }
    }

    /// 官方 CLI 帳號指令的輸出。只取 id；email 與姓名不取用。
    public static func identity(_ service: QuotaService, stdout: String) -> String? {
        guard let object = JSON.object(stdout) else { return nil }
        switch service {
        case .claude:
            guard JSON.bool(object["loggedIn"]) == true, object["authMethod"] as? String == "claude.ai",
                  ["pro", "max"].contains(object["subscriptionType"] as? String ?? "") else { return nil }
            return JSON.text(object["orgId"]).flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
        case .cursor:
            guard JSON.bool(object["isAuthenticated"]) == true,
                  let id = JSON.number((object["userInfo"] as? [String: Any])?["userId"]) else { return nil }
            return Int64(exactly: id).flatMap { $0 > 0 ? String($0) : nil }
        default: return nil
        }
    }

    /// `grok whoami` 的 email。只給網頁登入在記憶體比對，不放進 `QuotaAccount`。
    public static func cursorEmail(_ stdout: String) -> String? {
        guard let object = JSON.object(stdout), JSON.bool(object["isAuthenticated"]) == true else { return nil }
        return JSON.text((object["userInfo"] as? [String: Any])?["email"])
    }

    /// Heavy 讀數的唯一來源。兩份回應必須來自同一個 grok.com 登入。
    /// `grpcStatus` 是額度回應標頭裡的 `grpc-status`；尾端框架裡的由這裡自己讀。
    public static func superGrok(
        subscriptions: Data, credits: Data, now: Date, grpcStatus: String? = nil
    ) -> Result<QuotaSample, QuotaFailure> {
        guard subscriptions.count <= maxGrokBytes, credits.count <= maxGrokBytes,
              let object = try? JSONSerialization.jsonObject(with: subscriptions) as? [String: Any],
              let entries = object["subscriptions"] as? [[String: Any]]
        else { return .failure(.unreadable) }
        let heavy = entries.filter {
            $0["status"] as? String == "SUBSCRIPTION_STATUS_ACTIVE"
                && $0["tier"] as? String == "SUBSCRIPTION_TIER_SUPER_GROK_PRO"
        }
        // 新的 X Subscription Ultra 也用同一個 tier，只有 billingSystem 不同。
        guard !heavy.isEmpty, heavy.allSatisfy({ $0["billingSystem"] as? String == "BILLING_SYSTEM_LEGACY" })
        else { return .failure(.unrecognizedPlan) }
        if let grpcStatus, let failure = grpcFailure(grpcStatus) { return .failure(failure) }
        do {
            return try grokCredits(try grpcPayload(Array(credits)), now: now)
        } catch {
            return .failure(error)
        }
    }

    private static let maxGrokBytes = 1 << 20

    private static func grpcFailure(_ raw: String) -> QuotaFailure? {
        switch Int(raw.trimmingCharacters(in: .whitespaces)) {
        case 0: nil
        case 7, 16: .notLoggedIn
        case nil: .unreadable
        default: .commandFailed
        }
    }

    /// 一個未壓縮的資料框架（可接一個尾端框架），或沒有外框的 protobuf。
    private static func grpcPayload(_ bytes: [UInt8]) throws(QuotaFailure) -> ArraySlice<UInt8> {
        guard let first = bytes.first else { throw .unreadable }
        // protobuf 的欄位編號不會是 0，所以 0、1、0x80、0x81 開頭只會是框架。
        guard [0x00, 0x01, 0x80, 0x81].contains(first) else { return bytes[...] }
        var index = 0
        var payload: ArraySlice<UInt8>?
        while index < bytes.count {
            guard bytes.count - index >= 5 else { throw .unreadable }
            let flags = bytes[index]
            let length = bytes[(index + 1)..<(index + 5)].reduce(0) { $0 << 8 | Int($1) }
            let start = index + 5
            guard length <= bytes.count - start else { throw .unreadable }
            let body = bytes[start..<(start + length)]
            index = start + length
            switch flags {
            case 0x00:
                guard payload == nil else { throw .unreadable }
                payload = body
            case 0x80:
                guard index == bytes.count, let text = String(bytes: body, encoding: .utf8) else { throw .unreadable }
                var seen = false
                for line in text.split(whereSeparator: \.isNewline) {
                    guard let colon = line.firstIndex(of: ":") else { throw .unreadable }
                    guard line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "grpc-status" else { continue }
                    guard !seen else { throw .unreadable }
                    seen = true
                    if let failure = grpcFailure(String(line[line.index(after: colon)...])) { throw failure }
                }
            default:
                throw .unreadable
            }
        }
        guard let payload else { throw .unreadable }
        return payload
    }

    private static func grokCredits(_ payload: ArraySlice<UInt8>, now: Date) throws(QuotaFailure) -> Result<QuotaSample, QuotaFailure> {
        let root = try ProtobufMessage(payload, singular: [1])
        let config = try ProtobufMessage(try root.message(1), singular: [1, 8])
        let period = try ProtobufMessage(try config.message(8), singular: [2, 3])
        let start = try ProtobufMessage(try period.message(2), singular: [1]).timestamp(1)
        let end = try ProtobufMessage(try period.message(3), singular: [1]).timestamp(1)
        let current = now.timeIntervalSince1970
        guard Double(start) <= current, current < Double(end) else { throw .unreadable }
        let kind: QuotaWindowKind
        switch end - start {
        case (4 * 86_400)...(12 * 86_400): kind = .week
        case (20 * 86_400)...(45 * 86_400): kind = .month
        default: throw .unrecognizedPlan
        }
        // proto3 會省略 0。
        let used = try config.float(1).map(Double.init) ?? 0
        guard used.isFinite, (0...100).contains(used) else { throw .unreadable }
        return sample([QuotaWindow(kind: kind, used: used, resets: end)])
    }

    /// 只看已經以換行結束的完整行。
    public static func codexResponseComplete(_ stdout: String) -> Bool {
        codexResponse(stdout, requireNewline: true) != nil
    }

    private static func codexResponse(_ stdout: String, requireNewline: Bool) -> [String: Any]? {
        var lines = stdout.split(separator: "\n", omittingEmptySubsequences: false)
        if requireNewline { lines.removeLast() }
        for line in lines {
            guard let object = JSON.object(String(line)), object["method"] == nil,
                  JSON.number(object["id"]) == Double(codexRequestID),
                  object["result"] != nil || object["error"] != nil
            else { continue }
            return object
        }
        return nil
    }

    static func codex(_ stdout: String) -> Result<QuotaSample, QuotaFailure> {
        guard let response = codexResponse(stdout, requireNewline: false) else { return .failure(.unreadable) }
        if response["error"] != nil { return .failure(.commandFailed) }
        guard let result = response["result"] as? [String: Any],
              let limits = result["rateLimits"] as? [String: Any]
        else { return .failure(.unreadable) }
        var windows: [QuotaWindow] = []
        for key in ["primary", "secondary"] {
            guard let window = limits[key] as? [String: Any],
                  let used = JSON.percent(window["usedPercent"]),
                  let minutes = JSON.number(window["windowDurationMins"]),
                  let kind = codexKind(minutes)
            else { continue }
            windows.append(QuotaWindow(kind: kind, used: used, resets: JSON.seconds(window["resetsAt"])))
        }
        let account = JSON.text(result["accountId"]).map { QuotaAccount(id: $0) }
        return sample(windows, account: account)
    }

    private static func codexKind(_ minutes: Double) -> QuotaWindowKind? {
        switch minutes {
        case 300: .fiveHours
        case 1_440: .day
        case 10_080: .week
        case 40_320...44_640: .month
        default: nil
        }
    }

    static func claude(_ stdout: String, now: Date) -> Result<QuotaSample, QuotaFailure> {
        guard let object = JSON.object(stdout),
              let turns = JSON.number(object["num_turns"]), turns == 0,
              JSON.bool(object["is_error"]) != true,
              let text = object["result"] as? String
        else { return .failure(.unreadable) }
        var windows: [QuotaWindow] = []
        let prefixes: [(String, QuotaWindowKind)] = [
            ("Current session:", .fiveHours),
            ("Current week (all models):", .week),
        ]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let (prefix, kind) = prefixes.first(where: { line.hasPrefix($0.0) }),
                  !windows.contains(where: { $0.kind == kind })
            else { continue }
            let rest = String(line.dropFirst(prefix.count))
            guard let match = rest.firstMatch(of: /^\s*(\d+(?:\.\d+)?)%\s+used\b/),
                  let used = Double(match.1), (0...100).contains(used)
            else { continue }
            windows.append(QuotaWindow(kind: kind, used: used, resets: claudeReset(rest, now: now)))
        }
        return sample(windows)
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func claudeReset(_ text: String, now: Date) -> Int64? {
        let pattern = /resets\s+([A-Za-z]{3})[A-Za-z]*\.?\s+(\d{1,2})(?:,\s*(\d{4}))?,?\s+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)(?:\s*\(([^)]+)\))?/.ignoresCase()
        guard let match = text.firstMatch(of: pattern),
              let monthIndex = months.firstIndex(of: match.1.lowercased()),
              let day = Int(match.2), (1...31).contains(day),
              let hour12 = Int(match.4), (1...12).contains(hour12)
        else { return nil }
        let minute = match.5.flatMap { Int($0) } ?? 0
        guard (0...59).contains(minute) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let zone = match.7 {
            guard let timeZone = TimeZone(identifier: String(zone)) else { return nil }
            calendar.timeZone = timeZone
        }
        let hour = hour12 % 12 + (match.6.lowercased() == "pm" ? 12 : 0)
        func date(_ year: Int) -> Date? {
            let parts = DateComponents(year: year, month: monthIndex + 1, day: day, hour: hour, minute: minute)
            guard let date = calendar.date(from: parts),
                  calendar.component(.day, from: date) == day
            else { return nil }
            return date
        }
        let resolved: Date?
        if let year = match.3.flatMap({ Int($0) }) {
            resolved = date(year)
        } else {
            let year = calendar.component(.year, from: now)
            // 沒寫年份時取最接近擷取時間的那一年，跨年才不會落到去年。
            resolved = [year - 1, year, year + 1].compactMap(date)
                .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
        }
        return resolved.map { Int64($0.timeIntervalSince1970) }
    }

    static func antigravity(_ stdout: String) -> Result<QuotaSample, QuotaFailure> {
        guard let object = JSON.object(stdout) else { return .failure(.unreadable) }
        if let status = object["status"] as? String, status != "SUCCESS" { return .failure(.commandFailed) }
        guard let command = object["command"] as? [String: Any],
              let data = command["data"] as? [String: Any],
              let groups = data["groups"] as? [Any]
        else { return .failure(.unreadable) }
        let gemini = antigravityWindows(groups, name: "Gemini Models")
        let claude = antigravityWindows(groups, name: "Claude and GPT models")
        // 任一組有讀數就算成功；另一組缺資料不丟掉已取得的列。
        guard !(gemini.isEmpty && claude.isEmpty) else { return .failure(.unreadable) }
        return .success(QuotaSample(windows: gemini, claudeWindows: claude))
    }

    /// 壞掉的組或 bucket 只略過自己。缺比例、比例超出 0 到 1、視窗不認得，都不產生那一列。
    private static func antigravityWindows(_ groups: [Any], name: String) -> [QuotaWindow] {
        let group = groups.lazy.compactMap { $0 as? [String: Any] }.first { $0["name"] as? String == name }
        let buckets = group?["buckets"] as? [Any] ?? []
        return QuotaSyncFile.normalized(buckets.compactMap { item -> QuotaWindow? in
            guard let bucket = item as? [String: Any] else { return nil }
            let kind: QuotaWindowKind
            switch bucket["window"] as? String {
            case "5h": kind = .fiveHours
            case "weekly": kind = .week
            default: return nil
            }
            guard let remaining = JSON.number(bucket["remaining_fraction"]), (0...1).contains(remaining)
            else { return nil }
            let used = ((1 - remaining) * 10_000).rounded() / 100
            return QuotaWindow(kind: kind, used: used, resets: JSON.iso(bucket["reset_time"]))
        })
    }

    /// 只有 Ultra 月額度歸 Cursor Ultra；其他組合一律不歸類。
    static func grok(_ stdout: String) -> Result<QuotaSample, QuotaFailure> {
        guard let object = JSON.object(stdout) else { return .failure(.unreadable) }
        guard object["status"] as? String == "ok",
              object["plan"] as? String == "Ultra",
              object["period"] as? String == "monthly",
              let used = JSON.percent(object["usedPercent"])
        else { return .failure(.unrecognizedPlan) }
        return sample([QuotaWindow(kind: .month, used: used, resets: JSON.iso(object["resetsAt"]))])
    }

    static func opencode(_ stdout: String) -> Result<QuotaSample, QuotaFailure> {
        guard let object = JSON.object(stdout),
              let data = object["data"] as? [String: Any],
              let go = data["go"] as? [String: Any]
        else { return .failure(.unreadable) }
        let keys: [(String, QuotaWindowKind)] = [("rolling", .fiveHours), ("weekly", .week), ("monthly", .month)]
        let windows = keys.compactMap { key, kind -> QuotaWindow? in
            guard let window = go[key] as? [String: Any], let used = JSON.percent(window["percent"]) else { return nil }
            return QuotaWindow(kind: kind, used: used, resets: JSON.seconds(window["resetsAt"], scale: 1_000))
        }
        let workspace = data["workspace"] as? [String: Any]
        // `data.workspace.id` 是 OpenCode workspace id；沒有或空白就不帶帳號。
        let account = JSON.text(workspace?["id"]).map { QuotaAccount(id: $0, name: JSON.text(workspace?["name"])) }
        return sample(windows, account: account)
    }

    private static func sample(_ windows: [QuotaWindow], account: QuotaAccount? = nil) -> Result<QuotaSample, QuotaFailure> {
        let unique = QuotaSyncFile.normalized(windows)
        return unique.isEmpty ? .failure(.unreadable) : .success(QuotaSample(windows: unique, account: account))
    }
}

/// 只保留指定的單值欄位；其餘欄位檢查邊界後略過，因為它們可能是可重複的清單。
private struct ProtobufMessage {
    private enum Value {
        case varint(UInt64)
        case fixed64
        case bytes(ArraySlice<UInt8>)
        case fixed32(UInt32)
    }

    private var fields: [UInt64: Value] = [:]

    init(_ bytes: ArraySlice<UInt8>, singular: Set<UInt64>) throws(QuotaFailure) {
        var index = bytes.startIndex
        func varint() throws(QuotaFailure) -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard index < bytes.endIndex else { throw .unreadable }
                let byte = bytes[index]
                index += 1
                guard shift < 63 || byte <= 1 else { throw .unreadable }
                result |= UInt64(byte & 0x7F) << UInt64(shift)
                if byte & 0x80 == 0 { return result }
            }
            throw .unreadable
        }
        func take(_ count: UInt64) throws(QuotaFailure) -> ArraySlice<UInt8> {
            guard count <= UInt64(bytes.endIndex - index) else { throw .unreadable }
            defer { index += Int(count) }
            return bytes[index..<(index + Int(count))]
        }
        while index < bytes.endIndex {
            let key = try varint()
            let number = key >> 3
            guard number > 0, number < 1 << 29 else { throw .unreadable }
            let value: Value
            switch key & 7 {
            case 0: value = .varint(try varint())
            case 1: _ = try take(8); value = .fixed64
            case 2: value = .bytes(try take(try varint()))
            case 5: value = .fixed32(try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
            default: throw .unreadable
            }
            guard singular.contains(number) else { continue }
            guard fields.updateValue(value, forKey: number) == nil else { throw .unreadable }
        }
    }

    func message(_ number: UInt64) throws(QuotaFailure) -> ArraySlice<UInt8> {
        guard case let .bytes(value)? = fields[number] else { throw .unreadable }
        return value
    }

    func timestamp(_ number: UInt64) throws(QuotaFailure) -> Int64 {
        guard case let .varint(value)? = fields[number], let seconds = JSON.timestamp(Double(value)) else { throw .unreadable }
        return seconds
    }

    func float(_ number: UInt64) throws(QuotaFailure) -> Float? {
        switch fields[number] {
        case nil: return nil
        case let .fixed32(bits)?: return Float(bitPattern: bits)
        default: throw .unreadable
        }
    }
}

enum JSON {
    static func object(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }

    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, isBoolean(number) else { return nil }
        return number.boolValue
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        String(cString: number.objCType) == "c"
        #endif
    }

    static func percent(_ value: Any?) -> Double? {
        guard let double = number(value), (0...100).contains(double) else { return nil }
        return double
    }

    static func seconds(_ value: Any?, scale: Double = 1) -> Int64? {
        guard let double = number(value) else { return nil }
        return timestamp(double / scale)
    }

    static func timestamp(_ seconds: Double) -> Int64? {
        // 限制在合理範圍，避免之後的加法溢位。
        guard seconds.isFinite, seconds > 0, seconds < 100_000_000_000 else { return nil }
        return Int64(seconds)
    }

    static func iso(_ value: Any?) -> Int64? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        var date = formatter.date(from: text)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = formatter.date(from: text)
        }
        return date.flatMap { timestamp($0.timeIntervalSince1970) }
    }

    static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        return text
    }
}

// MARK: - 同步檔

public struct QuotaSyncEntry: Equatable, Codable, Sendable {
    public var at: Int64
    public var windows: [QuotaWindow]
    /// Cursor 的額外列。沒有資料時為 nil，不寫出這個鍵。
    public var extras: [QuotaExtra]?
    /// 收件裝置 ID → 密文 base64。沒有帳號時為 nil，不寫出這個鍵。
    public var account: [String: String]?

    public init(at: Int64, windows: [QuotaWindow], extras: [QuotaExtra]? = nil, account: [String: String]? = nil) {
        self.at = at
        self.windows = windows
        self.extras = extras?.isEmpty == true ? nil : extras
        self.account = account?.isEmpty == true ? nil : account
    }
}

public struct QuotaSyncFile: Equatable, Codable, Sendable {
    public static let version = 1
    public static let maxBytes = 64 * 1_024
    public static let maxRecipients = 16
    public static let maxFutureSkew: Int64 = 300
    /// 舊版不讀這個鍵，所以不會把 Claude 當成 Gemini。
    public static let antigravityClaudeKey = "antigravity-claude"

    public var v: Int
    /// 本機公鑰 base64。
    public var key: String?
    public var services: [String: QuotaSyncEntry]

    public init(key: String? = nil, services: [String: QuotaSyncEntry] = [:]) {
        v = Self.version
        self.key = key
        self.services = services
    }

    public subscript(service: QuotaService) -> QuotaSyncEntry? {
        get { services[service.rawValue] }
        set { services[service.rawValue] = newValue }
    }

    public var publicKey: Data? {
        guard let key, let data = Data(base64Encoded: key), QuotaAccountCrypto.isValidPublicKey(data) else { return nil }
        return data
    }

    public static func deviceID(_ text: String) -> String? {
        UUID(uuidString: text)?.uuidString
    }

    public static func deviceID(fileName: String) -> String? {
        guard fileName.hasSuffix(".json") else { return nil }
        return deviceID(String(fileName.dropLast(5)))
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// 逐項驗證；壞掉的服務或視窗只丟該項。
    public static func decode(_ data: Data, now: Date) -> QuotaSyncFile? {
        guard data.count <= maxBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              JSON.number(object["v"]) == Double(version),
              let services = object["services"] as? [String: Any]
        else { return nil }
        var file = QuotaSyncFile(key: object["key"] as? String)
        if file.publicKey == nil { file.key = nil }
        let latest = Int64(now.timeIntervalSince1970) + maxFutureSkew
        let keys = QuotaService.fetchable.map { ($0.rawValue, $0.carriesAccount) } + [(antigravityClaudeKey, false)]
        for (key, carriesAccount) in keys {
            guard let raw = services[key] as? [String: Any],
                  let at = JSON.seconds(raw["at"]), at <= latest,
                  let rawWindows = raw["windows"] as? [Any]
            else { continue }
            let windows = normalized(rawWindows.compactMap { item -> QuotaWindow? in
                guard let window = item as? [String: Any],
                      let kind = (window["kind"] as? String).flatMap(QuotaWindowKind.init(rawValue:)),
                      let used = JSON.percent(window["used"])
                else { return nil }
                return QuotaWindow(kind: kind, used: used, resets: JSON.seconds(window["resets"]))
            })
            let extras = key == QuotaService.cursor.rawValue ? decodedExtras(raw["extras"]) : nil
            guard !windows.isEmpty || extras != nil else { continue }
            var account: [String: String] = [:]
            if carriesAccount, let map = raw["account"] as? [String: Any] {
                for (recipient, value) in map.sorted(by: { $0.key < $1.key }) where account.count < maxRecipients {
                    guard let id = deviceID(recipient), let box = value as? String,
                          let bytes = Data(base64Encoded: box), QuotaAccountCrypto.isPlausibleBox(bytes)
                    else { continue }
                    account[id] = box
                }
            }
            if key == antigravityClaudeKey {
                file.services[key] = QuotaSyncEntry(at: at, windows: windows, account: account)
            } else if let service = QuotaService(rawValue: key) {
                file[service] = QuotaSyncEntry(at: at, windows: windows, extras: extras, account: account)
            }
        }
        return file
    }

    /// 只讀 Cursor 的 extras；壞掉的項只丟該項，同 lane 只留第一筆。
    private static func decodedExtras(_ raw: Any?) -> [QuotaExtra]? {
        guard let items = raw as? [Any] else { return nil }
        var seen = Set<QuotaExtraLane>()
        let extras = items.compactMap { item -> QuotaExtra? in
            guard let extra = item as? [String: Any],
                  let lane = (extra["lane"] as? String).flatMap(QuotaExtraLane.init(rawValue:)),
                  let kind = (extra["kind"] as? String).flatMap(QuotaWindowKind.init(rawValue:)),
                  let used = JSON.percent(extra["used"]),
                  seen.insert(lane).inserted
            else { return nil }
            return QuotaExtra(lane: lane, kind: kind, used: used, resets: JSON.seconds(extra["resets"]))
        }.sorted { $0.lane.order < $1.lane.order }
        return extras.isEmpty ? nil : extras
    }

    static func normalized(_ windows: [QuotaWindow]) -> [QuotaWindow] {
        var seen = Set<QuotaWindowKind>()
        return windows.filter { seen.insert($0.kind).inserted }.sorted { $0.kind.order < $1.kind.order }
    }
}

/// 某台 Mac 的額度檔。
public struct QuotaPeerFile: Equatable, Sendable {
    public var deviceID: String
    public var file: QuotaSyncFile
    public var modified: Date

    public init(deviceID: String, file: QuotaSyncFile, modified: Date = .distantPast) {
        self.deviceID = deviceID
        self.file = file
        self.modified = modified
    }
}

// MARK: - 合併

public struct QuotaReading: Equatable, Sendable, Identifiable {
    public var service: QuotaService
    public var capturedAt: Int64
    public var windows: [QuotaWindow]
    public var extras: [QuotaExtra]?
    public var account: QuotaAccount?
    public var isLocal: Bool
    /// Antigravity 的 Claude 組，與 Gemini 分開記時間。
    public var isAntigravityClaude: Bool
    /// 讀數來自哪一台。預設空字串，既有呼叫端不用改。
    public var deviceID: String

    public init(
        service: QuotaService, capturedAt: Int64, windows: [QuotaWindow], extras: [QuotaExtra]? = nil,
        account: QuotaAccount? = nil, isLocal: Bool, isAntigravityClaude: Bool = false, deviceID: String = ""
    ) {
        self.service = service
        self.capturedAt = capturedAt
        self.windows = windows
        self.extras = extras?.isEmpty == true ? nil : extras
        self.account = account
        self.isLocal = isLocal
        self.isAntigravityClaude = isAntigravityClaude
        self.deviceID = deviceID
    }

    public var id: String { "\(service.rawValue)|\(account?.id ?? "")\(isAntigravityClaude ? "|claude" : "")" }
    public var capturedDate: Date { Date(timeIntervalSince1970: Double(capturedAt)) }
}

public enum QuotaMerge {
    /// 同一服務同一帳號只留最新；不同帳號分列；帳號未確認的只有在沒有已知帳號或比所有已知帳號都新時才顯示。
    public static func merge(_ readings: [QuotaReading]) -> [QuotaService: [QuotaReading]] {
        var result: [QuotaService: [QuotaReading]] = [:]
        for service in QuotaService.fetchable {
            let candidates = readings.filter { $0.service == service && !$0.isAntigravityClaude }
            var known: [String: QuotaReading] = [:]
            var unknown: QuotaReading?
            for reading in candidates {
                if let id = reading.account?.id {
                    if known[id].map({ isNewer(reading, than: $0) }) ?? true { known[id] = reading }
                } else if unknown.map({ isNewer(reading, than: $0) }) ?? true {
                    unknown = reading
                }
            }
            var rows = known.values.sorted {
                if $0.isLocal != $1.isLocal { return $0.isLocal }
                if $0.capturedAt != $1.capturedAt { return $0.capturedAt > $1.capturedAt }
                return ($0.account?.id ?? "") < ($1.account?.id ?? "")
            }
            if let unknown, rows.allSatisfy({ unknown.capturedAt > $0.capturedAt }) {
                rows.append(unknown)
            }
            // Gemini 與 Claude 各自取最新一筆，Gemini 排前面。
            let claude = readings.filter { $0.service == service && $0.isAntigravityClaude }
            if let newest = claude.max(by: { isNewer($1, than: $0) }) { rows.append(newest) }
            if !rows.isEmpty { result[service] = rows }
        }
        return result
    }

    private static func isNewer(_ lhs: QuotaReading, than rhs: QuotaReading) -> Bool {
        lhs.capturedAt != rhs.capturedAt ? lhs.capturedAt > rhs.capturedAt : lhs.isLocal && !rhs.isLocal
    }

    /// 收件者：自己一定在，其餘依額度檔更新時間由新到舊。
    public static func recipients(localID: String, localKey: Data, peers: [QuotaPeerFile]) -> [(id: String, key: Data)] {
        let others = peers
            .filter { $0.deviceID != localID }
            .sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.deviceID < $1.deviceID }
            .compactMap { peer in peer.file.publicKey.map { (id: peer.deviceID, key: $0) } }
        return Array(([(id: localID, key: localKey)] + others).prefix(QuotaSyncFile.maxRecipients))
    }

    /// 把這次的抓取結果併進本機檔。失敗的服務沿用舊讀數、舊時間與舊密文。
    public static func update(
        _ previous: QuotaSyncFile,
        with results: [QuotaService: Result<QuotaSample, QuotaFailure>],
        at: Int64,
        localID: String,
        localKey: Data?,
        peers: [QuotaPeerFile]
    ) -> QuotaSyncFile {
        var next = previous
        next.key = localKey?.base64EncodedString()
        let recipients = localKey.map { Self.recipients(localID: localID, localKey: $0, peers: peers) } ?? []
        for service in QuotaService.fetchable {
            guard case let .success(sample)? = results[service] else { continue }
            // Heavy 在抓取後、寫入前跨過重置時間就不採用。
            if service == .heavy, sample.windows.isEmpty || sample.windows.contains(where: { ($0.resets ?? 0) <= at }) {
                continue
            }
            var boxes: [String: String] = [:]
            if service.carriesAccount, let account = sample.account {
                for recipient in recipients {
                    let binding = QuotaAccountBinding(sender: localID, recipient: recipient.id, service: service, capturedAt: at)
                    if let box = QuotaAccountCrypto.seal(account, to: recipient.key, binding: binding) {
                        boxes[recipient.id] = box.base64EncodedString()
                    }
                }
            }
            if service == .antigravity {
                // 只寫這次有讀數的組，另一組保留舊值與舊時間。
                if !sample.windows.isEmpty {
                    next[service] = QuotaSyncEntry(at: at, windows: sample.windows, account: boxes)
                }
                if !sample.claudeWindows.isEmpty {
                    next.services[QuotaSyncFile.antigravityClaudeKey] = QuotaSyncEntry(at: at, windows: sample.claudeWindows)
                }
            } else if !sample.windows.isEmpty || sample.extras != nil {
                next[service] = QuotaSyncEntry(at: at, windows: sample.windows, extras: sample.extras, account: boxes)
            }
        }
        return next
    }

    /// 展開各台的讀數，能解的帳號一併解開。
    public static func readings(from files: [QuotaPeerFile], localID: String, privateKey: Data?) -> [QuotaReading] {
        files.flatMap { peer -> [QuotaReading] in
            var rows = QuotaService.fetchable.compactMap { service -> QuotaReading? in
                guard let entry = peer.file[service] else { return nil }
                var account: QuotaAccount?
                if let privateKey, let box = entry.account?[localID].flatMap({ Data(base64Encoded: $0) }) {
                    let binding = QuotaAccountBinding(sender: peer.deviceID, recipient: localID, service: service, capturedAt: entry.at)
                    account = QuotaAccountCrypto.open(box, with: privateKey, binding: binding)
                }
                return QuotaReading(service: service, capturedAt: entry.at, windows: entry.windows,
                                    extras: entry.extras, account: account, isLocal: peer.deviceID == localID,
                                    deviceID: peer.deviceID)
            }
            if let entry = peer.file.services[QuotaSyncFile.antigravityClaudeKey] {
                rows.append(QuotaReading(service: .antigravity, capturedAt: entry.at, windows: entry.windows,
                                         isLocal: peer.deviceID == localID, isAntigravityClaude: true,
                                         deviceID: peer.deviceID))
            }
            return rows
        }
    }
}

// MARK: - Cursor 網頁額度

/// 一列查詢結果。優先順序：完整 > 不完整 > 確認沒有 > 查詢失敗。
public enum CursorQuotaRow: Equatable, Sendable {
    case failed
    case absent
    case partial(QuotaWindow)
    case complete(QuotaWindow)

    var rank: Int {
        switch self {
        case .failed: 0
        case .absent: 1
        case .partial: 2
        case .complete: 3
        }
    }

    public var window: QuotaWindow? {
        switch self {
        case let .partial(window), let .complete(window): window
        case .failed, .absent: nil
        }
    }

    /// 完整或不需要再查的「確認沒有」。
    var settled: Bool { self == .absent || rank == 3 }
}

/// 一次網頁查詢累積的列。統一週額度另記一格，不跟 Grok Bot 列比優先順序。
public struct CursorWebQuotaState: Equatable, Sendable {
    public var total: CursorQuotaRow
    public var cursor: CursorQuotaRow
    public var thirdParty: CursorQuotaRow
    public var grokBot: CursorQuotaRow
    public var unifiedWeek: QuotaWindow?
    public var membershipType: String?

    public init(
        total: CursorQuotaRow = .failed,
        cursor: CursorQuotaRow = .failed,
        thirdParty: CursorQuotaRow = .failed,
        grokBot: CursorQuotaRow = .failed,
        unifiedWeek: QuotaWindow? = nil,
        membershipType: String? = nil
    ) {
        self.total = total
        self.cursor = cursor
        self.thirdParty = thirdParty
        self.grokBot = grokBot
        self.unifiedWeek = unifiedWeek
        self.membershipType = membershipType
    }

    public var settled: Bool {
        unifiedWeek != nil || (total.settled && cursor.settled && thirdParty.settled && grokBot.settled)
    }

    public var hasValue: Bool {
        total.window != nil || cursor.window != nil || thirdParty.window != nil || grokBot.window != nil
            || unifiedWeek != nil
    }

    public mutating func merge(_ other: CursorWebQuotaState) {
        if other.total.rank > total.rank { total = other.total }
        if other.cursor.rank > cursor.rank { cursor = other.cursor }
        if other.thirdParty.rank > thirdParty.rank { thirdParty = other.thirdParty }
        if other.grokBot.rank > grokBot.rank { grokBot = other.grokBot }
        if unifiedWeek == nil { unifiedWeek = other.unifiedWeek }
        if membershipType == nil { membershipType = other.membershipType }
    }
}

public enum CursorQuotaParser {
    /// `usage-summary` 與 `get-sand-usage-status` 可分開到達；缺的那份維持查詢失敗。
    public static func state(summary: Data?, sand: Data?, now: Date) -> CursorWebQuotaState {
        var state = CursorWebQuotaState()
        if let summary { state.merge(parseSummary(summary, now: now)) }
        if let sand { state.merge(parseSand(sand, now: now)) }
        return state
    }

    public static func parseSummary(_ data: Data, now: Date) -> CursorWebQuotaState {
        guard let object = jsonObject(data) else { return CursorWebQuotaState() }
        var state = CursorWebQuotaState(membershipType: JSON.text(object["membershipType"]))
        guard let usage = object["individualUsage"] as? [String: Any],
              let plan = usage["plan"] as? [String: Any]
        else { return state }
        let reset = JSON.iso(object["billingCycleEnd"])
        state.total = row(plan["totalPercentUsed"], reset: reset, kind: .month, now: now)
        state.cursor = row(plan["autoPercentUsed"], reset: reset, kind: .month, now: now)
        state.thirdParty = row(plan["apiPercentUsed"], reset: reset, kind: .month, now: now)
        return state
    }

    public static func parseSand(_ data: Data, now: Date) -> CursorWebQuotaState {
        guard let object = jsonObject(data) else { return CursorWebQuotaState() }
        let paid = sandPaid(object)
        let trialEnd = JSON.iso(object["sandTrialExpiresAt"])
        let trial = paid != true && (trialEnd ?? 0) > Int64(now.timeIntervalSince1970)
        var state = CursorWebQuotaState()
        if paid == true {
            let reset = JSON.iso(object["nextResetTimestampUtc"])
            let grok = row(object["usagePercent"], reset: reset, kind: .week, now: now)
            // 有額度卻沒有百分比，或百分比欄位缺失，都算查詢失敗，好讓下一個登入補上。
            state.grokBot = grok == .absent ? .failed : grok
            if JSON.bool(object["isUnified"]) == true, case let .complete(window) = state.grokBot {
                state.unifiedWeek = window
            }
        } else if trial {
            if let used = cursorPercent(object["usagePercent"]) {
                state.grokBot = .complete(QuotaWindow(kind: .week, used: used, resets: nil))
            } else {
                state.grokBot = .failed
            }
        } else if paid == false {
            state.grokBot = .absent
        }
        return state
    }

    /// 組成一次 Cursor 樣本。`secondID` 為 nil 表示第二次帳號查詢沒有答案。
    public static func assemble(
        cli: Result<QuotaSample, QuotaFailure>,
        firstID: String?,
        secondID: String?,
        web: CursorWebQuotaState?,
        now: Date
    ) -> Result<QuotaSample, QuotaFailure> {
        let confirmed = firstID != nil && secondID == firstID
        let mismatched = firstID != nil && secondID != nil && secondID != firstID
        guard firstID != nil, !mismatched, let web else { return withoutAccount(cli, keep: confirmed) }

        // 第二次沒有答案時，未再確認的 CLI 成功結果不能證明方案，也不能和網頁列放在同一筆。
        let cliForWeb: Result<QuotaSample, QuotaFailure>
        if confirmed {
            cliForWeb = cli
        } else if case .success = cli {
            cliForWeb = .failure(.timedOut)
        } else {
            cliForWeb = cli
        }

        guard planAccepted(cli: cliForWeb, membership: web.membershipType) else {
            return withoutAccount(cli, keep: false)
        }
        if let week = web.unifiedWeek {
            return .success(QuotaSample(
                windows: [week],
                account: confirmed ? firstID.map { QuotaAccount(id: $0) } : nil
            ))
        }

        let cliRow = cliTotal(cliForWeb, now: now)
        let total = pick(cliRow, web.total, preferCLIOnTie: confirmed)
        var extras: [QuotaExtra] = []
        if let window = web.cursor.window { extras.append(QuotaExtra(lane: .cursor, window: window)) }
        if let window = web.thirdParty.window { extras.append(QuotaExtra(lane: .thirdParty, window: window)) }
        if let window = web.grokBot.window { extras.append(QuotaExtra(lane: .grokBot, window: window)) }
        guard total.window != nil || !extras.isEmpty else { return withoutAccount(cli, keep: false) }
        return .success(QuotaSample(
            windows: total.window.map { [$0] } ?? [],
            extras: extras,
            account: confirmed ? firstID.map { QuotaAccount(id: $0) } : nil
        ))
    }

    public static func sameSubject(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs, !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        guard lhs.contains("|") != rhs.contains("|") else { return false }
        return lhs.split(separator: "|").last == rhs.split(separator: "|").last
    }

    public static func sameEmail(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs = normalizedEmail(lhs), let rhs = normalizedEmail(rhs) else { return false }
        return lhs == rhs
    }

    /// 有可用的設定檔就比 id；否則比 email。
    public static func acceptsLogin(
        cliID: String,
        cliEmail: String?,
        configUserID: String?,
        configAuthID: String?,
        tokenSubject: String?,
        meSubject: String?,
        meEmail: String?
    ) -> Bool {
        if let configUserID, configUserID == cliID, let configAuthID, !configAuthID.isEmpty {
            return sameSubject(tokenSubject, configAuthID) || sameSubject(meSubject, configAuthID)
        }
        return sameEmail(cliEmail, meEmail)
    }

    private static func withoutAccount(
        _ cli: Result<QuotaSample, QuotaFailure>, keep: Bool
    ) -> Result<QuotaSample, QuotaFailure> {
        guard case var .success(sample) = cli else { return cli }
        if !keep { sample.account = nil }
        return .success(sample)
    }

    private static func planAccepted(cli: Result<QuotaSample, QuotaFailure>, membership: String?) -> Bool {
        if case .success = cli { return true }
        var plan = membership?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let value = plan, value.hasPrefix("unified_") { plan = String(value.dropFirst("unified_".count)) }
        if plan == "ultra" { return true }
        if plan == nil, case let .failure(reason) = cli, reason != .unrecognizedPlan { return true }
        return false
    }

    private static func cliTotal(_ cli: Result<QuotaSample, QuotaFailure>, now: Date) -> CursorQuotaRow {
        guard case let .success(sample) = cli, let window = sample.windows.first else { return .failed }
        if let reset = window.resets, reset > Int64(now.timeIntervalSince1970) { return .complete(window) }
        return .partial(window)
    }

    private static func pick(_ cli: CursorQuotaRow, _ web: CursorQuotaRow, preferCLIOnTie: Bool) -> CursorQuotaRow {
        if web.rank > cli.rank { return web }
        if cli.rank > web.rank { return cli }
        return preferCLIOnTie ? cli : (web.window != nil ? web : cli)
    }

    private static func row(_ value: Any?, reset: Int64?, kind: QuotaWindowKind, now: Date) -> CursorQuotaRow {
        if value == nil || value is NSNull { return .absent }
        guard let used = cursorPercent(value) else { return .failed }
        let window = QuotaWindow(kind: kind, used: used, resets: reset)
        if let reset, reset > Int64(now.timeIntervalSince1970) { return .complete(window) }
        return .partial(window)
    }

    /// 有限且不小於 0；超過 100 以 100 計。
    static func cursorPercent(_ value: Any?) -> Double? {
        guard let used = JSON.number(value), used >= 0 else { return nil }
        return min(used, 100)
    }

    private static func sandPaid(_ object: [String: Any]) -> Bool? {
        if let zero = JSON.bool(object["includedLimitZero"]) { return !zero }
        return JSON.bool(object["hasNonZeroIncludedLimit"])
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func normalizedEmail(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty
        else { return nil }
        return text
    }
}
