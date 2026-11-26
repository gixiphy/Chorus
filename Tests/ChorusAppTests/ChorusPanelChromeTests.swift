import AppKit
import SwiftUI
import Testing
@testable import Chorus

@Suite("ChorusPanelChrome")
struct ChorusPanelChromeTests {
    @Test("fillStaysNearlyOpaqueInLightAndDark")
    func fillStaysNearlyOpaqueInLightAndDark() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            // Must read the formal token — a hard-coded NSColor twin would stay
            // green if MenuBarView passed chorusPanelSurface alpha 0.5 or if
            // secondaryText drifted toward the fill.
            let fill = ChorusPanelChrome.fillNSColor(for: appearance)
            let resolved = fill.usingColorSpace(.deviceRGB) ?? fill
            #expect(resolved.alphaComponent >= 0.99, "\(name) alpha \(resolved.alphaComponent)")
        }
    }

    @Test("secondaryTextMeetsAAOnPanelFill")
    func secondaryTextMeetsAAOnPanelFill() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            let ratio = contrastRatio(
                text: ChorusPanelChrome.secondaryTextNSColor(for: appearance),
                background: ChorusPanelChrome.fillNSColor(for: appearance)
            )
            #expect(ratio + 0.01 >= 4.5, "\(name) contrast \(ratio)")
        }
    }

    @Test("formalMenuSurfaceUsesOpaqueTokenFill")
    @MainActor
    func formalMenuSurfaceUsesOpaqueTokenFill() async throws {
        let name = "chrome-menu-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let host = NSHostingView(rootView: MenuBarView().environment(state))
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 300, height: 420)
        )
        defer { window.close() }
        for _ in 0..<40 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(host.bounds.width * 2)),
            pixelsHigh: max(1, Int(host.bounds.height * 2)),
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
        host.cacheDisplay(in: host.bounds, to: bitmap)
        NSGraphicsContext.restoreGraphicsState()

        // Sample the panel corner — chorusPanelSurface(alpha: 0.5) on the formal
        // menu must drop below the opaque floor.
        let color = bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB)
        let alpha = color?.alphaComponent ?? 0
        #expect(alpha >= 0.99, "formal MenuBarView surface alpha \(alpha)")
    }

    @Test("monitorAndMenuApplyPanelSurface")
    func monitorAndMenuApplyPanelSurface() throws {
        let menu = try SourceText.load(repoRelative: "Chorus/UI/MenuBarView.swift")
        let monitor = try SourceText.load(
            repoRelative: "Chorus/Monitor/SystemMonitorStatusItemController.swift"
        )
        let calendar = try SourceText.load(repoRelative: "Chorus/UI/MenuBarCalendarView.swift")
        let overlay = try SourceText.load(repoRelative: "Chorus/Dock/DockOverlayPanel.swift")
        let arrangement = try SourceText.load(
            repoRelative: "Chorus/WindowManagement/WindowArrangementMenuSection.swift"
        )
        let osd = try SourceText.load(repoRelative: "Chorus/MediaKeys/KeyOSDController.swift")
        let widget = try SourceText.load(repoRelative: "Chorus/UI/SystemMonitorDesktopWidget.swift")
        for (label, source) in [
            ("menu", menu), ("monitor", monitor), ("calendar", calendar),
            ("overlay", overlay), ("arrangement", arrangement), ("osd", osd), ("widget", widget),
        ] {
            let active = SourceText.withoutComments(source)
            #expect(active.contains("chorusPanelSurface"), "\(label) missing chorusPanelSurface")
            #expect(!active.contains(".ultraThinMaterial"), "\(label) still uses ultraThinMaterial")
        }
        let chrome = try SourceText.load(repoRelative: "Chorus/UI/ChorusPanelChrome.swift")
        #expect(
            SourceText.withoutComments(chrome).contains("alpha: 1")
                || SourceText.withoutComments(chrome).contains("alpha:1")
        )
        // MenuBarView must call the opaque default — not chorusPanelSurface(... 0.5).
        let menuActive = SourceText.withoutComments(menu)
        #expect(menuActive.contains(".chorusPanelSurface()"))
        #expect(!menuActive.contains("chorusPanelSurface(cornerRadius"))
    }

    private func contrastRatio(text: NSColor, background: NSColor) -> CGFloat {
        let t = text.usingColorSpace(.deviceRGB) ?? text
        let b = background.usingColorSpace(.deviceRGB) ?? background
        func luminance(_ c: NSColor) -> CGFloat {
            func channel(_ v: CGFloat) -> CGFloat {
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(c.redComponent)
                + 0.7152 * channel(c.greenComponent)
                + 0.0722 * channel(c.blueComponent)
        }
        let lighter = max(luminance(t), luminance(b))
        let darker = min(luminance(t), luminance(b))
        return (lighter + 0.05) / (darker + 0.05)
    }
}
