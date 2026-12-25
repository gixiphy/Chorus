import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("場景觸發 controller")
struct SceneTriggerControllerTests {
    private struct Fixture {
        let focus: FocusSessionController
        let triggers: SceneTriggerController
        let executor: FocusSessionControllerTests.FakeExecutor
        let scenes: SceneStore
        let settings: SettingsStore
        let defaults: UserDefaults
    }

    private func makeFixture(sceneNames: [String] = ["工作", "專注", "行程"]) -> Fixture {
        let defaults = UserDefaults(suiteName: "scene-trigger-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        let scenes = SceneStore(defaults: defaults)
        for name in sceneNames {
            scenes.save(ControlScene(name: name, requests: [
                ControlRequest(verb: .set, target: .system, property: .autoBrightness, value: "off"),
            ]))
        }
        let executor = FocusSessionControllerTests.FakeExecutor()
        let focus = FocusSessionController(
            settings: settings, executor: executor, scenes: scenes,
            now: { Date(timeIntervalSince1970: 1_000) }
        )
        let triggers = SceneTriggerController(focus: focus)
        return Fixture(
            focus: focus, triggers: triggers, executor: executor,
            scenes: scenes, settings: settings, defaults: defaults
        )
    }

    private func signal(
        _ id: String,
        scene: String,
        endsAt: Date? = nil
    ) -> SceneTriggerSignal {
        SceneTriggerSignal(id: id, sceneName: scene, endsAt: endsAt)
    }

    @Test("手動進行中回報訊號：執行端沒有任何呼叫，session 不變")
    func manualSessionIgnoresReports() throws {
        let f = makeFixture()
        try f.focus.start(sceneName: "工作", duration: 600)
        let before = f.focus.session
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.triggers.report([signal("c", scene: "行程")], from: .calendar)

        #expect(f.executor.calls.isEmpty)
        #expect(f.focus.session == before)
    }

    @Test("手動開始可以取代自動場景，且取代途中不會再開第二個 session")
    func manualStartReplacesAutoWithoutRestarting() throws {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.origin == .focusFilter)
        f.executor.resetLog()

        try f.focus.start(sceneName: "工作", duration: 600)

        #expect(f.executor.calls == ["restore", "snapshot:工作", "apply:工作"])
        #expect(f.focus.session?.sceneName == "工作")
        #expect(f.focus.session?.origin == nil)
        #expect(f.executor.calls.filter { $0.hasPrefix("apply:") }.count == 1)
    }

    @Test("手動結束後重複回報同一訊號：不觸發；回報空陣列再回報：觸發")
    func manualEndRequiresSignalToDisappear() throws {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.focus.end(reason: .manual)
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)

