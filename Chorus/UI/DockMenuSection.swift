import ChorusCore
import SwiftUI

struct DockMenuSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Section("Dock") {
            Button("Dock 與 Touch Bar…") {
                // Settings sheet is opened from SettingsView; menu offers a reload/pause surface.
                appState.openDockSettingsRequested = true
            }
            Button("重新讀取 Dock") {
                appState.dockCoordinator.reloadCatalog()
            }
            if appState.dockCoordinator.manuallyPaused {
                Button("恢復 Touch Bar") {
                    appState.dockCoordinator.resumeTouchBarManually()
                }
            } else {
                Button("暫停 Touch Bar") {
                    appState.dockCoordinator.pauseTouchBarManually()
                }
            }
            Button("上一頁") {
                let page = max(0, appState.dockCoordinator.shortcutPageIndex - 1)
                appState.dockCoordinator.setShortcutPage(page)
                appState.dockCoordinator.commitPendingPage()
            }
            Button("下一頁") {
                let page = appState.dockCoordinator.shortcutPageIndex + 1
                appState.dockCoordinator.setShortcutPage(page)
                appState.dockCoordinator.commitPendingPage()
            }
        }
    }
}
