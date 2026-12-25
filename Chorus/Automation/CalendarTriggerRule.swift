import ChorusCore
import Foundation

/// 一條行事曆觸發規則：選定的行事曆、一個場景、一個選填標題關鍵字。
///
/// 沒選行事曆或沒選場景就是關閉。規則自己存 `instance.defaults`，不進
/// `SettingsStore`。
struct CalendarTriggerRule: Codable, Equatable, Sendable {
    var calendarIDs: Set<String> = []
    var sceneName = ""
    var titleKeyword = ""

    var isActive: Bool { !calendarIDs.isEmpty && !sceneName.isEmpty }

    static let defaultsKey = "chorus.trigger.calendarRule"

    /// 規則啟用、非全天、`start <= now < end`、行事曆在選定清單、標題符合關鍵字。
    func signals(from events: [MenuBarUpcomingEvent], now: Date) -> [SceneTriggerSignal] {
        guard isActive else { return [] }
        let matched = events.filter { event in
            guard !event.isAllDay else { return false }
            guard event.start <= now, now < event.end else { return false }
            guard calendarIDs.contains(event.calendarIdentifier) else { return false }
            if titleKeyword.isEmpty { return true }
            return event.title.localizedStandardContains(titleKeyword)
        }
        .sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id < rhs.id
        }
        return matched.map { event in
            SceneTriggerSignal(
                id: "\(event.id)|\(sceneName)",
                sceneName: sceneName,
                endsAt: event.end
            )
        }
    }

    /// 解不開就用預設值，等於不觸發。
    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: defaultsKey) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
