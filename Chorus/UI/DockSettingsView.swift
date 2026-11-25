import AppKit
import ChorusCore
import SwiftUI

struct DockSettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var draftModifiers: DockShortcutModifiers = .controlOption
    @State private var keyTestMessage: String = ""
    /// Optional test bindings that drive the same controls the formal page hosts.
    private var testDraftModifiers: Binding<DockShortcutModifiers>?
    private var testStatusMessage: Binding<String>?

    init(
        draftModifiers: Binding<DockShortcutModifiers>? = nil,
        statusMessage: Binding<String>? = nil
    ) {
        testDraftModifiers = draftModifiers
        testStatusMessage = statusMessage
        _draftModifiers = State(initialValue: draftModifiers?.wrappedValue ?? .controlOption)
        _keyTestMessage = State(initialValue: statusMessage?.wrappedValue ?? "")
    }

    private var draftModifiersBinding: Binding<DockShortcutModifiers> {
        testDraftModifiers ?? $draftModifiers
    }

    private var statusMessageBinding: Binding<String> {
        testStatusMessage ?? $keyTestMessage
    }

    /// Formal §7 Binding: writes `statusItemEnabled`, applies Dock settings, then
    /// syncs `TouchBarStatusItemController`. Effect tests must drive this Binding.
    private func statusItemEnabledBinding(settings: SettingsStore) -> Binding<Bool> {
        Binding(
            get: { settings.dock.statusItemEnabled },
            set: { enabled in
                var dock = settings.dock
                dock.statusItemEnabled = enabled
                settings.dock = dock
                appState.dockCoordinator.applySettings(dock)
                appState.touchBarStatusItem.preferencesChanged()
            }
        )
    }

    /// Formal keyboard-fallback Toggle Binding — tests must drive this, not assign Store alone.
    private func shortcutsEnabledBinding(settings: SettingsStore) -> Binding<Bool> {
        Binding(
            get: { settings.dock.shortcutsEnabled },
            set: { enabled in
                var dock = settings.dock
                dock.shortcutsEnabled = enabled
                settings.dock = dock
                appState.dockCoordinator.applySettings(dock)
            }
        )
    }

    var body: some View {
        @Bindable var settings = appState.settings
        Form {
            Section("Touch Bar Dock") {
                Toggle("啟用 Touch Bar Dock", isOn: Binding(
                    get: { settings.dock.touchBarEnabled },
                    set: { enabled in
                        var dock = settings.dock
                        dock.touchBarEnabled = enabled
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                        appState.touchBarStatusItem.preferencesChanged()
                    }
                ))
                Text(appState.dockCoordinator.statusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("在選單列顯示 Dock 圖示", isOn: statusItemEnabledBinding(settings: settings))
                    .accessibilityIdentifier("dock-status-item-toggle")
                    .accessibilityValue(settings.dock.statusItemEnabled ? "on" : "off")
                    // Probe must sit inside `.disabled` so Environment.isEnabled tracks the control.
                    .chorusEnabledStateProbe(
                        "dock-status-item-toggle:\(settings.dock.statusItemEnabled ? "on" : "off")"
                    )
                    .disabled(!settings.dock.touchBarEnabled)
                    // Force probe onChange when Binding flips the formal value.
                    .id("dock-status-item-\(settings.dock.statusItemEnabled)-\(settings.dock.touchBarEnabled)")
                    .onAppear {
                        DockStatusItemToggleTesting.set = { enabled in
                            statusItemEnabledBinding(settings: settings).wrappedValue = enabled
                        }
                    }
                    .onDisappear {
                        DockStatusItemToggleTesting.set = nil
                    }
                if !settings.dock.touchBarEnabled {
                    Text("Dock 未啟用時不顯示圖示")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .chorusRenderProbe("dock-status-item-toggle-hint:disabled")
                }

                Toggle("在 Touch Bar 顯示執行中的 App", isOn: Binding(
                    get: { settings.dock.includeRunningApps },
                    set: { enabled in
                        var dock = settings.dock
                        dock.includeRunningApps = enabled
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                    }
                ))
                .disabled(!settings.dock.touchBarEnabled)

                let summary = appState.dockCoordinator.touchBarEntrySummary
                Text("Touch Bar 項目：\(summary.total) 個（固定 \(summary.pinned)＋執行中 \(summary.running)）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !appState.dockCoordinator.blockReasons.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(appState.dockCoordinator.blockReasons, id: \.self) { reason in
                            Text(reason.chineseDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                HStack {
                    Button(appState.dockCoordinator.manuallyPaused ? "恢復 Touch Bar" : "暫停 Touch Bar") {
                        if appState.dockCoordinator.manuallyPaused {
                            appState.dockCoordinator.resumeTouchBarManually()
                        } else {
                            appState.dockCoordinator.pauseTouchBarManually()
                        }
                    }
                    .disabled(!settings.dock.touchBarEnabled)

                    Button("重新讀取 Dock") {
                        appState.dockCoordinator.reloadCatalog()
                    }
                    if let reload = appState.dockCoordinator.lastReload {
                        Text(reloadSummary(reload))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            DockOverlaySettingsSection()

            Section("鍵盤備援") {
                Toggle("啟用雙修飾鍵＋F 鍵", isOn: shortcutsEnabledBinding(settings: settings))
                    .accessibilityIdentifier("dock-shortcuts-toggle")
                    .accessibilityValue(settings.dock.shortcutsEnabled ? "on" : "off")
                    .chorusRenderProbe(
                        "dock-shortcuts-toggle:\(settings.dock.shortcutsEnabled ? "on" : "off")"
                    )
                    .id("dock-shortcuts-\(settings.dock.shortcutsEnabled)")
                    .onAppear {
                        DockShortcutsToggleTesting.set = { enabled in
                            shortcutsEnabledBinding(settings: settings).wrappedValue = enabled
                        }
                    }
                    .onDisappear {
                        DockShortcutsToggleTesting.set = nil
                    }
                Text(appState.dockCoordinator.shortcutStatusLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("顯示按鍵 HUD", isOn: Binding(
                    get: { settings.dock.showHUD },
                    set: { enabled in
                        var dock = settings.dock
                        dock.showHUD = enabled
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                    }
                ))
                .disabled(!settings.dock.shortcutsEnabled)
                if !settings.dock.shortcutsEnabled {
                    Text("需先啟用雙修飾鍵＋F 鍵")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Button("預覽 HUD") {
                    appState.previewDockHUD()
                }
                .disabled(!settings.dock.showHUD)

                // NSTextField draws the note — tests read this field's stringValue, not the constant.
                DockShortcutsFnNoteField(text: Self.shortcutsFnNote)
                    .fixedSize(horizontal: false, vertical: true)
                    .chorusRenderProbe("dock-shortcuts-fn-note-present")

                DockModifierPairSettingsSection(
                    draftModifiers: draftModifiersBinding,
                    settings: settings,
                    coordinator: appState.dockCoordinator,
                    statusMessage: statusMessageBinding
                )

                LabeledContent("目前頁碼") {
                    Text("第 \(appState.dockCoordinator.shortcutPageIndex + 1) 頁")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("上一頁") {
                        let page = appState.dockCoordinator.shortcutPageIndex - 1
                        appState.dockCoordinator.setShortcutPage(page)
                        appState.dockCoordinator.commitPendingPage()
                    }
                    .disabled(appState.dockCoordinator.shortcutPageIndex <= 0)
                    Button("下一頁") {
                        let page = appState.dockCoordinator.shortcutPageIndex + 1
                        appState.dockCoordinator.setShortcutPage(page)
                        appState.dockCoordinator.commitPendingPage()
                    }
                    .disabled(
                        appState.dockCoordinator.shortcutPageCount == 0
                            || appState.dockCoordinator.shortcutPageIndex
                                >= appState.dockCoordinator.shortcutPageCount - 1
                    )
                }
            }

            Section("硬體覆寫") {
                Picker("硬體判斷", selection: Binding(
                    get: { settings.dock.hardwareOverride },
                    set: { value in
                        var dock = settings.dock
                        dock.hardwareOverride = value
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                        appState.refreshDockCapabilityProbe()
                    }
                )) {
                    Text("自動").tag(DockHardwareOverride.automatic)
                    Text("視為有 Touch Bar").tag(DockHardwareOverride.treatAsPresent)
                    Text("視為無 Touch Bar").tag(DockHardwareOverride.treatAsAbsent)
                }
                Text("覆寫不會繞過服務／符號／ABI／工作階段檢查。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("能力診斷") {
                if let probe = appState.dockCoordinator.lastProbe {
                    LabeledContent("硬體") { Text(probe.hardware.rawValue) }
                    LabeledContent("服務") { Text(probe.service.rawValue) }
                    LabeledContent("框架") { Text(probe.framework.rawValue) }
                    LabeledContent("可呈現") { Text(probe.presentationAllowed ? "是" : "否") }
                    if let at = appState.dockCoordinator.lastProbeAt {
                        LabeledContent("最後探測") {
                            Text(at, format: .dateTime.hour().minute().second())
                        }
                    }
                    Text(probe.reasons.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("尚未探測").foregroundStyle(.secondary)
                }
                Button("重新探測") {
                    appState.refreshDockCapabilityProbe()
                }
            }

            Section("對應預覽") {
                let snapshot = appState.dockCoordinator.catalog.snapshot
                let (pages, active) = DockShortcutMapping.pages(
                    from: snapshot,
                    pendingPageIndex: appState.dockCoordinator.shortcutPageIndex
                )
                if pages.isEmpty {
                    Text("尚無固定 App").foregroundStyle(.secondary)
                } else {
                    let page = pages[active]
                    ForEach(Array(page.entries.enumerated()), id: \.offset) { index, entry in
                        LabeledContent("F\(index + 1)") {
                            Text(entry?.displayName ?? "—")
                                .foregroundStyle(entry?.availability == .unavailable ? .secondary : .primary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 420)
    }

    /// Formal settings copy for the fn note field. Tests must not assert against this constant.
    static let shortcutsFnNote =
        "選擇恰好兩個修飾鍵（預設 ⌃⌥）。鍵盤備援預設關閉，避免 ⌃⌥F3 與「將焦點移到 Dock」衝突。🌐 fn 用於疊層觸發，不是備援修飾鍵。"

    private func reloadSummary(_ reload: (pinned: Int, running: Int, at: Date)) -> String {
        let time = reload.at.formatted(date: .omitted, time: .standard)
        return "已讀取 固定 \(reload.pinned)、執行中 \(reload.running)（\(time)）"
    }
}

/// Draws the 🌐 fn guidance as a real `NSTextField` so tests can read `stringValue`.
private struct DockShortcutsFnNoteField: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = NSFont.preferredFont(forTextStyle: .caption1)
        field.textColor = .secondaryLabelColor
        field.backgroundColor = .clear
        field.isBezeled = false
        field.isEditable = false
        field.isSelectable = false
        field.drawsBackground = false
        field.maximumNumberOfLines = 0
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.setAccessibilityIdentifier("dock-shortcuts-fn-note")
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        nsView.setAccessibilityIdentifier("dock-shortcuts-fn-note")
    }
}

/// Settings-page path for D7–D10: validates the draft pair, writes Store, and
/// re-applies coordinator shortcuts. Effect tests must drive this path — not
/// mutate the coordinator alone — so removing onChange / re-registration fails.
enum DockSettingsModifierApplier {
    enum Outcome: Equatable {
        case applied
        case rejectedInvalidCount
    }

    @MainActor
    static func apply(
        _ modifiers: DockShortcutModifiers,
        settings: SettingsStore,
        coordinator: DockCoordinator
    ) -> Outcome {
        guard modifiers.isValidPair else {
            return .rejectedInvalidCount
        }
        var dock = settings.dock
        dock.shortcutModifiers = modifiers
        settings.dock = dock
        coordinator.applySettings(dock)
        return .applied
    }
}

/// Formal Dock-page modifier controls (embedded by `DockSettingsView`).
/// Effect tests host this same section so removing onChange fails D7–D10.
struct DockModifierPairSettingsSection: View {
    @Binding var draftModifiers: DockShortcutModifiers
    var settings: SettingsStore
    var coordinator: DockCoordinator
    @Binding var statusMessage: String

    /// Binding the formal picker writes through. Apply happens in `set` so both
    /// real Toggle interaction and effect-test flips take the same path;
    /// `.constant` makes `set` a no-op and leaves the registrar unchanged.
    private var pickerModifiers: Binding<DockShortcutModifiers> {
        Binding(
            get: { draftModifiers },
            set: { newValue in
                draftModifiers = newValue
                switch DockSettingsModifierApplier.apply(
                    newValue,
                    settings: settings,
                    coordinator: coordinator
                ) {
                case .applied:
                    statusMessage = "已套用"
                case .rejectedInvalidCount:
                    statusMessage = "需要恰好兩個"
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModifierPairPicker(modifiers: pickerModifiers)
                .onAppear { draftModifiers = settings.dock.shortcutModifiers }
                .onChange(of: settings.dock.shortcutModifiers) { _, newValue in
                    if draftModifiers != newValue {
                        draftModifiers = newValue
                    }
                }

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusMessage.contains("恰好") ? Color.orange : Color.secondary)
                    .accessibilityIdentifier("dock-modifier-status")
                    .accessibilityLabel(statusMessage)
                    .accessibilityValue(statusMessage)
                    // Probe lives on the Text — removing the Text drops the token.
                    .chorusRenderProbe("dock-modifier-status:\(statusMessage)")
            }
        }
        .chorusRenderProbe("dock-modifier-section-present")
    }
}

/// Write the formal picker's `@Binding` from effect tests (not an outer draft host).
/// `.constant` makes `set` a no-op; removing the picker clears the hook.
@MainActor
enum DockModifierPickerTesting {
    static var set: ((DockShortcutModifiers) -> Void)?
}

/// Write the formal §7 Dock status-item Toggle Binding (not coordinator alone).
@MainActor
enum DockStatusItemToggleTesting {
    static var set: ((Bool) -> Void)?
}

/// Write the formal keyboard-fallback Toggle Binding (not Store alone).
@MainActor
enum DockShortcutsToggleTesting {
    static var set: ((Bool) -> Void)?
}

enum DockModifierPickerKey: String {
    case control, option, command, shift
}

struct ModifierPairPicker: View {
    @Binding var modifiers: DockShortcutModifiers

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            modifierToggle("⌃ Control", key: .control, isOn: $modifiers.control)
            modifierToggle("⌥ Option", key: .option, isOn: $modifiers.option)
            modifierToggle("⌘ Command", key: .command, isOn: $modifiers.command)
            modifierToggle("⇧ Shift", key: .shift, isOn: $modifiers.shift)
            Text(modifiers.isValidPair ? "組合有效" : "需要恰好兩個")
                .font(.caption2)
                .foregroundStyle(modifiers.isValidPair ? Color.secondary : Color.orange)
                .accessibilityIdentifier("dock-modifier-pair-hint")
                .chorusRenderProbe(
                    "dock-modifier-pair-hint:\(modifiers.isValidPair ? "組合有效" : "需要恰好兩個")"
                )
        }
        .onAppear {
            DockModifierPickerTesting.set = { newValue in
                modifiers = newValue
            }
            DockModifierToggleTesting.readDraft = { modifiers }
        }
        .onDisappear {
            DockModifierPickerTesting.set = nil
            DockModifierToggleTesting.readDraft = nil
            DockModifierToggleTesting.setControl = nil
            DockModifierToggleTesting.setOption = nil
            DockModifierToggleTesting.setCommand = nil
            DockModifierToggleTesting.setShift = nil
        }
    }

    private func modifierToggle(
        _ title: String,
        key: DockModifierPickerKey,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("dock-modifier-toggle-\(key.rawValue)")
            .accessibilityLabel(title)
            // Symbol tokens — removing ⌃/⌥/⌘/⇧ from the title drops the probe.
            .chorusRenderProbe("dock-modifier-symbol-\(key.rawValue):\(title)")
            .onAppear {
                // Each Toggle must keep its own Binding — wiring Control to Option must fail tests.
                switch key {
                case .control:
                    DockModifierToggleTesting.setControl = { isOn.wrappedValue = $0 }
                case .option:
                    DockModifierToggleTesting.setOption = { isOn.wrappedValue = $0 }
                case .command:
                    DockModifierToggleTesting.setCommand = { isOn.wrappedValue = $0 }
                case .shift:
                    DockModifierToggleTesting.setShift = { isOn.wrappedValue = $0 }
                }
            }
    }
}

/// Write one formal modifier Toggle Binding at a time (not the whole-pair setter).
@MainActor
enum DockModifierToggleTesting {
    static var setControl: ((Bool) -> Void)?
    static var setOption: ((Bool) -> Void)?
    static var setCommand: ((Bool) -> Void)?
    static var setShift: ((Bool) -> Void)?
    /// Current formal picker draft — used to prove one Toggle only flips its own flag.
    static var readDraft: (() -> DockShortcutModifiers)?
}
