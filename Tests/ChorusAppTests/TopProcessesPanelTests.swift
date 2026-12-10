import AppKit
import ChorusCore
import Darwin
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("TopProcessesPanel", .serialized)
@MainActor
struct TopProcessesPanelTests {
    // MARK: - Reader (live libproc)

    @Test("proc_name buffer meets libproc's 2*MAXCOMLEN minimum")
    func nameBufferIsLargeEnough() {
        #expect(SystemProcessReader.nameBufferSize >= Int(2 * MAXCOMLEN))
        let own = SystemProcessReader.processName(getpid())
        #expect(own?.isEmpty == false, "own process must resolve a name, got \(String(describing: own))")
    }

    @Test("Live read names nearly every own-account process and reports memory")
    func liveReadHasNamesAndMemory() throws {
        let samples = try #require(SystemProcessReader().read())
        #expect(!samples.isEmpty)
        let named = samples.values.filter { $0.name?.isEmpty == false }.count
        #expect(Double(named) / Double(samples.count) > 0.9, "named \(named)/\(samples.count)")
        #expect(samples.values.allSatisfy { !($0.name ?? "").hasPrefix("pid-") })
        let own = try #require(samples[getpid()])
        #expect((own.memoryBytes ?? 0) > 1_000_000)
    }

    // MARK: - Row model

    @Test("Row label: app name + icon, then process name tagged 行程, then pid")
    func rowModelFallbacks() {
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        let lookup: @MainActor (Int32) -> TopProcessApp? = { pid in
            pid == 10 ? TopProcessApp(name: "Xcode", icon: icon) : nil
        }
        let app = TopProcessRowModel(
            ProcessUsage(pid: 10, name: "Xcode", cpuPercent: 128.44, memoryBytes: 5 << 30),
            appLookup: lookup
        )
        #expect(app.label == .app("Xcode"))
        #expect(app.icon === icon)
        #expect(app.cpuText == "128.4")
        #expect(app.cpuLevel == .hot)
        #expect(app.memoryLevel == .hot)

        let process = TopProcessRowModel(
            ProcessUsage(pid: 11, name: "node", cpuPercent: 64.9, memoryBytes: 1 << 30),
            appLookup: lookup
        )
        #expect(process.label == .process("node"))
        #expect(process.icon == nil)
        #expect(process.cpuLevel == .warn)
        #expect(process.memoryLevel == .warn)
        #expect(process.memoryText == "1.00 GB")
        #expect(process.accessibilityLabel(for: .cpu).contains(SystemMonitorDetailStrings.processTag))

        let bare = TopProcessRowModel(
            ProcessUsage(pid: 14978, name: nil, cpuPercent: 3.1, memoryBytes: nil),
            appLookup: lookup
        )
        #expect(bare.label.text == "pid 14978")
        #expect(bare.memoryText == "—")
        #expect(bare.cpuLevel == .normal)
        #expect(bare.memoryLevel == .normal)
    }

    // MARK: - Panel

