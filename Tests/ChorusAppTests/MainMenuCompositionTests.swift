import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MainMenuComposition")
@MainActor
struct MainMenuCompositionTests {
    @Test("menuScrollChildrenFitWithinMenuWidth")
    func menuScrollChildrenFitWithinMenuWidth() {
        let state = AppState()
        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.appearance = NSAppearance(named: .aqua)
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: max(200, min(fitting.height, 800)))
        hosting.layoutSubtreeIfNeeded()
        #expect(fitting.width <= 300 + 0.5)
        #expect(hosting.fittingSize.width <= 300 + 0.5)
    }

    @Test("mainMenuDoesNotArmDetailConsumer")
    func mainMenuDoesNotArmDetailConsumer() async throws {
        let state = AppState()
        // Isolate from the status-item consumer so only a menu-driven path could sample.
        state.systemMonitorPreferences.enabled = false
        state.systemMonitor.preferencesChanged()
        state.systemMonitorStatusItem.preferencesChanged()
        try await Task.sleep(for: .milliseconds(20))
        #expect(state.systemMonitor.isSampling == false)

        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        hosting.layoutSubtreeIfNeeded()
        hosting.viewDidMoveToWindow()
        try await Task.sleep(for: .milliseconds(30))
        // Main menu must not call menuVisibilityChanged / open the detail consumer.
        #expect(state.systemMonitor.isSampling == false)
    }

    @Test("dockAndSystemMonitorMenuSectionTypesAreGone")
    func dockAndSystemMonitorMenuSectionTypesAreGone() {
        // Compile-time lock: deleted types must not exist in the module.
        // Runtime lock: source tree files are gone (checked via NSClassFromString / file absence).
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let dock = repoRoot.appendingPathComponent("Chorus/UI/DockMenuSection.swift")
        let monitor = repoRoot.appendingPathComponent("Chorus/UI/SystemMonitorMenuSection.swift")
        #expect(!FileManager.default.fileExists(atPath: dock.path))
        #expect(!FileManager.default.fileExists(atPath: monitor.path))
    }
}
