import Foundation
import Testing
@testable import ChorusCore

@Suite("Cursor 網頁額度解析、組成與同步")
struct QuotaCursorTests {
    private let now = Date(timeIntervalSince1970: 1_798_440_000)
    private var at: Int64 { Int64(now.timeIntervalSince1970) }
    private var monthEnd: Int64 { at + 14 * 86_400 }
    private var weekEnd: Int64 { at + 3 * 86_400 }
    private let deviceA = "00000000-0000-4000-8000-00000000000A"

    private func iso(_ seconds: Int64) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(seconds)))
    }

    private func summary(
        total: Any? = 30, auto: Any? = 40, api: Any? = 5,
        end: Int64? = nil, plan: String? = "ultra", omitPlan: Bool = false
    ) -> Data {
        var fields: [String: Any] = [:]
        if total != nil || true { fields["totalPercentUsed"] = total ?? NSNull() }
        fields["autoPercentUsed"] = auto ?? NSNull()
        fields["apiPercentUsed"] = api ?? NSNull()
        if total == nil { fields.removeValue(forKey: "totalPercentUsed") }
        if auto == nil { fields["autoPercentUsed"] = NSNull() }
        if api == nil { fields["apiPercentUsed"] = NSNull() }
        var root: [String: Any] = ["membershipType": plan as Any]
        if let plan { root["membershipType"] = plan } else { root.removeValue(forKey: "membershipType") }
        if let end { root["billingCycleEnd"] = iso(end) } else if end == nil { root["billingCycleEnd"] = iso(monthEnd) }
        if !omitPlan { root["individualUsage"] = ["plan": fields] }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    private func sand(_ fields: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: fields)
    }

    private func cli(_ used: Double = 30, resets: Int64? = nil) -> Result<QuotaSample, QuotaFailure> {
        .success(QuotaSample(windows: [QuotaWindow(kind: .month, used: used, resets: resets ?? monthEnd)]))
    }

    @Test("whoami 的 email 只給比對，不進帳號")
    func cursorEmail() {
        #expect(QuotaParser.cursorEmail(#"{"isAuthenticated":true,"userInfo":{"userId":1,"email":"  A@Example.COM "}}"#) == "A@Example.COM")
        #expect(QuotaParser.cursorEmail(#"{"isAuthenticated":false,"userInfo":{"email":"a@example.com"}}"#) == nil)
        #expect(QuotaParser.identity(.cursor, stdout: #"{"isAuthenticated":true,"userInfo":{"userId":1,"email":"a@example.com"}}"#) == "1")
    }

    @Test("同步檔帶 extras；壞項只丟該項；兩者都空才丟整筆")
    func extrasSync() throws {
        let extras = [
            QuotaExtra(lane: .cursor, kind: .month, used: 40, resets: monthEnd),
            QuotaExtra(lane: .thirdParty, kind: .month, used: 0, resets: monthEnd),
            QuotaExtra(lane: .grokBot, kind: .week, used: 70, resets: weekEnd),
        ]
        let file = QuotaMerge.update(
            QuotaSyncFile(),
            with: [.cursor: .success(QuotaSample(windows: [], extras: extras, account: QuotaAccount(id: "synthetic-1")))],
            at: at, localID: deviceA, localKey: nil, peers: []
        )
        let encoded = try file.encoded()
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(text.contains("extras"))
        #expect(!text.contains("\"windows\":[]") || text.contains("extras"))
        let decoded = try #require(QuotaSyncFile.decode(encoded, now: now))
        #expect(decoded[.cursor]?.windows.isEmpty == true)
        #expect(decoded[.cursor]?.extras == extras)

        let old = """
        {"v":1,"services":{"cursor":{"at":\(at),"windows":[{"kind":"30d","used":12}]}}}
        """
        #expect(QuotaSyncFile.decode(Data(old.utf8), now: now)?[.cursor]?.extras == nil)

        let broken = """
        {"v":1,"services":{"cursor":{"at":\(at),"windows":[],"extras":[
          {"lane":"cursor","kind":"30d","used":40},
          {"lane":"cursor","kind":"30d","used":41},
          {"lane":"nope","kind":"30d","used":1},
          {"lane":"thirdParty","kind":"30d","used":-1},
          {"lane":"grokBot","kind":"7d","used":70}
        ]}}}
        """
        let kept = try #require(QuotaSyncFile.decode(Data(broken.utf8), now: now)?[.cursor])
        #expect(kept.extras?.map(\.lane) == [.cursor, .grokBot])
        #expect(kept.extras?.first?.used == 40)

        let empty = #"{"v":1,"services":{"cursor":{"at":\#(at),"windows":[],"extras":[]}}}"#
        #expect(QuotaSyncFile.decode(Data(empty.utf8), now: now)?[.cursor] == nil)

        let other = """
        {"v":1,"services":{"claude":{"at":\(at),"windows":[{"kind":"5h","used":10}],"extras":[{"lane":"cursor","kind":"30d","used":1}]}}}
        """
        #expect(QuotaSyncFile.decode(Data(other.utf8), now: now)?[.claude]?.extras == nil)

        let readings = QuotaMerge.readings(from: [QuotaPeerFile(deviceID: deviceA, file: decoded)], localID: deviceA, privateKey: nil)
        #expect(readings.first?.extras == extras)
        #expect(QuotaMerge.merge(readings)[.cursor]?.first?.extras == extras)
    }

    @Test("缺百分比不補 0；真正的 0 留下；超過 100 以 100 計")
    func missingPercentIsAbsent() {
        let missing = CursorQuotaParser.parseSummary(summary(total: 30, auto: nil, api: 0), now: now)
        #expect(missing.cursor == .absent)
        #expect(missing.thirdParty.window?.used == 0)
        let bad = CursorQuotaParser.parseSummary(summary(total: -1, auto: "x", api: 140), now: now)
        #expect(bad.total == .failed)
        #expect(bad.cursor == .failed)
        #expect(bad.thirdParty.window?.used == 100)
        let noPlan = CursorQuotaParser.parseSummary(summary(omitPlan: true), now: now)
        #expect(noPlan.total == .failed)
        #expect(!noPlan.hasValue)
    }

    @Test("Grok Bot 沒額度就不出現；有額度卻沒百分比算失敗；試用不需重置")
    func sandRows() {
        let paid = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd),
        ]), now: now)
        #expect(paid.grokBot == .complete(QuotaWindow(kind: .week, used: 70, resets: weekEnd)))

        let none = CursorQuotaParser.parseSand(sand(["includedLimitZero": true, "usagePercent": 10]), now: now)
        #expect(none.grokBot == .absent)

        let missing = CursorQuotaParser.parseSand(sand(["hasNonZeroIncludedLimit": true]), now: now)
        #expect(missing.grokBot == .failed)

        let trialEnd = iso(at + 3_600)
        let trial = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": true, "sandTrialExpiresAt": trialEnd, "usagePercent": 8,
        ]), now: now)
        #expect(trial.grokBot == .complete(QuotaWindow(kind: .week, used: 8, resets: nil)))

        let unknown = CursorQuotaParser.parseSand(sand(["usagePercent": 8]), now: now)
        #expect(unknown.grokBot == .failed)

        let unified = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd), "isUnified": true,
        ]), now: now)
        #expect(unified.unifiedWeek == QuotaWindow(kind: .week, used: 70, resets: weekEnd))
    }

    @Test("統一週額度取代總計並清掉三列")
    func unifiedWeek() {
        var web = CursorQuotaParser.state(
            summary: summary(total: 30),
            sand: sand(["includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd), "isUnified": true]),
            now: now
        )
        let sample = try! CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: "1", web: web, now: now).get()
        #expect(sample.windows == [QuotaWindow(kind: .week, used: 70, resets: weekEnd)])
        #expect(sample.extras == nil)

        web = CursorQuotaParser.state(
            summary: summary(total: 30, plan: "unified_ultra"),
            sand: sand(["includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd), "isUnified": true]),
            now: now
        )
        let fromPlan = try! CursorQuotaParser.assemble(
            cli: .failure(.unrecognizedPlan), firstID: "1", secondID: "1", web: web, now: now
        ).get()
        #expect(fromPlan.windows.first?.used == 70)
        #expect(fromPlan.extras == nil)

        var first = CursorQuotaParser.state(
            summary: summary(auto: 40, api: 5, end: at - 10),
            sand: sand(["includedLimitZero": false, "usagePercent": 12, "nextResetTimestampUtc": iso(weekEnd)]),
            now: now
        )
        let second = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd), "isUnified": true,
        ]), now: now)
        first.merge(second)
        let later = try! CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: "1", web: first, now: now).get()
        #expect(later.windows == [QuotaWindow(kind: .week, used: 70, resets: weekEnd)])

        let rejected = CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: "2", web: first, now: now)
        #expect(try! rejected.get().windows.first?.used == 30)
        #expect(try! rejected.get().extras == nil)
    }

    @Test("只有 CLI 總計時仍是月視窗；統一條件不足就照平常")
    func totalOnlyAndIncompleteUnified() {
        let sample = try! CursorQuotaParser.assemble(cli: cli(18), firstID: "1", secondID: "1", web: nil, now: now).get()
        #expect(sample.windows == [QuotaWindow(kind: .month, used: 18, resets: monthEnd)])
        #expect(sample.extras == nil)

        let expired = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(at - 10), "isUnified": true,
        ]), now: now)
        #expect(expired.unifiedWeek == nil)
        let noPercent = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": false, "nextResetTimestampUtc": iso(weekEnd), "isUnified": true,
        ]), now: now)
        #expect(noPercent.unifiedWeek == nil)
        let trial = CursorQuotaParser.parseSand(sand([
            "includedLimitZero": true, "sandTrialExpiresAt": iso(at + 60), "usagePercent": 9, "isUnified": true,
        ]), now: now)
        #expect(trial.unifiedWeek == nil)
    }

    @Test("CLI 失敗但網頁是 Ultra 時留下網頁列；方案不符維持失敗")
    func webFillsFailedCLI() {
        let web = CursorQuotaParser.state(
            summary: summary(total: 31, auto: 40, api: 5),
            sand: sand(["includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd)]),
            now: now
        )
        let filled = try! CursorQuotaParser.assemble(
            cli: .failure(.timedOut), firstID: "1", secondID: "1", web: web, now: now
        ).get()
        #expect(filled.windows.first?.used == 31)
        #expect(filled.extras?.map(\.used) == [40, 5, 70])

        var pro = web
        pro.membershipType = "pro"
        #expect(CursorQuotaParser.assemble(cli: .failure(.unrecognizedPlan), firstID: "1", secondID: "1", web: pro, now: now)
            == .failure(.unrecognizedPlan))
    }

    @Test("第二次帳號沒答案時不把未確認的 CLI 總計和網頁列放在一起")
    func unconfirmedCLIIsDropped() {
        let web = CursorQuotaParser.state(
            summary: summary(total: nil, auto: 40, api: 5),
            sand: sand(["includedLimitZero": false, "usagePercent": 70, "nextResetTimestampUtc": iso(weekEnd)]),
            now: now
        )
        let dropped = try! CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: nil, web: web, now: now).get()
        #expect(dropped.windows.isEmpty)
        #expect(dropped.extras?.map(\.used) == [40, 5, 70])
        #expect(dropped.account == nil)

        var withTotal = web
        withTotal.total = .complete(QuotaWindow(kind: .month, used: 31, resets: monthEnd))
        let webTotal = try! CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: nil, web: withTotal, now: now).get()
        #expect(webTotal.windows.first?.used == 31)
        #expect(webTotal.account == nil)

        let noRows = CursorQuotaParser.assemble(
            cli: cli(30), firstID: "1", secondID: nil, web: CursorWebQuotaState(), now: now
        )
        #expect(try! noRows.get().windows.first?.used == 30)
        #expect(try! noRows.get().account == nil)

        var pro = web
        pro.membershipType = "pro"
        let rejected = try! CursorQuotaParser.assemble(cli: cli(30), firstID: "1", secondID: nil, web: pro, now: now).get()
        #expect(rejected.windows.first?.used == 30)
        #expect(rejected.extras == nil)
    }

    @Test("帳號 id 與 email 的比法")
    func accountMatch() {
        #expect(CursorQuotaParser.sameSubject("auth0|abc", "auth0|abc"))
        #expect(CursorQuotaParser.sameSubject("auth0|abc", "abc"))
        #expect(!CursorQuotaParser.sameSubject("auth0|abc", "other|abc"))
        #expect(!CursorQuotaParser.sameSubject("abc", "abd"))
        #expect(CursorQuotaParser.sameEmail(" A@Example.COM ", "a@example.com"))
        #expect(!CursorQuotaParser.sameEmail("a@example.com", "b@example.com"))
        #expect(CursorQuotaParser.acceptsLogin(
            cliID: "9", cliEmail: "a@example.com", configUserID: "9", configAuthID: "auth0|abc",
            tokenSubject: "auth0|abc", meSubject: nil, meEmail: nil
        ))
        #expect(!CursorQuotaParser.acceptsLogin(
            cliID: "9", cliEmail: "a@example.com", configUserID: "9", configAuthID: "auth0|abc",
            tokenSubject: "auth0|zzz", meSubject: "auth0|zzz", meEmail: "a@example.com"
        ))
        #expect(CursorQuotaParser.acceptsLogin(
            cliID: "9", cliEmail: " A@Example.COM ", configUserID: nil, configAuthID: nil,
            tokenSubject: nil, meSubject: nil, meEmail: "a@example.com"
        ))
    }
}
