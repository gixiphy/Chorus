import AppKit
import ChorusCore
import SwiftUI

/// 設定頁「一般」分頁的行事曆觸發區塊。規則、存檔與查詢都走既有的
/// `SceneTriggerController`，這裡只提供選定場景、行事曆與關鍵字。
struct TriggerSettingsSection: View {
    let triggers: SceneTriggerController
    @Environment(AppState.self) private var appState
    @State private var access: MenuBarCalendarAccess = .notDetermined
    @State private var sources: [MenuBarCalendarSource] = []
    @State private var keywordDraft = ""
    @State private var keywordLoaded = false

    private var eventsStore: any MenuBarCalendarEventsProviding {
        appState.menuBarClockStatusItem.eventsStore
    }

    /// 只依賴 `triggers`，測試可直接讀寫，不必操作系統選單。
    var sceneSelection: Binding<String> {
        Binding(
            get: { triggers.calendarRule.sceneName },
            set: { name in
                var rule = triggers.calendarRule
                rule.sceneName = name
                triggers.setCalendarRule(rule)
            }
        )
    }

    func calendarSelection(_ id: String) -> Binding<Bool> {
        Binding(
            get: { triggers.calendarRule.calendarIDs.contains(id) },
            set: { included in
                var rule = triggers.calendarRule
                if included {
                    rule.calendarIDs.insert(id)
                } else {
                    rule.calendarIDs.remove(id)
                }
                triggers.setCalendarRule(rule)
            }
        )
    }

    /// 去頭尾空白後寫入；沒變就不寫、不重查。
    func commitKeyword(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != triggers.calendarRule.titleKeyword else { return }
        var rule = triggers.calendarRule
        rule.titleKeyword = trimmed
        triggers.setCalendarRule(rule)
    }

