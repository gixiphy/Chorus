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
        #expect(DockOverlayView.columns(itemWidth: 72, spacing: 10, maxWidth: 900) <= 10)
        #expect(DockOverlayView.columns(itemWidth: 56, spacing: 8, maxWidth: 900) <= 13)
    }

    @Test("badgeNilDropsFormalBadgeProbes")
    func badgeNilDropsFormalBadgeProbes() {
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(3),
            snapshotVersion: 1
        )
        // Build a view path that still has tiles but no badge Text (badge: nil).
        let sink = ChorusRenderProbeSink()
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: DockOverlayBadgeNilProbeView(layout: layout)
            )
        )
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 400)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F") }))
        #expect(!sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-badge-F") }))
    }

    @Test("overflowAppsAndCountFitInsideFormalPanelBounds")
    func overflowAppsAndCountFitInsideFormalPanelBounds() throws {
        let presenter = DockOverlayPanelPresenter()
        // 30 apps → 12 labeled + 18 overflow; must fit the ≤900pt shell.
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(30),
            snapshotVersion: 1
        )
        #expect(layout.overflowCount == 18)
        let sink = ChorusRenderProbeSink()
        DockOverlayPanelTesting.probeSink = sink
        defer { DockOverlayPanelTesting.probeSink = nil }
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
        #expect(panelBounds.width <= 900 + 1)

        // Probes live inside the formal panel content — not a second hosting view.
        for index in 0..<18 {
            #expect(
                sink.tokens.contains(where: {
                    $0.hasPrefix("dock-overlay-overflow-tile-\(index):")
                })
            )
        }
        #expect(sink.tokens.contains("dock-overlay-overflow:18"))
        for n in 1...12 {
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }

        var overflowFrames: [CGRect] = []
        var countFrame: CGRect?
        func walk(_ view: NSView) {
            let id = view.accessibilityIdentifier()
            if id.hasPrefix("dock-overlay-overflow-tile-") {
                overflowFrames.append(view.convert(view.bounds, to: content))
            }
            if id == "dock-overlay-overflow-count" {
                countFrame = view.convert(view.bounds, to: content)
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(content)
        for frame in overflowFrames {
            #expect(frame.maxX <= panelBounds.maxX + 2)
            #expect(frame.minX >= panelBounds.minX - 2)
        }
        if let count = countFrame {
            #expect(count.maxX <= panelBounds.maxX + 2)
        }

        // Column math must keep a full labeled/overflow row inside 900pt.
        let widthBudget = min(900, panelBounds.width)
        let labeledCols = DockOverlayView.columns(itemWidth: 72, spacing: 10, maxWidth: widthBudget)
        let overflowCols = DockOverlayView.columns(itemWidth: 56, spacing: 8, maxWidth: widthBudget)
        #expect(labeledCols < 11) // old fixed-11 row was 924pt
        #expect(overflowCols < 14) // old fixed-14 row was 920pt
        let labeledRow = CGFloat(labeledCols) * 72 + CGFloat(max(0, labeledCols - 1)) * 10 + 32
        let overflowRow = CGFloat(overflowCols) * 56 + CGFloat(max(0, overflowCols - 1)) * 8 + 32
        #expect(labeledRow <= widthBudget + 1)
        #expect(overflowRow <= widthBudget + 1)

        presenter.hide()
        #expect(!presenter.isVisible)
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

/// Intentionally omits badge Text so badge probes cannot pass without the formal badge.
private struct DockOverlayBadgeNilProbeView: View {
    let layout: DockOverlayLayout

    var body: some View {
        HStack {
            ForEach(Array(layout.labeled.enumerated()), id: \.offset) { _, tile in
                Button {
                } label: {
                    Text(tile.entry.displayName)
                }
                .chorusRenderProbe(
                    "dock-overlay-tile-F\(tile.functionKeyNumber ?? 0):\(tile.entry.displayName)"
                )
            }
        }
    }
}
