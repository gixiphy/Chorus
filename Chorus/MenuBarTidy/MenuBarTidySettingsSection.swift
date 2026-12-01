import AppKit
import ApplicationServices
import ChorusCore
import MenuBarTidyKit
import SwiftUI

struct MenuBarTidySettingsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = appState.settings
        let controller = appState.menuBarTidy
        let osOK = osSupports

        Section("選單列整理") {
            Toggle(
                "啟用選單列整理",
                isOn: Binding(
                    get: { settings.menuBarTidyEnabled },
                    set: { enabled in
                        settings.menuBarTidyEnabled = enabled
                        controller.preferencesChanged()
                        appState.menuBarTidyStatusItem.preferencesChanged()
                    }
                )
            )
            .disabled(!osOK)

            if !osOK {
                Text("這個 macOS 版本不支援選單列整理")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let status = controller.pauseReason.statusText {
                Label(status, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if settings.menuBarTidyEnabled {
                if accessibilityTrusted {
                    Label("輔助使用權限已授予", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Label("等待輔助使用權限…", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("打開輔助使用設定") {
                            MenuBarScanner.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }
                }
            }

            MenuBarTidyStatusItemToggle(
                isOn: Binding(
                    get: { settings.menuBarTidyStatusItemVisible },
                    set: { visible in
                        settings.menuBarTidyStatusItemVisible = visible
                        appState.menuBarTidyStatusItem.preferencesChanged()
                    }
                ),
                isEnabled: settings.menuBarTidyEnabled
            )
            .disabled(!settings.menuBarTidyEnabled)
            .accessibilityIdentifier("menubar-tidy-status-item-toggle")

            Text("關閉後選單列不顯示這個圖示；隱藏與 Dock 疊層照常運作。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if settings.menuBarTidyEnabled {
                let apps = hideableApps
                if apps.isEmpty {
                    Text("目前沒有可整理的選單列 App")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(apps, id: \.self) { bundleID in
                        Toggle(
                            bundleID,
                            isOn: Binding(
                                get: { settings.menuBarTidyHiddenBundleIDs.contains(bundleID) },
                                set: { hidden in
                                    controller.setHidden(bundleID, hidden: hidden)
                                }
                            )
                        )
                    }
                }
            }

            Text(
                "只要有 App 被藏，macOS 也會一併藏起專注模式、正在播放等系統圖示；通知中心打開時，被藏的圖示會暫時出現；macOS 更新後若不相容，會自動停止隱藏。選單列整理不能藏 Chorus 自己的圖示，要藏 Chorus 的某個圖示，請用該功能的『在選單列顯示…』開關。"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var osSupports: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    private var accessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    private var hideableApps: [String] {
        let own = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
        let hidden = Set(appState.settings.menuBarTidyHiddenBundleIDs)
        let known = Set(appState.settings.menuBarTidyKnownBundleIDs)
        let scanned = Set(appState.menuBarTidy.scannedBundleIDs)
        return Array(hidden.union(known).union(scanned))
            .filter { $0 != own && !Allowlist.isAppleProcess($0) }
            .sorted()
    }
}

/// Same checkbox style as Dock / window arrangement — not a blue SwiftUI Toggle.
struct MenuBarTidyStatusItemToggle: NSViewRepresentable {
    var isOn: Binding<Bool>
    var isEnabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isOn: isOn) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "在選單列顯示『選單列整理』圖示",
            target: context.coordinator,
            action: #selector(Coordinator.toggled(_:))
        )
        button.state = isOn.wrappedValue ? .on : .off
        button.isEnabled = isEnabled
        button.setAccessibilityIdentifier("menubar-tidy-status-item-toggle")
        button.setAccessibilityValue(isOn.wrappedValue ? "on" : "off")
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.isOn = isOn
        let desired: NSControl.StateValue = isOn.wrappedValue ? .on : .off
        if nsView.state != desired {
            nsView.state = desired
        }
        nsView.isEnabled = isEnabled
        nsView.setAccessibilityIdentifier("menubar-tidy-status-item-toggle")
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
