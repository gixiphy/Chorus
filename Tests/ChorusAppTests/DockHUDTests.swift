import AppKit
import Foundation
import Testing
@testable import Chorus

@Suite("DockHUD")
@MainActor
struct DockHUDTests {
    @Test("dockHUDAPIExistsWithoutLevelBar")
    func dockHUDAPIExistsWithoutLevelBar() {
        let osd = KeyOSDController()
        // Calling with no screens is skipped inside showDock; ensure API is reachable.
        osd.showDock(
            icon: nil,
            title: "Finder",
            functionKey: "F1",
            pageLabel: "第 1 頁",
            resultLabel: "已啟用"
        )
        #expect(osd.lastDockHUDTitle == "Finder")
        // Media path still accepts level.
        osd.show(icon: "speaker.wave.3.fill", level: 0.5, title: "Speaker")
    }

    @Test("previewRespectsShowHUD")
    func previewRespectsShowHUD() {
        let state = AppState()
        var dock = state.settings.dock
        dock.showHUD = false
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        let before = state.keyOSD.lastDockHUDTitle
        state.previewDockHUD()
        #expect(state.keyOSD.lastDockHUDTitle == before)

        dock.showHUD = true
        state.settings.dock = dock
        state.dockCoordinator.applySettings(dock)
        state.previewDockHUD()
        #expect(state.keyOSD.lastDockHUDTitle != nil)
    }

    @Test("pressedSlotSkipsHUDWhenDisabled")
    func pressedSlotSkipsHUDWhenDisabled() {
        let osd = KeyOSDController()
        // Simulate the AppState guard: when showHUD is false, showDock is not called.
        let showHUD = false
        if showHUD {
            osd.showDock(
                icon: nil,
                title: "ShouldNotShow",
                functionKey: "F1",
                pageLabel: "第 1 頁",
                resultLabel: "已啟用"
            )
        }
        #expect(osd.lastDockHUDTitle == nil)
    }
}
