import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Panel rows follow the settings order, share names with settings, and line up in
/// fixed columns (trend start/width, value trailing edge).
@Suite("SystemMonitorPanelAlignment", .serialized)
@MainActor
struct SystemMonitorPanelAlignmentTests {
    private static let allModules = Set(SystemMonitorConfiguration.defaultPanelModuleOrder)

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
        order: [SystemMonitorMetric],
        smcEnabled: Bool = true,
        showPeers: Bool = false,
        expanded: Set<SystemMonitorMetric> = [],
        snapshot: SystemMonitorSnapshot = snapshot()
    ) -> SystemMonitorDetailView {
        SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: allModules,
            panelModuleOrder: order,
            snapshot: snapshot,
            history: history(),
            panelExpanded: .constant(expanded),
            smcEnabled: smcEnabled,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: showPeers,
            peers: [],
            onOpenSettings: {},
            showsFooter: true,
            maxScrollHeight: 900
        )
    }

    private static func host(
        _ view: SystemMonitorDetailView,
        appearance: NSAppearance.Name = .aqua,
        height: CGFloat = 560,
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

    private static func alignmentFrame(of view: NSView, in root: NSView) -> CGRect {
        let rect = view.alignmentRect(forFrame: view.frame)
        guard let superview = view.superview else { return rect }
        return superview.convert(rect, to: root)
    }

    /// Row identifiers sorted top → bottom by their drawn frames.
    private static func drawnRowOrder(_ ids: [String], in root: NSView) -> [String] {
        let frames: [(String, CGRect)] = ids.compactMap { id in
            guard let field = AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-\(id)", in: root)
            else { return nil }
            return (id, field.convert(field.bounds, to: root))
        }
        return frames
            .sorted { root.isFlipped ? $0.1.minY < $1.1.minY : $0.1.minY > $1.1.minY }
            .map(\.0)
    }

    private static let candidateRows = [
        "cpu", "gpu", "memory", "disk", "network", "battery", "thermal", "smc", "processes",
    ]

    // MARK: - Order

    @Test("Dragged settings order is the drawn panel order, 高佔用程序 and SMC included")
    func draggedOrderDrawn() async throws {
        var config = SystemMonitorConfiguration.default
        config.enabledMetrics = Self.allModules
        let processes = try #require(config.panelModuleOrder.firstIndex(of: .processes))
        config.movePanelModule(fromOffsets: IndexSet(integer: processes), toOffset: 0)
        let thermal = try #require(config.panelModuleOrder.firstIndex(of: .thermal))
        config.movePanelModule(fromOffsets: IndexSet(integer: thermal), toOffset: 1)
        let network = try #require(config.panelModuleOrder.firstIndex(of: .network))
        config.movePanelModule(fromOffsets: IndexSet(integer: network), toOffset: 2)

        let (hosting, window) = await Self.host(Self.view(order: config.panelModuleOrder))
        defer { window.close() }
        let drawn = Self.drawnRowOrder(Self.candidateRows, in: hosting)
        #expect(drawn == ["processes", "thermal", "smc", "network", "cpu", "gpu", "memory", "disk", "battery"])
        #expect(drawn.filter { $0 != "smc" } == config.panelModuleOrder
            .filter { SystemMonitorPanelLayout.placement(of: $0) == .row }
            .map(\.rawValue))
    }

    /// Settings order from Fi's 2026-12-02 screenshot (dragged, not default).
    static let fiOrder: [SystemMonitorMetric] = [
        .cpu, .cpuCores, .gpu, .processes, .memory, .disk, .diskIO, .network, .wifiSignal,
        .battery, .batteryHealth, .thermal,
    ]

    @Test("Fi's dragged settings order draws 高佔用程序 between GPU and 記憶體")
    func fiOrderDrawn() async throws {
        let (hosting, window) = await Self.host(Self.view(order: Self.fiOrder))
        defer { window.close() }
        #expect(Self.drawnRowOrder(Self.candidateRows, in: hosting)
            == ["cpu", "gpu", "processes", "memory", "disk", "network", "battery", "thermal", "smc"])
    }

    @Test("恢復預設排序 puts the drawn panel back to the default order")
    func restoreDefaultDrawn() async throws {
        var config = SystemMonitorConfiguration.default
        config.panelModuleOrder = [
            .battery, .processes, .network, .thermal, .disk, .memory, .gpu, .cpu,
            .wifiSignal, .cpuCores, .diskIO, .batteryHealth,
        ]
        config.restoreDefaultPanelModuleOrder()
        let (hosting, window) = await Self.host(Self.view(order: config.panelModuleOrder))
        defer { window.close() }
        #expect(Self.drawnRowOrder(Self.candidateRows, in: hosting)
            == ["cpu", "gpu", "memory", "disk", "network", "battery", "thermal", "smc", "processes"])
    }

    @Test("Detail view seams follow 高佔用程序's configured position")
    func detailSeams() {
        let order: [SystemMonitorMetric] = [.processes, .wifiSignal, .network, .cpu, .thermal]
        #expect(SystemMonitorDetailView.panelModules(metrics: Self.allModules, smcEnabled: false, order: order)
            .prefix(3) == [.processes, .network, .cpu])
        #expect(SystemMonitorDetailView.panelRows(metrics: [.cpu], smcEnabled: true, order: order)
            == [.module(.cpu), .module(.thermal), .smc])
    }

    // MARK: - Names

    @Test("Drawn row labels match the settings list names")
    func drawnNamesMatchSettings() async throws {
        let (hosting, window) = await Self.host(Self.view(
            order: SystemMonitorConfiguration.defaultPanelModuleOrder,
            smcEnabled: true
        ))
        defer { window.close() }
        for metric in SystemMonitorConfiguration.defaultPanelModuleOrder
        where SystemMonitorPanelLayout.placement(of: metric) == .row {
            let drawn = try #require(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-label-\(metric.rawValue)",
                in: hosting
            ))
            let title = SystemMonitorPanelLayout.settingsTitle(for: metric)
            #expect(drawn == SystemMonitorPanelLayout.panelLabel(for: metric, smcEnabled: true))
            if metric == .thermal {
                #expect(title.contains(drawn) && title.contains("SMC"), "\(title) vs \(drawn)")
            } else {
                #expect(title.hasPrefix(drawn), "\(title) vs \(drawn)")
            }
        }
        #expect(AccessibilityRenderProbe.textFieldStringValue(forIdentifier: "monitor-label-processes", in: hosting)
            == "高佔用程序")
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .processes).contains("本使用者行程 Top"))
        #expect(AccessibilityRenderProbe.textFieldStringValue(forIdentifier: "monitor-label-disk", in: hosting)
            == "磁碟")
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .disk) == "磁碟可用空間")
        #expect(AccessibilityRenderProbe.textFieldStringValue(forIdentifier: "monitor-label-network", in: hosting)
            == "網路")
        #expect(SystemMonitorPanelLayout.settingsTitle(for: .network) == "網路速率")
        #expect(AccessibilityRenderProbe.textFieldStringValue(forIdentifier: "monitor-label-smc", in: hosting)
            == "SMC")
    }

    @Test("Settings view takes its titles from SystemMonitorPanelLayout")
    func settingsUsesSharedTitles() throws {
        let source = try SourceText.withoutComments(
            SourceText.load(repoRelative: "Chorus/UI/SystemMonitorSettingsView.swift")
        )
        #expect(source.contains("SystemMonitorPanelLayout.settingsTitle(for: metric)"))
        #expect(!source.contains("\"本使用者行程 Top\""))
    }

    // MARK: - Geometry

    @Test("Trend lines share start and width; values share one column; captions stay out of it")
    func columnGeometry() async throws {
        var snap = Self.snapshot()
        // Long network value would push a flexible column; it must stay in the value column.
        snap.network = NetworkRate(downBytesPerSecond: 812_400_000, upBytesPerSecond: 96_300_000)
        let (hosting, window) = await Self.host(
            Self.view(
                order: SystemMonitorConfiguration.defaultPanelModuleOrder,
                smcEnabled: true,
                showPeers: true,
                snapshot: snap
            ),
            height: 600
        )
        defer { window.close() }
        let design = SystemMonitorPanelDesign.Row.self
        let tolerance: CGFloat = 0.75

        let sparkRows = ["cpu", "gpu", "memory", "disk", "network", "battery", "thermal"]
        var sparkFrames: [CGRect] = []
        for id in sparkRows {
            let anchor = try #require(
                AccessibilityRenderProbe.firstView(withIdentifier: "monitor-sparkline-\(id)", in: hosting),
                "missing sparkline \(id)"
            )
            let frame = anchor.convert(anchor.bounds, to: hosting)
            sparkFrames.append(frame)
            #expect(abs(frame.minX - design.trendLeading) <= tolerance, "\(id) spark minX \(frame.minX)")
            #expect(abs(frame.width - design.trendWidth) <= tolerance, "\(id) spark width \(frame.width)")
        }
        let minXs = sparkFrames.map(\.minX)
        #expect((minXs.max()! - minXs.min()!) <= tolerance, "\(minXs)")

        let valueRows = sparkRows + ["smc", "processes", "peers"]
        var valueMaxXs: [CGFloat] = []
        for id in valueRows {
            let field = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(id)", in: hosting),
                "missing headline \(id)"
            )
            // SwiftUI lays out the text field's alignment rect (frame minus AppKit's 2pt
            // label insets), so that is the box that must sit in the value column.
            let frame = Self.alignmentFrame(of: field, in: hosting)
            valueMaxXs.append(frame.maxX)
            #expect(abs(frame.maxX - design.valueTrailing) <= tolerance, "\(id) value maxX \(frame.maxX)")
            #expect(frame.minX >= design.valueLeading - tolerance, "\(id) value minX \(frame.minX)")
            let label = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-\(id)", in: hosting)
            )
            let labelFrame = Self.alignmentFrame(of: label, in: hosting)
            #expect(labelFrame.maxX <= design.trendLeading + tolerance, "\(id) label maxX \(labelFrame.maxX)")
        }
        #expect((valueMaxXs.max()! - valueMaxXs.min()!) <= tolerance, "\(valueMaxXs)")
        // 行程總數 lives in the trend column; the task total still ends on the value edge.
        let processes = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-processes", in: hosting)
        )
        #expect(processes.stringValue == "612")
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-sparkline-processes", in: hosting))
        #expect(design.valueWidth >= 120)
        #expect(abs(design.valueTrailing - (SystemMonitorPanelDesign.panelWidth
            - SystemMonitorPanelDesign.Space.panelInset)) < 0.01)
    }

    @Test("Network rate stacks ↓ above ↑ and the longest value shows in full")
    func networkTwoLineHeadline() async throws {
        var snap = Self.snapshot()
        // 999.6 MB/s rounds to「1000 MB/s」, the widest string `rate` can produce.
        snap.network = NetworkRate(downBytesPerSecond: 999_600_000, upBytesPerSecond: 999_600_000)
        let (hosting, window) = await Self.host(
            Self.view(order: SystemMonitorConfiguration.defaultPanelModuleOrder, snapshot: snap),
            height: 600
        )
        defer { window.close() }
        let design = SystemMonitorPanelDesign.Row.self
        let tolerance: CGFloat = 0.75

        let field = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-network", in: hosting)
        )
        #expect(field.stringValue == "↓1000 MB/s\n↑1000 MB/s")
        #expect(field.maximumNumberOfLines == 2)
        #expect(field.accessibilityValue() == "下行 1000 MB/s，上行 1000 MB/s")
        let frame = Self.alignmentFrame(of: field, in: hosting)
        #expect(abs(frame.maxX - design.valueTrailing) <= tolerance, "network maxX \(frame.maxX)")
        #expect(frame.minX >= design.valueLeading - tolerance, "network minX \(frame.minX)")
        // Not truncated: the field is at least as wide as its text.
        #expect(ceil(field.intrinsicContentSize.width) <= ceil(field.frame.width) + 0.5,
                "intrinsic \(field.intrinsicContentSize.width) frame \(field.frame.width)")

        // Two lines tall; other value fields keep one line.
        let cpu = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-cpu", in: hosting)
        )
        let cpuFrame = Self.alignmentFrame(of: cpu, in: hosting)
        #expect(frame.height >= cpuFrame.height * 1.8, "network h \(frame.height) cpu h \(cpuFrame.height)")
        for id in ["cpu", "gpu", "memory", "disk", "battery", "thermal", "smc", "processes"] {
            let other = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-headline-\(id)", in: hosting)
            )
            let otherFrame = Self.alignmentFrame(of: other, in: hosting)
            #expect(abs(otherFrame.height - cpuFrame.height) <= tolerance, "\(id) h \(otherFrame.height)")
            #expect(abs(otherFrame.maxX - design.valueTrailing) <= tolerance, "\(id) maxX \(otherFrame.maxX)")
        }

        // Network sparkline keeps the shared trend column.
        let spark = try #require(
            AccessibilityRenderProbe.firstView(withIdentifier: "monitor-sparkline-network", in: hosting)
        )
        let sparkFrame = spark.convert(spark.bounds, to: hosting)
        #expect(abs(sparkFrame.minX - design.trendLeading) <= tolerance)
        #expect(abs(sparkFrame.width - design.trendWidth) <= tolerance)
        #expect(sparkFrame.maxX <= frame.minX)
    }

    // MARK: - Evidence

    /// Dark and light renders with the longest network rate (↓1000 MB/s ↑1000 MB/s).
    @Test("Two-line network row renders in dark and light")
    func networkTwoLineEvidence() async throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        var snap = Self.snapshot()
        snap.network = NetworkRate(downBytesPerSecond: 999_600_000, upBytesPerSecond: 999_600_000)
        for (appearance, suffix) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
            let (hosting, window) = await Self.host(
                Self.view(order: SystemMonitorConfiguration.defaultPanelModuleOrder, snapshot: snap),
                appearance: appearance,
                height: 700,
                fitHeight: true
            )
            let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
            let image = NSImage(size: hosting.bounds.size)
            image.addRepresentation(rep)
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent("net-row-impl-\(suffix).png"))
            window.close()
        }
    }

    /// Dark and light renders of the aligned panel. Written to `CHORUS_RENDER_EVIDENCE_DIR`
    /// when set (delivery), else a temp folder (assert-only).
    @Test("Aligned panel renders in dark and light")
    func alignedEvidence() async throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        var dragged = SystemMonitorConfiguration.default
        dragged.panelModuleOrder = Self.fiOrder
        let cases: [(String, [SystemMonitorMetric], Set<SystemMonitorMetric>)] = [
            ("panel-align-default", SystemMonitorConfiguration.defaultPanelModuleOrder, []),
            ("panel-align-dragged", dragged.panelModuleOrder, [.processes]),
        ]
        for (name, order, expanded) in cases {
            for (appearance, suffix) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] {
                let (hosting, window) = await Self.host(
                    Self.view(order: order, smcEnabled: true, expanded: expanded),
                    appearance: appearance,
                    height: 700,
                    fitHeight: true
                )
                let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
                let image = NSImage(size: hosting.bounds.size)
                image.addRepresentation(rep)
                #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
                try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent("\(name)-\(suffix).png"))
                window.close()
            }
        }
    }
}
