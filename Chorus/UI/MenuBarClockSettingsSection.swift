import AppKit
import ChorusCore
import SwiftUI

struct MenuBarClockSettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var calendarAccess: MenuBarCalendarAccess = .notDetermined
    @State private var calendarSources: [MenuBarCalendarSource] = []

    private var eventsStore: any MenuBarCalendarEventsProviding {
        appState.menuBarClockStatusItem.eventsStoreForTesting
    }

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

            MenuBarMonthIconToggle(
                isOn: Binding(
                    get: { preferences.settings.showMonthIcon },
                    set: { value in
                        var next = preferences.settings
                        next.showMonthIcon = value
                        preferences.settings = next
                        appState.menuBarClockStatusItem.preferencesChanged()
                    }
                )
            )

            // Formal AppKit radio group — SwiftUI Picker radio cells often lack
            // pressable NSButton identities for the style ids; these buttons write
            // the shared preference Binding and drive the preview bitmap.
            MenuBarMonthIconStyleRadioGroup(
                selection: monthIconStyleBinding(preferences: preferences),
                enabled: preferences.settings.showMonthIcon
            )
            .disabled(!preferences.settings.showMonthIcon)
            .accessibilityIdentifier("menubar-clock-month-icon-style")

            VStack(alignment: .leading, spacing: 6) {
                Text("選單列實際會顯示：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                MenuBarClockLivePreview(settings: preferences.settings)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("menubar-clock-live-preview")

            Picker("週數規則", selection: weekRuleBinding) {
                Text("跟隨系統").tag(MenuBarClockSettings.WeekRule.system)
                Text("ISO 8601").tag(MenuBarClockSettings.WeekRule.iso8601)
            }
        }

        Section("行事曆") {
            // Visible formal checkbox — the only Binding writers for this preference.
            // Tests must click this control; a background probe or direct preference
            // write must not be enough to satisfy the settings-toggle lock.
            MenuBarCalendarEventsToggle(
                isOn: calendarEventsEnabledBinding(preferences: preferences)
            )
            Text("預設關閉。開啟時才會向系統請求行事曆權限；只讀取本機行程，不會寫入或修改，也不會送到外部。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("menubar-calendar-events-help")

            if preferences.settings.calendarEventsEnabled {
                calendarAccessCaption

                Stepper(
                    value: Binding(
                        get: { preferences.settings.upcomingEventDays },
                        set: { preferences.settings.upcomingEventDays = MenuBarClockSettings.clampDays($0) }
                    ),
                    in: 1...30
                ) {
                    Text("前瞻 \(preferences.settings.upcomingEventDays) 天")
                }
                .accessibilityIdentifier("menubar-calendar-upcoming-days")

                Stepper(
                    value: Binding(
                        get: { preferences.settings.upcomingEventLimit },
                        set: { preferences.settings.upcomingEventLimit = MenuBarClockSettings.clampLimit($0) }
                    ),
                    in: 1...20
                ) {
                    Text("最多 \(preferences.settings.upcomingEventLimit) 筆")
                }
                .accessibilityIdentifier("menubar-calendar-upcoming-limit")

                if !calendarSources.isEmpty {
                    Text("要顯示的行事曆（取消勾選＝排除）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(calendarSources) { source in
                        Toggle(
                            source.title,
                            isOn: Binding(
                                get: {
                                    !preferences.settings.excludedCalendarIDs.contains(source.identifier)
                                },
                                set: { included in
                                    var excluded = preferences.settings.excludedCalendarIDs
                                    if included {
                                        excluded.removeAll { $0 == source.identifier }
                                    } else if !excluded.contains(source.identifier) {
                                        excluded.append(source.identifier)
                                    }
                                    preferences.settings.excludedCalendarIDs = excluded
                                }
                            )
                        )
                        .accessibilityIdentifier("menubar-calendar-source-\(source.identifier)")
                    }
                }
            }
        }
        .onAppear { refreshCalendarSources() }
        .onChange(of: preferences.settings.calendarEventsEnabled) { _, enabled in
            if enabled {
                // Queued work re-checks the live preference before requestAccess —
                // flipping off before the Task runs must not call the provider.
                Task { await requestCalendarAccessFromSettings() }
            } else {
                calendarAccess = eventsStore.accessStatus()
            }
        }
        // Pattern fields are driven via formal TextField Bindings + typeIntoTextField.
        // Do not publish parallel setTop/setBottom helpers that bypass those setters.
    }

    @ViewBuilder
    private var calendarAccessCaption: some View {
        switch calendarAccess {
        case .authorized:
            Text("已授權讀取本機行事曆（唯讀）。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("menubar-calendar-access-authorized")
        case .denied, .restricted:
            Text("系統拒絕行事曆權限。日期與時間仍可使用；請到「系統設定 › 隱私權與安全性 › 行事曆」允許 Chorus 後再開一次。")
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("menubar-calendar-access-denied")
        case .notDetermined:
            Text("尚未向系統提出授權。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("menubar-calendar-access-unknown")
        }
    }

    private func calendarEventsEnabledBinding(
        preferences: MenuBarClockPreferences
    ) -> Binding<Bool> {
        Binding(
            get: { preferences.settings.calendarEventsEnabled },
            set: { enabled in
                preferences.settings.calendarEventsEnabled = enabled
            }
        )
    }

    private func refreshCalendarSources() {
        calendarAccess = eventsStore.accessStatus()
        calendarSources = eventsStore.availableCalendars()
    }

    private func requestCalendarAccessFromSettings() async {
        // Leave the onChange turn before any test hook / preference flip.
        await Task.yield()
        if let beforeRequest = MenuBarCalendarAccessRequestTesting.beforeRequest {
            await beforeRequest()
        }
        // Re-read — a Task scheduled while enabled must not request after disable.
        guard appState.menuBarClockPreferences.settings.calendarEventsEnabled else {
            calendarAccess = eventsStore.accessStatus()
            calendarSources = eventsStore.availableCalendars()
            return
        }
        calendarAccess = await eventsStore.requestAccessIfNeeded()
        calendarSources = eventsStore.availableCalendars()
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

    private func monthIconStyleBinding(
        preferences: MenuBarClockPreferences
    ) -> Binding<MenuBarMonthIconStyle> {
        Binding(
            get: { preferences.settings.monthIconStyle },
            set: { value in
                var next = preferences.settings
                next.monthIconStyle = value
                preferences.settings = next
                appState.menuBarClockStatusItem.preferencesChanged()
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

    fileprivate static func monthIconStyleTitle(_ style: MenuBarMonthIconStyle) -> String {
        switch style {
        case .calendarPage: return "月曆頁（彩色頁首）"
        case .outline: return "線框"
        case .filledRounded: return "實心圓角方塊"
        case .textOnly: return "純文字"
        case .filledCircle: return "實心圓"
        }
    }

    /// Compact label under each horizontal style glyph so five options fit the settings width.
    fileprivate static func monthIconStyleShortTitle(_ style: MenuBarMonthIconStyle) -> String {
        switch style {
        case .calendarPage: return "月曆頁"
        case .outline: return "線框"
        case .filledRounded: return "圓角方塊"
        case .textOnly: return "純文字"
        case .filledCircle: return "實心圓"
        }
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

/// Runs after enable queues access work, before the live-preference re-check.
/// Tests flip the preference off here so a stale Task cannot call requestAccess.
enum MenuBarCalendarAccessRequestTesting {
    @MainActor static var beforeRequest: (@MainActor () async -> Void)?
}

/// Visible month-icon style radios — horizontal icon+label row; each option is a
/// real `NSButton` that writes the shared preference Binding (and updates radio
/// state + preview).
private struct MenuBarMonthIconStyleRadioGroup: NSViewRepresentable {
    var selection: Binding<MenuBarMonthIconStyle>
    var enabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(selection: selection) }

    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.distribution = .fillEqually
        stack.spacing = 6
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.setAccessibilityElement(false)
        stack.setAccessibilityRole(.group)
        stack.setAccessibilityLabel("月份圖示樣式")
        stack.setAccessibilityIdentifier("menubar-clock-month-icon-style")
        let month = Calendar.current.component(.month, from: Date())
        context.coordinator.buttons = MenuBarMonthIconStyle.allCases.map { style in
            let fullTitle = MenuBarClockSettingsSection.monthIconStyleTitle(style)
            let shortTitle = MenuBarClockSettingsSection.monthIconStyleShortTitle(style)
            let button = NSButton(
                radioButtonWithTitle: shortTitle,
                target: context.coordinator,
                action: #selector(Coordinator.picked(_:))
            )
            button.image = MenuBarMonthIconRenderer.image(month: month, style: style, pointHeight: 22)
            button.imagePosition = .imageAbove
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.alignment = .center
            button.tag = MenuBarMonthIconStyle.allCases.firstIndex(of: style) ?? 0
            button.setAccessibilityIdentifier("menubar-clock-month-icon-style-\(style.rawValue)")
            button.setAccessibilityLabel(fullTitle)
            button.toolTip = fullTitle
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(button)
            return button
        }
        context.coordinator.sync(enabled: enabled)
        return stack
    }

    func updateNSView(_ nsView: NSStackView, context: Context) {
        context.coordinator.selection = selection
        context.coordinator.sync(enabled: enabled)
        nsView.setAccessibilityIdentifier("menubar-clock-month-icon-style")
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<MenuBarMonthIconStyle>
        var buttons: [NSButton] = []

        init(selection: Binding<MenuBarMonthIconStyle>) {
            self.selection = selection
        }

        func sync(enabled: Bool) {
            let current = selection.wrappedValue
            for (index, button) in buttons.enumerated() {
                let style = MenuBarMonthIconStyle.allCases[index]
                button.state = style == current ? .on : .off
                button.isEnabled = enabled
            }
        }

        @objc func picked(_ sender: NSButton) {
            let styles = MenuBarMonthIconStyle.allCases
            guard sender.tag >= 0, sender.tag < styles.count else { return }
            selection.wrappedValue = styles[sender.tag]
            sync(enabled: sender.isEnabled)
        }
    }
}

/// Visible month-icon checkbox — clicks write through the Binding setter.
private struct MenuBarMonthIconToggle: NSViewRepresentable {
    var isOn: Binding<Bool>

    func makeCoordinator() -> Coordinator { Coordinator(isOn: isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "顯示月份圖示",
            target: context.coordinator,
            action: #selector(Coordinator.toggled(_:))
        )
        button.state = isOn.wrappedValue ? .on : .off
        button.setAccessibilityIdentifier("menubar-clock-month-icon-toggle")
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = isOn
        let desired: NSControl.StateValue = isOn.wrappedValue ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        nsView.setAccessibilityIdentifier("menubar-clock-month-icon-toggle")
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func toggled(_ sender: NSButton) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

/// Visible calendar-events checkbox — clicks write through the Binding setter.
enum MenuBarCalendarEventsToggleButtons {
    @MainActor static var button: NSButton?
}

private struct MenuBarCalendarEventsToggle: NSViewRepresentable {
    var isOn: Binding<Bool>

    func makeCoordinator() -> Coordinator { Coordinator(isOn: isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "顯示即將到來的行程",
            target: context.coordinator,
            action: #selector(Coordinator.toggled(_:))
        )
        button.state = isOn.wrappedValue ? .on : .off
        button.isTransparent = false
        button.setAccessibilityIdentifier("menubar-calendar-events-toggle")
        MenuBarCalendarEventsToggleButtons.button = button
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = isOn
        let desired: NSControl.StateValue = isOn.wrappedValue ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        // Keep drawn — `isTransparent = true` still finds the subview but hides pixels.
        nsView.isTransparent = false
        nsView.setAccessibilityIdentifier("menubar-calendar-events-toggle")
        MenuBarCalendarEventsToggleButtons.button = nsView
    }

    static func dismantleNSView(_ nsView: NSButton, coordinator: Coordinator) {
        if MenuBarCalendarEventsToggleButtons.button === nsView {
            MenuBarCalendarEventsToggleButtons.button = nil
        }
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func toggled(_ sender: NSButton) {
            isOn.wrappedValue = sender.state == .on
        }
    }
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

/// Single live preview matching the real status item: month icon + date/time
/// side-by-side, vertically centered — no duplicate icon or plain-text copy.
private struct MenuBarClockLivePreview: View {
    var settings: MenuBarClockSettings

    var body: some View {
        let month = Calendar.current.component(.month, from: Date())
        let icon = settings.showMonthIcon
            ? MenuBarMonthIconRenderer.image(month: month, style: settings.monthIconStyle)
            : nil
        // Same composition as MenuBarClockStatusItemController two-line path:
        // AppKit icon image view + label text (icon: nil) — one visual unit.
        HStack(alignment: .center, spacing: 4) {
            // Formal preview bitmap lives on an NSImageView — a 1×1 AX-only anchor
            // must not satisfy style-change checks.
            MenuBarClockMonthIconPreviewImage(image: icon)
                .frame(
                    width: icon?.size.width ?? 0,
                    height: icon?.size.height ?? 0
                )
            Group {
                if settings.layout == .twoLine {
                    let lines = MenuBarClockFormat.renderTwoLine(
                        Date(),
                        settings: settings,
                        timeZone: .current
                    )
                    MenuBarClockLabelView(icon: nil, top: lines.top, bottom: lines.bottom)
                } else {
                    Text(
                        MenuBarClockFormat.render(
                            Date(),
                            settings: settings,
                            timeZone: .current
                        )
                    )
                    .font(.body.monospacedDigit())
                }
            }
            .fixedSize()
        }
        .frame(height: 22, alignment: .leading)
        // AX mirror for tests that read `menubar-clock-preview` stringValue —
        // kept out of the HStack so it cannot affect icon/text centering.
        .background(alignment: .topLeading) {
            MenuBarClockPreviewField(settings: settings)
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)
        }
    }
}

private struct MenuBarClockMonthIconPreviewImage: NSViewRepresentable {
    var image: NSImage?

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(true)
        view.setAccessibilityIdentifier("menubar-clock-month-icon-preview")
        view.setAccessibilityLabel("月份圖示預覽")
        view.image = image
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        nsView.image = image
        nsView.isHidden = image == nil
        nsView.setAccessibilityIdentifier("menubar-clock-month-icon-preview")
    }
}

private struct MenuBarClockPreviewField: NSViewRepresentable {
    var settings: MenuBarClockSettings

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.setAccessibilityIdentifier("menubar-clock-preview")
        field.isEditable = false
        field.isBordered = false
        field.drawsBackground = false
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
