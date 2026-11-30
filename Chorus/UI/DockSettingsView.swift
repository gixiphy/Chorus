import AppKit
import ChorusCore
import SwiftUI

struct DockSettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = appState.settings
        Form {
            DockOverlaySettingsSection()

            Section {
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
                .accessibilityIdentifier("dock-menu-bar-icon-toggle")
                Text("關閉後選單列不顯示這個圖示；Dock 疊層仍可用快捷鍵叫出。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("對應預覽") {
                let layout = DockOverlayLayout(
                    entries: appState.dockCoordinator.overlayEntries,
                    snapshotVersion: appState.dockCoordinator.catalog.snapshot.version
                )
                if layout.labeled.isEmpty && layout.overflow.isEmpty {
                    Text("尚無固定 App").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(layout.labeled.enumerated()), id: \.offset) { _, tile in
                        let label = tile.shortcut?.badgeLabel ?? "—"
                        LabeledContent(label) {
                            Text(tile.entry.displayName)
                                .foregroundStyle(
                                    tile.entry.availability == .unavailable ? .secondary : .primary
                                )
                        }
                    }
                    if layout.overflowCount > 0 {
                        Text("另有 \(layout.overflowCount) 個 App 未標快捷鍵")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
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
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 420)
    }

    private func reloadSummary(_ reload: (pinned: Int, running: Int, at: Date)) -> String {
        let time = reload.at.formatted(date: .omitted, time: .standard)
        return "已讀取 固定 \(reload.pinned)、執行中 \(reload.running)（\(time)）"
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
