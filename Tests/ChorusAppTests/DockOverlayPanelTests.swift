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
        #expect(presenter.isVisible == (panel?.isVisible == true))
        #expect(presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)
        #expect(panel?.isVisible != true)
    }

    @Test("rendersFunctionKeyBadgesAndOverflowCount")
    func rendersFunctionKeyBadgesAndOverflowCount() {
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(25),
            snapshotVersion: 1
        )
        #expect(layout.labeled.count == 22)
        #expect(layout.overflowCount == 3)
        let sink = ChorusRenderProbeSink()
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: DockOverlayView(layout: layout, onSelect: { _ in })
            )
        )
        host.frame = CGRect(origin: .zero, size: DockOverlayPanelPresenter.fixedContentSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-F1:") }))
        #expect(sink.tokens.contains("dock-overlay-overflow:3"))
        for n in 1...12 {
            #expect(sink.tokens.contains("dock-overlay-badge-F\(n)"))
        }
    }

    @Test("panelSizeAndCenterIndependentOfFrontmostApp")
    func panelSizeAndCenterIndependentOfFrontmostApp() throws {
        let presenter = DockOverlayPanelPresenter()
        defer { presenter.hide() }
        let screen = try #require(DockOverlayPanelPresenter.screenUnderCursor())
        let visible = screen.visibleFrame

        for count in [3, 25] {
            let layout = DockOverlayLayout(
                entries: DockOverlayFixtures.manyEntries(count),
                snapshotVersion: UInt64(count)
            )
            presenter.show(layout)
            let panel = try #require(presenter.panelForTesting)
            panel.layoutIfNeeded()
            #expect(abs(panel.frame.width - DockOverlayPanelPresenter.fixedContentSize.width) < 1.0)
            #expect(abs(panel.frame.height - DockOverlayPanelPresenter.fixedContentSize.height) < 1.0)
            #expect(abs(panel.frame.midX - visible.midX) < 1.5)
            #expect(abs(panel.frame.midY - visible.midY) < 1.5)
        }
    }
}
