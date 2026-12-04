import AppKit
import ApplicationServices
import ChorusCore
import SwiftUI

@MainActor
final class DockOverlayChordRecorder {
    private var monitor: Any?
    private(set) var isRecording = false
    var onChord: ((KeyChord, Bool) -> Void)?
    var onCancel: (() -> Void)?
    /// Rejection delivered through the same path as a failed chord validation.
    var onRejected: ((DockOverlayChordValidation) -> Void)?

    func begin() {
        end()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    /// Formal event path used by the local monitor. Tests must send events here —
    /// calling policy with a handmade `functionFlag` does not exercise the recorder.
    @discardableResult
    func handle(_ event: NSEvent) -> NSEvent? {
        guard isRecording else { return event }
        if event.type == .flagsChanged {
            // Lone fn/Globe must pass through unchanged — wait for the following keyDown.
            return event
        }
        if event.keyCode == 53 { // Esc
            end()
            onCancel?()
            return nil
        }
        let raw = KeyChord(event: event)
        let functionFlag = event.modifierFlags.contains(.function)
        let chord = DockOverlayHotKeyPolicy.chordFromRecording(
            keyCode: raw.keyCode,
            carbonModifiers: raw.modifiers,
            functionFlag: functionFlag,
            keyLabel: raw.keyLabel
        )
        end()
        onChord?(chord, functionFlag)
        return nil
    }

    func end() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isRecording = false
    }
}

