import AppKit
import ChorusCore
import SwiftUI

struct DockMenuSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Section("Dock") {
            Button("Dock 與 Touch Bar…") {
                appState.openDockSettingsRequested = true
                NSApp.activate(ignoringOtherApps: true)
                if #available(macOS 14.0, *) {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } else {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                }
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
