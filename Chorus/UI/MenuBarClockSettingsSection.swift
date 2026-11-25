import AppKit
import ChorusCore
import SwiftUI

struct MenuBarClockSettingsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var preferences = appState.menuBarClockPreferences
        Section("選單列日期與時間") {
            Toggle(
                "在選單列顯示日期與時間",
                isOn: enabledBinding(preferences: preferences)
            )
            .accessibilityIdentifier("menubar-clock-toggle")
            .task {
                // Same Binding factory as the Toggle — emptying that setter fails the test.
                MenuBarClockToggleTesting.set = { value in
                    enabledBinding(preferences: preferences).wrappedValue = value
                }
            }
            .onDisappear {
                MenuBarClockToggleTesting.set = nil
            }

            Picker(
                "樣式",
                selection: Binding(
                    get: { StyleChoice(settings: preferences.settings) },
                    set: { choice in
                        preferences.settings = choice.applying(to: preferences.settings)
                    }
                )
            ) {
                Text("標準（中文）").tag(StyleChoice.preset(.zhStandard))
                Text("完整（中文）").tag(StyleChoice.preset(.zhFull))
                Text("精簡（中文）").tag(StyleChoice.preset(.zhCompact))
                Text("ISO 8601").tag(StyleChoice.preset(.iso))
                Text("英文短格式").tag(StyleChoice.preset(.enShort))
                Text("僅時間（24 時）").tag(StyleChoice.preset(.timeOnly24))
                Text("自訂元件").tag(StyleChoice.components)
                Text("自訂格式").tag(StyleChoice.custom)
            }
            .accessibilityIdentifier("menubar-clock-style")

            if case .components = preferences.settings.style {
                Toggle("年", isOn: boolBinding(\.showYear))
                Toggle("月日", isOn: boolBinding(\.showDate))
                Toggle("星期", isOn: boolBinding(\.showWeekday))
                Toggle("秒", isOn: boolBinding(\.showSeconds))
                Toggle("24 小時制", isOn: boolBinding(\.use24Hour))
                Picker("語言", selection: languageBinding) {
                    Text("中文").tag(MenuBarClockSettings.Language.chinese)
                    Text("English").tag(MenuBarClockSettings.Language.english)
                    Text("跟隨系統").tag(MenuBarClockSettings.Language.system)
                }
            }

            Picker(
                "顯示",
                selection: Binding(
                    get: { preferences.settings.layout },
                    set: { value in
                        preferences.settings.layout = value
                    }
                )
            ) {
                Text("單層").tag(MenuBarClockSettings.Layout.singleLine)
                Text("雙層").tag(MenuBarClockSettings.Layout.twoLine)
            }
            .pickerStyle(.segmented)

            if preferences.settings.layout == .twoLine {
                if case .custom = preferences.settings.style {
                    LabeledContent("上排") {
                        MenuBarClockPatternField(
                            text: Binding(
                                get: { preferences.settings.topPattern },
                                set: { applyTopPattern($0, preferences: preferences) }
                            ),
                            identifier: "menubar-clock-top-pattern",
                            placeholder: "例：M月d日 EEE"
                        )
                        .frame(minWidth: 220)
                    }
                    LabeledContent("下排") {
                        MenuBarClockPatternField(
                            text: Binding(
                                get: { preferences.settings.bottomPattern },
                                set: { applyBottomPattern($0, preferences: preferences) }
                            ),
                            identifier: "menubar-clock-bottom-pattern",
                            placeholder: "例：HH:mm"
                        )
                        .frame(minWidth: 220)
                    }
                }
            } else if case .custom = preferences.settings.style {
                LabeledContent("ICU 格式") {
                    MenuBarClockPatternField(
                        text: Binding(
                            get: { preferences.settings.customPattern },
                            set: { applyCustomPattern($0, preferences: preferences) }
                        ),
                        identifier: "menubar-clock-pattern",
                        placeholder: "例：M月d日 EEE HH:mm"
                    )
                    .frame(minWidth: 220)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(
                                MenuBarClockFormat.customPatternProducesEmptyOutput(
                                    settings: preferences.settings
                                ) ? Color.orange : Color.clear,
                                lineWidth: 1.5
                            )
                    )
                }
                Text("速查：y 年、M 月、d 日、EEE 星期、HH 24 小時、h 12 小時、a 上午／下午、mm 分、ss 秒、'文字' 原樣輸出")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if MenuBarClockFormat.customPatternProducesEmptyOutput(settings: preferences.settings) {
                    Text(
                        "這個格式沒有產生任何文字，選單列暫時使用預設樣式（目前顯示：\(MenuBarClockFormat.render(Date(), settings: .default))）"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }

            Text("選單列實際會顯示：")
                .font(.caption)
                .foregroundStyle(.secondary)
            MenuBarClockPreviewField(settings: preferences.settings)
                .frame(maxWidth: .infinity, alignment: .leading)

            Picker("週數規則", selection: weekRuleBinding) {
                Text("跟隨系統").tag(MenuBarClockSettings.WeekRule.system)
                Text("ISO 8601").tag(MenuBarClockSettings.WeekRule.iso8601)
            }
        }
        // Pattern fields are driven via formal TextField Bindings + typeIntoTextField.
        // Do not publish parallel setTop/setBottom helpers that bypass those setters.
    }

    private func applyTopPattern(_ raw: String, preferences: MenuBarClockPreferences) {
        preferences.settings.topPattern = MenuBarClockFormat.sanitizeCustomPattern(raw)
    }

    private func applyBottomPattern(_ raw: String, preferences: MenuBarClockPreferences) {
        preferences.settings.bottomPattern = MenuBarClockFormat.sanitizeCustomPattern(raw)
    }

    private func applyCustomPattern(_ raw: String, preferences: MenuBarClockPreferences) {
        preferences.settings.customPattern = MenuBarClockFormat.sanitizeCustomPattern(raw)
    }

    private func enabledBinding(preferences: MenuBarClockPreferences) -> Binding<Bool> {
        Binding(
            get: { preferences.settings.enabled },
            set: { enabled in
                preferences.settings.enabled = enabled
            }
        )
    }

    private func boolBinding(
        _ keyPath: WritableKeyPath<MenuBarClockSettings, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { appState.menuBarClockPreferences.settings[keyPath: keyPath] },
            set: { value in
                var settings = appState.menuBarClockPreferences.settings
                settings[keyPath: keyPath] = value
                appState.menuBarClockPreferences.settings = settings
            }
        )
    }

    private var languageBinding: Binding<MenuBarClockSettings.Language> {
        Binding(
            get: { appState.menuBarClockPreferences.settings.language },
            set: { value in
                var settings = appState.menuBarClockPreferences.settings
                settings.language = value
                appState.menuBarClockPreferences.settings = settings
            }
        )
    }

    private var weekRuleBinding: Binding<MenuBarClockSettings.WeekRule> {
        Binding(
            get: { appState.menuBarClockPreferences.settings.weekRule },
            set: { value in
                var settings = appState.menuBarClockPreferences.settings
                settings.weekRule = value
                appState.menuBarClockPreferences.settings = settings
            }
        )
    }

    private enum StyleChoice: Hashable {
        case preset(MenuBarClockSettings.Preset)
        case components
        case custom

        init(settings: MenuBarClockSettings) {
            switch settings.style {
            case .preset(let preset): self = .preset(preset)
            case .components: self = .components
            case .custom: self = .custom
            }
        }

        func applying(to settings: MenuBarClockSettings) -> MenuBarClockSettings {
            var next = settings
            let previous = settings
            switch self {
            case .preset(let preset): next.style = .preset(preset)
            case .components: next.style = .components
            case .custom:
                next.style = .custom
                if next.customPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    next.customPattern = MenuBarClockFormat.pattern(for: previous).pattern
                }
            }
            return next
        }
    }
}

