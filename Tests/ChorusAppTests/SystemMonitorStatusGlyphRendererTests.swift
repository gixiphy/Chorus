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

    @Test("network center icons: 1/2/3 bars, wifi.slash, ethernet network")
    func networkCenterIconsDifferByState() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            @MainActor
            func image(wifiLevel: Int?, ethernet: Bool) -> NSImage {
                SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: .networkWiFi,
                    rings: SystemMonitorStatusRings(
                        outer: SystemMonitorStatusRingValue(
                            shape: .continuous,
                            level: 4,
                            secondaryLevel: wifiLevel,
                            tint: .primary,
                            centerFilled: ethernet ? true : nil
                        ),
                        inner: SystemMonitorStatusRingValue(
                            shape: .continuous, level: 2, tint: .primary
                        )
                    ),
                    ring: .default,
                    appearance: .light,
                    scale: 2
                ))
            }
            let bar1 = image(wifiLevel: 1, ethernet: false)
            let bar2 = image(wifiLevel: 2, ethernet: false)
            let bar3 = image(wifiLevel: 4, ethernet: false)
            let slash = image(wifiLevel: nil, ethernet: false)
            let wired = image(wifiLevel: nil, ethernet: true)
            #expect(bar1.tiffRepresentation != bar2.tiffRepresentation)
            #expect(bar2.tiffRepresentation != bar3.tiffRepresentation)
            #expect(bar1.tiffRepresentation != bar3.tiffRepresentation)
            #expect(slash.tiffRepresentation != bar1.tiffRepresentation)
            #expect(wired.tiffRepresentation != bar3.tiffRepresentation)
            #expect(wired.tiffRepresentation != slash.tiffRepresentation)
            #expect(
                SystemMonitorNetworkCenterIcon.resolve(wifiLevel: nil, isEthernet: true).symbolName
                    == "network"
            )
            #expect(
                SystemMonitorNetworkCenterIcon.resolve(wifiLevel: nil, isEthernet: false).symbolName
                    == "wifi.slash"
            )
        }
    }

    @Test("G-4 network Status Trio arcs differ main/bottom")
    func networkTrioArcsDiffer() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let downHeavy = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous, level: 5, secondaryLevel: 3, tint: .primary
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .continuous, level: 0, tint: .primary
                )
            )
            let upHeavy = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous, level: 0, secondaryLevel: 3, tint: .primary
                ),
                inner: SystemMonitorStatusRingValue(
                    shape: .continuous, level: 5, tint: .primary
                )
            )
            let downImage = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .networkWiFi, rings: downHeavy, ring: .default, appearance: .light, scale: 2
            ))
            let upImage = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .networkWiFi, rings: upHeavy, ring: .default, appearance: .light, scale: 2
            ))
            #expect(downImage.tiffRepresentation != upImage.tiffRepresentation)
            #expect(downImage.size.width == SystemMonitorStatusGlyphRenderer.combinedSide)
            #expect(upImage.size.height == SystemMonitorStatusGlyphRenderer.combinedSide)
            let downTop = opaqueTopCount(downImage)
            let downBottom = opaqueBottomCount(downImage)
            let upTop = opaqueTopCount(upImage)
            let upBottom = opaqueBottomCount(upImage)
            #expect(downTop > downBottom || upBottom > upTop)
            #expect(downTop != upTop || downBottom != upBottom)
        }
    }

    @Test("combined groups ignore ring size picker and stay 22pt")
    func combinedGroupsUseStatusTrioSide() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let rings = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(shape: .continuous, level: 8, tint: .primary),
                inner: SystemMonitorStatusRingValue(shape: .continuous, level: 6, tint: .primary)
            )
            for size in SystemMonitorRingSize.allCases {
                let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: .cpuGPU,
                    rings: rings,
                    ring: SystemMonitorRingStyle(thickness: .regular, size: size, colorMode: .status),
                    appearance: .light,
                    scale: 2
                ))
                #expect(image.size.width == 22)
                #expect(image.size.height == 22)
            }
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

    @Test("batteryThermal uses absolute white/orange/red, not template")
    func batteryThermalAbsoluteThermalColors() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            func rings(innerTint: SystemMonitorStatusItemTint) -> SystemMonitorStatusRings {
                SystemMonitorStatusRings(
                    outer: SystemMonitorStatusRingValue(
                        shape: .continuous, level: 16, tint: .primary
                    ),
                    inner: SystemMonitorStatusRingValue(
                        shape: .segmented, level: 2, tint: innerTint
                    )
                )
            }
            let normal = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: rings(innerTint: .primary),
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            let elevated = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: rings(innerTint: .warning),
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            let overheat = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: rings(innerTint: .critical),
                ring: .default,
                appearance: .dark,
                scale: 2
            ))
            #expect(!normal.isTemplate)
            #expect(!elevated.isTemplate)
            #expect(!overheat.isTemplate)
            #expect(normal.tiffRepresentation != elevated.tiffRepresentation)
            #expect(elevated.tiffRepresentation != overheat.tiffRepresentation)
            let lightElevated = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .batteryThermal,
                rings: rings(innerTint: .warning),
                ring: .default,
                appearance: .light,
                scale: 2
            ))
            #expect(elevated.tiffRepresentation != lightElevated.tiffRepresentation)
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
            // Status-mode cpuGPU paints absolute colors (not a template).
            for appearance in [SystemMonitorStatusAppearance.light, .dark] {
                let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: .cpuGPU, rings: rings, ring: .default, appearance: appearance, scale: 2
                ))
                #expect(!image.isTemplate)
                let bg = appearance == .light
                    ? NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.965, alpha: 1)
                    : NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
                #expect(maxContrastRatio(image, against: bg) >= 3.0)
            }
            // Network keeps absolute colors (not a template).
            let network = SystemMonitorStatusRings(
                outer: SystemMonitorStatusRingValue(
                    shape: .continuous, level: 5, secondaryLevel: 3, tint: .primary
                ),
                inner: SystemMonitorStatusRingValue(shape: .continuous, level: 4, tint: .primary)
            )
            let networkImage = SystemMonitorStatusGlyphRenderer.image(for: .init(
                group: .networkWiFi, rings: network, ring: .default, appearance: .dark, scale: 2
            ))
            #expect(!networkImage.isTemplate)
            let darkBG = NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
            #expect(maxContrastRatio(networkImage, against: darkBG) >= 3.0)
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

    @Test("G-5 status-mode cpuGPU/memoryDisk absolute colors differ by tint")
    func g5StatusModeAbsoluteColors() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            for group in [SystemMonitorStatusGroup.cpuGPU, .memoryDisk] {
                @MainActor
                func image(_ tint: SystemMonitorStatusItemTint, appearance: SystemMonitorStatusAppearance) -> NSImage {
                    SystemMonitorStatusGlyphRenderer.image(for: .init(
                        group: group,
                        rings: SystemMonitorStatusRings(
                            outer: SystemMonitorStatusRingValue(shape: .continuous, level: 12, tint: tint),
                            inner: SystemMonitorStatusRingValue(shape: .continuous, level: 8, tint: tint)
                        ),
                        ring: .default,
                        appearance: appearance,
                        scale: 2
                    ))
                }
                let normal = image(.normal, appearance: .dark)
                let caution = image(.caution, appearance: .dark)
                let critical = image(.critical, appearance: .dark)
                #expect(!normal.isTemplate)
                #expect(!caution.isTemplate)
                #expect(!critical.isTemplate)
                #expect(normal.tiffRepresentation != caution.tiffRepresentation)
                #expect(caution.tiffRepresentation != critical.tiffRepresentation)
                #expect(normal.tiffRepresentation != critical.tiffRepresentation)
                #expect(normal.tiffRepresentation != image(.normal, appearance: .light).tiffRepresentation)
            }
        }
    }

    @Test("G-6 monochrome mode stays template and tint-invariant")
    func g6MonochromeTemplateInvariant() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let mono = SystemMonitorRingStyle(thickness: .regular, size: .large, colorMode: .monochrome)
            @MainActor
            func image(_ tint: SystemMonitorStatusItemTint) -> NSImage {
                SystemMonitorStatusGlyphRenderer.image(for: .init(
                    group: .cpuGPU,
                    rings: SystemMonitorStatusRings(
                        outer: SystemMonitorStatusRingValue(shape: .continuous, level: 12, tint: tint),
                        inner: SystemMonitorStatusRingValue(shape: .continuous, level: 8, tint: tint)
                    ),
                    ring: mono,
                    appearance: .dark,
                    scale: 2
                ))
            }
            let normal = image(.normal)
            let caution = image(.caution)
            let critical = image(.critical)
            #expect(normal.isTemplate)
            #expect(caution.isTemplate)
            #expect(critical.isTemplate)
            #expect(normal.tiffRepresentation == caution.tiffRepresentation)
            #expect(caution.tiffRepresentation == critical.tiffRepresentation)
        }
    }

    @Test("K-1 status colors contrast ≥ 3:1 on menu-bar backgrounds")
    func k1StatusContrastMenuBar() async {
        await withExclusiveGlyphAccess {
            SystemMonitorStatusGlyphRenderer.resetCacheForTesting()
            let lightBG = NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.965, alpha: 1)
            let darkBG = NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
            for tint in [SystemMonitorStatusItemTint.normal, .caution, .critical] {
                for appearance in [SystemMonitorStatusAppearance.light, .dark] {
                    let image = SystemMonitorStatusGlyphRenderer.image(for: .init(
                        group: .cpuGPU,
                        rings: SystemMonitorStatusRings(
                            outer: SystemMonitorStatusRingValue(shape: .continuous, level: 14, tint: tint),
                            inner: SystemMonitorStatusRingValue(shape: .continuous, level: 10, tint: tint)
                        ),
                        ring: .default,
                        appearance: appearance,
                        scale: 2
                    ))
                    let bg = appearance == .light ? lightBG : darkBG
                    #expect(maxContrastRatio(image, against: bg) >= 3.0)
                }
            }
        }
    }

    @Test("K-2 palette normal/caution contrast ≥ 3:1 on panel backgrounds")
    func k2PaletteContrastPanel() {
        let pairs: [(NSAppearance.Name, NSColor)] = [
            (.aqua, .white),
            (.darkAqua, NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)),
        ]
        for (appearanceName, bg) in pairs {
            let appearance = NSAppearance(named: appearanceName)!
            appearance.performAsCurrentDrawingAppearance {
                for color in [SystemMonitorStatusPalette.normal, SystemMonitorStatusPalette.caution] {
                    let resolved = color.usingColorSpace(.deviceRGB) ?? color
                    let bgL = relativeLuminance(bg)
                    let l = relativeLuminance(resolved)
                    let ratio = (max(l, bgL) + 0.05) / (min(l, bgL) + 0.05)
                    #expect(ratio >= 3.0)
                }
            }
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

    private func opaqueTopCount(_ image: NSImage) -> Int {
        guard let rep = bitmap(image) else { return 0 }
        let mid = rep.pixelsHigh / 2
        var top = 0
        // NSBitmapImageRep y=0 is top in colorAt space for TIFF snapshots.
        for y in 0..<mid {
            for x in 0..<rep.pixelsWide {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { top += 1 }
            }
        }
        return top
    }

    private func opaqueBottomCount(_ image: NSImage) -> Int {
        guard let rep = bitmap(image) else { return 0 }
        let mid = rep.pixelsHigh / 2
        var bottom = 0
        for y in mid..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { bottom += 1 }
            }
        }
        return bottom
    }

    private func maxContrastRatio(
        _ image: NSImage,
        against bg: NSColor,
        templateTint: NSColor? = nil
    ) -> Double {
        guard let rep = bitmap(image) else { return 0 }
        let bgL = relativeLuminance(bg)
        var best = 0.0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.2 else { continue }
                let painted: NSColor
                if let templateTint, image.isTemplate {
                    painted = templateTint.withAlphaComponent(color.alphaComponent)
                } else {
                    painted = color
                }
                let l = relativeLuminance(painted)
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
