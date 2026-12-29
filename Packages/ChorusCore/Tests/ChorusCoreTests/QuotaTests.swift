import Foundation
import Testing
@testable import ChorusCore

/// 樣本全部手寫合成。
@Suite("額度解析、同步與合併")
struct QuotaTests {
    private let now = Date(timeIntervalSince1970: 1_798_440_000)
    private var at: Int64 { Int64(now.timeIntervalSince1970) }
    private let deviceA = "00000000-0000-4000-8000-00000000000A"
    private let deviceB = "00000000-0000-4000-8000-00000000000B"
    private let deviceC = "00000000-0000-4000-8000-00000000000C"

    private func parse(_ service: QuotaService, _ text: String, now: Date? = nil) -> Result<QuotaSample, QuotaFailure> {
        QuotaParser.parse(service, stdout: text, now: now ?? self.now)
    }

    private func claude(_ lines: [String], turns: String = "0", isError: Bool = false) -> String {
        let result = String(decoding: try! JSONEncoder().encode(lines.joined(separator: "\n")), as: UTF8.self)
        return #"{"num_turns":\#(turns),"is_error":\#(isError),"session_id":"synthetic-session","result":\#(result)}"#
    }

    private func utc(_ text: String) -> Int64 {
        Int64(ISO8601DateFormatter().date(from: text)!.timeIntervalSince1970)
    }

    // MARK: Codex

