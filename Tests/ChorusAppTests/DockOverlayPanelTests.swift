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

    @Test("rendersQWERTYBadgesAndOverflowCount")
    func rendersQWERTYBadgesAndOverflowCount() {
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(40),
            snapshotVersion: 1
        )
        #expect(layout.labeled.count == 36)
        #expect(layout.overflowCount == 4)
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
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-K1:") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile-Kq:") }))
        #expect(sink.tokens.contains("dock-overlay-overflow:4"))
        #expect(sink.tokens.contains("dock-overlay-badge-1"))
        #expect(sink.tokens.contains("dock-overlay-badge-q"))
        #expect(sink.tokens.contains("dock-overlay-badge-a"))
        #expect(sink.tokens.contains("dock-overlay-badge-z"))
        #expect(sink.tokens.contains("dock-overlay-badge-m"))
    }

    @Test("badgesFollowQWERTYOnFormalPanel")
    func badgesFollowQWERTYOnFormalPanel() {
        let presenter = DockOverlayPanelPresenter()
        defer { presenter.hide() }
        let sink = ChorusRenderProbeSink()
        DockOverlayPanelTesting.probeSink = sink
        defer { DockOverlayPanelTesting.probeSink = nil }
        let layout = DockOverlayLayout(
            entries: DockOverlayFixtures.manyEntries(40),
            snapshotVersion: 1
        )
        presenter.show(layout)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains("dock-overlay-badge-q"))
        #expect(sink.tokens.contains("dock-overlay-badge-a"))
        #expect(sink.tokens.contains("dock-overlay-badge-z"))
        #expect(!sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-badge-F") }))
        // 37th has no badge
        #expect(sink.tokens.contains("dock-overlay-overflow-badge-0:"))
    }

    @Test("panelSizeAndCenterIndependentOfFrontmostApp")
    func panelSizeAndCenterIndependentOfFrontmostApp() throws {
        let presenter = DockOverlayPanelPresenter()
        defer { presenter.hide() }
        let screen = try #require(DockOverlayPanelPresenter.screenUnderCursor())
        let visible = screen.visibleFrame

        for count in [1, 22, 36, 40] {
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
            #expect(DockOverlayPanelPresenter.fixedContentSize == CGSize(width: 888, height: 520))
        }
    }
}
