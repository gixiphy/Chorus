import AppKit
import ChorusCore
import Foundation
import SwiftUI
@testable import Chorus

/// Shared fake snapshot / render helpers for §5.4 before/after style evidence.
enum SystemMonitorStyleFixtures {
    static let evidenceEnvKey = "CHORUS_RENDER_EVIDENCE_DIR"

    /// Fixed snapshot used for before/after PNGs (plan §5.4).
    static func snapshot(
        thermal: SystemMonitorThermal = .nominal,
        batteryPercent: Int = 76,
        includeSMC: Bool = false
    ) -> SystemMonitorSnapshot {
        let smc: SMCReading? = includeSMC
            ? SMCReading(
                temperatures: [SMCTemperature(key: "Tc0P", celsius: 52)],
                fans: []
            )
            : nil
        return SystemMonitorSnapshot(
            cpu: 34,
            gpu: .percent(18),
            memory: MemoryUsage(
                totalBytes: 18 * 1_073_741_824,
                usedBytes: 10 * 1_073_741_824,
                compressedBytes: 1_500_000_000,
                swapUsedBytes: 200_000_000
            ),
            network: NetworkRate(
                downBytesPerSecond: 2.4 * 1_000_000,
                upBytesPerSecond: 340 * 1_000
            ),
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: batteryPercent,
                    isCharging: false,
                    onAC: false,
                    minutesToEmpty: 180,
                    minutesToFull: nil
                ),
                thermal: thermal
            ),
            disk: DiskCapacity(
                availableBytes: 185 * 1_073_741_824,
                totalBytes: 512 * 1_073_741_824
            ),
            processes: [
                ProcessUsage(pid: 1, name: "kernel_task", cpuPercent: 12),
                ProcessUsage(pid: 2, name: "Chorus", cpuPercent: 8),
            ],
            smc: smc
        )
    }

    static var panelMetrics: Set<SystemMonitorMetric> {
        [.cpu, .gpu, .memory, .disk, .network, .battery, .thermal, .processes]
    }

    static func statusItemConfiguration() -> SystemMonitorStatusItemConfiguration {
        SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .thermal, .gpu, .battery]
        )
    }

    /// Resolve evidence directory: env override, else repo `.coord-evidence/b144-style`
    /// when that folder already exists (delivery path), else temp (assert-only).
    static func evidenceDirectory(create: Bool = true) -> URL {
        if let raw = ProcessInfo.processInfo.environment[evidenceEnvKey], !raw.isEmpty {
            let url = URL(fileURLWithPath: raw, isDirectory: true)
            if create {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            return url
        }
        if let repoEvidence = repoEvidenceDirectoryIfPresent() {
            return repoEvidence
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chorus-b144-style-\(UUID().uuidString)", isDirectory: true)
        if create {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// Walk up from this source file to find `.coord-evidence/b144-style` when pre-created.
    private static func repoEvidenceDirectoryIfPresent() -> URL? {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            let candidate = url.appendingPathComponent(".coord-evidence/b144-style", isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("project.yml").path) {
                // Repo root without evidence dir — do not create here (temp fallback).
                return nil
            }
        }
        return nil
    }

    @MainActor
    static func renderView<V: View>(
        _ view: V,
        size: CGSize? = nil,
        appearance: NSAppearance.Name = .aqua
    ) -> NSImage {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        let fitting = size ?? hosting.fittingSize
        let width = max(1, fitting.width.isFinite ? fitting.width : 300)
        let height = max(1, fitting.height.isFinite ? fitting.height : 40)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.layoutSubtreeIfNeeded()
        return imageFromView(hosting)
    }

    @MainActor
    static func imageFromView(_ view: NSView) -> NSImage {
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            return NSImage(size: bounds.size)
        }
        view.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    @MainActor
    static func renderStatusTitleString(
        snapshot: SystemMonitorSnapshot,
        configuration: SystemMonitorStatusItemConfiguration,
        appearance: NSAppearance.Name = .aqua
    ) -> NSImage {
        let title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: snapshot,
            configuration: configuration
        )
        let font = NSFont.menuBarFont(ofSize: 0)
        let color: NSColor = appearance == .darkAqua ? .white : .black
        let attributed = NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        )
        let size = attributed.size()
        let image = NSImage(size: NSSize(width: max(1, size.width + 8), height: max(1, size.height + 4)))
        image.lockFocus()
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            attributed.draw(at: NSPoint(x: 4, y: 2))
        }
        image.unlockFocus()
        return image
    }

    static func writePNG(_ image: NSImage, to url: URL) throws {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:])
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
    }

    static func hasNonEmptyPixels(_ image: NSImage) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.bitmapData
        else { return false }
        let bytes = rep.bytesPerRow * rep.pixelsHigh
        for i in 0..<bytes where data[i] != 0 {
            return true
        }
        return false
    }
}
