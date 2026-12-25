import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("行事曆觸發設定", .serialized)
struct TriggerSettingsSectionTests {
    private struct Fixture {
        let focus: FocusSessionController
        let triggers: SceneTriggerController
        let executor: FocusSessionControllerTests.FakeExecutor
        let scenes: SceneStore
        let settings: SettingsStore
        let defaults: UserDefaults
        let store: FakeMenuBarCalendarEventsStore
        let section: TriggerSettingsSection
    }

    private func makeFixture(
        sceneNames: [String] = ["工作", "專注", "行程"],
        now: Date = Date(timeIntervalSince1970: 1_000)
    ) -> Fixture {
        let defaults = UserDefaults(suiteName: "trigger-settings-\(UUID().uuidString)")!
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
        store.calendars = [
            MenuBarCalendarSource(identifier: "work", title: "工作"),
            MenuBarCalendarSource(identifier: "personal", title: "私人"),
        ]
        return Fixture(
            focus: focus, triggers: triggers, executor: executor,
            scenes: scenes, settings: settings, defaults: defaults, store: store,
            section: TriggerSettingsSection(triggers: triggers)
        )
    }

    private func event(
        id: String = "e1",
        title: String = "Standup",
        start: TimeInterval = 400,
        end: TimeInterval = 1_600,
        calendar: String = "work"
    ) -> MenuBarUpcomingEvent {
        MenuBarUpcomingEvent(
            id: id,
            title: title,
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            isAllDay: false,
            calendarTitle: calendar,
            calendarIdentifier: calendar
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

    private func startAuthorized(_ f: Fixture, rule: CalendarTriggerRule) async {
        rule.save(to: f.defaults)
        f.store.events = [event()]
        f.triggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        await waitUntil { f.store.ongoingEventsCallCount > 0 || !rule.isActive }
    }

    @Test("T1 選場景後寫進規則與 defaults，行事曆與關鍵字不變")
    func selectingSceneWritesRuleAndLeavesOtherFields() async {
        let f = makeFixture()
        let seed = CalendarTriggerRule(calendarIDs: ["work"], sceneName: "", titleKeyword: "meet")
        await startAuthorized(f, rule: seed)

        f.section.sceneSelection.wrappedValue = "行程"

        #expect(f.triggers.calendarRule.sceneName == "行程")
        #expect(f.triggers.calendarRule.calendarIDs == ["work"])
        #expect(f.triggers.calendarRule.titleKeyword == "meet")
        let saved = CalendarTriggerRule.load(from: f.defaults)
        #expect(saved.sceneName == "行程")
        #expect(saved.calendarIDs == ["work"])
        #expect(saved.titleKeyword == "meet")
    }

    @Test("T2 開關一個行事曆，只增減該 id，其他 id 保留")
    func togglingOneCalendarKeepsOtherIDs() async {
        let f = makeFixture()
        let seed = CalendarTriggerRule(
            calendarIDs: ["work", "ghost"], sceneName: "行程", titleKeyword: "meet"
        )
        await startAuthorized(f, rule: seed)

        f.section.calendarSelection("personal").wrappedValue = true
        #expect(f.triggers.calendarRule.calendarIDs == ["work", "ghost", "personal"])

        f.section.calendarSelection("work").wrappedValue = false
        #expect(f.triggers.calendarRule.calendarIDs == ["ghost", "personal"])
        #expect(CalendarTriggerRule.load(from: f.defaults).calendarIDs == ["ghost", "personal"])
        #expect(f.triggers.calendarRule.sceneName == "行程")
        #expect(f.triggers.calendarRule.titleKeyword == "meet")
    }

    @Test("T3 關鍵字去頭尾空白後寫入；內容沒變時不重查")
    func keywordTrimsAndSkipsUnchangedCommit() async {
        let f = makeFixture()
        await startAuthorized(
            f,
            rule: CalendarTriggerRule(calendarIDs: ["work"], sceneName: "行程", titleKeyword: "")
        )
        await waitUntil { f.focus.isRunning }
        let afterStart = f.store.ongoingEventsCallCount

        f.section.commitKeyword("  meet  ")
        #expect(f.triggers.calendarRule.titleKeyword == "meet")
        #expect(CalendarTriggerRule.load(from: f.defaults).titleKeyword == "meet")
        #expect(f.store.ongoingEventsCallCount == afterStart + 1)

        let afterWrite = f.store.ongoingEventsCallCount
        f.section.commitKeyword("meet")
        f.section.commitKeyword("  meet  ")
        #expect(f.store.ongoingEventsCallCount == afterWrite)
        #expect(f.triggers.calendarRule.titleKeyword == "meet")
    }

    @Test("T4 場景進行中選不觸發：以 triggerEnded 還原一次，行事曆與關鍵字仍在")
    func selectingOffRestoresAndKeepsCalendarAndKeyword() async {
        let f = makeFixture()
        await startAuthorized(
            f,
            rule: CalendarTriggerRule(calendarIDs: ["work"], sceneName: "行程", titleKeyword: "stand")
        )
        await waitUntil { f.focus.isRunning }
        #expect(f.focus.isRunning)
        f.executor.resetLog()

        f.section.sceneSelection.wrappedValue = ""

        #expect(!f.focus.isRunning)
        #expect(f.focus.lastOutcome?.reason == .triggerEnded)
        #expect(f.executor.calls.filter { $0 == "restore" }.count == 1)
        #expect(f.triggers.calendarRule.sceneName == "")
        #expect(f.triggers.calendarRule.calendarIDs == ["work"])
        #expect(f.triggers.calendarRule.titleKeyword == "stand")
        let saved = CalendarTriggerRule.load(from: f.defaults)
        #expect(saved.sceneName == "")
        #expect(saved.calendarIDs == ["work"])
        #expect(saved.titleKeyword == "stand")
    }

    @Test("T5 關閉後行程仍在，再查不觸發；同一份 defaults 重建也不觸發")
    func disabledRuleDoesNotQueryOrRetrigger() async {
        let f = makeFixture()
        await startAuthorized(
            f,
            rule: CalendarTriggerRule(calendarIDs: ["work"], sceneName: "行程", titleKeyword: "stand")
        )
        await waitUntil { f.focus.isRunning }
        #expect(f.focus.isRunning)
        f.section.sceneSelection.wrappedValue = ""
        f.executor.resetLog()
        let afterClose = f.store.ongoingEventsCallCount

        f.triggers.refreshCalendar()
        #expect(f.store.ongoingEventsCallCount == afterClose)
        #expect(f.executor.calls.isEmpty)
        #expect(!f.focus.isRunning)

        let againFocus = FocusSessionController(
            settings: f.settings, executor: f.executor, scenes: f.scenes,
            now: { Date(timeIntervalSince1970: 1_000) }
        )
        let againTriggers = SceneTriggerController(focus: againFocus)
        againTriggers.startCalendar(store: f.store, defaults: f.defaults, after: .zero)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!againFocus.isRunning)
        #expect(f.executor.calls.isEmpty)
        #expect(CalendarTriggerRule.load(from: f.defaults).isActive == false)
    }

    private struct Hosted {
        let state: AppState
        let fake: FakeMenuBarCalendarEventsStore
        let triggers: SceneTriggerController
        let host: NSHostingView<AnyView>
        let window: NSWindow
        let suite: String
    }

    private func makeHosted(
        access: MenuBarCalendarAccess,
        sceneName: String,
        scenes: [String],
        calendars: [MenuBarCalendarSource] = [
            MenuBarCalendarSource(identifier: "work", title: "工作曆"),
            MenuBarCalendarSource(identifier: "personal", title: "私人曆"),
        ],
        selectedCalendars: Set<String> = [],
        authorizeOnRequest: Bool = false
    ) -> Hosted {
        let name = "trigger-ui-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let suite = "\(Bundle.main.bundleIdentifier ?? "com.hermes.Chorus").instance-\(name)"
        let state = AppState(instance: instance)
        let triggers = AppStateRegistry.sceneTriggers!
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = access
        fake.calendars = calendars
        fake.authorizeOnRequest = authorizeOnRequest
        let now = Date()
        fake.events = [
            MenuBarUpcomingEvent(
                id: "e1",
                title: "Standup",
                start: now.addingTimeInterval(-60),
                end: now.addingTimeInterval(600),
                isAllDay: false,
                calendarTitle: "work",
                calendarIdentifier: "work"
            ),
        ]
        state.menuBarClockStatusItem.setEventsStoreForTesting(fake)
        for scene in scenes {
            state.sceneStore.save(ControlScene(name: scene, requests: [
                ControlRequest(verb: .set, target: .system, property: .autoBrightness, value: "off"),
            ]))
        }
        CalendarTriggerRule(
            calendarIDs: selectedCalendars,
            sceneName: sceneName,
            titleKeyword: ""
        ).save(to: instance.defaults)
        triggers.startCalendar(store: fake, defaults: instance.defaults, after: .zero)
        let host = NSHostingView(
            rootView: AnyView(
                Form { TriggerSettingsSection(triggers: triggers) }
                    .environment(state)
                    .formStyle(.grouped)
            )
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host, size: CGSize(width: 740, height: 900)
        )
        return Hosted(
            state: state, fake: fake, triggers: triggers,
            host: host, window: window, suite: suite
        )
    }

    private func waitForLayout(_ hosted: Hosted) async {
        for _ in 0..<80 {
            hosted.host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("trigger-settings-scene", in: hosted.host)
                || AccessibilityRenderProbe.containsText("行程進行中時套用", in: hosted.host)
                || AccessibilityRenderProbe.visibleButton(
                    forIdentifier: "trigger-settings-allow-calendar", in: hosted.host
                ) != nil
            {
                return
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("T6 沒選場景時看不到行事曆開關與權限按鈕，也不請求")
    func hiddenCalendarControlsUntilSceneSelected() async {
        let hosted = makeHosted(access: .notDetermined, sceneName: "", scenes: ["行程"])
        defer {
            hosted.window.close()
            hosted.state.instance.defaults.removePersistentDomain(forName: hosted.suite)
        }
        await waitForLayout(hosted)
        #expect(
            AccessibilityRenderProbe.containsIdentifier("trigger-settings-scene", in: hosted.host)
                || AccessibilityRenderProbe.containsText("行程進行中時套用", in: hosted.host)
        )
        #expect(!AccessibilityRenderProbe.containsIdentifier(
            "trigger-settings-allow-calendar", in: hosted.host
        ))
        #expect(!AccessibilityRenderProbe.containsIdentifier("trigger-calendar-work", in: hosted.host))
        #expect(!AccessibilityRenderProbe.containsText("允許讀取行事曆", in: hosted.host))
        #expect(hosted.fake.requestAccessCallCount == 0)
    }

    @Test("T7 已授權時每個行事曆都有開關；沒選任何行事曆時看得到提示")
    func authorizedCalendarsShowTogglesAndNeedSelectionHint() async {
        let hosted = makeHosted(
            access: .authorized, sceneName: "行程", scenes: ["行程"], selectedCalendars: []
        )
        defer {
            hosted.window.close()
            hosted.state.instance.defaults.removePersistentDomain(forName: hosted.suite)
        }
        await waitForLayout(hosted)
        #expect(AccessibilityRenderProbe.containsIdentifier("trigger-calendar-work", in: hosted.host))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "trigger-calendar-personal", in: hosted.host
        ))
        #expect(
            AccessibilityRenderProbe.containsIdentifier("trigger-settings-need-calendar", in: hosted.host)
                || AccessibilityRenderProbe.containsText("至少選一個行事曆才會觸發", in: hosted.host)
        )
    }

    @Test("T8 權限尚未詢問：畫出來不請求；按下後請求一次，清單出現，保留規則立刻觸發")
    func accessButtonRequestsOnceAndAppliesRetainedRule() async {
        let hosted = makeHosted(
            access: .notDetermined,
            sceneName: "行程",
            scenes: ["行程"],
            selectedCalendars: ["work"],
            authorizeOnRequest: true
        )
        defer {
            hosted.window.close()
            hosted.state.instance.defaults.removePersistentDomain(forName: hosted.suite)
        }
        await waitForLayout(hosted)
        #expect(hosted.fake.requestAccessCallCount == 0)
        #expect(!hosted.state.focus.isRunning)

        let button = AccessibilityRenderProbe.visibleButton(
            forIdentifier: "trigger-settings-allow-calendar", in: hosted.host
        )
        #expect(button != nil)
        button?.performClick(nil)
        let pressed = button != nil
        #expect(pressed)

        await waitUntil { hosted.fake.requestAccessCallCount == 1 }
        await waitUntil {
            hosted.host.layoutSubtreeIfNeeded()
            return AccessibilityRenderProbe.containsIdentifier("trigger-calendar-work", in: hosted.host)
        }
        await waitUntil { hosted.state.focus.isRunning }

        #expect(hosted.fake.requestAccessCallCount == 1)
        #expect(AccessibilityRenderProbe.containsIdentifier("trigger-calendar-work", in: hosted.host))
        #expect(hosted.state.focus.session?.sceneName == "行程")
        #expect(hosted.state.focus.session?.origin == .calendar)
    }

    @Test("T9 權限被拒顯示提示；沒有前綴相符的場景顯示重選；前綴相符時提示實際會套用的場景")
    func deniedAndMissingSceneCaptionsUseRuntimeLookup() async {
        let denied = makeHosted(access: .denied, sceneName: "行程", scenes: ["行程"])
        defer {
            denied.window.close()
            denied.state.instance.defaults.removePersistentDomain(forName: denied.suite)
        }
        await waitForLayout(denied)
        #expect(
            AccessibilityRenderProbe.containsIdentifier(
                "trigger-settings-calendar-denied", in: denied.host
            ) || AccessibilityRenderProbe.containsText("系統拒絕行事曆權限", in: denied.host)
        )

        let missing = makeHosted(
            access: .authorized, sceneName: "不存在的場景", scenes: ["行程"]
        )
        defer {
            missing.window.close()
            missing.state.instance.defaults.removePersistentDomain(forName: missing.suite)
        }
        await waitForLayout(missing)
        #expect(
            AccessibilityRenderProbe.containsIdentifier(
                "trigger-settings-missing-scene", in: missing.host
            ) || AccessibilityRenderProbe.containsText("找不到這個場景", in: missing.host)
        )
        #expect(!AccessibilityRenderProbe.containsText("工作模式", in: missing.host))

        let prefix = makeHosted(
            access: .authorized, sceneName: "工作", scenes: ["工作模式"]
        )
        defer {
            prefix.window.close()
            prefix.state.instance.defaults.removePersistentDomain(forName: prefix.suite)
        }
        await waitForLayout(prefix)
        #expect(prefix.state.sceneStore.scene(named: "工作")?.name == "工作模式")
        #expect(
            AccessibilityRenderProbe.containsIdentifier(
                "trigger-settings-prefix-scene", in: prefix.host
            ) || AccessibilityRenderProbe.containsText("目前實際會套用「工作模式」", in: prefix.host)
        )
        #expect(!AccessibilityRenderProbe.containsIdentifier(
            "trigger-settings-missing-scene", in: prefix.host
        ))
    }
}
