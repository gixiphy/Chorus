import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorStatusGlyphRenderer", .serialized)
struct SystemMonitorStatusGlyphRendererTests {
    /// Share StatusBarTestGate with status-item controller tests so the static
    /// glyph cache / renderCount cannot be cleared mid-assertion.
    private func withExclusiveGlyphAccess(_ body: @MainActor () -> Void) async {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        body()
    }

    @Test("G-4 cache miss increments once; hit reuses")
    func cacheHitDoesNotRerender() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let rings = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(shape: .continuous, level: 8, tint: .primary),
                inner: SystemMonitorStatusRingValue(shape: .continuous, level: 6, tint: .warning)
            )
            let key = SystemMonitorStatusGlyphRenderer.GlyphKey(
                group: .cpuGPU,
                rings: rings,
                ring: .default,
                appearance: .light,
                scale: 2
            )
            let before = SystemMonitorStatusGlyphRenderer.renderCountForTesting
            _ = SystemMonitorStatusGlyphRenderer.image(for: key)
            #expect(SystemMonitorStatusGlyphRenderer.renderCountForTesting == before + 1)
            _ = SystemMonitorStatusGlyphRenderer.image(for: key)
            #expect(SystemMonitorStatusGlyphRenderer.renderCountForTesting == before + 1)
        }
    }

    @Test("G-4 network halves differ left/right")
    func networkHalvesDiffer() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let downHeavy = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .networkHalves, level: 5, secondaryLevel: 0, tint: .primary
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .dashedTrack, level: nil, tint: .unavailable
                )
            )
            let upHeavy = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .networkHalves, level: 0, secondaryLevel: 5, tint: .primary
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .dashedTrack, level: nil, tint: .unavailable
                )
            )
            let downImage = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .networkWiFi, rings: downHeavy, ring: .default, appearance: .light, scale: 2
            ))
            let upImage = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .networkWiFi, rings: upHeavy, ring: .default, appearance: .light, scale: 2
            ))
            #expect(downImage.tiffRepresentation != upImage.tiffRepresentation)
            // Left/right may flip in TIFF space vs CG drawing space; require the
            // two images to put ink on opposite halves relative to each other.
            let downBias = opaqueLeftCount(downImage) - opaqueRightCount(downImage)
            let upBias = opaqueLeftCount(upImage) - opaqueRightCount(upImage)
            #expect(downBias != upBias)
            #expect(downBias * upBias < 0 || abs(downBias - upBias) > 20)
        }
    }

    @Test("G-4 thermal segments differ by level")
    func thermalSegmentsDiffer() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let image2 = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: SystemMonitorStatusRings(
                    outer: SystemMonitorStatusRingValue(
                        shape: .continuous, level: 16, tint: .primary
                    ),
                    inner: SystemMonitorStatusRingValue(
                        shape: .segmented, level: 2, tint: .warning
                    )
                ),
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            let image3 = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: SystemMonitorStatusRings(
                    outer: SystemMonitorStatusRingValue(
                        shape: .continuous, level: 16, tint: .primary
                    ),
                    inner: SystemMonitorStatusRingValue(
                        shape: .segmented, level: 3, tint: .warning
                    )
                ),
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            #expect(opaquePixelCount(image2) != opaquePixelCount(image3))
        }
    }

    @Test("G-4 contrast against menu-bar backgrounds")
    func contrastAgainstMenuBarBackgrounds() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let rings = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(shape: .continuous, level: 18, tint: .critical),
                inner: SystemMonitorStatusRingValue(shape: .continuous, level: 10, tint: .warning)
            )
            for appearance in [SystemMonitorStatusAppearance.light, .dark] {
                let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: .cpuGPU, rings: rings, ring: .default, appearance: appearance, scale: 2
                ))
                let bg = appearance == .light
                    ? NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.965, alpha: 1)
                    : NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
                #expect(maxContrastRatio(image, against: bg) >= 3.0)
            }
        }
    }

    @Test("module SF Symbol contrast on dark menu bar ≥ 3:1")
    func moduleSymbolContrastOnDarkMenuBar() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let gauge = SystemMonitorStatusGauge(kind: .percent, level: 8, tint: .primary)
            let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                metric: .cpu,
                gauge: gauge,
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            let bg = NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
            #expect(maxContrastRatio(image, against: bg) >= 3.0)
        }
    }

    private func opaquePixelCount(_ image: NSImage) -> Int {
        guard let rep = bitmap(image) else { return 0 }
        var count = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { count += 1 }
            }
        }
        return count
    }

    private func opaqueLeftCount(_ image: NSImage) -> Int {
        guard let rep = bitmap(image) else { return 0 }
        let mid = rep.pixelsWide / 2
        var left = 0
        for x in 0..<mid {
            for y in 0..<rep.pixelsHigh {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { left += 1 }
            }
        }
        return left
    }

    private func opaqueRightCount(_ image: NSImage) -> Int {
        guard let rep = bitmap(image) else { return 0 }
        let mid = rep.pixelsWide / 2
        var right = 0
        for x in mid..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { right += 1 }
            }
        }
        return right
    }

    private func maxContrastRatio(_ image: NSImage, against bg: NSColor) -> Double {
        guard let rep = bitmap(image) else { return 0 }
        let bgL = relativeLuminance(bg)
        var best = 0.0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.2 else { continue }
                let l = relativeLuminance(color)
                let ratio = (max(l, bgL) + 0.05) / (min(l, bgL) + 0.05)
                best = max(best, ratio)
            }
        }
        return best
    }

    private func relativeLuminance(_ color: NSColor) -> Double {
        let c = color.usingColorSpace(.deviceRGB) ?? color
        func channel(_ v: CGFloat) -> Double {
            let s = Double(v)
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.redComponent)
            + 0.7152 * channel(c.greenComponent)
            + 0.0722 * channel(c.blueComponent)
    }

    private func bitmap(_ image: NSImage) -> NSBitmapImageRep? {
        guard let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }
}
