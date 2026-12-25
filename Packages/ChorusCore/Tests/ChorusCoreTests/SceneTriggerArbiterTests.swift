import Foundation
import Testing
@testable import ChorusCore

@Suite("場景觸發仲裁")
struct SceneTriggerArbiterTests {
    private let now = Date(timeIntervalSince1970: 10_000)

    private func session(
        origin: SceneTriggerOrigin?,
        triggerID: String?,
        sceneName: String = "工作"
    ) -> FocusSession {
        FocusSession(
            sceneName: sceneName,
            startedAt: now,
            deadline: now.addingTimeInterval(1_500),
            snapshot: FocusSnapshot(),
            origin: origin,
            triggerID: triggerID
        )
    }

    private func signal(
        _ id: String,
        scene: String = "工作",
        endsAt: Date? = nil
    ) -> SceneTriggerSignal {
        SceneTriggerSignal(id: id, sceneName: scene, endsAt: endsAt)
    }

    private func decide(
        running: FocusSession? = nil,
        reported: [SceneTriggerOrigin: [SceneTriggerSignal]] = [:],
        suppressed: Set<SceneTriggerSuppression> = []
    ) -> SceneTriggerDecision {
        SceneTriggerArbiter.decide(
            running: running,
            reported: reported,
            suppressed: suppressed,
            now: now
        )
    }

    @Test("Focus Filter 與行事曆同時在：選 Focus Filter")
    func focusFilterBeatsCalendar() {
        let decision = decide(reported: [
            .focusFilter: [signal("f", scene: "專注")],
            .calendar: [signal("c", scene: "行程")],
        ])
        #expect(decision == .start(
            origin: .focusFilter,
            signal: signal("f", scene: "專注"),
            duration: SceneTriggerArbiter.openEndedLimit
        ))
    }

    @Test("手動 session 進行中，兩種訊號都不動")
    func manualSessionIgnoresSignals() {
        let running = session(origin: nil, triggerID: nil)
        let decision = decide(
            running: running,
            reported: [
                .focusFilter: [signal("f")],
                .calendar: [signal("c")],
            ]
        )
        #expect(decision == .keep)
    }

    @Test("origin 解成 nil 的 session 當成手動，自動觸發不蓋掉它")
    func unknownOriginDecodedAsNilIsManual() throws {
        let json = """
        {
          "sceneName": "工作",
          "startedAt": 10000,
          "deadline": 11500,
          "snapshot": { "requests": [], "unrestorable": [] },
          "origin": "meeting"
        }
        """
        let running = try JSONDecoder().decode(FocusSession.self, from: Data(json.utf8))
        #expect(running.origin == nil)
        let decision = decide(
            running: running,
            reported: [.focusFilter: [signal("f")]]
        )
        #expect(decision == .keep)
    }

    @Test("行事曆進行中來了 Focus Filter：取代")
    func focusFilterReplacesCalendar() {
        let running = session(origin: .calendar, triggerID: "c", sceneName: "行程")
        let decision = decide(
            running: running,
            reported: [
                .focusFilter: [signal("f", scene: "專注")],
                .calendar: [signal("c", scene: "行程")],
            ]
        )
        #expect(decision == .start(
            origin: .focusFilter,
            signal: signal("f", scene: "專注"),
            duration: SceneTriggerArbiter.openEndedLimit
        ))
    }

    @Test("Focus Filter 進行中，行事曆不取代")
    func calendarDoesNotReplaceFocusFilter() {
        let running = session(origin: .focusFilter, triggerID: "f", sceneName: "專注")
        let decision = decide(
            running: running,
            reported: [
                .focusFilter: [signal("f", scene: "專注")],
                .calendar: [signal("c", scene: "行程")],
            ]
        )
        #expect(decision == .keep)
    }

    @Test("Focus Filter 消失且行事曆還在：換行事曆，時長是剩餘時間")
    func calendarTakesOverWithRemainingTime() {
        let endsAt = now.addingTimeInterval(900)
        let running = session(origin: .focusFilter, triggerID: "f", sceneName: "專注")
        let decision = decide(
            running: running,
            reported: [
                .focusFilter: [],
                .calendar: [signal("c", scene: "行程", endsAt: endsAt)],
            ]
        )
        #expect(decision == .start(
            origin: .calendar,
            signal: signal("c", scene: "行程", endsAt: endsAt),
            duration: 900
        ))
    }

    @Test("訊號全部消失：結束自動 session")
    func allSignalsGoneEndsAutoSession() {
        let running = session(origin: .focusFilter, triggerID: "f")
        let decision = decide(
            running: running,
            reported: [
                .focusFilter: [],
                .calendar: [],
            ]
        )
        #expect(decision == .end)
    }

    @Test("來源尚未回報：不動，避免重啟後誤結束")
    func unreportedSourceKeepsRunningSession() {
        let running = session(origin: .focusFilter, triggerID: "f")
        let decision = decide(running: running, reported: [:])
        #expect(decision == .keep)
    }

    @Test("待消失與已過期的訊號不觸發")
    func suppressedAndExpiredDoNotStart() {
        let suppressed: Set<SceneTriggerSuppression> = [
            SceneTriggerSuppression(origin: .focusFilter, id: "f"),
        ]
        #expect(decide(
            reported: [.focusFilter: [signal("f")]],
            suppressed: suppressed
        ) == .keep)

        #expect(decide(
            reported: [.calendar: [signal("c", endsAt: now)]]
        ) == .keep)
    }

    @Test("沒有 endsAt：時長剛好 28800 秒；有 endsAt 且超過 8 小時：用剩餘時間")
    func openEndedLimitAndLongCalendar() {
        #expect(SceneTriggerArbiter.openEndedLimit == 28_800)
        #expect(decide(reported: [.focusFilter: [signal("f")]]) == .start(
            origin: .focusFilter,
            signal: signal("f"),
            duration: 28_800
        ))

        let endsAt = now.addingTimeInterval(10 * 3_600)
        #expect(decide(reported: [
            .calendar: [signal("c", endsAt: endsAt)],
        ]) == .start(
            origin: .calendar,
            signal: signal("c", endsAt: endsAt),
            duration: 10 * 3_600
        ))
    }

    @Test("同一來源換成不同 id：開始新的；目前的仍在：不動")
    func sameOriginIdChange() {
        let running = session(origin: .calendar, triggerID: "c1", sceneName: "行程一")
        #expect(decide(
            running: running,
            reported: [.calendar: [signal("c2", scene: "行程二")]]
        ) == .start(
            origin: .calendar,
            signal: signal("c2", scene: "行程二"),
            duration: SceneTriggerArbiter.openEndedLimit
        ))

        #expect(decide(
            running: running,
            reported: [.calendar: [signal("c1", scene: "行程一"), signal("c2", scene: "行程二")]]
        ) == .keep)
    }
}
