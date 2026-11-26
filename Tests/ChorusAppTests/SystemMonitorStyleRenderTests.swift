import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// §5.4 style evidence. First commit on baseline only writes *before* PNGs;
/// product code is unchanged. After PNGs land with the style commits.
@Suite("SystemMonitorStyleRender", .serialized)
@MainActor
struct SystemMonitorStyleRenderTests {
    @Test("beforeStatusItemRendersNonEmptyPNG")
    func beforeStatusItemRendersNonEmptyPNG() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        let config = SystemMonitorStyleFixtures.statusItemConfiguration()
        let image = SystemMonitorStyleFixtures.renderStatusTitleString(
            snapshot: snapshot,
            configuration: config,
            appearance: .aqua
        )
        #expect(image.size.width > 10)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        try SystemMonitorStyleFixtures.writePNG(
            image,
            to: dir.appendingPathComponent("before-statusitem.png")
        )
    }

    @Test("beforePanelRendersLightAndDark")
    func beforePanelRendersLightAndDark() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: SystemMonitorStyleFixtures.panelMetrics,
            snapshot: snapshot,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onToggleExpanded: nil,
            onOpenSettings: {},
            showsFooter: true
        )

        for (appearance, name) in [
            (NSAppearance.Name.aqua, "before-panel-light.png"),
            (NSAppearance.Name.darkAqua, "before-panel-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                view,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 480),
                appearance: appearance
            )
            #expect(image.size.width >= SystemMonitorPanelDesign.panelWidth - 1)
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }
    }

    @Test("beforeMainMenuRendersAndFitsWidth")
    func beforeMainMenuRendersAndFitsWidth() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        // Test AppState: XCTest host skips cloud backup tick (e138544).
        let state = AppState()
        let hosting = NSHostingView(rootView: MenuBarView().environment(state))
        hosting.appearance = NSAppearance(named: .aqua)
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(
            x: 0,
            y: 0,
            width: max(300, fitting.width),
            height: max(200, min(fitting.height, 800))
        )
        hosting.layoutSubtreeIfNeeded()

        let image = SystemMonitorStyleFixtures.imageFromView(hosting)

        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        // Keep writing before PNG only if missing (first commit evidence).
        let beforeURL = dir.appendingPathComponent("before-main-menu.png")
        if !FileManager.default.fileExists(atPath: beforeURL.path) {
            try SystemMonitorStyleFixtures.writePNG(image, to: beforeURL)
        }
        #expect(fitting.width <= 300 + 0.5)
    }

    @Test("afterStatusItemAndPanelAndWidgetRender")
    func afterStatusItemAndPanelAndWidgetRender() throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snapshot = SystemMonitorStyleFixtures.snapshot()
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<24 {
            history.append(snapshot, at: start.addingTimeInterval(Double(i) * 300))
        }

        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snapshot,
            configuration: SystemMonitorStyleFixtures.statusItemConfiguration(),
            smcCelsius: nil
        )
        #expect(columns.count == 4)

        for (appearance, name) in [
            (NSAppearance.Name.aqua, "after-statusitem-light.png"),
            (NSAppearance.Name.darkAqua, "after-statusitem-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                SystemMonitorStatusItemView(columns: columns, barHeight: 22),
                appearance: appearance
            )
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }

        let panel = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: SystemMonitorStyleFixtures.panelMetrics,
            snapshot: snapshot,
            history: history,
            panelExpanded: .constant([.cpu, .memory]),
            updateIntervalSeconds: 2,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onToggleExpanded: nil,
            onOpenSettings: {},
            showsFooter: true
        )
        for (appearance, name) in [
            (NSAppearance.Name.aqua, "after-panel-light.png"),
            (NSAppearance.Name.darkAqua, "after-panel-dark.png"),
        ] {
            let image = SystemMonitorStyleFixtures.renderView(
                panel,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 520),
                appearance: appearance
            )
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
        }

        let widget = SystemMonitorDesktopWidgetView(
            snapshot: snapshot,
            metrics: [.cpu, .memory, .network],
            history: history
        )
        let widgetImage = SystemMonitorStyleFixtures.renderView(widget, appearance: .darkAqua)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(widgetImage))
        try SystemMonitorStyleFixtures.writePNG(
            widgetImage,
            to: dir.appendingPathComponent("after-widget.png")
        )

        let state = AppState()
        let menuImage = SystemMonitorStyleFixtures.renderView(
            MenuBarView().environment(state),
            size: CGSize(width: 300, height: 400)
        )
        #expect(menuImage.size.width <= 300 + 0.5)
        try SystemMonitorStyleFixtures.writePNG(
            menuImage,
            to: dir.appendingPathComponent("after-main-menu.png")
        )
    }

    @Test("noStaleUnreadableText")
    func noStaleUnreadableText() {
        let metrics: Set<SystemMonitorMetric> = [
            .cpu, .memory, .gpu, .network, .disk, .battery, .thermal, .processes,
            .cpuCores, .diskIO, .batteryHealth, .wifiSignal,
        ]
        // Formal merge for gpuNotExposed / noInternalBattery — must survive merging.
        let unavailableMerged = SystemMonitorSnapshot.empty.merging(
            SystemMonitorPartial(
                gpu: .sampled(.unsupported),
                power: .sampled(PowerReading(
                    hasInternalBattery: false,
                    battery: nil,
                    thermal: .unknown
                )),
                states: [
                    .network: .unavailable(.noPhysicalInterface),
                    .gpu: .unavailable(.gpuNotExposed),
                    .battery: .unavailable(.noInternalBattery),
                    .memory: .unavailable(.readerFailed),
                ]
            )
        )
        #expect(unavailableMerged.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(unavailableMerged.states[.battery] == .unavailable(.noInternalBattery))

        let cases: [SystemMonitorSnapshot?] = [
            nil,
            SystemMonitorStyleFixtures.snapshot().with(
                taskCounts: SystemTaskCounts(threads: 5451, tasks: 884),
                gpuDetail: SystemMonitorGPUDetail(
                    rendererPercent: 10,
                    tilerPercent: 5,
                    inUseSystemMemoryBytes: 1_000_000
                ),
                memoryCached: 2_000_000_000
            ),
            // Memory present but Cached missing — must show plain cachedUnavailable text.
            SystemMonitorStyleFixtures.snapshot().with(
                taskCounts: SystemTaskCounts(threads: 100, tasks: 50),
                gpuDetail: SystemMonitorGPUDetail(),
                memoryCached: nil
            ),
            unavailableMerged,
        ]

        for snapshot in cases {
            let view = SystemMonitorDetailView(
                enabled: true,
                sectionExpanded: true,
                metrics: metrics,
                snapshot: snapshot,
                panelExpanded: .constant(metrics),
                smcEnabled: false,
                smcUnavailable: false,
                smcUnavailableReason: nil,
                showPeerSummaries: false,
                peers: [],
                onOpenSettings: {},
                showsFooter: true
            )
            let hosting = NSHostingView(rootView: view)
            let window = AccessibilityRenderProbe.attachToWindow(
                hosting,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 900)
            )
            defer { window.close() }
            hosting.layoutSubtreeIfNeeded()
            let texts = AccessibilityRenderProbe.texts(in: hosting)
            let drawn = AccessibilityRenderProbe.textFieldStrings(in: hosting)
            #expect(!texts.contains("此版無法讀取"))
            #expect(!drawn.contains("此版無法讀取"))
            if let snapshot, let memory = snapshot.memory {
                if let cached = memory.cachedBytes {
                    let expected = SystemMonitorFormatting.bytes(cached)
                    let field = AccessibilityRenderProbe.textFieldStringValue(
                        forIdentifier: "monitor-detail-cached",
                        in: hosting
                    )
                    #expect(field == expected, "Cached want \(expected) got \(String(describing: field))")
                    #expect(drawn.contains(expected))
                } else if memory.totalBytes > 0 {
                    let expected = SystemMonitorPlainText.cachedUnavailable()
                    let field = AccessibilityRenderProbe.textFieldStringValue(
                        forIdentifier: "monitor-detail-cached",
                        in: hosting
                    )
                    #expect(field == expected, "Cached missing want \(expected) got \(String(describing: field))")
                    #expect(field != "此版無法讀取")
                }
            }
            if let snapshot, let threads = snapshot.taskCounts?.threads {
                let formatter = NumberFormatter()
                formatter.numberStyle = .decimal
                formatter.locale = Locale(identifier: "en_US_POSIX")
                let expected = formatter.string(from: NSNumber(value: threads)) ?? "\(threads)"
                let field = AccessibilityRenderProbe.textFieldStringValue(
                    forIdentifier: "monitor-detail-threads",
                    in: hosting
                )
                #expect(field == expected, "threads want \(expected) got \(String(describing: field))")
                #expect(drawn.contains(expected))
            }
            if let snapshot, let tasks = snapshot.taskCounts?.tasks {
                let formatter = NumberFormatter()
                formatter.numberStyle = .decimal
                formatter.locale = Locale(identifier: "en_US_POSIX")
                let expected = formatter.string(from: NSNumber(value: tasks)) ?? "\(tasks)"
                let field = AccessibilityRenderProbe.textFieldStringValue(
                    forIdentifier: "monitor-detail-tasks",
                    in: hosting
                )
                #expect(field == expected, "tasks want \(expected) got \(String(describing: field))")
            }
            if let snapshot, !snapshot.states.isEmpty {
                for (metric, state) in snapshot.states {
                    let expected = SystemMonitorPlainText.text(for: state, metric: metric)
                    let headline = AccessibilityRenderProbe.textFieldStringValue(
                        forIdentifier: "monitor-headline-\(metric.rawValue)",
                        in: hosting
                    )
                    // Battery headline uses short title「無電池」when no internal battery.
                    if metric == .battery, case .unavailable(.noInternalBattery) = state {
                        let short = SystemMonitorPlainText.noInternalBatteryTitle()
                        #expect(
                            headline == short || headline == expected,
                            "headline battery want \(short)/\(expected) got \(String(describing: headline))"
                        )
                        #expect(drawn.contains(short) || drawn.contains(expected))
                    } else if metric == .gpu, case .unavailable = state {
                        // P: GPU unavailable uses short headline; long copy is the detail note.
                        #expect(
                            headline == "無法讀取",
                            "headline gpu want 無法讀取 got \(String(describing: headline))"
                        )
                        #expect(
                            drawn.contains(expected) || drawn.contains("無法讀取"),
                            "missing gpu copy in \(drawn)"
                        )
                    } else {
                        #expect(headline == expected, "headline \(metric) want \(expected) got \(String(describing: headline))")
                        #expect(drawn.contains(expected), "missing \(expected) in \(drawn)")
                    }
                }
            }
        }
    }

    @Test("processesPanelShowsTaskCountNotTopLength")
    func processesPanelShowsTaskCountNotTopLength() {
        var snap = SystemMonitorStyleFixtures.snapshot()
        snap.taskCounts = SystemTaskCounts(threads: 2000, tasks: 321)
        snap.processes = [
            ProcessUsage(pid: 1, name: "a", cpuPercent: 1),
            ProcessUsage(pid: 2, name: "b", cpuPercent: 2),
            ProcessUsage(pid: 3, name: "c", cpuPercent: 3),
            ProcessUsage(pid: 4, name: "d", cpuPercent: 4),
            ProcessUsage(pid: 5, name: "e", cpuPercent: 5),
        ]
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.processes],
            snapshot: snap,
            panelExpanded: .constant([.processes]),
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: false
        )
        let hosting = NSHostingView(rootView: view)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 400)
        )
        defer { window.close() }
        let headline = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-processes",
            in: hosting
        )
        #expect(headline == "321")
        #expect(headline != "5")

        var missing = snap
        missing.taskCounts = nil
        let view2 = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.processes],
            snapshot: missing,
            panelExpanded: .constant([.processes]),
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: false
        )
        let hosting2 = NSHostingView(rootView: view2)
        let window2 = AccessibilityRenderProbe.attachToWindow(
            hosting2,
            size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 400)
        )
        defer { window2.close() }
        let headline2 = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-processes",
            in: hosting2
        )
        #expect(headline2 == SystemMonitorPlainText.text(for: .warmingUp, metric: .processes))
        #expect(headline2 != "5")
    }

    @Test func panelStaysFixedWidthWithLongGPUText() async throws {
        let suite = "panel-width-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .gpu, .network],
            interval: .two
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        preferences.panelExpanded = [.cpu, .memory, .gpu, .network]

        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: SystemMonitorSampler(now: { 0 })
        )
        let longGPU = SystemMonitorPlainText.text(
            for: .unavailable(.gpuNotExposed),
            metric: .gpu
        )
        #expect(longGPU == "這台 Mac 的顯示卡沒有提供使用率")
        store.replaceSnapshotForTesting(
            SystemMonitorSnapshot(
                cpu: 12,
                gpu: .unsupported,
                memory: MemoryUsage(
                    totalBytes: 16_000_000_000,
                    usedBytes: 8_000_000_000,
                    compressedBytes: 1_000_000_000,
                    swapUsedBytes: 500_000_000,
                    cachedBytes: 2_000_000_000
                ),
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500),
                cpuCores: CoreLoads(Array(repeating: 10.0, count: 10)),
                states: [.gpu: .unavailable(.gpuNotExposed)]
            )
        )

        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        statusItem.preferencesChanged()
        // Wait for the real status-item button window before formal show.
        var button: NSButton?
        for _ in 0..<80 {
            button = statusItem.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        #expect(statusButton.window != nil)
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusItem.performClickForTesting()
        // Formal show must leave the real NSPopover shown — never measure a side window.
        // If detailOpen was set without isShown, one toggle closes then the next opens.
        var popoverShown = false
        for _ in 0..<3 where !popoverShown {
            statusButton.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if statusItem.popoverIsShownForTesting() {
                    popoverShown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !popoverShown {
                statusItem.performClickForTesting()
            }
        }
        #expect(popoverShown)
        #expect(statusItem.popoverIsShownForTesting())

        // Re-assert the long-GPU snapshot after open — sampling must not wipe the fixture.
        store.replaceSnapshotForTesting(
            SystemMonitorSnapshot(
                cpu: 12,
                gpu: .unsupported,
                memory: MemoryUsage(
                    totalBytes: 16_000_000_000,
                    usedBytes: 8_000_000_000,
                    compressedBytes: 1_000_000_000,
                    swapUsedBytes: 500_000_000,
                    cachedBytes: 2_000_000_000
                ),
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500),
                cpuCores: CoreLoads(Array(repeating: 10.0, count: 10)),
                states: [.gpu: .unavailable(.gpuNotExposed)]
            )
        )
        let content = try #require(statusItem.popoverContentViewForTesting())
        guard let hosting = content as? NSHostingView<SystemMonitorPopoverRoot> else {
            Issue.record("formal popover must host SystemMonitorPopoverRoot")
            return
        }
        #expect(statusItem.popoverBoundSnapshotForTesting()?.states[.gpu]
            == .unavailable(.gpuNotExposed))

        // Formal popover width is a hard 320 — not compared only to panelWidth constant.
        let contentSize = try #require(statusItem.popoverContentSizeForTesting())
        #expect(abs(contentSize.width - 320) < 0.5)
        #expect(contentSize.width == 320 || abs(contentSize.width - 320) < 0.5)

        // preferredContentSize drives popover height; width stays 320.
        let controllerSource = try SourceText.load(
            repoRelative: "Chorus/Monitor/SystemMonitorStatusItemController.swift"
        )
        let activeController = SourceText.withoutComments(controllerSource)
        #expect(activeController.contains("sizingOptions = [.preferredContentSize]"))
        #expect(activeController.contains("preferredContentSize"))
        #expect(!activeController.contains("height: 440"))
        #expect(activeController.contains("width: SystemMonitorPanelDesign.panelWidth")
            || activeController.contains("width: 320"))
        #expect(activeController.contains("popover.show(relativeTo:"))

        // Geometry only after formal show + isShown, on that same hosting — never
        // attachToWindow / setFrameSize to invent a 320pt viewport.
        store.replaceSnapshotForTesting(
            SystemMonitorSnapshot(
                cpu: 12,
                gpu: .unsupported,
                memory: MemoryUsage(
                    totalBytes: 16_000_000_000,
                    usedBytes: 8_000_000_000,
                    compressedBytes: 1_000_000_000,
                    swapUsedBytes: 500_000_000,
                    cachedBytes: 2_000_000_000
                ),
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500),
                cpuCores: CoreLoads(Array(repeating: 10.0, count: 10)),
                states: [.gpu: .unavailable(.gpuNotExposed)]
            )
        )
        let width: CGFloat = 320
        #expect(statusItem.popoverIsShownForTesting(), "measure only while formal popover is shown")
        #expect(hosting.window != nil, "formal popover hosting must be in the shown popover window")
        for _ in 0..<60 {
            hosting.layoutSubtreeIfNeeded()
            hosting.window?.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        // Do not setFrameSize to force 320 — wrong product width must fail here.
        #expect(abs(hosting.frame.width - width) < 1.0, "formal hosting width \(hosting.frame.width)")
        #expect(statusItem.popoverIsShownForTesting())

        // Long GPU copy must appear as the wrapping-note field and stay inside 320.
        // Substring / headline-only fallbacks are not enough.
        var gpuNote: String?
        for _ in 0..<80 {
            hosting.layoutSubtreeIfNeeded()
            gpuNote = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-wrapping-note",
                in: hosting
            )
            if gpuNote == longGPU { break }
            // Re-assert fixture — live sampler must not wipe unsupported GPU copy.
            store.replaceSnapshotForTesting(
                SystemMonitorSnapshot(
                    cpu: 12,
                    gpu: .unsupported,
                    memory: MemoryUsage(
                        totalBytes: 16_000_000_000,
                        usedBytes: 8_000_000_000,
                        compressedBytes: 1_000_000_000,
                        swapUsedBytes: 500_000_000,
                        cachedBytes: 2_000_000_000
                    ),
                    network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500),
                    cpuCores: CoreLoads(Array(repeating: 10.0, count: 10)),
                    states: [.gpu: .unavailable(.gpuNotExposed)]
                )
            )
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(gpuNote == longGPU)

        // Prefer NSView.convert frames; fall back to accessibility. Always express
        // in the formal hosting's visible (frame-local) coordinates so a bounds
        // origin shift of -320pt pushes content past the viewport.
        func assertInside320(
            _ frame: CGRect,
            _ label: String
        ) {
            #expect(frame.minX >= -0.5, "\(label) minX \(frame.minX)")
            #expect(frame.maxX <= width + 0.5, "\(label) maxX \(frame.maxX)")
            #expect(frame.width > 0.5, "\(label) width \(frame.width)")
        }

        // Wait for layout on the shown formal hosting — do not setFrameSize / re-host.
        var gpuFrame: CGRect?
        for _ in 0..<100 {
            if !statusItem.popoverIsShownForTesting() {
                statusButton.window?.orderFrontRegardless()
                statusItem.performClickForTesting()
                for _ in 0..<20 where !statusItem.popoverIsShownForTesting() {
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(15))
                }
            }
            guard statusItem.popoverIsShownForTesting() else { continue }
            store.replaceSnapshotForTesting(
                SystemMonitorSnapshot(
                    cpu: 12,
                    gpu: .unsupported,
                    memory: MemoryUsage(
                        totalBytes: 16_000_000_000,
                        usedBytes: 8_000_000_000,
                        compressedBytes: 1_000_000_000,
                        swapUsedBytes: 500_000_000,
                        cachedBytes: 2_000_000_000
                    ),
                    network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 500),
                    cpuCores: CoreLoads(Array(repeating: 10.0, count: 10)),
                    states: [.gpu: .unavailable(.gpuNotExposed)]
                )
            )
            hosting.layoutSubtreeIfNeeded()
            hosting.window?.layoutIfNeeded()
            gpuFrame = AccessibilityRenderProbe.visibleFrame(
                forIdentifier: "monitor-detail-wrapping-note",
                in: hosting
            )
            if let gpuFrame, gpuFrame.minX >= -0.5, gpuFrame.maxX <= width + 0.5 {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(statusItem.popoverIsShownForTesting(), "GPU frame must be measured on shown popover")
        let resolvedGPUFrame = try #require(gpuFrame)
        assertInside320(resolvedGPUFrame, "GPU note")

        let requiredLabels: [(title: String, id: String)] = [
            ("CPU", "monitor-label-cpu"),
            ("記憶體", "monitor-label-memory"),
            ("GPU", "monitor-label-gpu"),
            ("網路", "monitor-label-network"),
        ]
        for entry in requiredLabels {
            let frame = try #require(
                AccessibilityRenderProbe.visibleFrame(forIdentifier: entry.id, in: hosting)
                    ?? AccessibilityRenderProbe.visibleFrame(labeled: entry.title, in: hosting)
            )
            assertInside320(frame, "label \(entry.title)")
        }

        for metric in ["cpu", "memory", "gpu", "network"] {
            let headline = try #require(
                AccessibilityRenderProbe.visibleFrame(
                    forIdentifier: "monitor-headline-\(metric)",
                    in: hosting
                )
            )
            assertInside320(headline, "headline \(metric)")
        }

        // Settings button frame inside the formal popover's 320pt box.
        #expect(AccessibilityRenderProbe.containsIdentifier("monitor-open-settings", in: hosting))
        var settingsFrame: CGRect?
        for _ in 0..<40 {
            hosting.layoutSubtreeIfNeeded()
            settingsFrame = AccessibilityRenderProbe.visibleFrame(
                forIdentifier: "monitor-open-settings",
                in: hosting
            )
            if let settingsFrame, settingsFrame.minX >= -0.5, settingsFrame.maxX <= width + 0.5 {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let settings = try #require(settingsFrame)
        assertInside320(settings, "settings")
        #expect(settings.height > 0.5)

        // Catch formal root horizontal offset / bounds-origin shift past 320.
        let farthest = [
            resolvedGPUFrame.maxX,
            settings.maxX,
        ].max() ?? 0
        #expect(farthest <= width + 0.5)
    }

    @Test("headlineNotSqueezedInFormalPopover")
    func headlineNotSqueezedInFormalPopover() async throws {
        let suite = "headline-squeeze-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .gpu],
            interval: .five
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        preferences.panelExpanded = []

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
                    compressedBytes: 1_000_000_000,
                    swapUsedBytes: 0,
                    cachedBytes: 2_000_000_000
                )
            )
        )

        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        statusItem.preferencesChanged()
        var button: NSButton?
        for _ in 0..<80 {
            button = statusItem.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusItem.performClickForTesting()
        var shown = false
        for _ in 0..<3 where !shown {
            statusButton.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if statusItem.popoverIsShownForTesting() {
                    shown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !shown {
                statusItem.performClickForTesting()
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
                compressedBytes: 1_000_000_000,
                swapUsedBytes: 0,
                cachedBytes: 2_000_000_000
            )
        )
        for _ in 0..<80 {
            store.replaceSnapshotForTesting(fixture)
            content.layoutSubtreeIfNeeded()
            content.window?.layoutIfNeeded()
            if AccessibilityRenderProbe.nsTextField(
                forIdentifier: "monitor-headline-cpu",
                in: content
            ) != nil {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }

        let expected: [(String, String)] = [
            ("monitor-headline-cpu", SystemMonitorFormatting.percent(22)),
            ("monitor-headline-gpu", SystemMonitorFormatting.percent(9)),
        ]
        for (id, want) in expected {
            let field = try #require(AccessibilityRenderProbe.nsTextField(forIdentifier: id, in: content))
            #expect(field.stringValue == want)
            #expect(field.frame.width + 0.5 >= field.intrinsicContentSize.width)
            let cellWidth = field.cell!.cellSize(forBounds: NSRect(
                x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: field.bounds.height
            )).width
            #expect(cellWidth <= field.bounds.width + 0.5)
        }
    }

    @Test("noStrayStrokesRightOfHeadline")
    func noStrayStrokesRightOfHeadline() async throws {
        let suite = "headline-stray-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .gpu],
            interval: .five
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        preferences.panelExpanded = []

        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: SystemMonitorSampler(now: { 0 })
        )
        // Sparse short history (2 samples) — H2 must not paint stubs.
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
                )
            )
        )
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(.cpu, 22, at: start)
        history.append(.cpu, 24, at: start.addingTimeInterval(5))
        history.append(.gpu, 9, at: start)
        history.append(.gpu, 11, at: start.addingTimeInterval(5))
        history.append(.memoryUsed, 0.5, at: start)
        history.append(.memoryUsed, 0.55, at: start.addingTimeInterval(5))
        store.replaceHistoryForTesting(history)

        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        statusItem.preferencesChanged()
        var button: NSButton?
        for _ in 0..<80 {
            button = statusItem.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusItem.performClickForTesting()
        var shown = false
        for _ in 0..<3 where !shown {
            statusButton.window?.orderFrontRegardless()
            for _ in 0..<40 {
                if statusItem.popoverIsShownForTesting() {
                    shown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !shown {
                statusItem.performClickForTesting()
            }
        }
        #expect(statusItem.popoverIsShownForTesting())
        let content = try #require(statusItem.popoverContentViewForTesting())
        for _ in 0..<80 {
            content.layoutSubtreeIfNeeded()
            content.window?.layoutIfNeeded()
            if content.bounds.width > 10, content.bounds.height > 10,
               AccessibilityRenderProbe.nsTextField(
                   forIdentifier: "monitor-headline-cpu",
                   in: content
               ) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(content.bounds.width > 10)
        #expect(content.bounds.height > 10)

        // Live sampling can append past the sparse 2-point fixture — re-freeze before capture.
        store.replaceHistoryForTesting(history)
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
                )
            )
        )
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        content.layoutSubtreeIfNeeded()

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(content.bounds.width * 2)),
            pixelsHigh: max(1, Int(content.bounds.height * 2)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let scale = CGAffineTransform(scaleX: 2, y: 2)
        NSGraphicsContext.current?.cgContext.concatenate(scale)
        content.cacheDisplay(in: content.bounds, to: bitmap)
        NSGraphicsContext.restoreGraphicsState()

        for module in ["cpu", "memory", "gpu"] {
            let headline = try #require(
                AccessibilityRenderProbe.nsTextField(
                    forIdentifier: "monitor-headline-\(module)",
                    in: content
                )
            )
            let label = try #require(
                AccessibilityRenderProbe.nsTextField(
                    forIdentifier: "monitor-label-\(module)",
                    in: content
                )
            )
            let row = AccessibilityRenderProbe.frame(
                forIdentifier: "monitor-module-\(module)",
                in: content
            ) ?? headline.superview.map {
                $0.convert($0.bounds, to: content)
            } ?? .zero
            let headlineFrame = headline.convert(headline.bounds, to: content)
            _ = label // AX presence of the module label is part of the formal row lock.
            // Always sample the title-row right edge and corner — including when the
            // headline sits flush with the inset. Threshold 40 rejects a gray stroke
            // whose RGB deltas sum to ~60 (the raised floor of 80 would accept it).
            let inset = SystemMonitorPanelDesign.Space.panelInset
            let afterHeadline = NSRect(
                x: headlineFrame.maxX + 2,
                y: row.midY - 2,
                width: max(0, row.maxX - headlineFrame.maxX - 2),
                height: 4
            )
            if afterHeadline.width > 1 {
                #expect(
                    SystemMonitorStyleFixtures.regionIsNearBackground(
                        bitmap,
                        rect: afterHeadline,
                        contentBounds: content.bounds,
                        threshold: 40
                    ),
                    "stray stroke on \(module) after headline"
                )
            }
            let carvedStart = max(headlineFrame.maxX + 1, row.maxX - inset)
            let rightEdgeBand = NSRect(
                x: carvedStart,
                y: row.midY - 2,
                width: max(1, row.maxX - carvedStart),
                height: 4
            )
            let cornerProbe = NSRect(
                x: carvedStart,
                y: row.minY,
                width: max(1, row.maxX - carvedStart),
                height: max(3, min(6, row.height))
            )
            #expect(
                SystemMonitorStyleFixtures.regionIsNearBackground(
                    bitmap,
                    rect: rightEdgeBand,
                    contentBounds: content.bounds,
                    threshold: 40
                ),
                "stray stroke on \(module) title-row right edge band"
            )
            #expect(
                SystemMonitorStyleFixtures.regionIsNearBackground(
                    bitmap,
                    rect: cornerProbe,
                    contentBounds: content.bounds,
                    threshold: 40
                ),
                "stray stroke on \(module) title-row right corner"
            )
        }
    }

    @Test("sparseHistoryDrawsNothing")
    func sparseHistoryDrawsNothing() throws {
        // Two compact samples (<3) must not paint; three or more must paint inside 48pt.
        let sparse = SystemMonitorSparkline(
            values: [Optional(10.0), Optional(20.0)],
            range: 0...30
        )
        let dense = SystemMonitorSparkline(
            values: [Optional(10.0), Optional(15.0), Optional(20.0), Optional(25.0)],
            range: 0...30
        )
        let sparseImage = SystemMonitorStyleFixtures.renderView(
            sparse,
            size: CGSize(width: 48, height: 12),
            appearance: .aqua
        )
        let denseImage = SystemMonitorStyleFixtures.renderView(
            dense,
            size: CGSize(width: 48, height: 12),
            appearance: .aqua
        )
        #expect(!SystemMonitorStyleFixtures.hasNonEmptyPixels(sparseImage))
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(denseImage))
        #expect(sparseImage.size.width <= 48 + 0.5)
        #expect(denseImage.size.width <= 48 + 0.5)
    }

    @Test("formalPanelSparklineVisibleWhenDense")
    func formalPanelSparklineVisibleWhenDense() async throws {
        let suite = "formal-spark-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .gpu],
            interval: .five
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        preferences.panelExpanded = []

        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: SystemMonitorSampler(now: { 0 })
        )
        let snapshot = SystemMonitorSnapshot(
            cpu: 22,
            gpu: .percent(9),
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0,
                cachedBytes: 0
            )
        )
        store.replaceSnapshotForTesting(snapshot)
        var dense = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for (i, v) in [10.0, 15.0, 20.0, 25.0, 30.0, 18.0].enumerated() {
            let at = start.addingTimeInterval(Double(i) * 5)
            dense.append(.cpu, v, at: at)
            dense.append(.memoryUsed, v / 40.0, at: at)
            dense.append(.gpu, v, at: at)
        }
        var empty = SystemMonitorHistory()

        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        statusItem.preferencesChanged()
        var button: NSButton?
        for _ in 0..<80 {
            button = statusItem.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusItem.performClickForTesting()
        for _ in 0..<80 where !statusItem.popoverIsShownForTesting() {
            statusItem.performClickForTesting()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(statusItem.popoverIsShownForTesting())
        let content = try #require(statusItem.popoverContentViewForTesting())

        func captureBitmap() throws -> NSBitmapImageRep {
            content.layoutSubtreeIfNeeded()
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: max(1, Int(content.bounds.width * 2)),
                pixelsHigh: max(1, Int(content.bounds.height * 2)),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.cgContext.concatenate(CGAffineTransform(scaleX: 2, y: 2))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            NSGraphicsContext.restoreGraphicsState()
            return bitmap
        }

        func sparkRect(module: String) throws -> NSRect {
            let label = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-\(module)", in: content)
            )
            let headline = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(module)", in: content)
            )
            let labelFrame = label.convert(label.bounds, to: content)
            let headlineFrame = headline.convert(headline.bounds, to: content)
            let rect = NSRect(
                x: labelFrame.maxX + 2,
                y: min(labelFrame.minY, headlineFrame.minY),
                width: max(8, headlineFrame.minX - labelFrame.maxX - 4),
                height: max(labelFrame.height, headlineFrame.height)
            )
            #expect(rect.width > 4)
            return rect
        }

        // Baseline: same formal panel region with no sparkline history.
        store.replaceHistoryForTesting(empty)
        store.replaceSnapshotForTesting(snapshot)
        for _ in 0..<20 {
            content.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        let baseline = try captureBitmap()
        for module in ["cpu", "memory", "gpu"] {
            let rect = try sparkRect(module: module)
            #expect(
                SystemMonitorStyleFixtures.regionIsNearBackground(
                    baseline,
                    rect: rect,
                    contentBounds: content.bounds,
                    threshold: 18
                ),
                "baseline \(module) spark region must stay near background"
            )
        }

        // Dense: CPU, memory, and GPU must all paint — hiding memory/GPU alone fails.
        store.replaceHistoryForTesting(dense)
        store.replaceSnapshotForTesting(snapshot)
        for _ in 0..<40 {
            content.layoutSubtreeIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let denseBitmap = try captureBitmap()
        for module in ["cpu", "memory", "gpu"] {
            let rect = try sparkRect(module: module)
            #expect(
                !SystemMonitorStyleFixtures.regionIsNearBackground(
                    denseBitmap,
                    rect: rect,
                    contentBounds: content.bounds,
                    threshold: 18
                ),
                "formal panel dense \(module) sparkline must paint visible strokes"
            )
        }
    }
}

private extension SystemMonitorSnapshot {
    func with(
        taskCounts: SystemTaskCounts,
        gpuDetail: SystemMonitorGPUDetail,
        memoryCached: UInt64?
    ) -> SystemMonitorSnapshot {
        var next = self
        next.taskCounts = taskCounts
        next.gpuDetail = gpuDetail
        if var memory = next.memory {
            memory.cachedBytes = memoryCached
            next.memory = memory
        }
        return next
    }
}
