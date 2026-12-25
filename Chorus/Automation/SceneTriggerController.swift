import ChorusCore
import EventKit
import Foundation
import Observation

/// 場景觸發仲裁。各來源只呼叫 `report(_:from:)`，開始與結束走既有的限時場景路徑。
///
/// 行事曆來源由本卡接上。Focus Filter 沒有來源，不代它回報。
@MainActor
@Observable
final class SceneTriggerController {
    @ObservationIgnored private unowned let focus: FocusSessionController
    /// 各來源最近一次回報。缺鍵代表尚未回報，空陣列代表已回報且目前沒有訊號。
    @ObservationIgnored private var reported: [SceneTriggerOrigin: [SceneTriggerSignal]] = [:]
    /// shortcut: 待消失清單只放記憶體。重開 Chorus 後，手動結束過的訊號可能再觸發。
    /// 本卡不持久化待消失清單，也不改 SettingsStore。
    @ObservationIgnored private var suppressed: Set<SceneTriggerSuppression> = []

    /// F03 可觀察的行事曆規則。其餘欄位不進觀察。
    private(set) var calendarRule = CalendarTriggerRule()

    @ObservationIgnored private var calendarStore: (any MenuBarCalendarEventsProviding)?
    @ObservationIgnored private var calendarDefaults: UserDefaults?
    @ObservationIgnored private var calendarObserver: NSObjectProtocol?
    @ObservationIgnored private var calendarRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var calendarStartTask: Task<Void, Never>?

    init(focus: FocusSessionController) {
        self.focus = focus
        focus.onEnded = { [weak self] session, reason in
            self?.handleEnded(session, reason: reason)
        }
        focus.onResumed = { [weak self] in
            self?.arbitrate()
        }
    }

    /// 唯一入口。傳入該來源「目前全部」的訊號；空陣列代表都沒了。
    /// 先把這個來源已消失的 id 移出待消失清單，再仲裁。
    func report(_ signals: [SceneTriggerSignal], from origin: SceneTriggerOrigin) {
        reported[origin] = signals
        let liveIDs = Set(signals.map(\.id))
        suppressed = Set(suppressed.filter { item in
            item.origin != origin || liveIDs.contains(item.id)
        })
        arbitrate()
    }

    /// 載入規則；延後 `delay` 再註冊 `.EKEventStoreChanged` 並呼叫 `refreshCalendar()`。
    func startCalendar(
        store: any MenuBarCalendarEventsProviding,
        defaults: UserDefaults,
        after delay: Duration = .seconds(2)
    ) {
        calendarStore = store
        calendarDefaults = defaults
        calendarRule = CalendarTriggerRule.load(from: defaults)
        calendarStartTask?.cancel()
        calendarRefreshTask?.cancel()
        calendarStartTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.installCalendarObserver()
            self.refreshCalendar()
        }
    }

    /// 給 F03：寫入、存檔、立即重查。
    func setCalendarRule(_ rule: CalendarTriggerRule) {
        calendarRule = rule
        if let calendarDefaults {
            rule.save(to: calendarDefaults)
        }
        refreshCalendar()
    }

    /// 規則未啟用就不查，仍回報空陣列。時間用 `focus.currentDate`，與仲裁同一份時鐘。
    func refreshCalendar() {
        let now = focus.currentDate
        guard calendarRule.isActive else {
            report([], from: .calendar)
            calendarRefreshTask?.cancel()
            calendarRefreshTask = nil
            return
        }
        let events = calendarStore?.ongoingEvents(
            now: now,
            calendarIDs: calendarRule.calendarIDs
        ) ?? []
        report(calendarRule.signals(from: events, now: now), from: .calendar)
        scheduleNextMinuteRefresh()
    }

    private func handleEnded(_ session: FocusSession, reason: FocusEndReason) {
        switch reason {
        case .manual:
            // D1：當下所有訊號都要先消失，不只是正在跑的那個。
            suppressAllReported()
            suppress(session)
        case .elapsed, .relaunch:
            // D3：到期的同一訊號也要先消失，否則上限等於沒有。
            suppress(session)
            arbitrate()
        case .replaced, .quit, .triggerEnded:
            break
        }
    }

    private func arbitrate() {
        if focus.hasPendingResume { return }

        while true {
            let decision = SceneTriggerArbiter.decide(
                running: focus.session,
                reported: reported,
                suppressed: suppressed,
                now: focus.currentDate
            )
            switch decision {
            case .keep:
                return
            case .end:
                focus.end(reason: .triggerEnded)
                return
            case let .start(origin, signal, duration):
                do {
                    try focus.start(
                        sceneName: signal.sceneName,
                        duration: duration,
                        trigger: (origin, signal.id)
                    )
                    return
                } catch {
                    ChorusLog.focus.notice(
                        "自動觸發無法開始「\(signal.sceneName)」：\(error)"
                    )
                    suppressed.insert(SceneTriggerSuppression(origin: origin, id: signal.id))
                }
            }
        }
    }

    private func suppressAllReported() {
        for (origin, signals) in reported {
            for signal in signals {
                suppressed.insert(SceneTriggerSuppression(origin: origin, id: signal.id))
            }
        }
    }

    private func suppress(_ session: FocusSession) {
        guard let origin = session.origin, let id = session.triggerID else { return }
        suppressed.insert(SceneTriggerSuppression(origin: origin, id: id))
    }

    private func installCalendarObserver() {
        guard calendarObserver == nil else { return }
        calendarObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCalendar()
            }
        }
    }

    /// 啟用時在下一個整分再查一次。未啟用就不排。
    private func scheduleNextMinuteRefresh() {
        calendarRefreshTask?.cancel()
        let now = focus.currentDate.timeIntervalSinceReferenceDate
        let remainder = now.truncatingRemainder(dividingBy: 60)
        let wait = remainder == 0 ? 60.0 : (60.0 - remainder)
        calendarRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.refreshCalendar()
        }
    }
}
