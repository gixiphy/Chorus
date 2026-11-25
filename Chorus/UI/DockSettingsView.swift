import AppKit
import ChorusCore
import SwiftUI

struct DockSettingsView: View {
    @Environment(AppState.self) private var appState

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

/// Write the formal §7 Dock status-item Toggle Binding (not coordinator alone).
@MainActor
enum DockStatusItemToggleTesting {
    static var set: ((Bool) -> Void)?
}