enum MenuBarClockToggleTesting {
    @MainActor static var set: ((Bool) -> Void)?
}

/// Editable pattern field — `typeIntoTextField` writes through the Binding setter.
private struct MenuBarClockPatternField: NSViewRepresentable {
    @Binding var text: String
    var identifier: String
    var placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderString = placeholder
        field.isEditable = true
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator
        field.setAccessibilityIdentifier(identifier)
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit(_:))
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.text = $text
        if nsView.stringValue != text, nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
        nsView.placeholderString = placeholder
        nsView.setAccessibilityIdentifier(identifier)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func commit(_ sender: NSTextField) {
            text.wrappedValue = sender.stringValue
        }
    }
}

private struct MenuBarClockPreviewField: NSViewRepresentable {
    var settings: MenuBarClockSettings

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.setAccessibilityIdentifier("menubar-clock-preview")
        field.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if settings.layout == .twoLine {
            let lines = MenuBarClockFormat.renderTwoLine(
                Date(),
                settings: settings,
                timeZone: .current
            )
            nsView.stringValue = "\(lines.top)\n\(lines.bottom)"
            nsView.maximumNumberOfLines = 2
        } else {
            nsView.stringValue = MenuBarClockFormat.render(
                Date(),
                settings: settings,
                timeZone: .current
            )
            nsView.maximumNumberOfLines = 1
        }
        nsView.setAccessibilityIdentifier("menubar-clock-preview")
    }
}
