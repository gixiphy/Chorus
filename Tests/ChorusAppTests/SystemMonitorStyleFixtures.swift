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

    /// Merged 溫度 fixture: three sensors + one fan (values are fixture data, not product constants).
    static func thermalMergeSnapshot(thermal: SystemMonitorThermal = .nominal) -> SystemMonitorSnapshot {
        var snap = snapshot(thermal: thermal, includeSMC: true)
        snap.smc = SMCReading(
            temperatures: [
                SMCTemperature(key: "TCMb", celsius: 49),
                SMCTemperature(key: "TCHP", celsius: 38),
                SMCTemperature(key: "TB0T", celsius: 32),
            ],
            fans: [SMCFan(index: 0, rpm: 1200)]
        )
        return snap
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

    /// Fixed 2× capture: `rep.size = view.bounds.size`, pixels = 2×.
    /// Does not use `NSGraphicsContext.current` (that path only paints one quadrant).
    @MainActor
    static func captureFormal(_ view: NSView, scale: CGFloat = 2) -> NSBitmapImageRep? {
        let bounds = view.bounds
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(bounds.width * scale)),
            pixelsHigh: max(1, Int(bounds.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = bounds.size
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    /// Max R+G+B channel delta sum vs `bg` over every pixel in `rect` (content coords).
    static func maxChannelDeltaSum(
        _ bitmap: NSBitmapImageRep,
        rect: NSRect,
        contentBounds: NSRect,
        bg: NSColor,
        isFlipped: Bool = true
    ) -> Double {
        guard rect.width > 0, rect.height > 0, contentBounds.width > 0, contentBounds.height > 0 else {
            return 0
        }
        let scaleX = CGFloat(bitmap.pixelsWide) / contentBounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / contentBounds.height
        let bgRGB = bg.usingColorSpace(.deviceRGB) ?? bg
        let minX = Int(floor(rect.minX * scaleX))
        let maxX = Int(ceil(rect.maxX * scaleX))
        let minY: Int
        let maxY: Int
        if isFlipped {
            minY = Int(floor(rect.minY * scaleY))
            maxY = Int(ceil(rect.maxY * scaleY))
        } else {
            minY = Int(floor((contentBounds.height - rect.maxY) * scaleY))
            maxY = Int(ceil((contentBounds.height - rect.minY) * scaleY))
        }
        var maxDelta = 0.0
        for x in minX...maxX {
            for y in minY...maxY {
                let px = min(max(x, 0), bitmap.pixelsWide - 1)
                let py = min(max(y, 0), bitmap.pixelsHigh - 1)
                guard let color = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else { continue }
                let delta =
                    abs(Double(color.redComponent - bgRGB.redComponent) * 255)
                    + abs(Double(color.greenComponent - bgRGB.greenComponent) * 255)
                    + abs(Double(color.blueComponent - bgRGB.blueComponent) * 255)
                maxDelta = max(maxDelta, delta)
            }
        }
        return maxDelta
    }

    /// 3×3 average color around a content-space point (flipped = y down from top).
    static func averageColor(
        _ bitmap: NSBitmapImageRep,
        atContent point: CGPoint,
        contentBounds: NSRect,
        isFlipped: Bool = true
    ) -> NSColor? {
        guard contentBounds.width > 0, contentBounds.height > 0 else { return nil }
        let scaleX = CGFloat(bitmap.pixelsWide) / contentBounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / contentBounds.height
        let cx = Int(point.x * scaleX)
        let cy: Int
        if isFlipped {
            cy = Int(point.y * scaleY)
        } else {
            cy = Int((contentBounds.height - point.y) * scaleY)
        }
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0, n = 0.0
        for dx in -1...1 {
            for dy in -1...1 {
                let x = min(max(cx + dx, 0), bitmap.pixelsWide - 1)
                let y = min(max(cy + dy, 0), bitmap.pixelsHigh - 1)
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                r += c.redComponent
                g += c.greenComponent
                b += c.blueComponent
                a += c.alphaComponent
                n += 1
            }
        }
        guard n > 0 else { return nil }
        return NSColor(deviceRed: r / n, green: g / n, blue: b / n, alpha: a / n)
    }

    /// True when every sampled pixel in `rect` (content coordinates) is near the
    /// mean background of the bitmap — used to catch stray headline/sparkline strokes.
    ///
    /// `isFlipped` must match the captured view (`NSHostingView` is flipped). A
    /// y-up mapping samples the footer when module rows sit at the top and makes
    /// baseline / stray-stroke locks latch onto「設定」ink instead of the mid-band.
    static func regionIsNearBackground(
        _ bitmap: NSBitmapImageRep,
        rect: NSRect,
        contentBounds: NSRect,
        threshold: Double = 28,
        isFlipped: Bool = true,
        bgPoint: CGPoint? = nil
    ) -> Bool {
        guard rect.width > 0, rect.height > 0, contentBounds.width > 0, contentBounds.height > 0 else {
            return true
        }
        let scaleX = CGFloat(bitmap.pixelsWide) / contentBounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / contentBounds.height
        let samplePoint = bgPoint ?? CGPoint(x: 4, y: isFlipped ? 4 : contentBounds.height - 4)
        let bg = averageColor(
            bitmap,
            atContent: samplePoint,
            contentBounds: contentBounds,
            isFlipped: isFlipped
        )
        let bgComponents = bg?.usingColorSpace(.deviceRGB)?.cgColor.components ?? [0, 0, 0, 1]

        let minX = Int(rect.minX * scaleX)
        let maxX = Int(rect.maxX * scaleX)
        let minY: Int
        let maxY: Int
        if isFlipped {
            minY = Int(rect.minY * scaleY)
            maxY = Int(rect.maxY * scaleY)
        } else {
            minY = Int((contentBounds.height - rect.maxY) * scaleY)
            maxY = Int((contentBounds.height - rect.minY) * scaleY)
        }
        var checked = 0
        for x in stride(from: minX, through: maxX, by: max(1, (maxX - minX) / 8)) {
            for y in stride(from: minY, through: maxY, by: max(1, (maxY - minY) / 4)) {
                let px = min(max(x, 0), bitmap.pixelsWide - 1)
                let py = min(max(y, 0), bitmap.pixelsHigh - 1)
                guard let color = bitmap.colorAt(x: px, y: py)?
                    .usingColorSpace(.deviceRGB)?.cgColor.components
                else { continue }
                checked += 1
                var delta = 0.0
                for i in 0..<min(3, bgComponents.count) {
                    delta += abs(Double(color[i] - bgComponents[i]) * 255)
                }
                if delta > threshold {
                    return false
                }
            }
        }
        return checked > 0
    }
}
