import ChorusCore
import Foundation

/// 場景觸發仲裁骨架。各來源只呼叫 `report(_:from:)`，開始與結束走既有的限時場景路徑。
///
/// G01 不接任何訊號來源，出貨行為不變。F01、F02 之後再回報。
@MainActor
final class SceneTriggerController {
    private unowned let focus: FocusSessionController
    /// 各來源最近一次回報。缺鍵代表尚未回報，空陣列代表已回報且目前沒有訊號。
    private var reported: [SceneTriggerOrigin: [SceneTriggerSignal]] = [:]
    /// shortcut: 待消失清單只放記憶體。重開 Chorus 後，手動結束過的訊號可能再觸發。
    /// 要不要持久化由 F01 開工前決定；本卡不改 SettingsStore。
    private var suppressed: Set<SceneTriggerSuppression> = []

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
}