struct DockOverlaySettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var recorder = DockOverlayChordRecorder()
    @State private var validationMessage: String?
    @State private var isRecording = false
    /// Override-only at init; real AX is read on the first automatic check.
    @State private var accessibilityTrusted: Bool? = DockOverlaySettingsTesting.accessibilityTrustedOverride
    /// Last policy decision from `refreshPermissionState` — must not be discarded.
    @State private var permissionDecision: DockOverlayPermissionDecision?
    /// Bumped on every manual recheck so in-flight automatic applies are dropped.
    @State private var manualRecheckGeneration: UInt64 = 0

    private var tapCreationFailed: Bool {
        DockOverlaySettingsTesting.tapCreationFailedOverride
            ?? appState.dockCoordinator.overlayTapCreationFailed
    }

    private struct PermissionTaskKey: Equatable {
        var enabled: Bool
        var hotKey: KeyChord
        var tapFailed: Bool
        var selectedTab: SettingsTab
    }

    var body: some View {
        @Bindable var settings = appState.settings
        Section("快捷鍵疊層") {
            Toggle("啟用快捷鍵疊層", isOn: Binding(
                get: { settings.dock.overlayEnabled },
                set: { enabled in
                    var dock = settings.dock
                    dock.overlayEnabled = enabled
                    settings.dock = dock
                    appState.dockCoordinator.applySettings(dock)
                }
            ))

            DockMenuBarIconToggle(
                isOn: Binding(
                    get: { settings.dock.menuBarIconEnabled },
                    set: { enabled in
                        var dock = settings.dock
                        dock.menuBarIconEnabled = enabled
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                        appState.dockStatusItem.preferencesChanged()
                    }
                )
            )
            Text("關閉後選單列不顯示這個圖示；Dock 疊層仍可用快捷鍵叫出。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack {
                Text("快捷鍵")
                Spacer()
                Text(settings.dock.overlayHotKey.displayString)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("dock-overlay-hotkey-display")
                    .chorusRenderProbe("dock-overlay-hotkey:\(settings.dock.overlayHotKey.displayString)")
                Button(isRecording ? "取消" : "錄製…") {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                }
                .controlSize(.small)
                .accessibilityIdentifier("dock-overlay-record")
                Button("恢復預設") {
                    stopRecording()
                    var dock = settings.dock
                    dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
                    settings.dock = dock
                    appState.dockCoordinator.applySettings(dock)
                    validationMessage = nil
                }
                .controlSize(.small)
                .disabled(settings.dock.overlayHotKey == DockOverlayHotKeyPolicy.defaultChord)
                .accessibilityIdentifier("dock-overlay-restore-default")
            }
            .disabled(!settings.dock.overlayEnabled)

            Picker(
                "疊層自動關閉秒數",
                selection: Binding(
                    get: { settings.dock.overlayDismissSeconds },
                    set: { seconds in
                        var dock = settings.dock
                        dock.overlayDismissSeconds = DockSettings.sanitizeDismissSeconds(seconds)
                        settings.dock = dock
                        appState.dockCoordinator.applySettings(dock)
                    }
                )
            ) {
                ForEach(DockSettings.allowedDismissSeconds, id: \.self) { seconds in
                    Text("\(seconds) 秒").tag(seconds)
                }
            }
            .accessibilityIdentifier("dock-overlay-dismiss-seconds")
            .disabled(!settings.dock.overlayEnabled)

            statusRow

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("dock-overlay-validation")
                    .chorusRenderProbe("dock-overlay-validation:\(validationMessage)")
            }

            Text("按住 Control 和 fn，叫出 Dock 疊層。疊層出現後，按對應按鍵開啟 App。按 Esc，或等大約 \(settings.dock.overlayDismissSeconds) 秒，就會關掉。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if settings.dock.overlayEnabled,
               DockOverlayHotKeyPolicy.triggerRequiresAccessibility(settings.dock.overlayHotKey)
                || tapCreationFailed
            {
                permissionGuidance
                // AppKit button so effect tests can performClick the formal control.
                DockOverlayRecheckPermissionsButton {
                    manualRecheckGeneration &+= 1
                    refreshPermissionState()
                    DockOverlaySettingsTesting.recheckPermissionCount += 1
                }
                .frame(height: 24)
                .accessibilityIdentifier("dock-overlay-permission-recheck")
                .chorusRenderProbe("dock-overlay-permission-recheck")
            }

            Button("預覽疊層") {
                appState.dockCoordinator.previewOverlay()
            }
            .disabled(!settings.dock.overlayEnabled)
        }
        .onAppear {
            // Do not refresh here — first paint must reflect `@State` init (override-aware).
            // Recheck button and the automatic `.task` still call `refreshPermissionState()`.
            DockOverlaySettingsTesting.startRecording = { startRecording() }
            DockOverlaySettingsTesting.restoreDefault = {
                stopRecording()
                var dock = appState.settings.dock
                dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
                appState.settings.dock = dock
                appState.dockCoordinator.applySettings(dock)
                validationMessage = nil
            }
            DockOverlaySettingsTesting.recheckPermissions = {
                manualRecheckGeneration &+= 1
                refreshPermissionState()
            }
        }
        .onDisappear {
            stopRecording()
            DockOverlaySettingsTesting.startRecording = nil
            DockOverlaySettingsTesting.restoreDefault = nil
            DockOverlaySettingsTesting.recheckPermissions = nil
        }
        .task(id: PermissionTaskKey(
            enabled: settings.dock.overlayEnabled,
            hotKey: settings.dock.overlayHotKey,
            tapFailed: tapCreationFailed,
            selectedTab: appState.settingsSelectedTab
        )) {
            guard appState.settingsSelectedTab == .dock else { return }
            guard settings.dock.overlayEnabled else { return }
            guard DockOverlayHotKeyPolicy.triggerRequiresAccessibility(settings.dock.overlayHotKey)
                || tapCreationFailed
            else { return }
            while !Task.isCancelled {
                await refreshPermissionStateAutomatic()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        let status = appState.dockCoordinator.overlayTriggerStatus
        switch status {
        case .registered(let chord):
            Text("已註冊 \(chord.displayString)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("dock-overlay-trigger-status")
                .chorusRenderProbe("dock-overlay-trigger-status:registered:\(chord.displayString)")
        case .failed(let chord, let status):
            let needsAX = chord.isFunctionOnly || chord.isFunctionControlHold
                || status == DockOverlayController.accessibilityMissingStatus
            VStack(alignment: .leading, spacing: 2) {
                Label(
                    needsAX
                        ? "\(chord.displayString) 需要輔助使用權限才能監聽 🌐 fn（見下方說明）"
                        : "\(chord.displayString) 註冊失敗（可能被其他 App 佔用），請換一組",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .chorusRenderProbe("dock-overlay-trigger-status:failed:\(chord.displayString)")
                Text("不可用")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("dock-overlay-trigger-unavailable")
                    .chorusRenderProbe("dock-overlay-trigger-status:unavailable")
            }
        case .notPrimaryInstance:
            Text("非主要實例不註冊")
                .font(.caption)
                .foregroundStyle(.secondary)
                .chorusRenderProbe("dock-overlay-trigger-status:notPrimary")
        case .disabled, .none:
            Text("已停用")
                .font(.caption)
                .foregroundStyle(.secondary)
                .chorusRenderProbe("dock-overlay-trigger-status:disabled")
        }

        let failures = appState.dockCoordinator.overlaySessionPartialFailures
        if let first = failures.first {
            let label: String = {
                let slot = Int(first) - 1
                if slot >= 0, slot < DockOverlayKeyboardOrder.keys.count {
                    return DockOverlayKeyboardOrder.keys[slot].label
                }
                return "\(first)"
            }()
            Text("疊層開啟時 \(label) 無法接管")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var permissionGuidance: some View {
        let missing: Set<DockOverlayPermission> = {
            if let permissionDecision { return permissionDecision.missing }
            var set = Set<DockOverlayPermission>()
            if accessibilityTrusted == false { set.insert(.accessibility) }
            if tapCreationFailed { set.insert(.inputMonitoring) }
            return set
        }()
        if missing.isEmpty, accessibilityTrusted == true, !tapCreationFailed {
            Text("輔助使用權限已授予")
                .font(.caption)
                .foregroundStyle(.green)
                .chorusRenderProbe("dock-overlay-permission:accessibility-granted")
        }
        // Defer AX-dependent tips until the first check (or override) fills the state.
        if missing.contains(.accessibility) || accessibilityTrusted == false {
            HStack {
                Text("需要輔助使用權限")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("dock-overlay-need-accessibility-text")
                    .chorusRenderProbe("dock-overlay-permission:need-accessibility")
                Button("打開輔助使用設定") {
                    DockOverlaySettingsTesting.openAccessibilitySettingsCount += 1
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                .accessibilityIdentifier("dock-overlay-open-accessibility")
                .chorusRenderProbe("dock-overlay-open-accessibility")
            }
        }
        if missing.contains(.inputMonitoring) || tapCreationFailed {
            VStack(alignment: .leading, spacing: 6) {
                // Chinese copy probe is separate from the failure token / button token.
                Text("輔助使用已授權，但系統拒絕建立按鍵攔截；請在『輸入監控』也允許 Chorus")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dock-overlay-permission-tap-failed")
                    .chorusRenderProbe("dock-overlay-tap-failed-zh")
                Text("輸入監控")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("dock-overlay-input-monitoring-label")
                    .chorusRenderProbe("dock-overlay-tap-creation-failed")
                DockOverlayOpenInputMonitoringButton {
                    // Opener itself must count invocations — tests must not rely on a side counter.
                    if let opener = DockOverlaySettingsTesting.openInputMonitoring {
                        opener()
                    } else if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .frame(height: 24)
                .accessibilityIdentifier("dock-overlay-open-input-monitoring")
                .chorusRenderProbe("dock-overlay-open-input-monitoring")
            }
        }
    }

    private func startRecording() {
        validationMessage = nil
        isRecording = true
        appState.dockCoordinator.suspendOverlayTrigger()
        recorder.onCancel = {
            isRecording = false
            DockOverlayChordRecorderTesting.active = nil
            appState.dockCoordinator.resumeOverlayTrigger()
        }
        recorder.onRejected = { result in
            isRecording = false
            DockOverlayChordRecorderTesting.active = nil
            validationMessage = Self.message(for: result)
            appState.dockCoordinator.resumeOverlayTrigger()
        }
        recorder.onChord = { chord, functionFlag in
            isRecording = false
            DockOverlayChordRecorderTesting.active = nil
            let result = DockOverlayHotKeyPolicy.validate(
                chord,
                functionFlag: functionFlag
            )
            switch result {
            case .ok:
                var dock = appState.settings.dock
                dock.overlayHotKey = chord
                appState.settings.dock = dock
                appState.dockCoordinator.applySettings(dock)
                validationMessage = nil
            default:
                validationMessage = Self.message(for: result)
            }
            appState.dockCoordinator.resumeOverlayTrigger()
        }
        recorder.begin()
        DockOverlayChordRecorderTesting.active = recorder
    }

    private func stopRecording() {
        recorder.end()
        DockOverlayChordRecorderTesting.active = nil
        if isRecording {
            isRecording = false
            appState.dockCoordinator.resumeOverlayTrigger()
        }
    }

    private func refreshPermissionState() {
        // Manual path: override first; production still reads real AX synchronously.
        applyPermissionDecision(
            trusted: DockOverlaySettingsTesting.resolvedAccessibilityTrusted()
        )
    }

    private func refreshPermissionStateAutomatic() async {
        let generationAtStart = manualRecheckGeneration
        let trusted: Bool
        if let override = DockOverlaySettingsTesting.accessibilityTrustedOverride {
            trusted = override
        } else {
            let value = await Task.detached(priority: .utility) {
                AXIsProcessTrusted()
            }.value
            DockOverlaySettingsTesting.realAccessibilityReadCount += 1
            trusted = value
        }
        if Task.isCancelled { return }
        guard generationAtStart == manualRecheckGeneration else { return }
        applyPermissionDecision(trusted: trusted)
    }

    private func applyPermissionDecision(trusted: Bool) {
        let decision = DockOverlayPermissionPolicy.decide(
            accessibilityTrusted: trusted,
            tapCreationFailed: tapCreationFailed,
            triggerRequiresAccessibility: DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
                appState.settings.dock.overlayHotKey
            )
        )
        if accessibilityTrusted == trusted, permissionDecision == decision {
            return
        }
        accessibilityTrusted = trusted
        permissionDecision = decision
        DockOverlaySettingsTesting.lastPermissionDecision = decision
    }

    private static func message(for result: DockOverlayChordValidation) -> String {
        switch result {
        case .ok:
            return ""
        case .fnUnsupported:
            return "請改用 🌐 fn＋單鍵，或 ⌃／⌥／⌘ 組合；不要混用 fn 與其他修飾鍵"
        case .needsModifier:
            return "需要 🌐 fn，或包含 ⌃、⌥ 或 ⌘"
        case .optionOnlyRestricted:
            return "僅 ⌥ 或 ⌥⇧ 的組合無法註冊"
        case .reservedForOverlay:
            return "此鍵保留給疊層開著時使用"
        case .reservedBySystem(let name):
            return "與系統快捷鍵衝突：\(name)"
        case .conflictsWithChorus(let name):
            return "與 Chorus 快捷鍵衝突：\(name)"
        }
    }
}

/// Lets effect tests feed NSEvents into the formal recorder without a real local monitor.
@MainActor
enum DockOverlayChordRecorderTesting {
    static weak var active: DockOverlayChordRecorder?
}


/// Formal settings NSButton — effect tests performClick the real control, not a hook.
private struct DockOverlaySettingsNSButton: NSViewRepresentable {
    var title: String
    var accessibilityID: String
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: title,
            target: context.coordinator,
            action: #selector(Coordinator.clicked)
        )
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setAccessibilityIdentifier(accessibilityID)
        button.setAccessibilityLabel(title)
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.action = action
        nsView.title = title
        nsView.setAccessibilityIdentifier(accessibilityID)
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

private struct DockOverlayRecheckPermissionsButton: View {
    var action: () -> Void
    var body: some View {
        DockOverlaySettingsNSButton(
            title: "重新檢查權限",
            accessibilityID: "dock-overlay-permission-recheck",
            action: action
        )
    }
}

private struct DockOverlayOpenInputMonitoringButton: View {
    var action: () -> Void
    var body: some View {
        DockOverlaySettingsNSButton(
            title: "打開輸入監控設定",
            accessibilityID: "dock-overlay-open-input-monitoring",
            action: action
        )
    }
}

/// Same checkbox style as window arrangement — not a blue SwiftUI Toggle.
private struct DockMenuBarIconToggle: NSViewRepresentable {
    var isOn: Binding<Bool>

    func makeCoordinator() -> Coordinator { Coordinator(isOn: isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "在選單列顯示 Dock 圖示",
            target: context.coordinator,
            action: #selector(Coordinator.toggled(_:))
        )
        button.state = isOn.wrappedValue ? .on : .off
        button.isEnabled = true
        button.setAccessibilityIdentifier("dock-menu-bar-icon-toggle")
        button.setAccessibilityValue(isOn.wrappedValue ? "on" : "off")
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = isOn
        let desired: NSControl.StateValue = isOn.wrappedValue ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        nsView.isEnabled = true
        nsView.setAccessibilityIdentifier("dock-menu-bar-icon-toggle")
        nsView.setAccessibilityValue(isOn.wrappedValue ? "on" : "off")
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>
        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func toggled(_ sender: NSButton) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

@MainActor
enum DockOverlaySettingsTesting {
    static var startRecording: (() -> Void)?
    static var restoreDefault: (() -> Void)?
    static var recheckPermissions: (() -> Void)?
    /// Optional stand-in so tests can assert the input-monitoring button action without TCC.
    static var openInputMonitoring: (() -> Void)?
    /// When set, `resolvedAccessibilityTrusted()` returns this instead of calling AX.
    static var accessibilityTrustedOverride: Bool?
    /// When set, settings UI treats tap creation as failed without a live overlay controller.
    static var tapCreationFailedOverride: Bool?
    /// Counts real `AXIsProcessTrusted()` reads via the resolver (for construction tests).
    static var realAccessibilityReadCount = 0
    static var openInputMonitoringCount = 0
    static var openAccessibilitySettingsCount = 0
    static var recheckPermissionCount = 0
    static var lastPermissionDecision: DockOverlayPermissionDecision?

    /// Prefer the test override; only touch this Mac's AX when no override is set.
    static func resolvedAccessibilityTrusted() -> Bool {
        if let accessibilityTrustedOverride {
            return accessibilityTrustedOverride
        }
        realAccessibilityReadCount += 1
        return AXIsProcessTrusted()
    }
}
