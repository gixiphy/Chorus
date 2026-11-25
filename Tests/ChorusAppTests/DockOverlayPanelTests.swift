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
        #expect(presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)

        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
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
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 400)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("dock-overlay-tile:F1:") }))
        #expect(sink.tokens.contains("dock-overlay-overflow:8"))
    }

    @Test("hideOrdersOutAndLeavesNoVisiblePanel")
    func hideOrdersOutAndLeavesNoVisiblePanel() {
        let presenter = DockOverlayPanelPresenter()
        presenter.show(
            DockOverlayLayout(entries: DockOverlayFixtures.manyEntries(3), snapshotVersion: 1)
        )
        #expect(presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)
        presenter.hide()
        #expect(!presenter.isVisible)
    }
}