    var body: some View {
        Section("自動場景") {
            HStack {
                TriggerCaptionAnchor(identifier: "trigger-settings-scene", label: String(localized: "行程進行中時套用"))
                    .frame(width: 1, height: 1)
                    .opacity(0)
                Picker("行程進行中時套用", selection: sceneSelection) {
                    Text("不觸發").tag("")
                    ForEach(appState.sceneStore.scenes) { scene in
                        Text(scene.name).tag(scene.name)
                    }
                    if showsStoredSceneOption {
                        Text(triggers.calendarRule.sceneName).tag(triggers.calendarRule.sceneName)
                    }
                }
            }

            Text("選定的行事曆有行程進行時套用，行程結束時還原。全天行程不觸發。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !triggers.calendarRule.sceneName.isEmpty {
                sceneLookupCaption
                calendarAccessControls
            }
        }
        .onAppear { reloadFromStore(refreshIfAuthorized: false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // 從系統設定授權回來後重載權限與清單；不覆蓋尚未套用的關鍵字草稿。
            // 已授權時順便重查，避免等到下一個整分才觸發。
            reloadFromStore(refreshIfAuthorized: true)
        }
    }

    /// 規則裡的名稱不在清單時多放一個同名選項，避免選單空白。
    private var showsStoredSceneOption: Bool {
        let stored = triggers.calendarRule.sceneName
        guard !stored.isEmpty else { return false }
        return !appState.sceneStore.scenes.contains { $0.name == stored }
    }

    /// 與執行時同一套 `scene(named:)`。查不到、或查到的名稱與規則不同，都請使用者重選。
    @ViewBuilder
    private var sceneLookupCaption: some View {
        let stored = triggers.calendarRule.sceneName
        if let found = appState.sceneStore.scene(named: stored) {
            // 正規化後名稱相同就算同一個場景；只有前綴退回才提示實際會套用的名稱。
            if !found.matches(name: stored) {
                caption(
                    String(localized: "目前實際會套用「\(found.name)」，請重新選擇。"),
                    identifier: "trigger-settings-prefix-scene"
                )
            }
        } else {
            caption(String(localized: "找不到這個場景，請重新選擇。"), identifier: "trigger-settings-missing-scene")
        }
    }

    @ViewBuilder
    private var calendarAccessControls: some View {
        switch access {
        case .notDetermined:
            TriggerAllowCalendarButton {
                Task { await requestCalendarAccess() }
            }
        case .denied, .restricted:
            caption(
                String(localized: "系統拒絕行事曆權限。請到「系統設定 › 隱私權與安全性 › 行事曆」允許 Chorus 後再開一次。"),
                identifier: "trigger-settings-calendar-denied"
            )
        case .authorized:
            authorizedCalendarControls
        }
    }

    @ViewBuilder
    private var authorizedCalendarControls: some View {
        ForEach(sources) { source in
            TriggerCalendarToggle(
                title: source.title,
                identifier: "trigger-calendar-\(source.identifier)",
                isOn: calendarSelection(source.identifier)
            )
        }
        if triggers.calendarRule.calendarIDs.isDisjoint(with: Set(sources.map(\.identifier))) {
            caption(String(localized: "至少選一個行事曆才會觸發。"), identifier: "trigger-settings-need-calendar")
        }
        HStack {
            TextField("標題關鍵字", text: $keywordDraft, prompt: Text("不限標題"))
                .accessibilityIdentifier("trigger-settings-keyword")
                .onSubmit { commitKeywordDraft() }
            TriggerApplyKeywordButton(enabled: keywordDraftChanged) {
                commitKeywordDraft()
            }
        }
        Text("空白代表不限標題。按 Return 或「套用」才寫入。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func caption(_ text: String, identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            TriggerCaptionAnchor(identifier: identifier, label: text)
                .frame(width: 1, height: 1)
                .opacity(0)
            Text(text)
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var keywordDraftChanged: Bool {
        keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            != triggers.calendarRule.titleKeyword
    }

    private func commitKeywordDraft() {
        commitKeyword(keywordDraft)
        keywordDraft = triggers.calendarRule.titleKeyword
    }

    private func reloadFromStore(refreshIfAuthorized: Bool) {
        access = eventsStore.accessStatus()
        sources = eventsStore.availableCalendars()
        if !keywordLoaded {
            keywordDraft = triggers.calendarRule.titleKeyword
            keywordLoaded = true
        }
        if refreshIfAuthorized, access == .authorized {
            triggers.refreshCalendar()
        }
    }

    private func requestCalendarAccess() async {
        access = await eventsStore.requestAccessIfNeeded()
        sources = eventsStore.availableCalendars()
        // 保留的規則立刻生效，不必等到下一個整分。
        triggers.refreshCalendar()
    }
}

private struct TriggerCaptionAnchor: NSViewRepresentable {
    var identifier: String
    var label: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: label)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(label)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.stringValue = label
        nsView.setAccessibilityIdentifier(identifier)
        nsView.setAccessibilityLabel(label)
    }
}

/// Formal AppKit checkbox — SwiftUI Toggle identifiers are unreliable in Form tests.
private struct TriggerCalendarToggle: NSViewRepresentable {
    var title: String
    var identifier: String
    var isOn: Binding<Bool>

    func makeCoordinator() -> Coordinator { Coordinator(isOn: isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: title,
            target: context.coordinator,
            action: #selector(Coordinator.toggled(_:))
        )
        button.state = isOn.wrappedValue ? .on : .off
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = isOn
        nsView.title = title
        let desired: NSControl.StateValue = isOn.wrappedValue ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        nsView.setAccessibilityIdentifier(identifier)
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func toggled(_ sender: NSButton) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

private struct TriggerAllowCalendarButton: NSViewRepresentable {
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: String(localized: "允許讀取行事曆…"),
            target: context.coordinator,
            action: #selector(Coordinator.pressed(_:))
        )
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("trigger-settings-allow-calendar")
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
        nsView.setAccessibilityIdentifier("trigger-settings-allow-calendar")
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }

        @objc func pressed(_ sender: NSButton) {
            action()
        }
    }
}

private struct TriggerApplyKeywordButton: NSViewRepresentable {
    var enabled: Bool
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: String(localized: "套用"),
            target: context.coordinator,
            action: #selector(Coordinator.pressed(_:))
        )
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("trigger-settings-apply-keyword")
        button.isEnabled = enabled
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
        nsView.isEnabled = enabled
        nsView.setAccessibilityIdentifier("trigger-settings-apply-keyword")
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }

        @objc func pressed(_ sender: NSButton) {
            action()
        }
    }
}

#Preview {
    let state = AppState()
    Form {
        if let triggers = AppStateRegistry.sceneTriggers {
            TriggerSettingsSection(triggers: triggers)
        }
    }
    .environment(state)
    .formStyle(.grouped)
}
