import AppKit
import ChorusCore
import SwiftUI
import Testing
@testable import Chorus

@Suite("DockOverlayPanel")
@MainActor
struct DockOverlayPanelTests {
    @Test("panelIsNonActivatingAndJoinsAllSpaces")
    func panelIsNonActivatingAndJoinsAllSpaces() {
        let presenter = DockOverlayPanelPresenter()
        let layout = DockOverlayLayout(
            entries: [DockOverlayFixtures.entry("Finder")],
            snapshotVersion: 1
        )
        presenter.show(layout)
        let panel = presenter.panelForTesting
        #expect(panel != nil)
        #expect(panel?.styleMask.contains(.nonactivatingPanel) == true)
        #expect(panel?.collectionBehavior.contains(.canJoinAllSpaces) == true)
        // Visibility must reflect the real panel, not a free-standing bool.
        #expect(presenter.isVisible == (panel?.isVisible == true))
        #expect(presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)
        #expect(panel?.isVisible != true)
    }

    @Test("rendersFunctionKeyBadgesAndOverflowCount")
    func rendersFunctionKeyBadgesAndOverflowCount() {
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(20),
            snapshotVersion: 1
        )
        #expect(layout.labeled.count == 12)
        #expect(layout.overflowCount == 8)
        let sink = ChorusRenderProbeSink()
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: DockOverlayView(layout: layout, maxContentWidth: 900, onSelect: { _ in })
            )
        )
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F1:") }))
        #expect(sink.tokens.contains("dock-overlay-overflow:8"))
        // Badge probes — nil badge must drop these (tile probe alone is not enough).
        for n in 1...12 {
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }
    }

    @Test("overflowAppsAndCountFitInsideFormalPanelBounds")
    func overflowAppsAndCountFitInsideFormalPanelBounds() throws {
        let presenter = DockOverlayPanelPresenter()
        // 30 apps → 12 labeled + 18 overflow; shell width fixed at 900pt.
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(30),
            snapshotVersion: 1
        )
        #expect(layout.labeled.count == 12)
        #expect(layout.overflowCount == 18)
        let sink = ChorusRenderProbeSink()
        DockOverlayPanelTesting.probeSink = sink
        DockOverlayPanelTesting.reportedFrames = [:]
        DockOverlayPanelTesting.forcedMaxWidth = 900
        defer {
            DockOverlayPanelTesting.probeSink = nil
            DockOverlayPanelTesting.reportedFrames = [:]
            DockOverlayPanelTesting.forcedMaxWidth = nil
        }
        presenter.show(layout)
        let panel = try #require(presenter.panelForTesting)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(presenter.isVisible)
        #expect(panel.isVisible)

        panel.layoutIfNeeded()
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        let content = try #require(panel.contentView)
        let panelBounds = content.bounds
        // Acceptance: proposed width is exactly 900pt.
        #expect(abs(panelBounds.width - 900) < 0.5)

        // Probes live inside the formal panel content — not a second hosting view.
        for n in 1...12 {
            #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F\(n):") }))
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }
        for index in 0..<18 {
            #expect(
                sink.tokens.contains(where: {
                    $0.hasPrefix("dock-overlay-overflow-tile-\(index):")
                })
            )
            // Each overflow tile's own badge token must be empty — not a deduped set of 12.
            #expect(sink.tokens.contains("dock-overlay-overflow-badge-\(index):"))
        }
        #expect(sink.tokens.contains("dock-overlay-overflow:18"))

        // Frames reported by the formal panel's own GeometryReader — not columns helper.
        // Missing any of 12 + 18 + 1 frames is failure; empty / nil must not be skipped.
        // Any edge past panel bounds by > 0 must fail — no 2pt slack.
        let frames = DockOverlayPanelTesting.reportedFrames
        #expect(frames.count >= 12 + 18 + 1)
        for n in 1...12 {
            let frame = try #require(frames["dock-overlay-tile-F\(n)"])
            #expect(frame.maxX <= panelBounds.width)
            #expect(frame.minX >= 0)
            #expect(frame.maxY <= panelBounds.height)
            #expect(frame.minY >= 0)
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }
        for index in 0..<18 {
            let frame = try #require(frames["dock-overlay-overflow-tile-\(index)"])
            #expect(frame.maxX <= panelBounds.width)
            #expect(frame.minX >= 0)
            #expect(frame.maxY <= panelBounds.height)
            #expect(frame.minY >= 0)
            #expect(sink.tokens.contains("dock-overlay-overflow-badge-\(index):"))
        }
        let count = try #require(frames["dock-overlay-overflow-count"])
        #expect(count.maxX <= panelBounds.width)
        #expect(count.minX >= 0)
        #expect(count.maxY <= panelBounds.height)
        #expect(count.minY >= 0)

        presenter.hide()
        #expect(!presenter.isVisible)
    }

    @Test("formalNilBadgeDropsFKeyBadgeProbes")
    func formalNilBadgeDropsFKeyBadgeProbes() {
        // Formal overflow path passes badge: nil — each overflow tile reports an empty badge.
        // Changing badge: nil → "F1" flips dock-overlay-overflow-badge-N: to …:F1 and fails.
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(15),
            snapshotVersion: 1
        )
        #expect(layout.labeled.count == 12)
        #expect(layout.overflowCount == 3)
        let sink = ChorusRenderProbeSink()
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: DockOverlayView(layout: layout, maxContentWidth: 900, onSelect: { _ in })
            )
        )
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        for n in 1...12 {
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }
        for index in 0..<3 {
            #expect(
                sink.tokens.contains(where: {
                    $0.hasPrefix("dock-overlay-overflow-tile-\(index):")
                })
            )
            // Per-tile empty badge — do not collapse to a unique-token count of 12.
            #expect(sink.tokens.contains("dock-overlay-overflow-badge-\(index):"))
            #expect(!sink.tokens.contains("dock-overlay-overflow-badge-\(index):F1"))
        }
    }

    @Test("hideOrdersOutAndLeavesNoVisiblePanel")
    func hideOrdersOutAndLeavesNoVisiblePanel() {
        let presenter = DockOverlayPanelPresenter()
        presenter.show(
            DockOverlayLayout(entries: DockOverlayFixtures.manyEntries(3), snapshotVersion: 1)
        )
        #expect(presenter.isVisible)
        #expect(presenter.panelForTesting?.isVisible == true)
        presenter.hide()
        #expect(!presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)
    }
}
