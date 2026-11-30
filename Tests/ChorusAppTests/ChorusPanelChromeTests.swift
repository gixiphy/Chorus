import AppKit
import ChorusCore
import SwiftUI
import Testing
@testable import Chorus

@Suite("ChorusPanelChrome", .serialized)
@MainActor
struct ChorusPanelChromeTests {
    @Test("fillStaysNearlyOpaqueInLightAndDark")
    func fillStaysNearlyOpaqueInLightAndDark() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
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
    func formalMenuSurfaceUsesOpaqueTokenFill() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        var menuFills: [NSAppearance.Name: NSColor] = [:]
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: appearanceName)!
            let instance = "chrome-menu-\(UUID().uuidString)"
            let state = AppState(
                instance: InstanceConfig(arguments: ["/Chorus", "--instance", instance, "--fake-taps"])
            )
            // Keep formal extras off so this menu host does not steal the status bar
            // from formalMonitorSurfaceMatchesMenuOpacity in the same serialized suite.
            state.systemMonitorPreferences.enabled = false
            state.systemMonitorPreferences.statusItem = SystemMonitorStatusItemConfiguration(
                enabled: false,
                metrics: state.systemMonitorPreferences.statusItem.metrics
            )
            state.systemMonitorStatusItem.preferencesChanged()
            state.settings.windowArrangementEnabled = false
            state.windowArrangementStatusItem.preferencesChanged()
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
            // Fit the host to the opaque panel — a taller empty window leaves
            // transparent corners that are not part of chorusPanelSurface.
            let fitted = CGSize(
                width: 300,
                height: max(120, host.fittingSize.height)
            )
            host.frame = NSRect(origin: .zero, size: fitted)
            window.setContentSize(fitted)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(SystemMonitorStyleFixtures.captureFormal(host))
            let expectedFill = ChorusPanelChrome.fillNSColor(for: appearance)
                .usingColorSpace(.deviceRGB)!
            let samplePoints: [CGPoint] = [
                CGPoint(x: 6, y: 6),
                CGPoint(x: host.bounds.width - 6, y: 6),
                CGPoint(x: 6, y: host.bounds.height - 6),
                CGPoint(x: host.bounds.width - 6, y: host.bounds.height - 6),
                CGPoint(x: host.bounds.midX, y: host.bounds.height - 8),
            ]
            var measuredFill: NSColor?
            for point in samplePoints {
                let color = try #require(
                    SystemMonitorStyleFixtures.averageColor(
                        bitmap,
                        atContent: point,
                        contentBounds: host.bounds,
                        isFlipped: host.isFlipped
                    )?.usingColorSpace(.deviceRGB)
                )
                #expect(color.alphaComponent >= 0.99, "\(appearanceName) alpha at \(point)")
                #expect(abs(color.redComponent - expectedFill.redComponent) * 255 <= 3)
                #expect(abs(color.greenComponent - expectedFill.greenComponent) * 255 <= 3)
                #expect(abs(color.blueComponent - expectedFill.blueComponent) * 255 <= 3)
                measuredFill = color
            }
            menuFills[appearanceName] = measuredFill

            let anchor = try #require(
                AccessibilityRenderProbe.firstView(withIdentifier: "menubar-quit-ink", in: host)
            )
            let ink = anchor.convert(anchor.bounds, to: host)
            #expect(ink.width > 4 && ink.height > 4)
            let fill = measuredFill ?? expectedFill
            let q = try #require(
                bestContrastOpaquePixel(bitmap: bitmap, rect: ink, bounds: host.bounds, against: fill)
            )
            #expect(q.contrast + 0.01 >= 4.5, "\(appearanceName) ink contrast \(q.contrast)")

            let token = ChorusPanelChrome.secondaryTextNSColor(for: appearance)
                .usingColorSpace(.deviceRGB)!
            let tol: CGFloat = appearanceName == .aqua ? 7 : 24
            #expect(maxChannelDelta255(q.color, token) <= tol)

            // .secondary twin with attachToWindow — q must be closer to token than to t.
            let secondaryHost = NSHostingView(
                rootView: Text("結束 Chorus")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .background(ChorusPanelChrome.fill)
                    .frame(width: 200, height: 40)
            )
            secondaryHost.appearance = appearance
            let secondaryWindow = AccessibilityRenderProbe.attachToWindow(
                secondaryHost,
                size: CGSize(width: 200, height: 40)
            )
            defer { secondaryWindow.close() }
            for _ in 0..<20 {
                secondaryHost.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            let secondaryBitmap = try #require(SystemMonitorStyleFixtures.captureFormal(secondaryHost))
            let t = try #require(
                bestContrastOpaquePixel(
                    bitmap: secondaryBitmap,
                    rect: secondaryHost.bounds.insetBy(dx: 2, dy: 2),
                    bounds: secondaryHost.bounds,
                    against: expectedFill
                )
            )
            #expect(maxChannelDelta255(q.color, token) < maxChannelDelta255(q.color, t.color))
        }

        // Source lock:「結束 Chorus」uses formal token, not .secondary.
        let menu = try SourceText.load(repoRelative: "Chorus/UI/MenuBarView.swift")
        let active = SourceText.withoutComments(menu)
        guard let range = active.range(of: "Button(\"結束 Chorus\")") else {
            Issue.record("missing 結束 Chorus button")
            return
        }
        let after = active[range.lowerBound...]
        let snippet = String(after.prefix(280))
        #expect(snippet.contains("ChorusPanelChrome.secondaryText"))
        #expect(!snippet.contains(".foregroundStyle(.secondary)"))
        _ = menuFills
    }

    @Test("formalMonitorSurfaceMatchesMenuOpacity")
    func formalMonitorSurfaceMatchesMenuOpacity() async throws {
        // One status-bar acquire for the whole test. Menu host is measured first
        // and torn down before the formal popover opens, so AppState windows
        // cannot dismiss a transient NSPopover mid-assertion.
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            let expectedFill = ChorusPanelChrome.fillNSColor(for: appearance)
                .usingColorSpace(.deviceRGB)!

            // --- Menu fill (fitted host), fully closed before monitor open. ---
            let menuState = AppState(
                instance: InstanceConfig(
                    arguments: ["/Chorus", "--instance", "chrome-menu-match-\(UUID().uuidString)", "--fake-taps"]
                )
            )
            menuState.systemMonitorPreferences.enabled = false
            menuState.systemMonitorPreferences.statusItem = SystemMonitorStatusItemConfiguration(
                enabled: false,
                metrics: menuState.systemMonitorPreferences.statusItem.metrics
            )
            menuState.systemMonitorStatusItem.preferencesChanged()
            menuState.settings.windowArrangementEnabled = false
            menuState.windowArrangementStatusItem.preferencesChanged()
            let menuHost = NSHostingView(rootView: MenuBarView().environment(menuState))
            menuHost.appearance = appearance
            let menuWindow = AccessibilityRenderProbe.attachToWindow(
                menuHost,
                size: CGSize(width: 300, height: 420)
            )
            for _ in 0..<20 {
                menuHost.layoutSubtreeIfNeeded()
                await Task.yield()
            }
            let fitted = CGSize(width: 300, height: max(120, menuHost.fittingSize.height))
            menuHost.frame = NSRect(origin: .zero, size: fitted)
            menuWindow.setContentSize(fitted)
            menuHost.layoutSubtreeIfNeeded()
            let menuBitmap = try #require(SystemMonitorStyleFixtures.captureFormal(menuHost))
            let menuFill = try #require(
                SystemMonitorStyleFixtures.averageColor(
                    menuBitmap,
                    atContent: CGPoint(x: 6, y: 6),
                    contentBounds: menuHost.bounds,
                    isFlipped: menuHost.isFlipped
                )?.usingColorSpace(.deviceRGB)
            )
            menuWindow.close()

            // --- Formal monitor popover. ---
            let suite = "chrome-monitor-\(UUID().uuidString)"
            defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
            let defaults = UserDefaults(suiteName: suite)!
            let preferences = SystemMonitorPreferences(defaults: defaults)
            preferences.enabled = true
            preferences.configuration = SystemMonitorConfiguration(
                enabledMetrics: [.cpu, .memory, .gpu],
                interval: .five
            )
            preferences.statusItem = SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [.cpu, .memory, .gpu]
            )
            preferences.panelExpanded = []
            let store = SystemMonitorStore(
                preferences: preferences,
                sampler: SystemMonitorSampler(now: { 0 })
            )
            store.replaceSnapshotForTesting(
                SystemMonitorSnapshot(
                    cpu: 22,
                    gpu: .percent(9),
                    memory: MemoryUsage(
                        totalBytes: 16_000_000_000,
                        usedBytes: 8_000_000_000,
                        compressedBytes: 0,
                        swapUsedBytes: 0,
                        cachedBytes: 0
                    )
                )
            )
            var history = SystemMonitorHistory()
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            history.append(.cpu, 22, at: start)
            history.append(.cpu, 24, at: start.addingTimeInterval(5))
            history.append(.gpu, 9, at: start)
            history.append(.gpu, 11, at: start.addingTimeInterval(5))
            history.append(.memoryUsed, 0.5, at: start)
            history.append(.memoryUsed, 0.55, at: start.addingTimeInterval(5))
            store.replaceHistoryForTesting(history)

            let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
            statusItem.attach(store: store, preferences: preferences)
            defer {
                preferences.statusItem = SystemMonitorStatusItemConfiguration(
                    enabled: false,
                    metrics: preferences.statusItem.metrics
                )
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
            #expect(statusButton.target === statusItem)
            #expect(statusButton.action != nil)
            statusButton.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            statusButton.performClick(nil)
            var shown = false
            for attempt in 0..<4 where !shown {
                statusButton.window?.orderFrontRegardless()
                NSApp.activate(ignoringOtherApps: true)
                for _ in 0..<40 {
                    if statusItem.popoverIsShownForTesting() {
                        shown = true
                        break
                    }
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(15))
                }
                if !shown {
                    // Recover from detailOpen=true / isShown=false: one click
                    // closes the stuck state, the next opens.
                    statusButton.performClick(nil)
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(30))
                    if !statusItem.popoverIsShownForTesting() {
                        statusButton.performClick(nil)
                    }
                }
                _ = attempt
            }
            #expect(statusItem.popoverIsShownForTesting(), "\(name) popover shown")
            let content = try #require(statusItem.popoverContentViewForTesting())
            content.appearance = appearance
            for _ in 0..<40 {
                content.layoutSubtreeIfNeeded()
                content.window?.layoutIfNeeded()
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            let bitmap = try #require(SystemMonitorStyleFixtures.captureFormal(content))
            let w = max(content.bounds.width, 1)
            let h = max(content.bounds.height, 1)
            let samplePoints: [CGPoint] = [
                CGPoint(x: 6, y: 6),
                CGPoint(x: w - 6, y: 6),
                CGPoint(x: 6, y: h - 6),
                CGPoint(x: w - 6, y: h - 6),
                CGPoint(x: w / 2, y: h - 8),
            ]
            var measured: NSColor?
            for point in samplePoints {
                let color = try #require(
                    SystemMonitorStyleFixtures.averageColor(
                        bitmap,
                        atContent: point,
                        contentBounds: content.bounds,
                        isFlipped: content.isFlipped
                    )?.usingColorSpace(.deviceRGB)
                )
                #expect(color.alphaComponent >= 0.99, "\(name) monitor alpha at \(point)")
                #expect(abs(color.redComponent - expectedFill.redComponent) * 255 <= 3)
                #expect(abs(color.greenComponent - expectedFill.greenComponent) * 255 <= 3)
                #expect(abs(color.blueComponent - expectedFill.blueComponent) * 255 <= 3)
                measured = color
            }

            let monitorFill = try #require(measured?.usingColorSpace(.deviceRGB))
            #expect(abs(menuFill.redComponent - monitorFill.redComponent) * 255 <= 2)
            #expect(abs(menuFill.greenComponent - monitorFill.greenComponent) * 255 <= 2)
            #expect(abs(menuFill.blueComponent - monitorFill.blueComponent) * 255 <= 2)

            preferences.statusItem = SystemMonitorStatusItemConfiguration(
                enabled: false,
                metrics: preferences.statusItem.metrics
            )
            statusItem.preferencesChanged()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(50))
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
        let menuActive = SourceText.withoutComments(menu)
        #expect(menuActive.contains(".chorusPanelSurface()"))
        #expect(!menuActive.contains("chorusPanelSurface(cornerRadius"))
        let chromeActive = SourceText.withoutComments(chrome)
        #expect(chromeActive.contains("fillNSColor(for:"))
        #expect(chromeActive.contains("secondaryTextNSColor(for:"))
        #expect(!chromeActive.contains(".opacity(0.5)"))
        #expect(!chromeActive.contains("opacity: 0.5"))

        // Product Chorus/ must not swizzle cacheDisplay.
        let chorusRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Chorus")
        var swizzleHits: [String] = []
        if let enumerator = FileManager.default.enumerator(
            at: chorusRoot,
            includingPropertiesForKeys: nil
        ) {
            for case let url as URL in enumerator where url.pathExtension == "swift" {
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                let active = SourceText.withoutComments(text)
                if active.contains("method_setImplementation") || active.contains("cacheDisplay(") {
                    swizzleHits.append(url.lastPathComponent)
                }
            }
        }
        #expect(swizzleHits.isEmpty, "swizzle/cacheDisplay in \(swizzleHits)")
    }

    private func bestContrastOpaquePixel(
        bitmap: NSBitmapImageRep,
        rect: NSRect,
        bounds: NSRect,
        against fill: NSColor
    ) -> (color: NSColor, contrast: CGFloat)? {
        let scaleX = CGFloat(bitmap.pixelsWide) / max(bounds.width, 1)
        let scaleY = CGFloat(bitmap.pixelsHigh) / max(bounds.height, 1)
        let minX = max(0, Int(floor(rect.minX * scaleX)))
        let maxX = min(bitmap.pixelsWide - 1, Int(ceil(rect.maxX * scaleX)))
        let minY = max(0, Int(floor(rect.minY * scaleY)))
        let maxY = min(bitmap.pixelsHigh - 1, Int(ceil(rect.maxY * scaleY)))
        var best: (color: NSColor, contrast: CGFloat)?
        for x in minX...maxX {
            for y in minY...maxY {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.alphaComponent >= 0.99
                else { continue }
                let ratio = contrastRatio(text: c, background: fill)
                if best == nil || ratio > best!.contrast {
                    best = (c, ratio)
                }
            }
        }
        return best
    }

    private func maxChannelDelta255(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let aa = a.usingColorSpace(.deviceRGB) ?? a
        let bb = b.usingColorSpace(.deviceRGB) ?? b
        return max(
            abs(aa.redComponent - bb.redComponent),
            abs(aa.greenComponent - bb.greenComponent),
            abs(aa.blueComponent - bb.blueComponent)
        ) * 255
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
