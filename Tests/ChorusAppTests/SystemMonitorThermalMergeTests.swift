import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Merged 溫度 row: SMC sensors／fans live inside 溫度, no separate SMC row.
@Suite("SystemMonitorThermalMerge", .serialized)
@MainActor
struct SystemMonitorThermalMergeTests {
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

    private static func view(
        expanded: Set<SystemMonitorMetric>,
        snapshot: SystemMonitorSnapshot,
        smcEnabled: Bool = true,
        smcUnavailable: Bool = false,
        smcUnavailableReason: SMCUnavailableReason? = nil,
        showsFooter: Bool = true,
        updateIntervalSeconds: Int = 5
    ) -> SystemMonitorDetailView {
        SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: allModules,
            panelModuleOrder: SystemMonitorPanelAlignmentTests.fiOrder,
            snapshot: snapshot,
            history: history(),
            panelExpanded: .constant(expanded),
            updateIntervalSeconds: updateIntervalSeconds,
            smcEnabled: smcEnabled,
            smcUnavailable: smcUnavailable,
            smcUnavailableReason: smcUnavailableReason,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: showsFooter,
            maxScrollHeight: 900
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

    private static func drawnLabelOrder(in root: NSView) -> [String] {
        let ids = ["cpu", "gpu", "processes", "memory", "disk", "network", "battery", "thermal"]
        let frames: [(String, CGRect)] = ids.compactMap { id in
            guard let field = AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-\(id)", in: root)
            else { return nil }
            return (id, field.convert(field.bounds, to: root))
        }
        return frames
            .sorted { root.isFlipped ? $0.1.minY < $1.1.minY : $0.1.minY > $1.1.minY }
            .map(\.0)
    }

    private static func alignmentFrame(of view: NSView, in root: NSView) -> CGRect {
        let rect = view.alignmentRect(forFrame: view.frame)
        guard let superview = view.superview else { return rect }
        return superview.convert(rect, to: root)
    }

    private static func slug(_ title: String) -> String {
        title
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
    }

    private static func detailRow(_ line: SystemMonitorThermalPanel.Line) -> (id: String, value: String)? {
        switch line {
        case .pressure(let value): return ("monitor-detail-thermal-pressure", value)
        case .row(let title, let value): return ("monitor-detail-\(slug(title))", value)
        case .fan(let number, let value): return ("monitor-detail-thermal-fan-\(number)", value)
        case .note: return nil
        }
    }

    private static func detailIDsInOrder(_ ids: [String], in root: NSView) -> [String] {
        let frames: [(String, CGRect)] = ids.compactMap { id in
            guard let frame = AccessibilityRenderProbe.frame(forIdentifier: id, in: root) else { return nil }
            return (id, frame)
        }
        return frames
            .sorted { root.isFlipped ? $0.1.minY < $1.1.minY : $0.1.minY > $1.1.minY }
            .map(\.0)
    }

    // MARK: - Tests

    @Test("No separate SMC row in collapsed or expanded panel")
    func noSeparateSMCRow() async throws {
        let snap = SystemMonitorStyleFixtures.thermalMergeSnapshot()
        for expanded in [Set<SystemMonitorMetric>(), Self.allModules] as [Set<SystemMonitorMetric>] {
            let (hosting, window) = await Self.host(Self.view(expanded: expanded, snapshot: snap))
            #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-module-smc", in: hosting))
            #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-label-smc", in: hosting))
            #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-headline-smc", in: hosting))
            #expect(AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-label-smc", in: hosting) == nil)
            #expect(Self.drawnLabelOrder(in: hosting) == [
                "cpu", "gpu", "processes", "memory", "disk", "network", "battery", "thermal",
            ])
            window.close()
        }
    }

    @Test("Collapsed headline is 熱狀態 plus real hottest temperature")
    func collapsedHeadline() async throws {
        let (hosting, window) = await Self.host(Self.view(
            expanded: [], snapshot: SystemMonitorStyleFixtures.thermalMergeSnapshot()
        ))
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: hosting
        ) == "正常 · 最高 \(SystemMonitorThermalPanel.temperatureText(49))")
        window.close()

        let (hosting2, window2) = await Self.host(Self.view(
            expanded: [], snapshot: SystemMonitorStyleFixtures.thermalMergeSnapshot(thermal: .critical)
        ))
        defer { window2.close() }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: hosting2
        ) == "過熱 · 最高 \(SystemMonitorThermalPanel.temperatureText(49))")
    }

    @Test("Expanded detail order, values and style match other rows")
    func expandedOrderAndStyle() async throws {
        let snap = SystemMonitorStyleFixtures.thermalMergeSnapshot()
        let (hosting, window) = await Self.host(
            Self.view(expanded: [.thermal, .memory], snapshot: snap),
            height: 760, fitHeight: true
        )
        defer { window.close() }
        #expect(AccessibilityRenderProbe.nsTextField(
            forIdentifier: "monitor-headline-thermal", in: hosting
        ) == nil)

        let expected: [(String, String)] = [
            ("monitor-detail-thermal-pressure", "正常"),
            ("monitor-detail-TCMb", SystemMonitorThermalPanel.temperatureText(49)),
            ("monitor-detail-TCHP", SystemMonitorThermalPanel.temperatureText(38)),
            ("monitor-detail-TB0T", SystemMonitorThermalPanel.temperatureText(32)),
            ("monitor-detail-最高", SystemMonitorThermalPanel.temperatureText(49)),
            ("monitor-detail-thermal-fan-1", "1200 rpm"),
        ]
        let ids = expected.map(\.0)
        #expect(Self.detailIDsInOrder(ids, in: hosting) == ids)
        for (id, value) in expected {
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: id, in: hosting
            ) == value, "\(id) want \(value)")
        }
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-detail-溫度", in: hosting))

        let cached = try #require(
            AccessibilityRenderProbe.nsTextField(forIdentifier: "monitor-detail-cached", in: hosting),
            "memory Cached detail must exist as the style reference"
        )
        // Style: every thermal value is the same detail-value field style as
        // the memory Cached row (primary colour, same monospaced-digit font).
        let cachedMaxX = Self.alignmentFrame(of: cached, in: hosting).maxX
        for (id, _) in expected {
            let field = try #require(
                AccessibilityRenderProbe.nsTextField(forIdentifier: id, in: hosting),
                "missing detail value \(id)"
            )
            #expect(field.textColor == .labelColor, "\(id) textColor must be the primary detail colour")
            #expect(field.font == cached.font, "\(id) font must match the memory detail font")
            #expect(cached.textColor == .labelColor)
            // SwiftUI aligns the NSTextField alignment rect inside its frame.
            let maxX = Self.alignmentFrame(of: field, in: hosting).maxX
            #expect(abs(maxX - cachedMaxX) <= 0.75, "\(id) trailing edge \(maxX) vs Cached \(cachedMaxX)")
            #expect(abs(maxX - SystemMonitorPanelDesign.Row.valueTrailing) <= 0.75)
        }
    }

    @Test("Fan-only SMC data can display 0 rpm with no temperature chart")
    func fanOnlyShowsZeroRPM() async {
        var snapshot = SystemMonitorStyleFixtures.thermalMergeSnapshot()
        snapshot.smc = SMCReading(temperatures: [], fans: [SMCFan(index: 0, rpm: 0)])
        let (hosting, window) = await Self.host(Self.view(expanded: [.thermal], snapshot: snapshot))
        defer { window.close() }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-detail-thermal-fan-1", in: hosting
        ) == "0 rpm")
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-thermal-history-chart", in: hosting))
    }

    @Test("Expanded battery shows known adapter and hides it when disconnected")
    func batteryAdapterRow() async {
        for onAC in [true, false] {
            var snapshot = SystemMonitorStyleFixtures.thermalMergeSnapshot()
            snapshot.power?.hasInternalBattery = true
            snapshot.power?.battery?.onAC = onAC
            snapshot.power?.battery?.adapter = PowerAdapterDetail(watts: 67, name: "USB-C")
            let (hosting, window) = await Self.host(Self.view(expanded: [.battery], snapshot: snapshot))
            defer { window.close() }
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-battery-adapter", in: hosting
            ) == (onAC ? "USB-C · 67 W" : nil))
        }
    }

    @Test("Footer keeps 設定… and the 5-second interval")
    func footerUnchanged() async throws {
        let sink = ChorusRenderProbeSink()
        let detail = Self.view(
            expanded: [], snapshot: SystemMonitorStyleFixtures.thermalMergeSnapshot(),
            showsFooter: true, updateIntervalSeconds: 5
        )
        let hosting = NSHostingView(
            rootView: AnyView(ChorusRenderProbeHost(
                sink: sink, content: detail.background(ChorusPanelChrome.fill)
            ))
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting, size: CGSize(width: SystemMonitorPanelDesign.panelWidth, height: 700)
        )
        defer { window.close() }
        for _ in 0..<30 {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            if sink.tokens.contains("monitor-open-settings"),
               sink.tokens.contains("monitor-footer-present") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(sink.tokens.contains("monitor-open-settings"))
        #expect(sink.tokens.contains("monitor-footer-present"))
        #expect(AccessibilityRenderProbe.containsIdentifier("monitor-open-settings", in: hosting))
        #expect(SystemMonitorDetailView.footerIntervalText(seconds: 5) == "每 5 秒更新")
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-footer-interval", in: hosting
        ) == "每 5 秒更新")
    }

    @Test("SMC off keeps only the plain 熱狀態 row")
    func smcOffKeepsThermalOnly() async throws {
        var snap = SystemMonitorStyleFixtures.thermalMergeSnapshot()
        snap.smc = SMCReading(
            temperatures: [SMCTemperature(key: "TCMb", celsius: 49)], fans: []
        )
        let (hosting, window) = await Self.host(Self.view(
            expanded: [.thermal], snapshot: snap, smcEnabled: false
        ))
        defer { window.close() }
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-label-thermal", in: hosting
        ) == "熱狀態")
        // Collapsed headline check needs a collapsed host.
        let (collapsed, collapsedWindow) = await Self.host(Self.view(
            expanded: [], snapshot: snap, smcEnabled: false
        ))
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: collapsed
        ) == "正常")
        collapsedWindow.close()

        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-detail-thermal-pressure", in: hosting
        ) == "正常")
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-detail-最高", in: hosting))
        #expect(!AccessibilityRenderProbe.containsIdentifier("monitor-detail-TCMb", in: hosting))
        let detailIDs = AccessibilityRenderProbe.identifiers(in: hosting)
            .filter { $0.hasPrefix("monitor-detail-") }
        #expect(detailIDs == ["monitor-detail-thermal-pressure"])
    }

    @Test("Source has no separate SMC row left")
    func sourceHasNoSMCRow() throws {
        let source = try SourceText.withoutComments(
            SourceText.load(repoRelative: "Chorus/UI/SystemMonitorDetailView.swift")
        )
        #expect(!source.contains("smcModule"))
        #expect(!source.contains("smcCollapsed"))
        #expect(!source.contains("SystemMonitorSMCRows"))
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        #expect(!FileManager.default.fileExists(
            atPath: repoRoot.appendingPathComponent("Chorus/UI/SystemMonitorSMCRows.swift").path
        ))
    }

    @Test("Merged 溫度 renders collapsed and expanded in dark and light")
    func mergedEvidence() async throws {
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        let snap = SystemMonitorStyleFixtures.thermalMergeSnapshot()
        let cases: [(String, Set<SystemMonitorMetric>)] = [
            ("collapsed", []),
            ("expanded", [.cpu, .thermal]),
        ]
        for (state, expanded) in cases {
            for (appearance, suffix) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] as [(NSAppearance.Name, String)] {
                let (hosting, window) = await Self.host(
                    Self.view(expanded: expanded, snapshot: snap),
                    appearance: appearance, height: 760, fitHeight: true
                )
                let rep = try #require(SystemMonitorStyleFixtures.captureFormal(hosting))
                let image = NSImage(size: hosting.bounds.size)
                image.addRepresentation(rep)
                #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
                try SystemMonitorStyleFixtures.writePNG(
                    image, to: dir.appendingPathComponent("thermal-merge-\(state)-\(suffix).png")
                )
                window.close()
            }
        }
    }

    @Test("Live SMC reading drives the merged 溫度 row with real numbers")
    func liveSMCRealData() async throws {
        // One live sampling session; every assertion below uses this one reading.
        var openSucceeded = false
        var keyCount: UInt32?
        do {
            let client = try SMCReadOnlyClient()
            openSucceeded = true
            keyCount = client.keyCount()
            client.close()
        } catch {
            openSucceeded = false
        }
        let discoverTicksNeeded = Int(((keyCount ?? 0) + 99) / 100) + 2
        let maxTicks = max(20, discoverTicksNeeded)
        let session = SMCSensorSession()
        var reading: SMCReading?
        var state: SMCSensorState = .off
        for _ in 0..<maxTicks {
            reading = await session.sample(budget: 10) ?? reading
            state = await session.state
            if state == .ready || state == .unavailable(.openFailed)
                || state == .unavailable(.noSensors) || state == .unavailable(.readFailed) {
                break
            }
        }
        state = await session.state
        var unavailableReason: SMCUnavailableReason?
        if case .unavailable(let reason) = state { unavailableReason = reason }
        let smcUnavailable = unavailableReason != nil || !openSucceeded

        let thermal = SystemMonitorThermal(
            rawThermalState: ProcessInfo.processInfo.thermalState.rawValue
        )
        let thermalText: String = switch thermal {
        case .nominal: "正常"
        case .fair: "偏高"
        case .serious: "高"
        case .critical: "過熱"
        case .unknown: "取樣中…"
        }

        var snap = SystemMonitorStyleFixtures.snapshot(thermal: thermal, includeSMC: false)
        snap.smc = smcUnavailable ? nil : reading
        snap.smcUnavailable = smcUnavailable ? (unavailableReason ?? .openFailed) : nil
        if smcUnavailable, reading != nil {
            // Keep the reading out of the snapshot: the view must show the note.
            snap.smc = nil
        } else {
            snap.smc = reading
        }

        let expectedHeadline = SystemMonitorThermalPanel.headline(
            thermalText: thermalText, smcEnabled: true,
            smcUnavailable: smcUnavailable, reading: smcUnavailable ? nil : reading
        )
        // detailLines uses the same inputs the view receives.
        let lines = SystemMonitorThermalPanel.detailLines(
            thermalText: thermalText, smcEnabled: true,
            smcUnavailable: smcUnavailable, reading: smcUnavailable ? nil : reading
        )
        let expectedIDs = lines.map { Self.detailRow($0)?.id ?? "monitor-detail-thermal-note" }

        // Collapsed: headline follows the same reading.
        let (collapsed, collapsedWindow) = await Self.host(Self.view(
            expanded: [], snapshot: snap,
            smcUnavailable: smcUnavailable, smcUnavailableReason: unavailableReason
        ))
        let renderedHeadline = AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-headline-thermal", in: collapsed
        )
        #expect(renderedHeadline == expectedHeadline, "headline want \(expectedHeadline) got \(renderedHeadline ?? "nil")")
        collapsedWindow.close()

        // Expanded: detail sequence follows the same reading.
        let (hosting, window) = await Self.host(Self.view(
            expanded: [.thermal], snapshot: snap,
            smcUnavailable: smcUnavailable, smcUnavailableReason: unavailableReason
        ))
        defer { window.close() }
        let renderedIDs = Self.detailIDsInOrder(expectedIDs, in: hosting)
        #expect(renderedIDs == expectedIDs, "detail order want \(expectedIDs) got \(renderedIDs)")
        #expect(expectedIDs.first == "monitor-detail-thermal-pressure")
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-detail-thermal-pressure", in: hosting
        ) == thermalText)
        for line in lines {
            if let row = Self.detailRow(line) {
                #expect(AccessibilityRenderProbe.textFieldStringValue(
                    forIdentifier: row.id, in: hosting
                ) == row.value, "detail \(row.id) want \(row.value)")
            } else if case .note(let text) = line {
                #expect(AccessibilityRenderProbe.texts(in: hosting).contains(text)
                    || AccessibilityRenderProbe.value(forIdentifier: "monitor-detail-thermal-note", in: hosting) != nil,
                    "unavailable note must be drawn")
            }
        }
        let allDetailIDs = AccessibilityRenderProbe.identifiers(in: hosting)
            .filter { $0.hasPrefix("monitor-detail-") }
        #expect(allDetailIDs == Set(expectedIDs), "extra detail rows \(allDetailIDs) vs \(expectedIDs)")

        // Case split (temperature and fans judged independently).
        let temps = reading?.temperatures ?? []
        let fans = reading?.fans ?? []
        let caseName: String
        var caseReason = ""
        if smcUnavailable {
            caseName = "unavailable"
            caseReason = "state=\(state) openSucceeded=\(openSucceeded) keyCount=\(String(describing: keyCount)) reason=\(String(describing: unavailableReason))"
            #expect(renderedHeadline == thermalText)
            #expect(AccessibilityRenderProbe.containsIdentifier("monitor-detail-thermal-note", in: hosting))
            let sensorIDs = temps.prefix(SystemMonitorThermalPanel.maxSensorRows)
                .map { "monitor-detail-\(Self.slug($0.key))" }
            for id in sensorIDs {
                #expect(!allDetailIDs.contains(id), "unavailable must not show sensor row \(id)")
            }
            #expect(!allDetailIDs.contains("monitor-detail-最高"))
            #expect(!allDetailIDs.contains("monitor-detail-溫度"))
            #expect(!allDetailIDs.contains("monitor-detail-thermal-fan"))
        } else if reading == nil || temps.isEmpty {
            caseName = "no-temperatures"
            caseReason = reading == nil ? "reading=nil state=\(state)" : "reading=empty-temperatures state=\(state)"
            #expect(renderedHeadline == thermalText)
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-溫度", in: hosting
            ) == "—")
            #expect(!allDetailIDs.contains("monitor-detail-最高"))
        } else {
            caseName = "real-temperatures"
            caseReason = "state=\(state) temperatures=\(temps.count)"
            let sensorRows = temps.prefix(SystemMonitorThermalPanel.maxSensorRows)
            #expect(sensorRows.count == min(3, temps.count))
            for temp in sensorRows {
                #expect(AccessibilityRenderProbe.textFieldStringValue(
                    forIdentifier: "monitor-detail-\(Self.slug(temp.key))", in: hosting
                ) == SystemMonitorThermalPanel.temperatureText(temp.celsius))
            }
            let hottest = SystemMonitorThermalPanel.hottestCelsius(reading)
            #expect(AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-detail-最高", in: hosting
            ) == hottest.map { SystemMonitorThermalPanel.temperatureText($0) })
            #expect(renderedHeadline == thermalText + " · 最高 " + (hottest.map { SystemMonitorThermalPanel.temperatureText($0) } ?? ""))
            #expect(!allDetailIDs.contains("monitor-detail-溫度"))
        }

        let fansName: String
        var fansReason = ""
        if !smcUnavailable, !fans.isEmpty {
            fansName = "real"
            fansReason = "fans=\(fans.count)"
            for fan in fans {
                // Accessibility id follows the 1-based display title.
                #expect(AccessibilityRenderProbe.textFieldStringValue(
                    forIdentifier: "monitor-detail-thermal-fan-\(fan.index + 1)", in: hosting
                ) == SystemMonitorThermalPanel.rpmText(fan.rpm))
            }
            #expect(!allDetailIDs.contains("monitor-detail-thermal-fan"))
        } else {
            fansName = "none"
            fansReason = smcUnavailable
                ? "unavailable state=\(state)"
                : (reading == nil ? "reading=nil" : "no fan keys fans=0")
            #expect(!allDetailIDs.contains { $0.hasPrefix("monitor-detail-thermal-fan") })
        }

        // Evidence: full reading + rendered rows, plus dark/light PNGs.
        let dir = SystemMonitorStyleFixtures.evidenceDirectory()
        var txt: [String] = []
        txt.append("case=\(caseName)")
        txt.append("caseReason=\(caseReason)")
        txt.append("fans=\(fansName)")
        txt.append("fansReason=\(fansReason)")
        txt.append("sessionState=\(state)")
        txt.append("openSucceeded=\(openSucceeded)")
        txt.append("keyCount=\(String(describing: keyCount))")
        txt.append("readingIsNil=\(reading == nil)")
        txt.append("thermal=\(thermal) thermalText=\(thermalText)")
        txt.append("headline=\(expectedHeadline)")
        txt.append("renderedHeadline=\(renderedHeadline ?? "nil")")
        txt.append("temperatures.count=\(temps.count)")
        for temp in temps {
            txt.append("temperature key=\(temp.key) celsius=\(temp.celsius) text=\(SystemMonitorThermalPanel.temperatureText(temp.celsius))")
        }
        txt.append("hottest=\(String(describing: SystemMonitorThermalPanel.hottestCelsius(reading)))")
        txt.append("fans.count=\(fans.count)")
        for fan in fans {
            txt.append("fan index=\(fan.index) rpm=\(String(describing: fan.rpm)) text=\(SystemMonitorThermalPanel.rpmText(fan.rpm))")
        }
        txt.append("expectedDetailIDs=\(expectedIDs.joined(separator: ","))")
        txt.append("renderedDetailIDs=\(renderedIDs.joined(separator: ","))")
        for line in lines {
            if let row = Self.detailRow(line) {
                let rendered = AccessibilityRenderProbe.textFieldStringValue(forIdentifier: row.id, in: hosting)
                txt.append("rendered \(row.id)=\(rendered ?? "nil") expected=\(row.value)")
            } else if case .note(let text) = line {
                txt.append("rendered monitor-detail-thermal-note=\(text)")
            }
        }
        try txt.joined(separator: "\n").write(
            to: dir.appendingPathComponent("thermal-live-rows.txt"),
            atomically: true, encoding: .utf8
        )
        for (appearance, suffix) in [(NSAppearance.Name.darkAqua, "dark"), (.aqua, "light")] as [(NSAppearance.Name, String)] {
            let (liveHosting, liveWindow) = await Self.host(
                Self.view(
                    expanded: [.thermal], snapshot: snap,
                    smcUnavailable: smcUnavailable, smcUnavailableReason: unavailableReason
                ),
                appearance: appearance, height: 760, fitHeight: true
            )
            let rep = try #require(SystemMonitorStyleFixtures.captureFormal(liveHosting))
            let image = NSImage(size: liveHosting.bounds.size)
            image.addRepresentation(rep)
            #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
            try SystemMonitorStyleFixtures.writePNG(
                image, to: dir.appendingPathComponent("thermal-live-expanded-\(suffix).png")
            )
            liveWindow.close()
        }
    }
}
