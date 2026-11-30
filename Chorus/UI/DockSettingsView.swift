import AppKit
import ChorusCore
import SwiftUI

struct DockSettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = appState.settings
        Form {
            DockOverlaySettingsSection()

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
