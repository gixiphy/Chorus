import ChorusCore
import EventKit
import Foundation
import Testing
@testable import Chorus

@Suite("CalendarTriggerRule", .serialized)
@MainActor
struct CalendarTriggerRuleTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func event(
        id: String = "e1",
        title: String = "Standup",
        start: TimeInterval = 400,
        end: TimeInterval = 1_600,
        calendar: String = "work",
        allDay: Bool = false
    ) -> MenuBarUpcomingEvent {
        MenuBarUpcomingEvent(
            id: id,
            title: title,
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            isAllDay: allDay,
            calendarTitle: calendar,
            calendarIdentifier: calendar
        )
    }

    private func activeRule(
        calendars: Set<String> = ["work"],
        scene: String = "行程",
        keyword: String = ""
    ) -> CalendarTriggerRule {
        CalendarTriggerRule(calendarIDs: calendars, sceneName: scene, titleKeyword: keyword)
    }

    @Test("T1 全天行程回空陣列")
    func allDayEventsDoNotTrigger() {
        let rule = activeRule()
        let signals = rule.signals(from: [event(allDay: true)], now: now)
        #expect(signals.isEmpty)
    }

    @Test("T2 沒選行事曆、沒選場景，各回空陣列")
    func inactiveRuleReturnsNoSignals() {
        let ongoing = [event()]
        let noCalendar = CalendarTriggerRule(calendarIDs: [], sceneName: "行程")
        let noScene = CalendarTriggerRule(calendarIDs: ["work"], sceneName: "")
        #expect(noCalendar.signals(from: ongoing, now: now).isEmpty)
        #expect(noScene.signals(from: ongoing, now: now).isEmpty)
    }

    @Test("T3 開始等於現在算進行中；結束等於現在、尚未開始、其他行事曆都不算")
    func overlapBoundariesAndCalendarFilter() {
        let rule = activeRule()
        #expect(rule.signals(from: [event(start: 1_000, end: 1_600)], now: now).count == 1)
        #expect(rule.signals(from: [event(start: 400, end: 1_000)], now: now).isEmpty)
        #expect(rule.signals(from: [event(start: 1_001, end: 1_600)], now: now).isEmpty)
        #expect(rule.signals(from: [event(calendar: "personal")], now: now).isEmpty)
    }

    @Test("T4 關鍵字空白不限，大小寫不分，不符合就排除")
    func titleKeywordIsOptionalAndCaseInsensitive() {
        let blank = activeRule(keyword: "")
        #expect(blank.signals(from: [event(title: "Standup")], now: now).count == 1)
        let match = activeRule(keyword: "stand")
        #expect(match.signals(from: [event(title: "Standup")], now: now).count == 1)
        let miss = activeRule(keyword: "retro")
        #expect(miss.signals(from: [event(title: "Standup")], now: now).isEmpty)
    }

    @Test("T5 改標題與結束時間 id 不變；換場景 id 改變；重複行程的兩次 id 不同")
    func signalIDIgnoresTitleAndEndButIncludesScene() {
        let rule = activeRule()
        let original = rule.signals(from: [event(title: "Standup", end: 1_600)], now: now)
        let renamed = rule.signals(from: [event(title: "Renamed", end: 2_000)], now: now)
        #expect(original.first?.id == renamed.first?.id)
        let otherScene = activeRule(scene: "專注").signals(from: [event()], now: now)
        #expect(original.first?.id != otherScene.first?.id)
        let first = rule.signals(from: [event(id: "series|100")], now: now)
        let second = rule.signals(from: [event(id: "series|200")], now: now)
        #expect(first.first?.id != second.first?.id)
    }

    @Test("T6 多個行程依開始時間排序")
    func signalsSortByStartThenID() {
        let rule = activeRule()
        let later = event(id: "b", start: 800, end: 1_600)
        let earlier = event(id: "a", start: 200, end: 1_600)
        let signals = rule.signals(from: [later, earlier], now: now)
        #expect(signals.map(\.id) == ["a|行程", "b|行程"])
    }

    @Test("T7 存檔可讀回；內容損壞時得到未啟用的規則")
    func persistenceRoundTripAndCorruptFallback() {
        let suite = "cal-rule-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let rule = activeRule(keyword: "sync")
        rule.save(to: defaults)
        #expect(CalendarTriggerRule.load(from: defaults) == rule)
        defaults.set(Data("nope".utf8), forKey: CalendarTriggerRule.defaultsKey)
        let recovered = CalendarTriggerRule.load(from: defaults)
        #expect(recovered.isActive == false)
        #expect(recovered == CalendarTriggerRule())
    }

    private struct Fixture {
        let focus: FocusSessionController
        let triggers: SceneTriggerController
        let executor: FocusSessionControllerTests.FakeExecutor
        let scenes: SceneStore
        let settings: SettingsStore
        let defaults: UserDefaults
        let store: FakeMenuBarCalendarEventsStore
    }

    private func makeFixture(
        sceneNames: [String] = ["工作", "專注", "行程"],
        now: Date = Date(timeIntervalSince1970: 1_000)
    ) -> Fixture {
        let defaults = UserDefaults(suiteName: "cal-trigger-\(UUID().uuidString)")!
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
            now: { now }
        )
        let triggers = SceneTriggerController(focus: focus)
        let store = FakeMenuBarCalendarEventsStore()
        store.status = .authorized
        return Fixture(
            focus: focus, triggers: triggers, executor: executor,
            scenes: scenes, settings: settings, defaults: defaults, store: store
        )
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("T8 規則已存檔、行程進行中，啟動後套用場景")
    func savedRuleStartsOngoingEvent() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }
        #expect(f.focus.session?.origin == .calendar)
        #expect(f.focus.session?.sceneName == "行程")
        #expect(f.focus.remainingSeconds == 600)
        #expect(f.executor.calls.contains("apply:行程"))
    }

    @Test("T9 有接續中的行事曆場景、但行程已不在，啟動後以 triggerEnded 還原")
    func emptyReportRestoresResumedCalendarScene() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.settings.focusSession = FocusSession(
            sceneName: "行程",
            startedAt: Date(timeIntervalSince1970: 400),
            deadline: Date(timeIntervalSince1970: 1_600),
            snapshot: f.executor.snapshotToReturn,
            origin: .calendar,
            triggerID: "e1|行程"
        )
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.store.ongoingEventsCallCount > 0 }
        f.focus.resumeIfNeeded()
        await waitUntil { !f.focus.isRunning }
        #expect(f.focus.lastOutcome?.reason == .triggerEnded)
        #expect(f.executor.calls.contains("restore"))
    }

    @Test("T10 沒選行事曆或沒選場景時不查詢、不觸發")
    func inactiveRuleDoesNotQueryStore() async {
        let noCalendar = makeFixture()
        CalendarTriggerRule(calendarIDs: [], sceneName: "行程").save(to: noCalendar.defaults)
        noCalendar.store.events = [event()]
        noCalendar.triggers.startCalendar(
            store: noCalendar.store, defaults: noCalendar.defaults, after: .zero
        )
        try? await Task.sleep(for: .milliseconds(80))
        #expect(noCalendar.store.ongoingEventsCallCount == 0)
        #expect(noCalendar.executor.calls.isEmpty)
        #expect(!noCalendar.focus.isRunning)

        let noScene = makeFixture()
        CalendarTriggerRule(calendarIDs: ["work"], sceneName: "").save(to: noScene.defaults)
        noScene.store.events = [event()]
        noScene.triggers.startCalendar(
            store: noScene.store, defaults: noScene.defaults, after: .zero
        )
        try? await Task.sleep(for: .milliseconds(80))
        #expect(noScene.store.ongoingEventsCallCount == 0)
        #expect(noScene.executor.calls.isEmpty)
        #expect(!noScene.focus.isRunning)
    }

    @Test("T11 行程消失，還原一次")
    func vanishedEventRestoresOnce() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }
        f.executor.resetLog()
        f.store.events = []
        f.triggers.refreshCalendar()
        #expect(!f.focus.isRunning)
        #expect(f.focus.lastOutcome?.reason == .triggerEnded)
        #expect(f.executor.calls.filter { $0 == "restore" }.count == 1)
    }

    @Test("T12 行程改名、延長後再查，執行端沒有新的呼叫")
    func renameAndExtendDoNotReapply() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }
        f.executor.resetLog()
        f.store.events = [event(title: "Renamed", end: 2_000)]
        f.triggers.refreshCalendar()
        #expect(f.executor.calls.isEmpty)
        #expect(f.focus.session?.sceneName == "行程")
        #expect(f.focus.remainingSeconds == 600)
    }

    @Test("T13 手動結束後再查不觸發；行程消失後再出現才觸發")
    func manualEndSuppressesUntilEventLeaves() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }
        f.focus.end(reason: .manual)
        f.executor.resetLog()
        f.triggers.refreshCalendar()
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)

        f.store.events = []
        f.triggers.refreshCalendar()
        f.store.events = [event()]
        f.triggers.refreshCalendar()
        #expect(f.focus.session?.sceneName == "行程")
        #expect(f.executor.calls.contains("apply:行程"))
    }

    @Test("T14 權限被拒，不觸發")
    func deniedAccessDoesNotTrigger() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.status = .denied
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.store.ongoingEventsCallCount > 0 }
        #expect(!f.focus.isRunning)
        #expect(f.executor.calls.isEmpty)
    }

    @Test("T15 setCalendarRule：換場景會改套新場景；清空行事曆會還原；兩者都寫進 defaults")
    func setCalendarRuleSwitchesSceneAndClears() async {
        let f = makeFixture()
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        try? await Task.sleep(for: .milliseconds(40))
        f.store.events = [event()]
        f.triggers.setCalendarRule(activeRule(scene: "行程"))
        await waitUntil { f.focus.session?.sceneName == "行程" }
        f.triggers.setCalendarRule(activeRule(scene: "專注"))
        await waitUntil { f.focus.session?.sceneName == "專注" }
        #expect(CalendarTriggerRule.load(from: f.defaults).sceneName == "專注")

        f.triggers.setCalendarRule(CalendarTriggerRule(calendarIDs: [], sceneName: "專注"))
        await waitUntil { !f.focus.isRunning }
        #expect(CalendarTriggerRule.load(from: f.defaults).calendarIDs.isEmpty)
        #expect(f.executor.calls.contains("restore"))
    }

    @Test("T16 發出 EKEventStoreChanged 後會重查")
    func eventStoreChangedRefreshes() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }
        let before = f.store.ongoingEventsCallCount
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        await waitUntil { f.store.ongoingEventsCallCount > before }
        #expect(f.store.ongoingEventsCallCount > before)
    }

    @Test("T17 重開：同一行程不重套；手動結束後新控制器會再觸發")
    func relaunchKeepsSameSignalThenRetriggersAfterManualEnd() async {
        let f = makeFixture()
        activeRule().save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.focus.isRunning }

        let resumedFocus = FocusSessionController(
            settings: f.settings, executor: f.executor, scenes: f.scenes,
            now: { Date(timeIntervalSince1970: 1_000) }
        )
        let resumedTriggers = SceneTriggerController(focus: resumedFocus)
        f.executor.resetLog()
        resumedTriggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.store.ongoingEventsCallCount > 1 }
        resumedFocus.resumeIfNeeded()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(resumedFocus.session?.triggerID == "e1|行程")
        #expect(f.executor.calls.isEmpty)

        resumedFocus.end(reason: .manual)
        let againFocus = FocusSessionController(
            settings: f.settings, executor: f.executor, scenes: f.scenes,
            now: { Date(timeIntervalSince1970: 1_000) }
        )
        let againTriggers = SceneTriggerController(focus: againFocus)
        againTriggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { againFocus.isRunning }
        #expect(againFocus.session?.sceneName == "行程")
        #expect(f.executor.calls.contains("apply:行程"))
    }

    @Test("T18 建立 AppState 後 sceneTriggers 不是 nil")
    func appStateCreatesSceneTriggerController() {
        let name = "cal-trigger-app-\(UUID().uuidString)"
        _ = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        #expect(AppStateRegistry.sceneTriggers != nil)
    }
}
