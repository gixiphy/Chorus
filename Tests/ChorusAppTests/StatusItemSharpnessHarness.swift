import AppKit
import ChorusCore
import SwiftUI
@testable import Chorus

/// Renders the formal status-item view the way the menu bar shows it, at a
/// chosen backing scale, and models the multi-display replicant.
///
/// Replicant model (verified against Fi's 2026-12-02 screenshots, mean alpha
/// error 0.4/255): a status item on a non-main display is the main display's
/// 2x pixels, box-downsampled to the other display's scale, vertically centred
/// on that display's (shorter) menu bar. Nothing is re-laid out at 1x, so any
/// half-point offset in the 2x layout becomes a half-pixel smear at 1x.
@MainActor
enum StatusItemSharpnessHarness {
    /// Window whose backing scale is fixed, so SwiftUI lays out and AppKit
    /// rasterises exactly as on a display of that scale.
    final class FixedScaleWindow: NSWindow {
        var fixedScale: CGFloat = 2
        override var backingScaleFactor: CGFloat { fixedScale }
    }

    struct Capture {
        /// Premultiplied RGBA, row 0 = top.
        var pixels: [UInt8]
        var width: Int
        var height: Int
        var scale: CGFloat

        func alpha(_ x: Int, _ y: Int) -> Int { Int(pixels[(y * width + x) * 4 + 3]) }
    }

    static func sampleRender(
        appearance: SystemMonitorStatusAppearance = .dark,
        configuration: SystemMonitorStatusItemConfiguration = .newInstall
    ) -> SystemMonitorStatusRender {
        SystemMonitorStatusItemFormatting.statusRender(
            snapshot: SystemMonitorStatusPreviewSample.snapshot,
            configuration: configuration,
            appearance: appearance
        )
    }

