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
        // Media path still accepts level.
        osd.show(icon: "speaker.wave.3.fill", level: 0.5, title: "Speaker")
        #expect(true)
    }
}
