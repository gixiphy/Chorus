import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Expanded rows hide the header's right-hand summary (detail already shows it);
/// collapsed rows keep it. Left icon / label / trend stay in both states.
@Suite("SystemMonitorPanelHideHeader", .serialized)
@MainActor
struct SystemMonitorPanelHideHeaderTests {
    private static let allModules = Set(SystemMonitorConfiguration.defaultPanelModuleOrder)
    private static let rowIDs = [
        "cpu", "gpu", "memory", "disk", "network", "battery", "thermal", "processes",
    ]
    private static let sparkIDs = [
        "cpu", "gpu", "memory", "disk", "network", "battery", "thermal",
    ]

    private static func history() -> SystemMonitorHistory {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let wave: [Double] = [10, 18, 30, 22, 40, 35, 52, 44, 28, 33, 47, 38]
        for (i, v) in wave.enumerated() {
            let at = start.addingTimeInterval(Double(i))
            history.append(.cpu, v, at: at)
            history.append(.gpu, v / 2, at: at)
            history.append(.memoryUsed, 8 + v / 20, at: at)
            history.append(.diskFree, 180 + v / 10, at: at)
            history.append(.netDown, v * 50_000, at: at)
            history.append(.netUp, v * 8_000, at: at)
            history.append(.battery, 90 - Double(i), at: at)
            history.append(.thermal, Double(i % 2), at: at)
            history.append(.tempC, 48 + v / 10, at: at)
        }
        return history
    }

    private static func snapshot() -> SystemMonitorSnapshot {
        var snap = SystemMonitorStyleFixtures.snapshot(includeSMC: true)
        snap.taskCounts = SystemTaskCounts(threads: 2_400, tasks: 612)
        return snap
    }

