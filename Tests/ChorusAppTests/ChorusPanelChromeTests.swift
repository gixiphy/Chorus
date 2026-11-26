import AppKit
import ChorusCore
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
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: appearanceName)!
            let instance = "chrome-menu-\(UUID().uuidString)"
            let state = AppState(
                instance: InstanceConfig(arguments: ["/Chorus", "--instance", instance, "--fake-taps"])
            )
            let host = NSHostingView(rootView: MenuBarView().environment(state))
            host.appearance = appearance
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

            // Sample the formal surface — .opacity(0.5) on ChorusPanelSurfaceModifier
            // must drop below the opaque floor even when fillNSColor helper stays 1.
            let color = bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB)
            let alpha = color?.alphaComponent ?? 0
            #expect(alpha >= 0.99, "\(appearanceName) formal MenuBarView surface alpha \(alpha)")

            // Sample a secondary caption against the rendered fill; blending
            // secondaryText with 98% fill must fail AA on the formal surface.
            let fill = color ?? ChorusPanelChrome.fillNSColor(for: appearance)
            let secondary = ChorusPanelChrome.secondaryTextNSColor(for: appearance)
            let ratio = contrastRatio(text: secondary, background: fill)
            #expect(ratio + 0.01 >= 4.5, "\(appearanceName) formal secondary contrast \(ratio)")
        }
    }

    @Test("formalMonitorSurfaceMatchesMenuOpacity")
    @MainActor
    func formalMonitorSurfaceMatchesMenuOpacity() async throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            let suite = "chrome-monitor-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
            let defaults = UserDefaults(suiteName: suite)!
            let preferences = SystemMonitorPreferences(defaults: defaults)
            preferences.enabled = true
            preferences.configuration = SystemMonitorConfiguration(
                enabledMetrics: [.cpu],
                interval: .five
            )
            preferences.statusItem = SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [.cpu]
            )
            let store = SystemMonitorStore(
                preferences: preferences,
                sampler: SystemMonitorSampler(now: { 0 })
            )
            store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 22))
            await StatusBarTestGate.acquire()
            defer { StatusBarTestGate.release() }
            let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
            statusItem.attach(store: store, preferences: preferences)
            defer {
                preferences.statusItem.enabled = false
                statusItem.preferencesChanged()
            }
            statusItem.preferencesChanged()
            var button: NSButton?
            for _ in 0..<80 {
                button = statusItem.statusItemButtonForTesting()
                if button?.window != nil { break }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            let statusButton = try #require(button)
            statusButton.window?.orderFrontRegardless()
            statusItem.performClickForTesting()
            for _ in 0..<80 where !statusItem.popoverIsShownForTesting() {
                statusItem.performClickForTesting()
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            let content = try #require(statusItem.popoverContentViewForTesting())
            content.appearance = appearance
            for _ in 0..<20 {
                content.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: max(1, Int(content.bounds.width * 2)),
                pixelsHigh: max(1, Int(content.bounds.height * 2)),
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
            content.cacheDisplay(in: content.bounds, to: bitmap)
            NSGraphicsContext.restoreGraphicsState()
            let alpha = bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB)?.alphaComponent ?? 0
            #expect(alpha >= 0.99, "\(name) formal monitor surface alpha \(alpha)")
        }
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
        let chromeActive = SourceText.withoutComments(chrome)
        #expect(chromeActive.contains("fillNSColor(for:"))
        #expect(chromeActive.contains("secondaryTextNSColor(for:"))
        #expect(!chromeActive.contains(".opacity(0.5)"))
        #expect(!chromeActive.contains("opacity: 0.5"))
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