    /// Network-only (Fi's screenshot): the Wi-Fi/network combined group alone.
    static func networkOnlyConfiguration() -> SystemMonitorStatusItemConfiguration {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.networkWiFi]
        return config
    }

    /// Lays out the status-item view exactly like `refreshTitle()` on a button
    /// of `buttonHeight` and captures the button at `scale`.
    static func captureButton(
        render: SystemMonitorStatusRender,
        buttonHeight: CGFloat,
        scale: CGFloat
    ) -> Capture {
        let root = SystemMonitorStatusItemView(
            columns: render.columns,
            layout: render.layout,
            ring: render.ring,
            appearance: render.appearance,
            barHeight: SystemMonitorStatusItemPlacement.contentHeight(buttonHeight: buttonHeight),
            backingScale: scale
        )
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = NSAppearance(named: render.appearance == .dark ? .darkAqua : .aqua)
        let fitting = hosting.fittingSize
        let placement = SystemMonitorStatusItemPlacement(
            fitting: fitting,
            buttonHeight: buttonHeight,
            backingScale: scale
        )
        let buttonSize = NSSize(width: placement.itemLength, height: buttonHeight)
        let window = FixedScaleWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: buttonSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.fixedScale = scale
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        let container = NSView(frame: NSRect(origin: .zero, size: buttonSize))
        container.wantsLayer = true
        window.contentView = container
        container.addSubview(hosting)
        hosting.frame = placement.hostingFrame
        hosting.layoutSubtreeIfNeeded()
        container.layoutSubtreeIfNeeded()

        let pxW = Int((buttonSize.width * scale).rounded(.up))
        let pxH = Int((buttonSize.height * scale).rounded(.up))
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pxW * 4,
            bitsPerPixel: 32
        )!
        rep.size = buttonSize
        container.cacheDisplay(in: container.bounds, to: rep)
        window.orderOut(nil)
        window.close()
        var pixels = [UInt8](repeating: 0, count: pxW * pxH * 4)
        if let data = rep.bitmapData {
            for i in 0..<pixels.count { pixels[i] = data[i] }
        }
        return Capture(pixels: pixels, width: pxW, height: pxH, scale: scale)
    }

    /// Replicant on another display: shift the 2x capture by the menu-bar
    /// height difference (centred) and area-resample it to `targetScale`
    /// (0.5 of the 2x pixels on a 1x display, 0.75 on a 1.5x scaled mode).
    static func replicant(
        of capture: Capture,
        mainBarHeight: CGFloat,
        otherBarHeight: CGFloat,
        targetScale: CGFloat = 1
    ) -> Capture {
        precondition(capture.scale == 2)
        let shiftPt = (mainBarHeight - otherBarHeight) / 2
        let ratio = capture.scale / targetScale // source px per target px
        let outH = Int((otherBarHeight * targetScale).rounded(.down))
        let outW = Int((CGFloat(capture.width) / ratio).rounded(.down))
        var out = [UInt8](repeating: 0, count: outW * outH * 4)
        let shiftPx = shiftPt * capture.scale
        func overlap(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> CGFloat {
            max(0, min(a1, b1) - max(a0, b0))
        }
        for y in 0..<outH {
            let sy0 = CGFloat(y) * ratio + shiftPx
            let sy1 = sy0 + ratio
            for x in 0..<outW {
                let sx0 = CGFloat(x) * ratio
                let sx1 = sx0 + ratio
                var acc = [CGFloat](repeating: 0, count: 4)
                var area: CGFloat = 0
                var py = Int(sy0.rounded(.down))
                while CGFloat(py) < sy1 {
                    let wy = overlap(CGFloat(py), CGFloat(py + 1), sy0, sy1)
                    var px = Int(sx0.rounded(.down))
                    while CGFloat(px) < sx1 {
                        let w = wy * overlap(CGFloat(px), CGFloat(px + 1), sx0, sx1)
                        if w > 0 {
                            area += w
                            if py >= 0, py < capture.height, px >= 0, px < capture.width {
                                for c in 0..<4 {
                                    acc[c] += w * CGFloat(capture.pixels[(py * capture.width + px) * 4 + c])
                                }
                            }
                        }
                        px += 1
                    }
                    py += 1
                }
                for c in 0..<4 {
                    out[(y * outW + x) * 4 + c] = UInt8(min(255, (acc[c] / max(area, 0.0001)).rounded()))
                }
            }
        }
        return Capture(pixels: out, width: outW, height: outH, scale: targetScale)
    }

    /// Bottom pixel boundary (baseline) of every horizontal text band whose
    /// columns are `>= minX`: last row reaching 25 % of the band's peak ink.
    static func textBandBaselines(_ capture: Capture, minX: Int) -> [Int] {
        var sums = [Int](repeating: 0, count: capture.height)
        for y in 0..<capture.height {
            for x in minX..<capture.width { sums[y] += capture.alpha(x, y) }
        }
        var result: [Int] = []
        var y = 0
        while y < capture.height {
            guard sums[y] > 0 else { y += 1; continue }
            var end = y
            while end + 1 < capture.height, sums[end + 1] > 0 { end += 1 }
            let peak = sums[y...end].max() ?? 0
            if let last = (y...end).last(where: { sums[$0] * 4 >= peak }) {
                result.append(last + 1)
            }
            y = end + 1
        }
        return result
    }

    /// Share of inked pixels that are half-covered (alpha 20–80 % of the
    /// image's peak). A crisp, grid-aligned rendering keeps this low; a
    /// half-pixel smear doubles edge pixels and pushes it up.
    static func smearRatio(_ capture: Capture) -> Double {
        var peak = 0
        for y in 0..<capture.height { for x in 0..<capture.width { peak = max(peak, capture.alpha(x, y)) } }
        guard peak > 0 else { return 1 }
        var inked = 0
        var half = 0
        for y in 0..<capture.height {
            for x in 0..<capture.width {
                let a = Double(capture.alpha(x, y)) / Double(peak)
                if a > 0.08 { inked += 1 }
                if a > 0.2 && a < 0.8 { half += 1 }
            }
        }
        return inked == 0 ? 1 : Double(half) / Double(inked)
    }

    /// Row/column ink-edge energy: sum of squared alpha differences between
    /// neighbours, normalised by ink. Sharper = higher.
    static func edgeEnergy(_ capture: Capture) -> Double {
        var energy = 0.0
        var ink = 0.0
        for y in 0..<capture.height {
            for x in 0..<capture.width {
                let a = Double(capture.alpha(x, y)) / 255
                ink += a
                if x + 1 < capture.width {
                    let d = a - Double(capture.alpha(x + 1, y)) / 255
                    energy += d * d
                }
                if y + 1 < capture.height {
                    let d = a - Double(capture.alpha(x, y + 1)) / 255
                    energy += d * d
                }
            }
        }
        return ink == 0 ? 0 : energy / ink
    }

    static func writePNG(_ capture: Capture, to url: URL, magnify: Int = 1) throws {
        let w = capture.width * magnify
        let h = capture.height * magnify
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: w * 4,
            bitsPerPixel: 32
        )!
        let data = rep.bitmapData!
        for y in 0..<h {
            for x in 0..<w {
                let si = ((y / magnify) * capture.width + (x / magnify)) * 4
                let di = (y * w + x) * 4
                for c in 0..<4 { data[di + c] = capture.pixels[si + c] }
            }
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    /// Optional evidence directory (`TEST_RUNNER_CHORUS_SHARPNESS_DIR`).
    static var evidenceDirectory: URL? {
        guard let raw = ProcessInfo.processInfo.environment["CHORUS_SHARPNESS_DIR"], !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }
}
