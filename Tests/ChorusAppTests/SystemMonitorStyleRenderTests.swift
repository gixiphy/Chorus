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
        hosting.frame = NSRect(
            x: 0,
            y: 0,
            width: max(300, fitting.width),
            height: max(200, min(fitting.height, 800))
        )
        hosting.layoutSubtreeIfNeeded()

        let image = SystemMonitorStyleFixtures.imageFromView(hosting)

        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        // Keep writing before PNG only if missing (first commit evidence).
        let beforeURL = dir.appendingPathComponent("before-main-menu.png")
        if !FileManager.default.fileExists(atPath: beforeURL.path) {
            try SystemMonitorStyleFixtures.writePNG(image, to: beforeURL)
        }
        #expect(fitting.width <= 300 + 0.5)
    }

    @Test("afterStatusItemAndPanelAndWidgetRender")
    func afterStatusItemAndPanelAndWidgetRender() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<24 {
            history.append(snapshot, at: start.addingTimeInterval(Double(i) * 300))
        }

        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snapshot,
            configuration: SystemMonitorStyleFixtures.statusItemConfiguration(),
            smcCelsius: nil
        )
        #expect(columns.count == 4)

        for (appearance, name) in [
            (NSAppearance.Name.aqua, "after-statusitem-light.png"),
            (NSAppearance.Name.darkAqua, "after-statusitem-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                SystemMonitorStatusItemView(columns: columns),
                appearance: appearance
            )
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }

        let panel = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: SystemMonitorStyleFixtures.panelMetrics,
            snapshot: snapshot,
            history: history,
            panelExpanded: .constant([.cpu, .memory]),
            updateIntervalSeconds: 2,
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
            (NSAppearance.Name.aqua, "after-panel-light.png"),
            (NSAppearance.Name.darkAqua, "after-panel-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                panel,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 520),
                appearance: appearance
            )
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }

        let widget = SystemMonitorDesktopWidgetView(
            snapshot: snapshot,
            metrics: [.cpu, .memory, .network],
            history: history
        )
        let widgetImage = SystemMonitorStyleFixtures.renderView(widget, appearance: .darkAqua)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(widgetImage))
        try SystemMonitorStyleFixtures.writePNG(
            widgetImage,
            to: dir.appendingPathComponent("after-widget.png")
        )

        let state = AppState()
        let menuImage = SystemMonitorStyleFixtures.renderView(
            MenuBarView().environment(state),
            size: CGSize(width: 300, height: 400)
        )
        #expect(menuImage.size.width <= 300 + 0.5)
        try SystemMonitorStyleFixtures.writePNG(
            menuImage,
            to: dir.appendingPathComponent("after-main-menu.png")
        )
    }
}
