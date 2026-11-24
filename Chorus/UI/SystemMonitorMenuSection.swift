import ChorusCore
import SwiftUI

struct SystemMonitorMenuSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.systemMonitorPreferences.enabled {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                SystemMonitorDetailView(
                    enabled: true,
                    sectionExpanded: appState.systemMonitorPreferences.sectionExpanded,
                    metrics: appState.systemMonitorPreferences.configuration.enabledMetrics,
                    snapshot: appState.systemMonitor.snapshot,
                    smcEnabled: appState.systemMonitorPreferences.smcEnabled,
                    smcUnavailable: appState.systemMonitor.smcUnavailable,
                    smcUnavailableReason: appState.systemMonitor.snapshot?.smcUnavailable,
                    showPeerSummaries: appState.systemMonitorPreferences.showPeerSummaries,
                    peers: peerRows(),
                    onToggleExpanded: {
                        appState.systemMonitorPreferences.sectionExpanded.toggle()
                        appState.systemMonitor.preferencesChanged()
                    },
                    showsFooter: false
                )
            }
        }
    }

    private func peerRows()
        -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)]
    {
        let names = Dictionary(
            uniqueKeysWithValues: appState.pairedPeers.peers.map { ($0.peerID, $0.deviceName) }
        )
        return appState.peerSystemSummaries.active.map { entry in
            (
                peerID: entry.peerID,
                deviceName: names[entry.peerID] ?? entry.peerID,
                summary: entry.summary,
                ageSeconds: entry.ageSeconds
            )
        }
    }
}

#if DEBUG
#Preview("系統狀態選單") {
    SystemMonitorMenuSection()
        .environment(AppState())
        .frame(width: 280)
        .padding()
}
#endif
