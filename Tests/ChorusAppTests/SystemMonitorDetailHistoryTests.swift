import AppKit
import ChorusCore
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorDetailHistory", .serialized)
@MainActor
struct SystemMonitorDetailHistoryTests {
    @Test("fixedWindowIsDay")
    func fixedWindowIsDay() {
        #expect(SystemMonitorDetailHistory.window == .day)
    }

    @Test("detailHistoryRendersNoWindowPickerAndUsesDayStats")
    func detailHistoryRendersNoWindowPickerAndUsesDayStats() async {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(.cpu, 10, at: start)
        history.append(.cpu, 50, at: start.addingTimeInterval(600))

        let view = SystemMonitorDetailHistory(
            series: .cpu,
            history: history,
            range: 0...100,
            accessibilityIdentifier: "monitor-cpu-history"
        )
        let hosting = NSHostingView(rootView: view.background(ChorusPanelChrome.fill))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 120)
        )
        defer { window.close() }
        for _ in 0..<20 {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }

        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-cpu-history-window", in: hosting))
        #expect(!AccessibilityRenderProbe.containsText("5 分鐘", in: hosting))
        #expect(!AccessibilityRenderProbe.containsText("5 min", in: hosting))
        #expect(!AccessibilityRenderProbe.containsText("24 小時", in: hosting))
        #expect(!AccessibilityRenderProbe.containsText("24 hr", in: hosting))
        #expect(!Self.containsSegmentedControl(in: hosting))
        #expect(AccessibilityRenderProbe.containsIdentifier("monitor-cpu-history-chart", in: hosting))
        #expect(AccessibilityRenderProbe.containsIdentifier("monitor-cpu-history-stats", in: hosting))

        let expected = SystemMonitorDetailStrings.historyStats(
            min: SystemMonitorFormatting.percent(10),
            avg: SystemMonitorFormatting.percent(30),
            max: SystemMonitorFormatting.percent(50)
        )
        let rendered = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-cpu-history-stats",
            in: hosting
        ) ?? AccessibilityRenderProbe.value(
            forIdentifier: "monitor-cpu-history-stats",
            in: hosting
        )
        #expect(rendered == expected)
    }

    @Test("detailViewExpandedPanelsHaveNoWindowPickerAndKeepHeaderSparklines")
    func detailViewExpandedPanelsHaveNoWindowPickerAndKeepHeaderSparklines() async {
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: Set(SystemMonitorConfiguration.defaultPanelModuleOrder),
            panelModuleOrder: SystemMonitorPanelAlignmentTests.fiOrder,
            snapshot: SystemMonitorStyleFixtures.thermalMergeSnapshot(),
            history: Self.headerHistory(),
            panelExpanded: .constant([.cpu, .gpu, .memory]),
            smcEnabled: true,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: true,
            maxScrollHeight: 2400
        )
        let (hosting, window) = await Self.host(view)
        defer { window.close() }

        for id in ["monitor-cpu-history-window", "monitor-gpu-history-window", "monitor-memory-history-window"] {
            #expect(!AccessibilityRenderProbe.containsIdentifier(id, in: hosting))
        }
        for id in ["monitor-cpu-history-chart", "monitor-gpu-history-chart", "monitor-memory-history-chart"] {
            #expect(AccessibilityRenderProbe.containsIdentifier(id, in: hosting))
        }
        for id in ["monitor-sparkline-cpu", "monitor-sparkline-gpu", "monitor-sparkline-memory"] {
            #expect(AccessibilityRenderProbe.containsIdentifier(id, in: hosting))
        }
    }

    private static func headerHistory() -> SystemMonitorHistory {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let wave: [Double] = [10, 18, 30, 22, 40, 35, 52, 44, 28, 33, 47, 38]
        for (index, value) in wave.enumerated() {
            let at = start.addingTimeInterval(Double(index))
            history.append(.cpu, value, at: at)
            history.append(.gpu, value / 2, at: at)
            history.append(.memoryUsed, 8 + value / 20, at: at)
            history.append(.memoryUsedPercent, value, at: at)
        }
        return history
    }

    private static func host(
        _ view: SystemMonitorDetailView
    ) async -> (NSHostingView<AnyView>, NSWindow) {
        let hosting = NSHostingView(rootView: AnyView(view.background(ChorusPanelChrome.fill)))
        hosting.appearance = NSAppearance(named: .aqua)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 900)
        )
        window.appearance = NSAppearance(named: .aqua)
        for _ in 0..<30 {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            let fitting = hosting.fittingSize.height
            if fitting.isFinite, fitting > hosting.frame.height + 1 {
                let height = ceil(fitting)
                window.setContentSize(CGSize(width: SystemMonitorPanelDesign.panelWidth, height: height))
                hosting.frame = NSRect(
                    x: 0,
                    y: 0,
                    width: SystemMonitorPanelDesign.panelWidth,
                    height: height
                )
            }
            if AccessibilityRenderProbe.containsIdentifier("monitor-memory-history-chart", in: hosting) {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
        }
        return (hosting, window)
    }

    private static func containsSegmentedControl(in root: NSView) -> Bool {
        var found = false
        func walk(_ view: NSView) {
            if view is NSSegmentedControl {
                found = true
                return
            }
            for child in view.subviews where !found {
                walk(child)
            }
        }
        walk(root)
        return found
    }
}
