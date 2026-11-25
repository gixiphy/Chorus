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
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    private var tapCreationFailed: Bool {
        appState.dockCoordinator.overlayTapCreationFailed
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

            statusRow

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("dock-overlay-validation")
                    .chorusRenderProbe("dock-overlay-validation:\(validationMessage)")
            }

            Text("按住 🌐 fn 再按觸發鍵（預設 🌐D）叫出 Dock 疊層；再按 F1–F12 開啟或帶到前景。Esc 或 8 秒後關閉。單按 fn 不會攔截。若 F 鍵會調亮度或音量，請按住 fn 再按 F 鍵，或到「系統設定 › 鍵盤 › 鍵盤快速鍵 › 功能鍵」開啟標準功能鍵。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("疊層開啟時也接住亮度／音量鍵", isOn: Binding(
                get: { settings.dock.overlayCapturesMediaKeys },
                set: { enabled in
                    if enabled, !AXIsProcessTrusted() {
                        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                        AXIsProcessTrustedWithOptions(options)
                    }
                    var dock = settings.dock
                    dock.overlayCapturesMediaKeys = enabled
                    settings.dock = dock
                    appState.dockCoordinator.applySettings(dock)
                    refreshPermissionState()
                }
            ))
            .disabled(!settings.dock.overlayEnabled)

            if settings.dock.overlayEnabled,
               settings.dock.overlayCapturesMediaKeys
                || DockOverlayHotKeyPolicy.triggerRequiresAccessibility(settings.dock.overlayHotKey)
            {
                permissionGuidance
            }

            Button("預覽疊層") {
                appState.dockCoordinator.previewOverlay()
            }
            .disabled(!settings.dock.overlayEnabled)
        }
        .onAppear {
            DockOverlaySettingsTesting.startRecording = { startRecording() }
            DockOverlaySettingsTesting.restoreDefault = {
                stopRecording()
                var dock = appState.settings.dock
                dock.overlayHotKey = DockOverlayHotKeyPolicy.defaultChord
                appState.settings.dock = dock
                appState.dockCoordinator.applySettings(dock)
                validationMessage = nil
            }
        }
        .onDisappear {
            stopRecording()
            DockOverlaySettingsTesting.startRecording = nil
            DockOverlaySettingsTesting.restoreDefault = nil
        }
        .task(id: settings.dock.overlayCapturesMediaKeys) {
            guard settings.dock.overlayCapturesMediaKeys else { return }
            while !Task.isCancelled {
                refreshPermissionState()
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
            let needsAX = chord.isFunctionOnly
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
            Text("疊層開啟時 F\(first) 無法接管")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var permissionGuidance: some View {
        if accessibilityTrusted && !tapCreationFailed {
            Text("輔助使用權限已授予")
                .font(.caption)
                .foregroundStyle(.green)
                .chorusRenderProbe("dock-overlay-permission:accessibility-granted")
        } else if !accessibilityTrusted {
            HStack {
                Text("需要輔助使用權限")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .chorusRenderProbe("dock-overlay-permission:need-accessibility")
                Button("打開輔助使用設定") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
        }
        if tapCreationFailed {
            VStack(alignment: .leading, spacing: 6) {
                Text("輔助使用已授權，但系統拒絕建立按鍵攔截；請在『輸入監控』也允許 Chorus")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dock-overlay-permission-tap-failed")
                    // Unique first-segment so ChorusRenderProbeSink does not wipe the sibling button token.
                    .chorusRenderProbe("dock-overlay-tap-creation-failed")
                Button("打開輸入監控設定") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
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
                functionFlag: functionFlag,
                dockShortcutModifiers: appState.settings.dock.shortcutModifiers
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
        accessibilityTrusted = AXIsProcessTrusted()
        _ = DockOverlayPermissionPolicy.decide(
            route: appState.settings.dock.overlayKeyRoute,
            accessibilityTrusted: accessibilityTrusted,
            tapCreationFailed: tapCreationFailed,
            triggerRequiresAccessibility: DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
                appState.settings.dock.overlayHotKey
            )
        )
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


@MainActor
enum DockOverlaySettingsTesting {
    static var startRecording: (() -> Void)?
    static var restoreDefault: (() -> Void)?
}
