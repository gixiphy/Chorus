import AppKit
import ChorusCore
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorPanelStatusColor")
struct SystemMonitorPanelStatusColorTests {
    @Test("P-1 cpu headline uses critical palette; network stays labelColor")
    func p1PanelHeadlineColors() throws {
        let levels = SystemMonitorStatusLevels(
            cpu: .critical,
            gpu: .unavailable,
            memory: .unavailable,
            disk: .unavailable
        )
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.cpu, .network],
            snapshot: SystemMonitorSnapshot(
                cpu: 95,
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500)
            ),
            statusLevels: levels,
            panelExpanded: .constant([]),
            updateIntervalSeconds: 2,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: []
        )
        let hosting = NSHostingView(rootView: view.frame(width: 360, height: 420))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 360, height: 420)
        )
        defer { window.close() }
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hosting.layoutSubtreeIfNeeded()
        }

        let cpuField = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-cpu", in: hosting)
        )
        let networkField = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-network", in: hosting)
        )
        let expectedCritical = try #require(SystemMonitorStatusPalette.panelNSColor(.critical))
        #expect(cpuField.textColor != .labelColor)
        let cpuRGB = (cpuField.textColor ?? .clear).usingColorSpace(.deviceRGB)
        let expectedRGB = expectedCritical.usingColorSpace(.deviceRGB)
        #expect(abs((cpuRGB?.redComponent ?? -1) - (expectedRGB?.redComponent ?? -2)) < 0.02)
        #expect(abs((cpuRGB?.greenComponent ?? -1) - (expectedRGB?.greenComponent ?? -2)) < 0.02)
        #expect(abs((cpuRGB?.blueComponent ?? -1) - (expectedRGB?.blueComponent ?? -2)) < 0.02)
        #expect(networkField.textColor == .labelColor)
    }
}
