import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// §5.4 style evidence. First commit on baseline only writes *before* PNGs;
/// product code is unchanged. After PNGs land with the style commits.
@Suite("SystemMonitorStyleRender")
@MainActor
struct SystemMonitorStyleRenderTests {
    @Test("beforeStatusItemRendersNonEmptyPNG")
    func beforeStatusItemRendersNonEmptyPNG() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        let config = SystemMonitorStyleFixtures.statusItemConfiguration()
        let image = SystemMonitorStyleFixtures.renderStatusTitleString(
            snapshot: snapshot,
            configuration: config,
            appearance: .aqua
        )
        #expect(image.size.width > 10)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        try SystemMonitorStyleFixtures.writePNG(
            image,
            to: dir.appendingPathComponent("before-statusitem.png")
        )
    }

    @Test("beforePanelRendersLightAndDark")
    func beforePanelRendersLightAndDark() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: SystemMonitorStyleFixtures.panelMetrics,
            snapshot: snapshot,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onToggleExpanded: nil,
            onOpenSettings: {},
            showsFooter: true
        )

        for (appearance, name) in [
            (NSAppearance.Name.aqua, "before-panel-light.png"),
            (NSAppearance.Name.darkAqua, "before-panel-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                view,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 480),
                appearance: appearance
            )
            #expect(image.size.width >= SystemMonitorPanelDesign.panelWidth - 1)
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }
    }

    @Test("beforeMainMenuRendersAndFitsWidth")
    func beforeMainMenuRendersAndFitsWidth() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        // Test AppState: XCTest host skips cloud backup tick (e138544).
        let state = AppState()
        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.appearance = NSAppearance(named: .aqua)
        let fitting = hosting.fittingSize
        // Baseline still embeds the 320pt panel in a 300pt menu — width can exceed 300.
        // We still capture PNG evidence; the slim-menu commit will assert <= 300.
        hosting.frame = NSRect(
            x: 0,
            y: 0,
            width: max(300, fitting.width),
            height: max(200, min(fitting.height, 800))
        )
        hosting.layoutSubtreeIfNeeded()

        let image = SystemMonitorStyleFixtures.imageFromView(hosting)

        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        try SystemMonitorStyleFixtures.writePNG(
            image,
            to: dir.appendingPathComponent("before-main-menu.png")
        )
        // Record baseline overflow for the composition tests that follow.
        #expect(fitting.width > 0)
    }
}