    @Test("Codex：秒、視窗對調、夾雜通知與帳號")
    func codex() throws {
        let response = #"{"id":2,"result":{"accountId":"synthetic-account","rateLimits":{"primary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":1798500000},"secondary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":1798450000}}}}"#
        let stdout = [
            #"{"id":1,"result":{"userAgent":"synthetic"}}"#,
            #"{"method":"account/rateLimits/updated","params":{}}"#,
            response,
        ].joined(separator: "\n") + "\n"
        #expect(QuotaParser.codexResponseComplete(stdout))
        #expect(!QuotaParser.codexResponseComplete(response))
        let sample = try parse(.codex, stdout).get()
        #expect(sample.windows == [
            QuotaWindow(kind: .fiveHours, used: 40, resets: 1_798_450_000),
            QuotaWindow(kind: .week, used: 20, resets: 1_798_500_000),
        ])
        #expect(sample.account == QuotaAccount(id: "synthetic-account"))
    }

    @Test("Codex：secondary 為 null、沒有 accountId")
    func codexPartial() throws {
        let text = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1798450000},"secondary":null}}}"#
        let sample = try parse(.codex, text).get()
        #expect(sample.windows.map(\.used) == [0])
        #expect(sample.account == nil)
    }

    @Test("Codex：缺百分比與錯誤回應都是失敗")
    func codexFailures() {
        #expect(parse(.codex, #"{"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":300}}}}"#) == .failure(.unreadable))
        #expect(parse(.codex, #"{"id":2,"error":{"code":-1}}"#) == .failure(.commandFailed))
        #expect(parse(.codex, #"{"id":1,"result":{}}"#) == .failure(.unreadable))
    }

    // MARK: Claude

    @Test("Claude：只認兩行，日期有無年份都可解析")
    func claudeLines() throws {
        let capture = Date(timeIntervalSince1970: Double(utc("2026-06-10T00:00:00Z")))
        let sample = try parse(.claude, claude([
            "37% Turn off synthetic skills",
            "Current session: 12% used · 1h 0m of 5h · resets Jun 10 at 11:30am (UTC)",
            "Current week (all models): 55% used · day 3 of 7 · resets Jun 14, 2026 at 9am (UTC)",
            "Current week (Synthetic): 90% used",
        ]), now: capture).get()
        #expect(sample.windows == [
            QuotaWindow(kind: .fiveHours, used: 12, resets: utc("2026-06-10T11:30:00Z")),
            QuotaWindow(kind: .week, used: 55, resets: utc("2026-06-14T09:00:00Z")),
        ])
        #expect(sample.account == nil)
    }

    @Test("Claude：只有一行、跨年、日期解析失敗保留百分比")
    func claudeDates() throws {
        let capture = Date(timeIntervalSince1970: Double(utc("2026-12-30T00:00:00Z")))
        let crossYear = try parse(.claude, claude(["Current week (all models): 0% used · resets Jan 2 at 12pm (UTC)"]), now: capture).get()
        #expect(crossYear.windows == [QuotaWindow(kind: .week, used: 0, resets: utc("2027-01-02T12:00:00Z"))])
        let badDate = try parse(.claude, claude(["Current session: 30% used · resets sometime"]), now: capture).get()
        #expect(badDate.windows == [QuotaWindow(kind: .fiveHours, used: 30, resets: nil)])
    }

    @Test("Claude：num_turns 不為 0 或缺少、is_error 都丟棄")
    func claudeRejects() {
        let line = ["Current session: 10% used"]
        #expect(parse(.claude, claude(line, turns: "1")) == .failure(.unreadable))
        #expect(parse(.claude, claude(line, turns: "null")) == .failure(.unreadable))
        #expect(parse(.claude, claude(line, turns: "false")) == .failure(.unreadable))
        #expect(parse(.claude, claude(line, isError: true)) == .failure(.unreadable))
        #expect(parse(.claude, claude(["50% used elsewhere"])) == .failure(.unreadable))
    }

    // MARK: Antigravity

    @Test("Antigravity：剩餘換成已用，只取 Gemini Models，可沒有重置時間")
    func antigravity() throws {
        let text = #"""
        {"status":"SUCCESS","command":{"data":{"groups":[
          {"name":"Other models","buckets":[{"window":"5h","remaining_fraction":0.1}]},
          {"name":"Gemini Models","buckets":[
            {"window":"weekly","remaining_fraction":0.75,"reset_time":"2026-06-14T09:00:00Z"},
            {"window":"5h","remaining_fraction":1}]}]}}}
        """#
        let sample = try parse(.antigravity, text).get()
        #expect(sample.windows == [
            QuotaWindow(kind: .fiveHours, used: 0, resets: nil),
            QuotaWindow(kind: .week, used: 25, resets: utc("2026-06-14T09:00:00Z")),
        ])
        #expect(sample.account == nil)
        #expect(parse(.antigravity, #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h"}]}]}}}"#) == .failure(.unreadable))
    }

    private typealias AntigravityBucket = (window: String, left: Any?, reset: Int64?)

    private func antigravityJSON(_ gemini: [AntigravityBucket]?, _ claude: [AntigravityBucket]?, extra: [Any] = []) -> String {
        func bucket(_ item: AntigravityBucket) -> [String: Any] {
            var object: [String: Any] = ["window": item.window]
            if let left = item.left { object["remaining_fraction"] = left }
            if let reset = item.reset {
                object["reset_time"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(reset)))
            }
            return object
        }
        var groups = extra
        if let gemini { groups.append(["name": "Gemini Models", "buckets": gemini.map(bucket)]) }
        if let claude { groups.append(["name": "Claude and GPT models", "buckets": claude.map(bucket)]) }
        let object: [String: Any] = ["status": "SUCCESS", "command": ["data": ["groups": groups]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func antigravityRows(_ file: QuotaSyncFile, peers: [QuotaPeerFile] = []) -> [QuotaReading] {
        let local = QuotaPeerFile(deviceID: deviceA, file: QuotaSyncFile.decode(try! file.encoded(), now: now)!)
        return QuotaMerge.merge(QuotaMerge.readings(from: [local] + peers, localID: deviceA, privateKey: nil))[.antigravity] ?? []
    }

    private func applyAntigravity(_ previous: QuotaSyncFile, _ text: String, at time: Int64) -> QuotaSyncFile {
        QuotaMerge.update(previous, with: [.antigravity: parse(.antigravity, text)], at: time, localID: deviceA, localKey: nil, peers: [])
    }

    @Test("C1：Antigravity 兩組各兩列，沒有重置時間就留空")
    func antigravityFourWindows() throws {
        let g5: AntigravityBucket = ("5h", 0.89, at + 9_000)
        let gw: AntigravityBucket = ("weekly", 0.78, at + 300_000)
        let c5: AntigravityBucket = ("5h", 0.67, nil)
        let cw: AntigravityBucket = ("weekly", 0.56, at + 400_000)
        let sample = try parse(.antigravity, antigravityJSON([gw, g5], [cw, c5])).get()
        #expect(sample.windows == [
            QuotaWindow(kind: .fiveHours, used: 11, resets: g5.reset),
            QuotaWindow(kind: .week, used: 22, resets: gw.reset),
        ])
        #expect(sample.claudeWindows == [
            QuotaWindow(kind: .fiveHours, used: 33, resets: nil),
            QuotaWindow(kind: .week, used: 44, resets: cw.reset),
        ])
        let rows = antigravityRows(applyAntigravity(QuotaSyncFile(), antigravityJSON([g5, gw], [c5, cw]), at: at))
        #expect(rows.map(\.isAntigravityClaude) == [false, true])
        #expect(rows[0].windows.map(\.used) == [11, 22])
        #expect(rows[1].windows.map(\.resets) == [nil, cw.reset])
    }

    @Test("C2：缺一列或一組只少那一列，兩組都沒有才失敗")
    func antigravityMissingRows() throws {
        let g5: AntigravityBucket = ("5h", 0.89, at + 9_000)
        let gw: AntigravityBucket = ("weekly", 0.78, at + 300_000)
        let c5: AntigravityBucket = ("5h", 0.67, nil)
        let cw: AntigravityBucket = ("weekly", 0.56, at + 400_000)
        let cases: [(String, [Int])] = [
            (antigravityJSON([gw], [c5, cw]), [1, 2, 3]),
            (antigravityJSON([g5], [c5, cw]), [0, 2, 3]),
            (antigravityJSON([g5, gw], [cw]), [0, 1, 3]),
            (antigravityJSON([g5, gw], [c5]), [0, 1, 2]),
            (antigravityJSON(nil, [c5, cw]), [2, 3]),
            (antigravityJSON([g5, gw], nil), [0, 1]),
            (antigravityJSON([g5, gw], [("5h", nil, nil), cw]), [0, 1, 3]),
            (antigravityJSON([("5h", 1.5, nil), gw], [c5, cw]), [1, 2, 3]),
            (antigravityJSON([g5, gw], [c5, cw], extra: ["bad", ["name": "Other", "buckets": [["window": "5h", "remaining_fraction": 0]]]]), [0, 1, 2, 3]),
        ]
        let full = ["g5", "gw", "c5", "cw"]
        for (text, keep) in cases {
            let rows = antigravityRows(applyAntigravity(QuotaSyncFile(), text, at: at))
            let got = rows.flatMap { reading in reading.windows.map { window in
                (reading.isAntigravityClaude ? "c" : "g") + (window.kind == .fiveHours ? "5" : "w")
            }}
            #expect(got == keep.map { full[$0] }, "\(got)")
        }
        #expect(parse(.antigravity, antigravityJSON(nil, nil)) == .failure(.unreadable))
        #expect(parse(.antigravity, antigravityJSON([], [("5h", nil, nil)])) == .failure(.unreadable))
    }

    @Test("C3：只回一組時，另一組的值與時間不變")
    func antigravityKeepsOtherGroup() throws {
        let full = applyAntigravity(
            QuotaSyncFile(),
            antigravityJSON([("5h", 0.89, at + 9_000), ("weekly", 0.78, at + 300_000)],
                            [("5h", 0.67, nil), ("weekly", 0.56, at + 400_000)]),
            at: at
        )
        let onlyClaude = antigravityRows(applyAntigravity(full, antigravityJSON(nil, [("5h", 0.1, nil)]), at: at + 60))
        #expect(onlyClaude.map(\.capturedAt) == [at, at + 60])
        #expect(onlyClaude[0].windows.map(\.used) == [11, 22])
        #expect(onlyClaude[1].windows == [QuotaWindow(kind: .fiveHours, used: 90)])
        let onlyGemini = antigravityRows(applyAntigravity(full, antigravityJSON([("5h", 0.2, nil)], nil), at: at + 60))
        #expect(onlyGemini.map(\.capturedAt) == [at + 60, at])
        #expect(onlyGemini[0].windows == [QuotaWindow(kind: .fiveHours, used: 80)])
        #expect(onlyGemini[1].windows.map(\.used) == [33, 44])
        #expect(applyAntigravity(full, antigravityJSON(nil, nil), at: at + 60) == full)
    }

    @Test("C4：Claude 寫在獨立鍵，往返後 Gemini 鍵只有 Gemini")
    func antigravitySyncKeys() throws {
        let full = applyAntigravity(
            QuotaSyncFile(),
            antigravityJSON([("5h", 0.89, nil), ("weekly", 0.78, nil)], [("5h", 0.67, nil), ("weekly", 0.56, nil)]),
            at: at
        )
        #expect(QuotaSyncFile.decode(try full.encoded(), now: now) == full)
        let weekly = applyAntigravity(
            QuotaSyncFile(),
            antigravityJSON([("weekly", 0.78, nil)], [("5h", 0.67, nil), ("weekly", 0.56, nil)]),
            at: at
        )
        #expect(weekly.services["antigravity"]?.windows.map(\.kind) == [.week])
        #expect(weekly.services[QuotaSyncFile.antigravityClaudeKey]?.windows.map(\.kind) == [.fiveHours, .week])
        #expect(weekly.services["antigravity"]?.windows.contains(where: { $0.kind == .fiveHours }) == false)
    }

    @Test("C5：舊版較晚只更新 Gemini 時，Claude 兩列仍在")
    func antigravityMergeKeepsClaude() throws {
        let full = applyAntigravity(
            QuotaSyncFile(),
            antigravityJSON([("5h", 0.89, nil), ("weekly", 0.78, nil)], [("5h", 0.67, nil), ("weekly", 0.56, nil)]),
            at: at
        )
        let older = QuotaSyncFile(services: ["antigravity": QuotaSyncEntry(at: at + 120, windows: [QuotaWindow(kind: .fiveHours, used: 5)])])
        let merged = antigravityRows(full, peers: [QuotaPeerFile(deviceID: deviceB, file: older)])
        #expect(merged.map(\.isLocal) == [false, true])
        #expect(merged[0].windows == [QuotaWindow(kind: .fiveHours, used: 5)])
        #expect(merged[1].windows.map(\.used) == [33, 44])
        #expect(Set(merged.map(\.id)).count == 2)
    }

    // MARK: grok

    @Test("grok：只有 Ultra 月額度歸 Cursor，任何輸入都不填 Heavy")
    func grok() throws {
        let ultra = #"{"status":"ok","plan":"Ultra","period":"monthly","usedPercent":33.5,"resetsAt":"2026-07-01T00:00:00Z"}"#
        #expect(try parse(.cursor, ultra).get().windows == [QuotaWindow(kind: .month, used: 33.5, resets: utc("2026-07-01T00:00:00Z"))])
        let others = [
            #"{"status":"ok","plan":"Ultra","period":"weekly","usedPercent":10}"#,
            #"{"status":"ok","plan":"SuperGrok Heavy","period":"monthly","usedPercent":10}"#,
            #"{"status":"ok","plan":"Pro","period":"monthly","usedPercent":10}"#,
            #"{"status":"error","plan":"Ultra","period":"monthly","usedPercent":10}"#,
            #"{"status":"ok","plan":"Ultra","period":"monthly"}"#,
        ]
        for text in others { #expect(parse(.cursor, text) == .failure(.unrecognizedPlan)) }
        for text in others + [ultra] { #expect(parse(.heavy, text) == .failure(.unsupported)) }
    }

    // MARK: SuperGrok Heavy

    private func subscription(
        _ tier: String = "SUBSCRIPTION_TIER_SUPER_GROK_PRO",
        status: String = "SUBSCRIPTION_STATUS_ACTIVE",
        billing: String? = "BILLING_SYSTEM_LEGACY"
    ) -> String {
        let system = billing.map { #","billingSystem":"\#($0)""# } ?? ""
        return #"{"tier":"\#(tier)","status":"\#(status)"\#(system)}"#
    }

    private func subscriptions(_ entries: String...) -> Data {
        Data(#"{"subscriptions":[\#(entries.joined(separator: ","))]}"#.utf8)
    }

    private func varint(_ value: UInt64) -> [UInt8] {
        var rest = value
        var out: [UInt8] = []
        while rest >= 0x80 {
            out.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        return out + [UInt8(rest)]
    }

    private func message(_ field: UInt64, _ body: [UInt8]) -> [UInt8] {
        varint(field << 3 | 2) + varint(UInt64(body.count)) + body
    }

    private func float(_ value: Float) -> [UInt8] {
        [0x0D] + (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) }
    }

    private func period(_ start: Int64?, _ end: Int64?) -> [UInt8] {
        var body: [UInt8] = [0x08, 0x02]
        if let start { body += message(2, [0x08] + varint(UInt64(start))) }
        if let end { body += message(3, [0x08] + varint(UInt64(end))) }
        return message(8, body)
    }

    private func credits(_ used: Float?, start: Int64? = nil, end: Int64? = nil) -> [UInt8] {
        let start = start ?? at - 86_400
        let end = end ?? start + 7 * 86_400
        // 夾一個可重複的其他欄位，確認不會被當成重複。
        let products = message(7, [0x08, 0x02]) + message(7, [0x08, 0x03])
        return message(1, (used.map(float) ?? []) + products + period(start, end))
    }

    private func frame(_ body: [UInt8], flags: UInt8 = 0) -> [UInt8] {
        [flags] + (0..<4).reversed().map { UInt8(truncatingIfNeeded: body.count >> ($0 * 8)) } + body
    }

    private func trailer(_ status: Int) -> [UInt8] {
        frame(Array("grpc-status: \(status)\r\ngrpc-message: synthetic\r\n".utf8), flags: 0x80)
    }

    private func heavy(_ body: [UInt8], plan: Data? = nil, now: Date? = nil, status: String? = nil) -> Result<QuotaSample, QuotaFailure> {
        QuotaParser.superGrok(subscriptions: plan ?? subscriptions(subscription()), credits: Data(body),
                              now: now ?? self.now, grpcStatus: status)
    }

    @Test("Heavy：只有有效的 PRO 加 LEGACY 才發布")
    func superGrokPlan() throws {
        let body = frame(credits(55)) + trailer(0)
        let sample = try heavy(body).get()
        #expect(sample.windows == [QuotaWindow(kind: .week, used: 55, resets: at + 6 * 86_400)])
        #expect(sample.account == nil)
        let rejected = [
            subscriptions(subscription("SUBSCRIPTION_TIER_GROK_PRO")),
            subscriptions(subscription(billing: "BILLING_SYSTEM_COMMERCE")),
            subscriptions(subscription(), subscription(billing: "BILLING_SYSTEM_COMMERCE")),
            subscriptions(subscription(status: "SUBSCRIPTION_STATUS_INACTIVE")),
            subscriptions(subscription(billing: nil)),
            subscriptions(subscription(billing: "BILLING_SYSTEM_OTHER")),
            subscriptions(),
        ]
        for plan in rejected { #expect(heavy(body, plan: plan) == .failure(.unrecognizedPlan)) }
        for text in ["<html>", "{}", #"{"subscriptions":null}"#] {
            #expect(heavy(body, plan: Data(text.utf8)) == .failure(.unreadable))
        }
    }

    @Test("Heavy：週期必須涵蓋現在")
    func superGrokPeriod() throws {
        let today = Date(timeIntervalSince1970: Double(utc("2026-12-28T00:00:00Z")))
        let start = utc("2026-12-20T00:00:00Z"), end = utc("2026-12-27T00:00:00Z")
        for used: Float? in [55, nil] {
            let body = frame(credits(used, start: start, end: end))
            #expect(heavy(body, now: today) == .failure(.unreadable))
            #expect(heavy(body, now: Date(timeIntervalSince1970: Double(start - 1))) == .failure(.unreadable))
            #expect(heavy(body, now: Date(timeIntervalSince1970: Double(end))) == .failure(.unreadable))
            let sample = try heavy(body, now: Date(timeIntervalSince1970: Double(start))).get()
            #expect(sample.windows == [QuotaWindow(kind: .week, used: Double(used ?? 0), resets: end)])
        }
    }

    @Test("Heavy：額度回應格式")
    func superGrokWire() throws {
        let weekly = credits(55)
        let expected = [QuotaWindow(kind: .week, used: 55, resets: at + 6 * 86_400)]
        #expect(try heavy(weekly).get().windows == expected)
        #expect(try heavy(frame(weekly)).get().windows == expected)
        #expect(try heavy(frame(weekly) + trailer(0), status: "0").get().windows == expected)

        let monthEnd = at + 29 * 86_400
        #expect(try heavy(credits(12.5, end: monthEnd)).get().windows == [QuotaWindow(kind: .month, used: 12.5, resets: monthEnd)])
        #expect(try heavy(credits(0)).get().windows.first?.used == 0)
        #expect(try heavy(credits(nil)).get().windows.first?.used == 0)

        #expect(heavy(credits(55, end: at + 14 * 86_400)) == .failure(.unrecognizedPlan))
        #expect(heavy(credits(55, start: at, end: at + 86_400)) == .failure(.unrecognizedPlan))

        let start = at - 86_400, end = at + 86_400 * 6
        let unreadable: [[UInt8]] = [
            [],
            message(1, float(55)),
            message(1, float(55) + period(start, nil)),
            message(1, float(55) + period(nil, end)),
            credits(101),
            credits(-1),
            credits(.nan),
            Array(frame(weekly).dropLast()),
            Array(weekly.dropLast()),
            frame(weekly, flags: 1),
            frame(weekly) + frame(weekly),
            frame(weekly) + [0x00, 0x00],
            trailer(0),
            message(1, float(55) + float(10) + period(start, end)),
            message(1, [0x08, 0x01] + period(start, end)),
            weekly + weekly,
        ]
        for body in unreadable { #expect(heavy(body) == .failure(.unreadable)) }

        #expect(heavy(trailer(16)) == .failure(.notLoggedIn))
        #expect(heavy(frame(weekly) + trailer(7)) == .failure(.notLoggedIn))
        #expect(heavy(frame(weekly) + trailer(13)) == .failure(.commandFailed))
        #expect(heavy([], status: "16") == .failure(.notLoggedIn))
        #expect(heavy(weekly, status: "7") == .failure(.notLoggedIn))
        #expect(heavy(weekly, status: "14") == .failure(.commandFailed))
    }

    @Test("Heavy：過期結果不蓋掉舊讀數")
    func heavyKeepsOld() throws {
        let end = utc("2026-12-31T00:00:00Z")
        let body = frame(credits(40, start: end - 7 * 86_400, end: end))
        let captured = end - 3_600
        let first = heavy(body, now: Date(timeIntervalSince1970: Double(captured)))
        let previous = QuotaMerge.update(QuotaSyncFile(), with: [.heavy: first], at: captured, localID: deviceA, localKey: nil, peers: [])
        #expect(previous[.heavy] == QuotaSyncEntry(at: captured, windows: [QuotaWindow(kind: .week, used: 40, resets: end)]))

        let expired = heavy(body, now: Date(timeIntervalSince1970: Double(end + 60)))
        #expect(expired == .failure(.unreadable))
        #expect(QuotaMerge.update(previous, with: [.heavy: expired], at: end + 60, localID: deviceA, localKey: nil, peers: []) == previous)

        let crossed = heavy(frame(credits(90, start: end - 7 * 86_400, end: end)), now: Date(timeIntervalSince1970: Double(end - 1)))
        #expect(try crossed.get().windows.first?.used == 90)
        #expect(QuotaMerge.update(previous, with: [.heavy: crossed], at: end, localID: deviceA, localKey: nil, peers: []) == previous)
    }

    // MARK: OpenCode

    @Test("OpenCode：毫秒換算、workspace、go 為 null")
    func opencode() throws {
        let text = #"{"data":{"workspace":{"id":"synthetic-ws","name":"Synthetic Team","usageURL":"https://example.invalid"},"go":{"rolling":{"percent":5,"resetsAt":1798450000000},"weekly":{"percent":15,"resetsAt":1798500000000},"monthly":{"percent":25,"resetsAt":1799000000000}}}}"#
        let sample = try parse(.opencode, text).get()
        #expect(sample.windows.map(\.kind) == [.fiveHours, .week, .month])
        #expect(sample.windows.first?.resets == 1_798_450_000)
        #expect(sample.account == QuotaAccount(id: "synthetic-ws", name: "Synthetic Team"))
        let anonymous = try parse(.opencode, #"{"data":{"go":{"weekly":{"percent":0}}}}"#).get()
        #expect(anonymous.account == nil)
        #expect(anonymous.windows == [QuotaWindow(kind: .week, used: 0)])
        let emptyID = try parse(.opencode, #"{"data":{"workspace":{"id":"","name":"Default"},"go":{"weekly":{"percent":0}}}}"#).get()
        #expect(emptyID.account == nil)
        #expect(parse(.opencode, #"{"data":{"go":null}}"#) == .failure(.unreadable))
        #expect(parse(.opencode, #"{"data":{"go":{"rolling":{"resetsAt":1798450000000}}}}"#) == .failure(.unreadable))
    }

    @Test("Claude 與 Cursor 帳號指令只取合格 id")
    func identity() {
        let org = "00000000-0000-4000-8000-0000000000AA"
        for plan in ["pro", "max"] {
            #expect(QuotaParser.identity(.claude, stdout: #"{"loggedIn":true,"authMethod":"claude.ai","orgId":"\#(org)","subscriptionType":"\#(plan)"}"#) == org)
        }
        for stdout in [
            #"{"loggedIn":true,"authMethod":"claude.ai","orgId":"\#(org)","subscriptionType":"team"}"#,
            #"{"loggedIn":false,"authMethod":"claude.ai","orgId":"\#(org)","subscriptionType":"pro"}"#,
            #"{"loggedIn":true,"authMethod":"api_key","orgId":"\#(org)","subscriptionType":"pro"}"#,
            #"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"pro"}"#,
            "x",
        ] {
            #expect(QuotaParser.identity(.claude, stdout: stdout) == nil)
        }
        #expect(QuotaParser.identity(.cursor, stdout: #"{"isAuthenticated":true,"userInfo":{"userId":123456}}"#) == "123456")
        for value in ["0", "-1", "1.5", "true", "\"1\"", "1e30"] {
            #expect(QuotaParser.identity(.cursor, stdout: #"{"isAuthenticated":true,"userInfo":{"userId":\#(value)}}"#) == nil)
        }
        #expect(QuotaParser.identity(.cursor, stdout: #"{"isAuthenticated":false,"userInfo":{"userId":1}}"#) == nil)
        #expect(QuotaParser.identity(.antigravity, stdout: #"{"isAuthenticated":true,"userInfo":{"userId":1}}"#) == nil)
    }

    @Test("新帶帳號的服務加密後可還原，Antigravity 不帶帳號")
    func carriesNewAccounts() throws {
        #expect(QuotaService.claude.carriesAccount)
        #expect(QuotaService.cursor.carriesAccount)
        #expect(!QuotaService.antigravity.carriesAccount)
        #expect(!QuotaService.heavy.carriesAccount)
        let privateKey = QuotaAccountCrypto.makePrivateKey()
        let key = try #require(QuotaAccountCrypto.publicKey(for: privateKey))
        for service in [QuotaService.claude, .cursor] {
            let account = QuotaAccount(id: service == .claude ? "00000000-0000-4000-8000-0000000000AA" : "123456")
            let file = QuotaMerge.update(
                QuotaSyncFile(),
                with: [service: .success(QuotaSample(windows: [QuotaWindow(kind: .week, used: 10)], account: account))],
                at: at, localID: deviceA, localKey: key, peers: []
            )
            let readings = QuotaMerge.readings(from: [QuotaPeerFile(deviceID: deviceA, file: file)], localID: deviceA, privateKey: privateKey)
            #expect(readings.first?.account == account)
            let encoded = try file.encoded()
            #expect(encoded.range(of: Data(account.id.utf8)) == nil)
        }
        let ignored = QuotaMerge.update(
            QuotaSyncFile(),
            with: [.antigravity: .success(QuotaSample(windows: [QuotaWindow(kind: .week, used: 10)], account: QuotaAccount(id: "should-not-sync")))],
            at: at, localID: deviceA, localKey: key, peers: []
        )
        #expect(ignored[.antigravity]?.account == nil)
        #expect(QuotaMerge.readings(from: [QuotaPeerFile(deviceID: deviceA, file: ignored)], localID: deviceA, privateKey: privateKey).first?.account == nil)
    }

    // MARK: 過期

    @Test("重置前後一秒與沒有重置時間")
    func expiry() {
        let window = QuotaWindow(kind: .fiveHours, used: 50, resets: at + 100)
        #expect(!window.isExpired(capturedAt: at, now: Date(timeIntervalSince1970: Double(at + 99))))
        #expect(window.isExpired(capturedAt: at, now: Date(timeIntervalSince1970: Double(at + 101))))
        let open = QuotaWindow(kind: .fiveHours, used: 50)
        #expect(!open.isExpired(capturedAt: at, now: now.addingTimeInterval(5 * 3_600 - 1)))
        #expect(open.isExpired(capturedAt: at, now: now.addingTimeInterval(5 * 3_600 + 1)))
    }

    // MARK: 同步檔

    @Test("同步檔丟棄不合格的內容")
    func syncValidation() throws {
        let json = """
        {"v":1,"key":"AQID","services":{
          "codex":{"at":\(at),"windows":[{"kind":"5h","used":40},{"kind":"7d","used":140},{"kind":"9y","used":1}]},
          "claude":{"at":\(at + 301),"windows":[{"kind":"5h","used":10}]},
          "opencode":{"at":\(at),"windows":[{"kind":"5h","used":-1}]},
          "heavy":{"at":\(at),"windows":[{"kind":"7d","used":10}]},
          "unknown":{"at":\(at),"windows":[{"kind":"5h","used":10}]}
        }}
        """
        let file = try #require(QuotaSyncFile.decode(Data(json.utf8), now: now))
        #expect(file.key == nil)
        #expect(Set(file.services.keys) == Set(["codex", "heavy"]))
        #expect(file[.codex]?.windows == [QuotaWindow(kind: .fiveHours, used: 40)])
        #expect(file[.heavy]?.windows == [QuotaWindow(kind: .week, used: 10)])
        #expect(QuotaSyncFile.decode(Data(#"{"v":2,"services":{}}"#.utf8), now: now) == nil)
        #expect(QuotaSyncFile.decode(Data(repeating: 0x20, count: QuotaSyncFile.maxBytes + 1), now: now) == nil)
        #expect(QuotaSyncFile.deviceID(fileName: "\(deviceA).json") == deviceA)
        #expect(QuotaSyncFile.deviceID(fileName: "MacBook.json") == nil)
    }

    @Test("沒有帳號時不寫 account 鍵")
    func noAccountKey() throws {
        let key = QuotaAccountCrypto.publicKey(for: QuotaAccountCrypto.makePrivateKey())
        let file = QuotaMerge.update(QuotaSyncFile(), with: [.codex: .success(QuotaSample(windows: [QuotaWindow(kind: .fiveHours, used: 1)]))],
                                     at: at, localID: deviceA, localKey: key, peers: [])
        let text = String(decoding: try file.encoded(), as: UTF8.self)
        #expect(!text.contains("account"))
        #expect(QuotaSyncFile.decode(Data(text.utf8), now: now) == file)
    }

    @Test("失敗的服務沿用舊值、舊時間與舊密文")
    func failureKeepsOld() throws {
        let privateKey = QuotaAccountCrypto.makePrivateKey()
        let key = QuotaAccountCrypto.publicKey(for: privateKey)
        let account = QuotaAccount(id: "synthetic-account")
        let first = QuotaMerge.update(QuotaSyncFile(), with: [.codex: .success(QuotaSample(windows: [QuotaWindow(kind: .fiveHours, used: 30)], account: account))],
                                      at: at, localID: deviceA, localKey: key, peers: [])
        let second = QuotaMerge.update(first, with: [.codex: .failure(.timedOut)], at: at + 60, localID: deviceA, localKey: key, peers: [])
        #expect(second == first)
        let readings = QuotaMerge.readings(from: [QuotaPeerFile(deviceID: deviceA, file: second)], localID: deviceA, privateKey: privateKey)
        #expect(readings.first?.capturedAt == at)
        #expect(readings.first?.account == account)
        #expect(readings.first?.deviceID == deviceA)
    }

    @Test("兩台遠端 Mac 的讀數保留各自的 deviceID")
    func readingsKeepRemoteDeviceIDs() {
        let window = [QuotaWindow(kind: .week, used: 10)]
        let fileB = QuotaSyncFile(services: ["claude": QuotaSyncEntry(at: at, windows: window)])
        let fileC = QuotaSyncFile(services: ["claude": QuotaSyncEntry(at: at, windows: window)])
        let readings = QuotaMerge.readings(
            from: [
                QuotaPeerFile(deviceID: deviceB, file: fileB),
                QuotaPeerFile(deviceID: deviceC, file: fileC),
            ],
            localID: deviceA,
            privateKey: nil
        )
        #expect(Set(readings.map(\.deviceID)) == [deviceB, deviceC])
        #expect(readings.allSatisfy { !$0.isLocal })
        #expect(readings.map(\.capturedAt) == [at, at])
    }

    @Test("收件上限 16 台，自己優先，其餘由新到舊")
    func recipientLimit() throws {
        let key = try #require(QuotaAccountCrypto.publicKey(for: QuotaAccountCrypto.makePrivateKey()))
        let peers = (0..<20).map { index in
            QuotaPeerFile(deviceID: UUID().uuidString, file: QuotaSyncFile(key: key.base64EncodedString()),
                          modified: Date(timeIntervalSince1970: Double(index)))
        }
        let recipients = QuotaMerge.recipients(localID: deviceA, localKey: key, peers: peers)
        #expect(recipients.count == 16)
        #expect(recipients.first?.id == deviceA)
        #expect(recipients[1].id == peers[19].deviceID)
    }

    // MARK: 合併

    private func reading(_ offset: Int64, _ account: QuotaAccount?, local: Bool = false, used: Double = 10) -> QuotaReading {
        QuotaReading(service: .opencode, capturedAt: at + offset, windows: [QuotaWindow(kind: .week, used: used)], account: account, isLocal: local)
    }

    @Test("同帳號取最新，不同帳號分列")
    func mergeAccounts() {
        let one = QuotaAccount(id: "ws-1", name: "Same")
        let two = QuotaAccount(id: "ws-2", name: "Same")
        let same = QuotaMerge.merge([reading(0, one, local: true), reading(10, one, used: 20)])
        #expect(same[.opencode]?.count == 1)
        #expect(same[.opencode]?.first?.windows.first?.used == 20)
        #expect(same[.opencode]?.first?.isLocal == false)
        let split = QuotaMerge.merge([reading(0, one, local: true), reading(10, two)])
        #expect(split[.opencode]?.compactMap(\.account?.id) == ["ws-1", "ws-2"])
    }

    @Test("帳號未確認的讀數較新才顯示")
    func mergeUnknown() {
        let one = QuotaAccount(id: "ws-1")
        #expect(QuotaMerge.merge([reading(10, one), reading(0, nil)])[.opencode]?.count == 1)
        let newer = QuotaMerge.merge([reading(0, one), reading(10, nil)])[.opencode]
        #expect(newer?.count == 2)
        #expect(newer?.last?.account == nil)
        let only = QuotaMerge.merge([reading(0, nil, local: true), reading(5, nil)])[.opencode]
        #expect(only?.map(\.capturedAt) == [at + 5])
    }

    // MARK: 加密

    @Test("加密可還原，換金鑰、綁定或竄改都失敗")
    func crypto() throws {
        let a = QuotaAccountCrypto.makePrivateKey()
        let b = QuotaAccountCrypto.makePrivateKey()
        let c = QuotaAccountCrypto.makePrivateKey()
        let account = QuotaAccount(id: "synthetic-account", name: "Synthetic Team")
        let binding = QuotaAccountBinding(sender: deviceA, recipient: deviceB, service: .opencode, capturedAt: at)
        let publicB = try #require(QuotaAccountCrypto.publicKey(for: b))
        let box = try #require(QuotaAccountCrypto.seal(account, to: publicB, binding: binding))
        #expect(QuotaAccountCrypto.open(box, with: b, binding: binding) == account)
        #expect(QuotaAccountCrypto.open(box, with: a, binding: binding) == nil)
        #expect(QuotaAccountCrypto.open(box, with: c, binding: binding) == nil)
        var moved = binding
        moved.capturedAt += 1
        #expect(QuotaAccountCrypto.open(box, with: b, binding: moved) == nil)
        moved = binding
        moved.service = .codex
        #expect(QuotaAccountCrypto.open(box, with: b, binding: moved) == nil)
        moved = binding
        moved.sender = deviceC
        #expect(QuotaAccountCrypto.open(box, with: b, binding: moved) == nil)
        moved = binding
        moved.recipient = deviceC
        #expect(QuotaAccountCrypto.open(box, with: b, binding: moved) == nil)
        var tampered = box
        tampered[tampered.count - 1] ^= 1
        #expect(QuotaAccountCrypto.open(tampered, with: b, binding: binding) == nil)
        #expect(QuotaAccountCrypto.open(Data(box.prefix(10)), with: b, binding: binding) == nil)
        #expect(QuotaAccountCrypto.seal(account, to: Data([1, 2, 3]), binding: binding) == nil)
        #expect(QuotaAccountCrypto.seal(QuotaAccount(id: String(repeating: "x", count: 300)), to: publicB, binding: binding) == nil)
        #expect(box.range(of: Data("synthetic-account".utf8)) == nil)
        #expect(!String(describing: account).contains("synthetic"))
    }
}