    private static func view(
        expanded: Set<SystemMonitorMetric>,
        snapshot: SystemMonitorSnapshot = snapshot(),
        maxScrollHeight: CGFloat = 900
    ) -> SystemMonitorDetailView {
        SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: allModules,
            panelModuleOrder: SystemMonitorConfiguration.defaultPanelModuleOrder,
            snapshot: snapshot,
            history: history(),
            panelExpanded: .constant(expanded),
            smcEnabled: true,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: true,
            maxScrollHeight: maxScrollHeight
        )
    }

    private static func host(
        _ view: SystemMonitorDetailView,
        appearance: NSAppearance.Name = .aqua,
        height: CGFloat = 700,
        fitHeight: Bool = false
    ) async -> (NSHostingView<AnyView>, NSWindow) {
        let hosting = NSHostingView(rootView: AnyView(view.background(ChorusPanelChrome.fill)))
        hosting.appearance = NSAppearance(named: appearance)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: height)
        )
        window.appearance = NSAppearance(named: appearance)
        for _ in 0..<20 {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        if fitHeight {
            let fitting = hosting.fittingSize.height
            if fitting.isFinite, fitting > 1 {
                window.setContentSize(CGSize(width: SystemMonitorPanelDesign.panelWidth, height: ceil(fitting)))
                hosting.frame = NSRect(x: 0, y: 0, width: SystemMonitorPanelDesign.panelWidth, height: ceil(fitting))
                for _ in 0..<10 {
                    hosting.layoutSubtreeIfNeeded()
                    hosting.displayIfNeeded()
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(15))
                }
            }
        }
        return (hosting, window)
    }

    private static func expectedHeadlines(_ snap: SystemMonitorSnapshot) -> [String: String] {
        [
            "cpu": SystemMonitorFormatting.percent(snap.cpu ?? .nan),
            "gpu": SystemMonitorFormatting.percent(18),
            "memory": SystemMonitorFormatting.bytes(snap.memory?.usedBytes ?? 0),
            "disk": SystemMonitorFormatting.bytes(snap.disk?.availableBytes ?? 0),
            "network": SystemMonitorDetailView.networkHeadline(snap.network ?? NetworkRate(downBytesPerSecond: 0, upBytesPerSecond: 0)),
            "battery": "76%",
            "thermal": "正常 · 最高 52°C",
            "processes": SystemMonitorDetailStrings.processRunning(612),
        ]
    }

    private static func assertLeftSidePresent(in hosting: NSView, context: String) {
        for id in rowIDs {
            #expect(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-\(id)", in: hosting) != nil,
                "\(context): missing label \(id)"
            )
        }
        for id in sparkIDs {
            #expect(
                AccessibilityRenderProbe.firstView(withIdentifier: "monitor-sparkline-\(id)", in: hosting) != nil,
                "\(context): missing sparkline \(id)"
            )
        }
        // Process counts have no trend column.
        #expect(
            !AccessibilityRenderProbe.containsIdentifier("monitor-sparkline-processes", in: hosting),
            "\(context): processes must not gain a sparkline"
        )
    }

    // MARK: - Pure logic

    @Test("Headline visibility follows expansion: expanded hides, collapsed and fixed-open show")
    func headlineVisibilityLogic() {
        #expect(SystemMonitorDetailView.showsHeadline(expanded: true) == false)
        #expect(SystemMonitorDetailView.showsHeadline(expanded: false) == true)
        #expect(SystemMonitorDetailView.showsHeadline(expanded: nil) == true)
    }

    // MARK: - Rendered panel

    @Test("Expanded modules keep labels, trends and the process task count")
    func expandedKeepsOnlyProcessHeadline() async throws {
        let expanded = Set(SystemMonitorPanelLayout.rows(
            order: SystemMonitorConfiguration.defaultPanelModuleOrder,
            enabledMetrics: Self.allModules, smcEnabled: true
        ).compactMap(\.metric))
        let (hosting, window) = await Self.host(Self.view(expanded: expanded))
        defer { window.close() }
        for id in Self.rowIDs where id != "processes" {
            #expect(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(id)", in: hosting) == nil,
                "expanded headline must be absent: \(id)"
            )
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-processes", in: hosting
        ) == SystemMonitorDetailStrings.processRunning(612))
        Self.assertLeftSidePresent(in: hosting, context: "expanded")
        // Detail still drawn under expanded headers.
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-detail-下行", in: hosting
        ) != nil, "network detail must remain when expanded")
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-detail-cached", in: hosting
        ) != nil, "memory detail must remain when expanded")
    }

    @Test("All rows show header summary when collapsed")
    func collapsedShowsAllHeadlines() async throws {
        let snap = Self.snapshot()
        let expected = Self.expectedHeadlines(snap)
        let (hosting, window) = await Self.host(Self.view(expanded: [], snapshot: snap))
        defer { window.close() }
        for id in Self.rowIDs {
            let field = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(id)", in: hosting),
                "collapsed headline missing: \(id)"
            )
            #expect(field.stringValue == expected[id], "\(id) want \(expected[id] ?? "?") got \(field.stringValue)")
            #expect(!field.stringValue.isEmpty, "\(id) headline empty when collapsed")
        }
        Self.assertLeftSidePresent(in: hosting, context: "collapsed")
    }

    @Test("溫度 header summary hides after expanding 溫度 and returns after collapsing")
    func thermalHeadlineFollowsExpansion() async throws {
        // Pressing a module uses the shared expanded binding; the test hosts are
        // .constant, so expansion is driven by hosting each state (same binding
        // value a press would write) and the headline is checked in each state.
        let (collapsed, collapsedWindow) = await Self.host(Self.view(expanded: []))
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: collapsed
        ) == "正常 · 最高 52°C")
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-module-smc", in: collapsed))
        collapsedWindow.close()

        let (expanded, expandedWindow) = await Self.host(Self.view(expanded: [.thermal]))
        #expect(AccessibilityRenderProbe.nsTextField(
            forIdentifier: "monitor-headline-thermal", in: expanded
        ) == nil, "expanded 溫度 headline must be absent")
        #expect(AccessibilityRenderProbe.nsTextField(
            forIdentifier: "monitor-label-thermal", in: expanded
        ) != nil, "溫度 label must remain when expanded")
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-module-smc", in: expanded))
        expandedWindow.close()

        let (again, againWindow) = await Self.host(Self.view(expanded: []))
        defer { againWindow.close() }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: again
        ) == "正常 · 最高 52°C")
    }

    @Test("Mixed expansion hides only the expanded rows")
    func mixedExpansionHidesOnlyExpanded() async throws {
        let (hosting, window) = await Self.host(Self.view(expanded: [.cpu, .network]))
        defer { window.close() }
        #expect(AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-cpu", in: hosting) == nil)
        #expect(AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-network", in: hosting) == nil)
        for id in ["gpu", "memory", "disk", "battery", "thermal", "processes"] {
            #expect(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(id)", in: hosting) != nil,
                "collapsed headline must remain: \(id)"
            )
        }
        Self.assertLeftSidePresent(in: hosting, context: "mixed")
    }

    // MARK: - Evidence (dark/light x expanded/collapsed)

    @Test("Panel hide-header renders expanded and collapsed in dark and light")
    func hideHeaderEvidence() async throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let allExpanded = Set(SystemMonitorPanelLayout.rows(
            order: SystemMonitorConfiguration.defaultPanelModuleOrder,
            enabledMetrics: Self.allModules, smcEnabled: true
        ).compactMap(\.metric))
        let cases: [(String, Set<SystemMonitorMetric>)] = [
            ("expanded", allExpanded),
            ("collapsed", []),
        ]
        for (state, expanded) in cases {
            for (appearance, suffix) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
                let (hosting, window) = await Self.host(
                    Self.view(expanded: expanded, maxScrollHeight: 4000),
                    appearance: appearance,
                    height: 760,
                    fitHeight: true
                )
                let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
                let image = NSImage(size: hosting.bounds.size)
                image.addRepresentation(rep)
                #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
                try SystemMonitorStyleFixtures.writePNG(
                    image,
                    to: dir.appendingPathComponent("panel-hide-header-\(state)-\(suffix).png")
                )
                window.close()
            }
        }
    }
}