    @Test("Panel header reads 高佔用程序 with the system task count and no trend line")
    func panelHeaderAndRows() async throws {
        var snap = SystemMonitorStyleFixtures.snapshot()
        snap.taskCounts = SystemTaskCounts(threads: 2000, tasks: 580)
        snap.processes = [
            ProcessUsage(pid: 900_001, name: "node", cpuPercent: 22.5, memoryBytes: 432_000_000),
            ProcessUsage(pid: 900_002, name: nil, cpuPercent: 3.1, memoryBytes: nil),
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
        for _ in 0..<20 {
            hosting.layoutSubtreeIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
        }

        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-label-processes",
            in: hosting
        ) == "高佔用程序")
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-processes",
            in: hosting
        ) == SystemMonitorDetailStrings.processRunning(580))
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-sparkline-processes", in: hosting))
        let drawn = AccessibilityRenderProbe.textFieldStrings(in: hosting)
        #expect(!drawn.contains { $0.contains("Top processes") || $0.contains("pid-") }, "\(drawn)")
        // SwiftUI row text is not exposed to this AppKit probe; row content is covered by
        // `rowModelFallbacks` and the off-screen evidence renders below.
    }

    @Test(arguments: [false, true])
    func processTabsFitNextToAppHeading(english: Bool) async throws {
        let width = SystemMonitorPanelDesign.panelWidth
        let inset = SystemMonitorPanelDesign.Space.panelInset
        let mode = BindingBox<SystemMonitorPreferences.ProcessSortMode>(.disk)
        let header = ProcessTableHeader(
            selection: Binding(get: { mode.value }, set: { mode.value = $0 }), english: english
        )
        let intrinsic = NSHostingView(rootView: header.fixedSize())
        intrinsic.layoutSubtreeIfNeeded()
        #expect(intrinsic.fittingSize.width > 100)
        #expect(intrinsic.fittingSize.width <= width - 2 * inset)

        let view = header
            .padding(.horizontal, inset)
            .frame(width: width)
            .background(ChorusPanelChrome.fill)
        let hosting = NSHostingView(rootView: view)
        let window = AccessibilityRenderProbe.attachToWindow(hosting, size: CGSize(width: width, height: 36))
        defer { window.close() }
        for _ in 0..<15 {
            hosting.layoutSubtreeIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(abs(hosting.bounds.width - width) < 1)
        let tabs = try #require(AccessibilityRenderProbe.firstView(
            withIdentifier: "monitor-processes-sort", in: hosting
        ) as? NSSegmentedControl)
        let frame = tabs.convert(tabs.bounds, to: hosting)
        #expect(abs(frame.maxX - (width - inset)) < 1)
        #expect(frame.width >= tabs.fittingSize.width)
        #expect((0..<tabs.segmentCount).compactMap { tabs.label(forSegment: $0) }
            == (english ? ["CPU", "Memory", "Disk", "Energy"] : ["CPU", "記憶體", "磁碟", "耗能"]))
        #expect(tabs.selectedSegment == 2)
        let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
        let image = NSImage(size: hosting.bounds.size)
        image.addRepresentation(rep)
        let filename = english ? "slice5-tabs-en.png" : "slice5-tabs-zh-Hant.png"
        try SystemMonitorStyleFixtures.writePNG(
            image, to: SystemMonitorStyleFixtures.evidenceDirectory().appendingPathComponent(filename)
        )
        tabs.selectedSegment = 3
        #expect(tabs.sendAction(tabs.action, to: tabs.target))
        #expect(mode.value == .energy)
    }

    private final class BindingBox<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    @Test func selectedTabFormatsOnlyItsMetric() {
        let model = TopProcessRowModel(
            ProcessUsage(pid: 1, name: "test", cpuPercent: 123.4, memoryBytes: 1 << 30,
                         diskBytesPerSecond: 512, powerWatts: 0.5),
            appLookup: { _ in nil }
        )
        #expect(model.value(for: .cpu).0 == model.cpuText + "%")
        #expect(model.value(for: .memory).0 == "1.00 GB")
        #expect(model.value(for: .disk).0 == "512 B/s")
        #expect(model.value(for: .energy).0 == "500 mW")
    }

    // MARK: - Evidence (live data, off-screen)

    /// Renders the panel with a live two-sample Top 5 in dark and light. Images land in
    /// `CHORUS_RENDER_EVIDENCE_DIR` when set (delivery), else a temp folder (assert-only).
    @Test("Live Top processes render off-screen in dark and light")
    func liveTopProcessesEvidence() async throws {
        let reader = SystemProcessReader()
        let start = Date()
        let first = try #require(reader.read())
        try await Task.sleep(for: .seconds(1))
        let second = try #require(reader.read())
        let elapsed = Date().timeIntervalSince(start)
        let top = SystemMonitorDelta.processRankings(
            previous: first,
            current: second,
            elapsed: elapsed,
            limit: 5
        ).cpu.rows
        #expect((1...5).contains(top.count))

        var snap = SystemMonitorStyleFixtures.snapshot()
        snap.taskCounts = SystemThreadCountReader().read()
        snap.processes = top

        let models = top.map { TopProcessRowModel($0, appLookup: TopProcessApp.running) }
        #expect(models.allSatisfy { !$0.label.text.hasPrefix("pid") }, "\(models.map(\.label))")

        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        var dump = "pid\tlabel\tkind\tphys_footprint_bytes\tmemory\tcpu\n"
        for (usage, model) in zip(top, models) {
            let kind: String = switch model.label {
            case .app: "app"
            case .process: "process"
            case .pid: "pid"
            }
            dump += "\(usage.pid)\t\(model.label.text)\t\(kind)\t\(usage.memoryBytes.map(String.init) ?? "-")"
                + "\t\(model.memoryText)\t\(model.cpuText)\n"
        }
        try dump.write(to: dir.appendingPathComponent("top-processes-live.tsv"), atomically: true, encoding: .utf8)

        for (appearance, name) in [
            (NSAppearance.Name.darkAqua, "top-processes-dark.png"),
            (NSAppearance.Name.aqua, "top-processes-light.png"),
        ] {
            let view = SystemMonitorDetailView(
                enabled: true,
                sectionExpanded: true,
                metrics: [.cpu, .thermal, .processes],
                snapshot: snap,
                panelExpanded: .constant([.processes]),
                smcEnabled: false,
                smcUnavailable: false,
                smcUnavailableReason: nil,
                showPeerSummaries: false,
                peers: [],
                onOpenSettings: {},
                showsFooter: true
            )
            let hosting = NSHostingView(rootView: view.background(ChorusPanelChrome.fill))
            hosting.appearance = NSAppearance(named: appearance)
            let size = CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 330)
            let window = AccessibilityRenderProbe.attachToWindow(hosting, size: size)
            window.appearance = NSAppearance(named: appearance)
            for _ in 0..<15 {
                hosting.layoutSubtreeIfNeeded()
                hosting.displayIfNeeded()
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(20))
            }
            let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
            let image = NSImage(size: hosting.bounds.size)
            image.addRepresentation(rep)
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
            window.close()
        }

        // Sample data (not live) so the orange / red + bold tiers are visible.
        var tiers = snap
        tiers.processes = [
            ProcessUsage(pid: 900_001, name: "swift-frontend", cpuPercent: 128.4, memoryBytes: 3_435_973_837),
            ProcessUsage(pid: 900_002, name: "node", cpuPercent: 64.9, memoryBytes: 4_509_715_661),
            ProcessUsage(pid: 900_003, name: "clangd", cpuPercent: 36.2, memoryBytes: 1_535_500_000),
            ProcessUsage(pid: 900_004, name: "mdworker_shared", cpuPercent: 22.5, memoryBytes: 432_013_312),
            ProcessUsage(pid: 900_005, name: nil, cpuPercent: 3.1, memoryBytes: nil),
        ]
        for (appearance, name) in [
            (NSAppearance.Name.darkAqua, "top-processes-tiers-dark.png"),
            (NSAppearance.Name.aqua, "top-processes-tiers-light.png"),
        ] {
            let view = SystemMonitorDetailView(
                enabled: true,
                sectionExpanded: true,
                metrics: [.processes],
                snapshot: tiers,
                panelExpanded: .constant([.processes]),
                smcEnabled: false,
                smcUnavailable: false,
                smcUnavailableReason: nil,
                showPeerSummaries: false,
                peers: [],
                onOpenSettings: {},
                showsFooter: false
            )
            let hosting = NSHostingView(rootView: view.background(ChorusPanelChrome.fill))
            hosting.appearance = NSAppearance(named: appearance)
            let window = AccessibilityRenderProbe.attachToWindow(
                hosting,
                size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 200)
            )
            window.appearance = NSAppearance(named: appearance)
            for _ in 0..<15 {
                hosting.layoutSubtreeIfNeeded()
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(20))
            }
            let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
            let image = NSImage(size: hosting.bounds.size)
            image.addRepresentation(rep)
            try SystemMonitorStyleFixtures.writePNG(image, to: dir.appendingPathComponent(name))
            window.close()
        }
    }
}
