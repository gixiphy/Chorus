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
                content: DockOverlayView(layout: layout, onSelect: { _ in })
            )
        )
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F1:") }))
        #expect(sink.tokens.contains("dock-overlay-overflow:8"))
        // Every labeled F-key keeps its own probe prefix.
        for n in 1...12 {
            #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F\(n):") }))
        }
    }

    @Test("overflowAppsAndCountFitInsideFormalPanelBounds")
    func overflowAppsAndCountFitInsideFormalPanelBounds() throws {
        let presenter = DockOverlayPanelPresenter()
        // 30 apps → 12 labeled + 18 overflow; must not be clipped by the 900pt shell.
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(30),
            snapshotVersion: 1
        )
        #expect(layout.overflowCount == 18)
        presenter.show(layout)
        let panel = try #require(presenter.panelForTesting)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(presenter.isVisible)
        #expect(panel.isVisible)

        panel.layoutIfNeeded()
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        let content = try #require(panel.contentView)
        let panelBounds = content.bounds
        #expect(panelBounds.width <= 900 + 1)

        // Prefer AX identifiers; SwiftUI may not expose them on NSView — probe fallback below.
        let ids = AccessibilityRenderProbe.identifiers(in: content)
        let axTilesOK = (0..<18).allSatisfy { ids.contains("dock-overlay-overflow-tile-\($0)") }
        let axCountOK = ids.contains("dock-overlay-overflow-count")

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

        // If AppKit did not expose identifiers on NSView, fall back to probe + size.
        if overflowFrames.isEmpty || !axTilesOK || !axCountOK {
            let sink = ChorusRenderProbeSink()
            let host = NSHostingView(
                rootView: ChorusRenderProbeHost(
                    sink: sink,
                    content: DockOverlayView(layout: layout, onSelect: { _ in })
                )
            )
            host.frame = CGRect(origin: .zero, size: panelBounds.size)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            for index in 0..<18 {
                #expect(
                    sink.tokens.contains(where: {
                        $0.hasPrefix("dock-overlay-overflow-tile-\(index):")
                    })
                )
            }
            #expect(sink.tokens.contains("dock-overlay-overflow:18"))
            #expect(host.fittingSize.width <= 900 + 1)
            // Wrapping must grow height beyond a single overflow row (~80pt).
            #expect(host.fittingSize.height > 160)
        } else {
            #expect(overflowFrames.count == 18)
            for frame in overflowFrames {
                #expect(frame.maxX <= panelBounds.maxX + 2)
                #expect(frame.minX >= panelBounds.minX - 2)
                #expect(frame.maxY <= panelBounds.maxY + 2)
                #expect(frame.minY >= panelBounds.minY - 2)
            }
            let count = try #require(countFrame)
            #expect(count.maxX <= panelBounds.maxX + 2)
            #expect(count.minY >= panelBounds.minY - 2)
        }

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
