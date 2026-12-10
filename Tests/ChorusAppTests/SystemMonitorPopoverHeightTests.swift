import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorPopoverHeight", .serialized)
@MainActor
struct SystemMonitorPopoverHeightTests {

    @Test("panelWidthStays320")
    func panelWidthStays320() async throws {
        let harness = try await openFormalPopover(
            expanded: [.cpu],
            metrics: [.cpu, .memory]
        )
        defer { harness.cleanup() }
        let w0 = try #require(harness.statusItem.popoverContentSizeForTesting()?.width)
        #expect(abs(w0 - 320) < 0.5)
        let pressed = AccessibilityRenderProbe.pressControl(
            identifier: "monitor-module-memory",
            in: harness.content
        )
        if !pressed {
            // AX press can miss after status-item scene thrash; Binding path still expands.
            var next = harness.preferences.panelExpanded
            next.insert(.memory)
            harness.preferences.panelExpanded = next
        }
        for _ in 0..<40 {
            harness.content.layoutSubtreeIfNeeded()
            harness.content.window?.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.statusItem.popoverIsShownForTesting())
        let w1 = try #require(harness.statusItem.popoverContentSizeForTesting()?.width)
        #expect(abs(w1 - 320) < 0.5)
    }

    @Test func systemDisclosureInFormalPopover() async throws {
        let harness = try await openFormalPopover(expanded: [], metrics: [.cpu, .memory])
        defer { harness.cleanup() }
        let content = harness.content
        let headline = try #require(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-system", in: content
        ))
        #expect(headline != SystemMonitorDetailStrings.unknown)
        #expect(!harness.preferences.panelSystemExpanded)
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-detail-system-chip", in: content))
        #expect(AccessibilityRenderProbe.pressControl(identifier: "monitor-module-system", in: content))

        for _ in 0..<40 {
            content.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("monitor-detail-system-uptime", in: content) { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(harness.preferences.panelSystemExpanded)
        #expect(harness.preferences.panelExpanded.isEmpty)
        for field in ["model", "chip", "macos", "uptime"] {
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-system-\(field)", in: content
            )?.isEmpty == false)
        }
        #expect(SystemMonitorDetailView.uptimeText(-1) == SystemMonitorDetailStrings.unknown)
        #expect(SystemMonitorDetailView.uptimeText(90_000) != SystemMonitorDetailView.uptimeText(60))
        harness.statusItem.performClickForTesting()
        #expect(!harness.statusItem.popoverIsShownForTesting())
        harness.statusItem.performClickForTesting()
        let reopened = try #require(harness.statusItem.popoverContentViewForTesting())
        for _ in 0..<40 {
            reopened.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("monitor-detail-system-uptime", in: reopened) { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(harness.statusItem.popoverIsShownForTesting())
        #expect(AccessibilityRenderProbe.containsIdentifier("monitor-detail-system-uptime", in: reopened))
        #expect(AccessibilityRenderProbe.pressControl(identifier: "monitor-module-system", in: reopened))
        #expect(!harness.preferences.panelSystemExpanded)
        #expect(harness.preferences.panelExpanded.isEmpty)
    }

    @Test("heightGrowsOnExpandShrinksOnCollapse")
    func heightGrowsOnExpandShrinksOnCollapse() async throws {
        let harness = try await openFormalPopover(
            expanded: [.cpu],
            metrics: [.cpu, .memory, .gpu, .network]
        )
        defer { harness.cleanup() }

        let h0 = try #require(harness.statusItem.popoverContentSizeForTesting()?.height)
        #expect(abs((harness.statusItem.popoverContentSizeForTesting()?.width ?? 0) - 320) < 0.5)

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "monitor-module-memory",
                in: harness.content
            )
        )
        var h1 = h0
        for _ in 0..<40 {
            harness.content.layoutSubtreeIfNeeded()
            h1 = harness.statusItem.popoverContentSizeForTesting()?.height ?? h0
            if h1 >= h0 + 20 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h1 >= h0 + 20)
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-nested-memoryTop", in: harness.content))

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "monitor-module-memory",
                in: harness.content
            )
        )
        var h2 = h1
        for _ in 0..<40 {
            harness.content.layoutSubtreeIfNeeded()
            h2 = harness.statusItem.popoverContentSizeForTesting()?.height ?? h1
            if abs(h2 - h0) <= 2 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(abs(h2 - h0) <= 2)

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "monitor-module-cpu",
                in: harness.content
            )
        )
        var h3 = h2
        for _ in 0..<40 {
            harness.content.layoutSubtreeIfNeeded()
            h3 = harness.statusItem.popoverContentSizeForTesting()?.height ?? h2
            if h3 < h0 - 1 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(h3 < h0)
    }

    @Test("noLargeBlankAtBottom")
    func noLargeBlankAtBottom() async throws {
        // Fixture must include an expanded module that has detail rows (network),
        // not only collapsed titles — otherwise a clipped-detail variant can pass.
        let harness = try await openFormalPopover(
            expanded: [.cpu, .network],
            metrics: [.cpu, .memory, .gpu, .network]
        )
        defer { harness.cleanup() }

        func assertFooterGap() throws {
            harness.content.layoutSubtreeIfNeeded()
            let contentHeight = harness.statusItem.popoverContentSizeForTesting()?.height
                ?? harness.content.bounds.height
            let footer = try #require(
                AccessibilityRenderProbe.frame(
                    forIdentifier: "monitor-open-settings",
                    in: harness.content
                ) ?? AccessibilityRenderProbe.frame(
                    forIdentifier: "monitor-footer-interval",
                    in: harness.content
                )
            )
            #expect(footer.maxY <= contentHeight + 0.5)
            #expect(contentHeight - footer.maxY <= 12)
        }

        try assertFooterGap()
        let down = try #require(
            AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-下行",
                in: harness.content
            )
        )
        #expect(!down.isEmpty)
        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "monitor-module-memory",
                in: harness.content
            )
        )
        for _ in 0..<40 {
            harness.content.layoutSubtreeIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        try assertFooterGap()
    }

    @Test("lastRowNotClipped")
    func lastRowNotClipped() async throws {
        let harness = try await openFormalPopover(
            expanded: [.network],
            metrics: [.cpu, .memory, .gpu, .network]
        )
        defer { harness.cleanup() }

        var lastDetail: CGRect?
        var detailText: String?
        for _ in 0..<80 {
            harness.content.layoutSubtreeIfNeeded()
            lastDetail = AccessibilityRenderProbe.frame(
                forIdentifier: "monitor-detail-上行",
                in: harness.content
            ) ?? AccessibilityRenderProbe.frame(
                forIdentifier: "monitor-detail-下行",
                in: harness.content
            )
            detailText = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-上行",
                in: harness.content
            ) ?? AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-下行",
                in: harness.content
            )
            if lastDetail != nil, detailText != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Last detail row (not merely the network title control) must stay in view
        // with visible pixels — empty clip shapes on the detail VStack must fail
        // even when stringValue and frame remain.
        let detailFrame = try #require(lastDetail)
        let text = try #require(detailText)
        #expect(!text.isEmpty)
        let contentHeight = harness.statusItem.popoverContentSizeForTesting()?.height
            ?? harness.content.bounds.height
        #expect(detailFrame.minY >= -0.5)
        #expect(detailFrame.maxY <= contentHeight + 1)
        let title = try #require(
            AccessibilityRenderProbe.frame(
                forIdentifier: "monitor-module-network",
                in: harness.content
            )
        )
        // Detail must be a distinct row from the title control.
        #expect(abs(detailFrame.midY - title.midY) > 2)
        #expect(
            AccessibilityRenderProbe.regionHasVisiblePixels(
                in: harness.content,
                rect: detailFrame
            ),
            "network detail text must paint visible unclipped pixels"
        )
    }

    @MainActor
    private struct Harness {
        let statusItem: SystemMonitorStatusItemController
        let preferences: SystemMonitorPreferences
        let content: NSView
        let suite: String

        func cleanup() {
            preferences.statusItem.enabled = false
            statusItem.preferencesChanged()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            StatusBarTestGate.release()
        }
    }

    private func openFormalPopover(
        expanded: Set<SystemMonitorMetric>,
        metrics: Set<SystemMonitorMetric>
    ) async throws -> Harness {
        let suite = "popover-height-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: metrics
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        preferences.panelExpanded = expanded

        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: SystemMonitorSampler(now: { 0 })
        )
        store.replaceSnapshotForTesting(
            SystemMonitorSnapshot(
                cpu: 22,
                gpu: .percent(9),
                memory: MemoryUsage(
                    totalBytes: 16_000_000_000,
                    usedBytes: 8_000_000_000,
                    compressedBytes: 0,
                    swapUsedBytes: 0,
                    cachedBytes: 0
                ),
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500)
            )
        )

        await StatusBarTestGate.acquire()
        // Let prior status-item scenes finish disconnecting before creating a new one.
        try? await Task.sleep(for: .milliseconds(50))
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        statusItem.preferencesChanged()

        var button: NSButton?
        for _ in 0..<80 {
            button = statusItem.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        #expect(statusButton.target === statusItem)
        #expect(statusButton.action != nil)
        // Real button performClick — performClickForTesting alone can leave
        // transient NSPopover.isShown false under suite load / after status-bar thrash.
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusButton.performClick(nil)
        var shown = false
        for _ in 0..<4 where !shown {
            statusButton.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            for _ in 0..<40 {
                if statusItem.popoverIsShownForTesting() {
                    shown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !shown {
                // Recover from detailOpen=true / isShown=false: one click
                // closes the stuck state, the next opens.
                statusButton.performClick(nil)
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
                if !statusItem.popoverIsShownForTesting() {
                    statusButton.performClick(nil)
                }
            }
        }
        #expect(statusItem.popoverIsShownForTesting())
        let content = try #require(statusItem.popoverContentViewForTesting())
        let fixture = SystemMonitorSnapshot(
            cpu: 22,
            gpu: .percent(9),
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0,
                cachedBytes: 0
            ),
            network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500)
        )
        for _ in 0..<80 {
            store.replaceSnapshotForTesting(fixture)
            content.layoutSubtreeIfNeeded()
            content.window?.layoutIfNeeded()
            if AccessibilityRenderProbe.nsTextField(
                forIdentifier: "monitor-label-cpu",
                in: content
            ) != nil,
               AccessibilityRenderProbe.frame(
                   forIdentifier: "monitor-module-memory",
                   in: content
               ) != nil,
               (statusItem.popoverContentSizeForTesting()?.height ?? 0) > 40
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        // Pin fixture + freeze live merges. CPU is expanded (expand-to-sample
        // cpuCores); without this, a mid-test core sample can grow the panel by
        // ~40pt and make memory collapse look like a height leak.
        store.replaceHistoryForTesting(SystemMonitorHistory())
        store.replaceSnapshotForTesting(fixture)
        content.layoutSubtreeIfNeeded()
        content.window?.layoutIfNeeded()
        #expect(
            AccessibilityRenderProbe.nsTextField(
                forIdentifier: "monitor-label-cpu",
                in: content
            ) != nil
        )
        #expect(
            AccessibilityRenderProbe.frame(
                forIdentifier: "monitor-module-memory",
                in: content
            ) != nil
        )
        return Harness(
            statusItem: statusItem,
            preferences: preferences,
            content: content,
            suite: suite
        )
    }
}
