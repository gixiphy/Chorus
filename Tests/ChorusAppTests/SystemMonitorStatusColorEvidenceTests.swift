import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

/// Offscreen evidence PNGs for green / yellow / red × light / dark × five surfaces.
@MainActor
@Suite("SystemMonitorStatusColorEvidenceTests", .serialized)
struct SystemMonitorStatusColorEvidenceTests {
    private enum Band: String {
        case green, yellow, red
    }

    @Test(
        "render evidence PNGs when CHORUS_EVIDENCE_DIR is set",
        .enabled(if: ProcessInfo.processInfo.environment["CHORUS_EVIDENCE_DIR"] != nil)
    )
    func render() throws {
        let dirPath = try #require(ProcessInfo.processInfo.environment["CHORUS_EVIDENCE_DIR"])
        let directory = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for band in [Band.green, .yellow, .red] {
            let snapshot = Self.snapshot(for: band)
            let levels = SystemMonitorStatusLevels.stateless(snapshot)
            for (appearanceName, appearance, statusAppearance) in [
                ("light", NSAppearance.Name.aqua, SystemMonitorStatusAppearance.light),
                ("dark", .darkAqua, .dark),
            ] as [(String, NSAppearance.Name, SystemMonitorStatusAppearance)] {
                try Self.writeMenubar(
                    snapshot: snapshot,
                    levels: levels,
                    layout: .twoLine,
                    mode: .iconAndValue,
                    presentation: .combined,
                    appearance: appearance,
                    statusAppearance: statusAppearance,
                    to: directory.appendingPathComponent(
                        "menubar-combined-twoLine-\(band.rawValue)-\(appearanceName).png"
                    )
                )
                try Self.writeMenubar(
                    snapshot: snapshot,
                    levels: levels,
                    layout: .singleLine,
                    mode: .iconAndValue,
                    presentation: .combined,
                    appearance: appearance,
                    statusAppearance: statusAppearance,
                    to: directory.appendingPathComponent(
                        "menubar-combined-singleLine-\(band.rawValue)-\(appearanceName).png"
                    )
                )
                try Self.writeMenubar(
                    snapshot: snapshot,
                    levels: levels,
                    layout: .twoLine,
                    mode: .iconAndValue,
                    presentation: .modules,
                    appearance: appearance,
                    statusAppearance: statusAppearance,
                    to: directory.appendingPathComponent(
                        "menubar-modules-iconAndValue-\(band.rawValue)-\(appearanceName).png"
                    )
                )
                try Self.writeMenubar(
                    snapshot: snapshot,
                    levels: levels,
                    layout: .twoLine,
                    mode: .valueOnly,
                    presentation: .modules,
                    appearance: appearance,
                    statusAppearance: statusAppearance,
                    to: directory.appendingPathComponent(
                        "menubar-modules-valueOnly-\(band.rawValue)-\(appearanceName).png"
                    )
                )
                try Self.writePanel(
                    snapshot: snapshot,
                    levels: levels,
                    appearance: appearance,
                    to: directory.appendingPathComponent(
                        "panel-collapsed-\(band.rawValue)-\(appearanceName).png"
                    )
                )
            }
        }

        let pngCount = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".png") }
            .count
        #expect(pngCount == 30)
    }

    private static func snapshot(for band: Band) -> SystemMonitorSnapshot {
        switch band {
        case .green:
            return SystemMonitorSnapshot(
                cpu: 30,
                gpu: .percent(20),
                memory: MemoryUsage(
                    totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0,
                    pressure: .normal
                ),
                disk: DiskCapacity(availableBytes: 50, totalBytes: 100, volumeName: nil)
            )
        case .yellow:
            return SystemMonitorSnapshot(
                cpu: 70,
                gpu: .percent(65),
                memory: MemoryUsage(
                    totalBytes: 100, usedBytes: 60, compressedBytes: 0, swapUsedBytes: 0,
                    pressure: .warning
                ),
                disk: DiskCapacity(availableBytes: 15, totalBytes: 100, volumeName: nil)
            )
        case .red:
            return SystemMonitorSnapshot(
                cpu: 95,
                gpu: .percent(90),
                memory: MemoryUsage(
                    totalBytes: 100, usedBytes: 90, compressedBytes: 0, swapUsedBytes: 0,
                    pressure: .critical
                ),
                disk: DiskCapacity(availableBytes: 5, totalBytes: 100, volumeName: nil)
            )
        }
    }

    private static func writeMenubar(
        snapshot: SystemMonitorSnapshot,
        levels: SystemMonitorStatusLevels,
        layout: SystemMonitorStatusLayout,
        mode: SystemMonitorStatusDisplayMode,
        presentation: SystemMonitorStatusPresentation,
        appearance: NSAppearance.Name,
        statusAppearance: SystemMonitorStatusAppearance,
        to url: URL
    ) throws {
        var config: SystemMonitorStatusItemConfiguration
        switch presentation {
        case .combined:
            config = .newInstall
            config.presentation = .combined
            config.layout = layout
            config.enabledGroups = [.cpuGPU, .memoryDisk]
            for group in [SystemMonitorStatusGroup.cpuGPU, .memoryDisk] {
                config.setDisplayMode(mode, for: group)
            }
        case .modules:
            config = SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [.cpu, .gpu, .memory, .disk]
            )
            config.presentation = .modules
            config.layout = layout
            for metric in [SystemMonitorMetric.cpu, .gpu, .memory, .disk] {
                config.setDisplayMode(mode, for: metric)
            }
        }
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snapshot,
            configuration: config,
            levels: levels
        )
        let view = SystemMonitorStatusItemView(
            columns: columns,
            layout: layout,
            ring: .default,
            appearance: statusAppearance,
            barHeight: 22,
            backingScale: 2
        )
        .frame(height: 22)
        .padding(8)
        .background(appearance == .darkAqua ? Color.black.opacity(0.85) : Color(white: 0.96))

        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        let fitting = hosting.fittingSize
        hosting.frame = NSRect(
            x: 0, y: 0,
            width: max(220, fitting.width),
            height: max(36, fitting.height)
        )
        hosting.layoutSubtreeIfNeeded()
        let image = SystemMonitorStyleFixtures.imageFromView(hosting)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        try SystemMonitorStyleFixtures.writePNG(image, to: url)
    }

    private static func writePanel(
        snapshot: SystemMonitorSnapshot,
        levels: SystemMonitorStatusLevels,
        appearance: NSAppearance.Name,
        to url: URL
    ) throws {
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.cpu, .gpu, .memory, .disk],
            snapshot: snapshot,
            statusLevels: levels,
            panelExpanded: .constant([]),
            updateIntervalSeconds: 2,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: []
        )
        .frame(width: 360, height: 280)

        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 360, height: 280)
        )
        defer { window.close() }
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hosting.layoutSubtreeIfNeeded()
        }
        let image = SystemMonitorStyleFixtures.imageFromView(hosting)
        #expect(SystemMonitorStyleFixtures.hasNonEmptyPixels(image))
        try SystemMonitorStyleFixtures.writePNG(image, to: url)
    }
}