        f.triggers.report([], from: .focusFilter)
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.sceneName == "專注")
        #expect(f.focus.session?.triggerID == "f")
    }

    @Test("手動結束時另一來源的訊號也在：不觸發（D1）")
    func manualEndSuppressesEveryCurrentSignal() {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.triggers.report([signal("c", scene: "行程")], from: .calendar)
        #expect(f.focus.session?.origin == .focusFilter)
        f.focus.end(reason: .manual)
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.triggers.report([signal("c", scene: "行程")], from: .calendar)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)
    }

    @Test("手動倒數走完：觸發仍在的訊號（D2）")
    func manualElapsedStartsRemainingSignal() throws {
        let f = makeFixture()
        try f.focus.start(sceneName: "工作", duration: 60)
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.origin == nil)
        f.executor.resetLog()

        f.focus.advanceClock(by: 60)

        #expect(f.focus.lastOutcome?.reason == .elapsed)
        #expect(f.focus.session?.sceneName == "專注")
        #expect(f.focus.session?.origin == .focusFilter)
        #expect(f.executor.calls.contains("apply:專注"))
    }

    @Test("推進到 8 小時：還原一次、不重觸發（D3）；到期前一秒仍在進行")
    func openEndedLimitRestoresOnce() {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.remainingSeconds == SceneTriggerArbiter.openEndedLimit)

        f.focus.advanceClock(by: SceneTriggerArbiter.openEndedLimit - 1)
        #expect(f.focus.isRunning)
        #expect(f.focus.remainingSeconds == 1)

        f.executor.resetLog()
        f.focus.advanceClock(by: 1)
        #expect(!f.focus.isRunning)
        #expect(f.focus.lastOutcome?.reason == .elapsed)
        #expect(f.executor.calls.filter { $0 == "restore" }.count == 1)

        f.executor.resetLog()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)
    }

    @Test("訊號消失：還原，原因為 triggerEnded；之後再出現會觸發")
    func signalGoneEndsThenRetriggers() {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.executor.resetLog()

        f.triggers.report([], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.focus.lastOutcome?.reason == .triggerEnded)
        #expect(f.executor.calls == ["restore"])

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.triggerID == "f")
        #expect(f.executor.calls.contains("apply:專注"))
    }

    @Test("場景不存在：不影響目前的 session，改用下一個可用訊號")
    func missingSceneFallsThroughToNextSignal() {
        let f = makeFixture()
        f.triggers.report([signal("c", scene: "行程")], from: .calendar)
        #expect(f.focus.session?.sceneName == "行程")
        let before = f.focus.session
        f.executor.resetLog()

        f.triggers.report(
            [signal("missing", scene: "不存在"), signal("f", scene: "專注")],
            from: .focusFilter
        )

        #expect(f.focus.session?.sceneName == "專注")
        #expect(f.focus.session?.triggerID == "f")
        #expect(before?.sceneName == "行程")
        #expect(f.executor.calls.contains("apply:專注"))
        #expect(!f.executor.calls.contains("apply:不存在"))
    }

    @Test("有存檔待接續時回報訊號：不開始、存檔不變；接續後才仲裁（未到期）")
    func pendingResumeBlocksUntilUnexpiredResume() {
        let f = makeFixture()
        let stored = FocusSession(
            sceneName: "工作",
            startedAt: Date(timeIntervalSince1970: 1_000),
            deadline: Date(timeIntervalSince1970: 1_600),
            snapshot: f.executor.snapshotToReturn
        )
        f.settings.focusSession = stored
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.settings.focusSession == stored)
        #expect(f.executor.calls.isEmpty)

        f.focus.resumeIfNeeded()
        #expect(f.focus.session?.sceneName == "工作")
        #expect(f.focus.session?.origin == nil)
        #expect(f.executor.calls.isEmpty)
    }

    @Test("有存檔待接續時回報訊號：不開始、存檔不變；接續後才仲裁（已過期）")
    func pendingResumeBlocksUntilExpiredResume() {
        let f = makeFixture()
        let stored = FocusSession(
            sceneName: "工作",
            startedAt: Date(timeIntervalSince1970: 0),
            deadline: Date(timeIntervalSince1970: 500),
            snapshot: f.executor.snapshotToReturn,
            origin: .focusFilter,
            triggerID: "old"
        )
        f.settings.focusSession = stored
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.settings.focusSession?.triggerID == "old")
        #expect(f.executor.calls.isEmpty)

        f.focus.resumeIfNeeded()
        #expect(f.focus.lastOutcome?.reason == .relaunch)
        #expect(f.focus.session?.sceneName == "專注")
        #expect(f.focus.session?.triggerID == "f")
        #expect(f.executor.calls.contains("restore"))
        #expect(f.executor.calls.contains("apply:專注"))
    }

    @Test("接續的自動 session 遇到同一訊號：不重新套用")
    func resumedAutoSessionDoesNotReapplySameSignal() {
        let f = makeFixture()
        f.settings.focusSession = FocusSession(
            sceneName: "專注",
            startedAt: Date(timeIntervalSince1970: 1_000),
            deadline: Date(timeIntervalSince1970: 1_000 + SceneTriggerArbiter.openEndedLimit),
            snapshot: f.executor.snapshotToReturn,
            origin: .focusFilter,
            triggerID: "f"
        )
        f.focus.resumeIfNeeded()
        f.executor.resetLog()

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.triggerID == "f")
        #expect(f.executor.calls.isEmpty)
    }

    @Test("shutdown() 後不重開")
    func shutdownDoesNotRestart() {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.executor.resetLog()
        f.focus.shutdown()
        #expect(!f.focus.isRunning)
        #expect(f.focus.lastOutcome?.reason == .quit)
        #expect(f.executor.calls == ["restore"])
    }

    @Test("Focus 與行事曆同時待消失，行事曆回報空陣列，Focus 不得重新觸發")
    func clearingCalendarDoesNotUnsuppressFocus() {
        let f = makeFixture()
        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        f.triggers.report([signal("c", scene: "行程")], from: .calendar)
        f.focus.end(reason: .manual)
        f.executor.resetLog()

        f.triggers.report([], from: .calendar)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)

        f.triggers.report([signal("f", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)
    }

    @Test("兩來源 id 字串相同時，清一邊不得讓另一邊重新觸發")
    func sameIdAcrossSourcesStaysIndependent() {
        let f = makeFixture()
        f.triggers.report([signal("shared", scene: "專注")], from: .focusFilter)
        f.triggers.report([signal("shared", scene: "行程")], from: .calendar)
        f.focus.end(reason: .manual)
        f.executor.resetLog()

        f.triggers.report([], from: .calendar)
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)

        f.triggers.report([signal("shared", scene: "專注")], from: .focusFilter)
        #expect(!f.focus.isRunning)

        f.triggers.report([], from: .focusFilter)
        f.triggers.report([signal("shared", scene: "專注")], from: .focusFilter)
        #expect(f.focus.session?.origin == .focusFilter)
        #expect(f.focus.session?.triggerID == "shared")
    }
}
