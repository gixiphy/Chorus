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

    func begin() {
        end()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isRecording else { return event }
            if event.type == .flagsChanged {
                if event.modifierFlags.contains(.function),
                   event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty {
                    // Globe/fn alone — wait for keyDown or treat as cancel on next empty.
                }
                return nil
            }
            if event.keyCode == 53 { // Esc
                self.end()
                self.onCancel?()
                return nil
            }
            let chord = KeyChord(event: event)
            let functionFlag = event.modifierFlags.contains(.function)
            self.end()
            self.onChord?(chord, functionFlag)
            return nil
        }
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
    @State private var tapCreationFailed = false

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
                Button(isRecording ? "取消" : "錄製…") {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                }
                .controlSize(.small)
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
            }
            .disabled(!settings.dock.overlayEnabled)

            statusRow

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Text("按快捷鍵後，桌面會出現 Dock 上的 App，前 12 個標上 F1–F12；再按 F 鍵開啟或帶到前景。Esc 或 8 秒後關閉。fn／Globe 不能當快捷鍵；若 F 鍵會調亮度或音量，請按住 fn 再按 F 鍵。")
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

            if settings.dock.overlayCapturesMediaKeys {
                permissionGuidance
            }

            Button("預覽疊層") {
                appState.dockCoordinator.previewOverlay()
            }
            .disabled(!settings.dock.overlayEnabled)
        }
        .onDisappear { stopRecording() }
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
        case .failed(let chord, _):
            Label(
                "\(chord.displayString) 註冊失敗（可能被其他 App 佔用），請換一組",
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundStyle(.orange)
            Text("不可用")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .notPrimaryInstance:
            Text("非主要實例不註冊")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .disabled, .none:
            Text("已停用")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        } else if !accessibilityTrusted {
            HStack {
                Text("需要輔助使用權限")
                    .font(.caption)
                    .foregroundStyle(.orange)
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
            HStack {
                Text("需要輸入監控權限")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button("打開輸入監控設定") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
        }
    }

    private func startRecording() {
        validationMessage = nil
        isRecording = true
        appState.dockCoordinator.suspendOverlayTrigger()
        recorder.onCancel = {
            isRecording = false
            appState.dockCoordinator.resumeOverlayTrigger()
        }
        recorder.onChord = { chord, functionFlag in
            isRecording = false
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
            case .fnUnsupported:
                validationMessage = "fn／Globe 無法註冊為全域快捷鍵"
            case .needsModifier:
                validationMessage = "需要包含 ⌃、⌥ 或 ⌘"
            case .optionOnlyRestricted:
                validationMessage = "僅 ⌥ 或 ⌥⇧ 的組合無法註冊"
            case .reservedForOverlay:
                validationMessage = "此鍵保留給疊層開著時使用"
            case .reservedBySystem(let name):
                validationMessage = "與系統快捷鍵衝突：\(name)"
            case .conflictsWithChorus(let name):
                validationMessage = "與 Chorus 快捷鍵衝突：\(name)"
            }
            appState.dockCoordinator.resumeOverlayTrigger()
        }
        recorder.begin()
    }

    private func stopRecording() {
        recorder.end()
        if isRecording {
            isRecording = false
            appState.dockCoordinator.resumeOverlayTrigger()
        }
    }

    private func refreshPermissionState() {
        accessibilityTrusted = AXIsProcessTrusted()
        let decision = DockOverlayPermissionPolicy.decide(
            route: appState.settings.dock.overlayKeyRoute,
            accessibilityTrusted: accessibilityTrusted,
            tapCreationFailed: tapCreationFailed
        )
        _ = decision
    }
}
