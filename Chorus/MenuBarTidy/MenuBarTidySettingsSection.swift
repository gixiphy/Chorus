import AppKit
import ApplicationServices
import ChorusCore
import MenuBarTidyKit
import SwiftUI

struct MenuBarTidySettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var helpersExpanded = false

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
                let entries = hideableEntries
                let primary = entries.filter { !$0.isHelper }
                let helpers = entries.filter(\.isHelper)
                if entries.isEmpty {
                    Text("目前沒有可整理的選單列 App")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(primary) { entry in
                        hideToggle(for: entry, controller: controller, settings: settings)
                    }
                    if !helpers.isEmpty {
                        DisclosureGroup(isExpanded: $helpersExpanded) {
                            ForEach(helpers) { entry in
                                hideToggle(for: entry, controller: controller, settings: settings)
                            }
                        } label: {
                            Text("輔助程式與背景項目（\(helpers.count)）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("menubar-tidy-helpers-group")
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

    @ViewBuilder
    private func hideToggle(
        for entry: MenuBarTidyAppEntry,
        controller: MenuBarTidyController,
        settings: SettingsStore
    ) -> some View {
        Toggle(isOn: Binding(
            get: { settings.menuBarTidyHiddenBundleIDs.contains(entry.bundleID) },
            set: { hidden in
                controller.setHidden(entry.bundleID, hidden: hidden)
            }
        )) {
            HStack(spacing: 8) {
                Image(nsImage: entry.icon)
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(entry.name)
                    .lineLimit(1)
            }
        }
        .accessibilityIdentifier("menubar-tidy-app-\(entry.bundleID)")
        .help(entry.bundleID)
    }

    private var osSupports: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    private var accessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    private var hideableEntries: [MenuBarTidyAppEntry] {
        let own = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
        let hidden = Set(appState.settings.menuBarTidyHiddenBundleIDs)
        let known = Set(appState.settings.menuBarTidyKnownBundleIDs)
        let scanned = Set(appState.menuBarTidy.scannedBundleIDs)
        return Array(hidden.union(known).union(scanned))
            .filter { $0 != own && !Allowlist.isAppleProcess($0) }
            .map(MenuBarTidyAppEntry.init(bundleID:))
            .sorted { lhs, rhs in
                if lhs.isHelper != rhs.isHelper { return !lhs.isHelper && rhs.isHelper }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }
}

/// One hideable menu-bar app row: prefer localized name + icon over raw bundle id.
struct MenuBarTidyAppEntry: Identifiable {
    var bundleID: String
    var name: String
    var icon: NSImage
    var isHelper: Bool

    var id: String { bundleID }

    init(bundleID: String) {
        self.bundleID = bundleID
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        let appURL = running?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        if let running, let localized = running.localizedName, !localized.isEmpty {
            self.name = localized
        } else if let url = appURL {
            self.name = FileManager.default.displayName(atPath: url.path)
        } else if let tail = bundleID.split(separator: ".").last {
            self.name = String(tail)
        } else {
            self.name = bundleID
        }

        if let running, let icon = running.icon {
            self.icon = icon
        } else if let url = appURL {
            self.icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            self.icon = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 18, height: 18))
        }

        // Primary list keeps .regular and .accessory (menu-bar / LSUIElement apps).
        // Only true background items collapse: .prohibited, LoginItems path, or an
        // obvious "Helper" display name — never "anything that is not .regular".
        self.isHelper = Self.isBackgroundHelper(
            activationPolicy: running?.activationPolicy,
            bundlePath: appURL?.path,
            displayName: self.name
        )
    }

    /// Pure classifier for primary vs secondary (helpers) rows.
    static func isBackgroundHelper(
        activationPolicy: NSApplication.ActivationPolicy?,
        bundlePath: String?,
        displayName: String
    ) -> Bool {
        if activationPolicy == .prohibited { return true }
        if let bundlePath, bundlePath.contains("/LoginItems/") { return true }
        if nameLooksLikeHelper(displayName) { return true }
        return false
    }

    /// Display name is clearly a helper (e.g. "Helper", "Foo Helper", "Foo Helper (GPU)").
    static func nameLooksLikeHelper(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(
            of: #"\bHelper\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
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
