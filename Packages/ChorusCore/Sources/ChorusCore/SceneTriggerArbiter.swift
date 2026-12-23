import Foundation

/// 自動場景的訊號來源。宣告順序就是優先序：Focus Filter 高於行事曆。
public enum SceneTriggerOrigin: String, Codable, Sendable, CaseIterable {
    case focusFilter
    case calendar
}

/// 某一來源目前回報的一筆訊號。
public struct SceneTriggerSignal: Equatable, Sendable {
    /// 同一來源用來判斷「還是不是同一個訊號」的鍵。
    ///
    /// 同一 id 的場景名稱或結束時間改變，不會重新套用。下游的 id
    /// 應包含會變的場景名稱，否則使用者切換專注模式後舊場景會留著。
    public var id: String
    public var sceneName: String
    /// `nil` 代表沒有明確結束時間，時長改用 `SceneTriggerArbiter.openEndedLimit`。
    public var endsAt: Date?

    public init(id: String, sceneName: String, endsAt: Date? = nil) {
        self.id = id
        self.sceneName = sceneName
        self.endsAt = endsAt
    }
}

/// 待消失清單的鍵：來源加上該來源自己的訊號 id。
public struct SceneTriggerSuppression: Hashable, Sendable {
    public var origin: SceneTriggerOrigin
    public var id: String

    public init(origin: SceneTriggerOrigin, id: String) {
        self.origin = origin
        self.id = id
    }
}

/// 仲裁結果。同時只有一個 session。
public enum SceneTriggerDecision: Equatable, Sendable {
    case keep
    case end
    case start(origin: SceneTriggerOrigin, signal: SceneTriggerSignal, duration: TimeInterval)
}

/// 純函式仲裁：手動＞Focus Filter＞行事曆。時間由呼叫端傳入。
public enum SceneTriggerArbiter {
    /// 沒有明確結束時間的觸發上限（設計值）。有 `endsAt` 的訊號用剩餘時間，不封頂。
    public static let openEndedLimit: TimeInterval = 8 * 3_600

    /// `reported` 缺某個來源代表該來源尚未回報；空陣列代表已回報且目前沒有訊號。
    public static func decide(
        running: FocusSession?,
        reported: [SceneTriggerOrigin: [SceneTriggerSignal]],
        suppressed: Set<SceneTriggerSuppression>,
        now: Date
    ) -> SceneTriggerDecision {
        // 1. 手動（含 origin 解成 nil）進行中：自動觸發不蓋掉。
        if let running, running.origin == nil {
            return .keep
        }

        for origin in SceneTriggerOrigin.allCases {
            if let running, running.origin == origin {
                // 3. 這個來源還沒回報：等它，避免重啟後誤結束。
                guard let signals = reported[origin] else {
                    return .keep
                }
                // 2. 目前這個訊號還在且仍可用：不動。同一 id 改名或改結束時間也不重套。
                if let triggerID = running.triggerID,
                   signals.contains(where: {
                       $0.id == triggerID && isUsable($0, origin: origin, suppressed: suppressed, now: now)
                   }) {
                    return .keep
                }
            }

            // 4. 這個來源有可用訊號：開始。同一來源多個時取第一個可用的。
            if let signals = reported[origin],
               let signal = signals.first(where: {
                   isUsable($0, origin: origin, suppressed: suppressed, now: now)
               }) {
                return .start(
                    origin: origin,
                    signal: signal,
                    duration: duration(for: signal, now: now)
                )
            }
        }

        // 5. 都沒有：有自動 session 就結束。
        if running?.origin != nil {
            return .end
        }
        return .keep
    }

    private static func isUsable(
        _ signal: SceneTriggerSignal,
        origin: SceneTriggerOrigin,
        suppressed: Set<SceneTriggerSuppression>,
        now: Date
    ) -> Bool {
        if suppressed.contains(SceneTriggerSuppression(origin: origin, id: signal.id)) {
            return false
        }
        if let endsAt = signal.endsAt, endsAt <= now {
            return false
        }
        return duration(for: signal, now: now) > 0
    }

    private static func duration(for signal: SceneTriggerSignal, now: Date) -> TimeInterval {
        if let endsAt = signal.endsAt {
            return endsAt.timeIntervalSince(now)
        }
        return openEndedLimit
    }
}
