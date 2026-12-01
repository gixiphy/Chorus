import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

enum MenuBarMonthIconBitmap {
    static func equals(_ lhs: NSImage, _ rhs: NSImage) -> Bool {
        guard let left = bitmap(lhs), let right = bitmap(rhs) else { return false }
        guard left.pixelsWide == right.pixelsWide, left.pixelsHigh == right.pixelsHigh else {
            return false
        }
        guard let leftData = left.bitmapData, let rightData = right.bitmapData else { return false }
        let count = left.bytesPerRow * left.pixelsHigh
        for i in 0..<count where leftData[i] != rightData[i] {
            return false
        }
        return true
    }

    private static func bitmap(_ image: NSImage) -> NSBitmapImageRep? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(
            in: NSRect(origin: .zero, size: NSSize(width: size.width * 2, height: size.height * 2)),
            from: .zero,
            operation: .copy,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

@Suite("MenuBarClockStatusItemController")
@MainActor
struct MenuBarClockStatusItemControllerTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)

    private func make(
        suite: String,
        clock: ManualMenuBarClockClock
    ) -> (MenuBarClockPreferences, MenuBarClockStatusItemController, RecordingStatusHosting) {
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(hosting: hosting, clock: clock)
        controller.attach(preferences: preferences, clock: clock)
        return (preferences, controller, hosting)
    }

    @Test func titleIsRenderedFromFormat() throws {
        let suite = "clock-title-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let clock = ManualMenuBarClockClock(now: sample)
        let (preferences, _, hosting) = make(suite: suite, clock: clock)
        let handle = try #require(hosting.handles.first)
        #expect(handle.title == MenuBarClockFormat.render(
            clock.now(),
            settings: preferences.settings,
            timeZone: .current
        ))
    }

    @Test func styleChangeUpdatesTitleWithoutTick() async throws {
        let suite = "clock-style-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let clock = ManualMenuBarClockClock(now: sample)
        let (preferences, _, hosting) = make(suite: suite, clock: clock)
        let handle = try #require(hosting.handles.first)
        preferences.settings.style = .preset(.timeOnly24)
        for _ in 0..<80 {
            let expected = MenuBarClockFormat.render(
                clock.now(),
                settings: preferences.settings,
                timeZone: .current
            )
            if handle.title == expected { break }
            await Task.yield()
        }
        #expect(handle.title == MenuBarClockFormat.render(
            clock.now(),
            settings: preferences.settings,
            timeZone: .current
        ))
        #expect(hosting.created == 1)
    }

    @Test func ticksOnBoundary() async throws {
        let suite = "clock-tick-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let clock = ManualMenuBarClockClock(now: sample)
        let (_, _, hosting) = make(suite: suite, clock: clock)
        let handle = try #require(hosting.handles.first)
        let before = handle.title
        let next = MenuBarClockFormat.nextRefresh(
            after: sample,
            settings: .default
        )
        // Let the ticker enter sleep(until:) before advancing.
        for _ in 0..<40 {
            await Task.yield()
        }
        clock.advance(to: next)
        for _ in 0..<80 {
            if handle.title != before { break }
            await Task.yield()
        }
        #expect(handle.title != before)
        #expect(hosting.created == 1)
    }

    @Test func workspaceWakeRefreshesTitleImmediately() async throws {
        let suite = "clock-wake-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let clock = ManualMenuBarClockClock(now: sample)
        let (preferences, _, hosting) = make(suite: suite, clock: clock)
        let handle = try #require(hosting.handles.first)
        // Move time without waking ticker sleepers — only the wake observer refreshes.
        let later = sample.addingTimeInterval(120)
        clock.setNowSilently(later)
        let expected = MenuBarClockFormat.render(
            later,
            settings: preferences.settings,
            timeZone: .current
        )
        #expect(handle.title != expected)
        // Must post on the workspace center — NotificationCenter.default must fail.
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didWakeNotification,
            object: NSWorkspace.shared
        )
        for _ in 0..<80 {
            if handle.title == expected { break }
            await Task.yield()
        }
        #expect(handle.title == expected)

        // Control: posting on .default must not be what the controller listens to.
        // (Already refreshed above; this documents the correct center.)
        _ = NotificationCenter.default
    }

    @Test func twoLineLayoutHostsTwoRowsOnFormalButton() throws {
        let suite = "clock-twoline-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        var settings = preferences.settings
        settings.layout = .twoLine
        settings.style = .custom
        settings.topPattern = "M月d日"
        settings.bottomPattern = "HH:mm"
        preferences.settings = settings
        let clock = ManualMenuBarClockClock(now: sample)
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: preferences, clock: clock)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }

        let button = try #require(controller.statusItemButtonForTesting())
        let hosted = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
        #expect(hosted.count == 1)
        let lines = MenuBarClockFormat.renderTwoLine(
            sample,
            settings: preferences.settings,
            timeZone: .current
        )
        #expect(hosted.first?.rootView.top == lines.top)
        #expect(hosted.first?.rootView.bottom == lines.bottom)
        #expect(button.title.isEmpty)
    }

    @Test func twoLineBottomSecondsUsesOneSecondTicker() async throws {
        let suite = "clock-ss-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        var settings = preferences.settings
        settings.layout = .twoLine
        settings.style = .custom
        settings.topPattern = "M月d日"
        settings.bottomPattern = "HH:mm:ss"
        preferences.settings = settings
        #expect(MenuBarClockFormat.displaysSeconds(preferences.settings))

        let clock = ManualMenuBarClockClock(now: sample)
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: preferences, clock: clock)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }
        let button = try #require(controller.statusItemButtonForTesting())
        let before = (button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
            .first?.rootView.bottom) ?? ""
        let next = MenuBarClockFormat.nextRefresh(after: sample, settings: preferences.settings)
        #expect(next.timeIntervalSince(sample) <= 1.0 + 0.01)
        for _ in 0..<40 { await Task.yield() }
        clock.advance(to: next)
        for _ in 0..<80 {
            let bottom = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
                .first?.rootView.bottom
            if let bottom, bottom != before { break }
            await Task.yield()
        }
        let after = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
            .first?.rootView.bottom
        #expect(after != before)
    }

    @Test func singleLineShowsIconByDefault() throws {
        let suite = "clock-month-icon-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        #expect(preferences.settings.showMonthIcon == true)
        #expect(preferences.settings.monthIconStyle == .calendarPage)
        let clock = ManualMenuBarClockClock(now: sample)
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: preferences, clock: clock)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }
        let button = try #require(controller.statusItemButtonForTesting())
        let image = try #require(button.image)
        let expected = MenuBarMonthIconRenderer.image(month: 11, style: .calendarPage)
        #expect(MenuBarMonthIconBitmap.equals(image, expected))
        #expect(button.imagePosition == .imageLeading)
        let title = MenuBarClockFormat.render(sample, settings: preferences.settings, timeZone: .current)
        #expect(button.title == title)
        let titleWidth = (title as NSString).size(withAttributes: [
            .font: button.font ?? NSFont.menuBarFont(ofSize: 0),
        ]).width
        #expect(button.fittingSize.width + 0.5 >= image.size.width + titleWidth)
    }

    @Test func twoLineShowsIconBesideBothLines() throws {
        let suite = "clock-month-twoline-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        var settings = preferences.settings
        settings.layout = .twoLine
        settings.style = .custom
        settings.topPattern = "M月d日"
        settings.bottomPattern = "HH:mm"
        preferences.settings = settings
        let clock = ManualMenuBarClockClock(now: sample)
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: preferences, clock: clock)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }
        let button = try #require(controller.statusItemButtonForTesting())
        button.layoutSubtreeIfNeeded()
        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-clock-month-icon", in: button))
        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-clock-two-line", in: button))
        let iconFrame = try #require(
            AccessibilityRenderProbe.frame(forIdentifier: "menubar-clock-month-icon", in: button)
        )
        let lines = MenuBarClockFormat.renderTwoLine(
            sample,
            settings: preferences.settings,
            timeZone: .current
        )
        let hosted = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockLabelView> }
        #expect(hosted.count == 1)
        let textHost = try #require(hosted.first)
        #expect(textHost.rootView.top == lines.top)
        #expect(textHost.rootView.bottom == lines.bottom)
        // Dual-line text leading edge must sit to the right of the icon trailing edge.
        #expect(textHost.frame.minX >= iconFrame.maxX - 0.5)
        #expect(iconFrame.maxX <= button.bounds.midX + 8)
        #expect(button.bounds.insetBy(dx: -1, dy: -1).contains(iconFrame))
        #expect(button.bounds.height <= NSStatusBar.system.thickness + 1)
    }

    @Test func monthIconStylesDifferAndToggleOffRemoves() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }

        let name = "clock-month-styles-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // AppState under the test host uses RecordingStatusHosting for the clock.
        // Attach a real MenuBarClockHosting controller to the *same* preferences
        // object the formal Picker Binding writes — never copy settings onto a
        // second AppState / preferences suite.
        let clock = ManualMenuBarClockClock(now: sample)
        var settings = state.menuBarClockPreferences.settings
        settings.enabled = true
        settings.showMonthIcon = true
        settings.monthIconStyle = .calendarPage
        state.menuBarClockPreferences.settings = settings
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: state.menuBarClockPreferences, clock: clock)
        defer {
            state.menuBarClockPreferences.settings.enabled = false
            controller.preferencesChanged()
        }
        for _ in 0..<80 {
            if controller.statusItemButtonForTesting()?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.statusItemButtonForTesting()?.window != nil)

        let host = NSHostingView(rootView: DateTimeSettingsTab().environment(state))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: CGSize(width: 560, height: 1400))
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.visibleButton(
                forIdentifier: "menubar-clock-month-icon-toggle",
                in: host
            ) != nil,
               AccessibilityRenderProbe.containsIdentifier(
                   "menubar-clock-month-icon-preview",
                   in: host
               )
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        try #require(
            AccessibilityRenderProbe.containsIdentifier(
                "menubar-clock-month-icon-preview",
                in: host
            )
        )

        // Press every style via the formal AppKit radio identifiers (no setter bypass).
        // Start by leaving .calendarPage and returning so all five are exercised.
        let pressOrder: [MenuBarMonthIconStyle] =
            [.outline, .calendarPage] + MenuBarMonthIconStyle.allCases.filter {
                $0 != .outline && $0 != .calendarPage
            }
        var images: [MenuBarMonthIconStyle: NSImage] = [:]
        var previewImages: [MenuBarMonthIconStyle: NSImage] = [:]
        for style in pressOrder {
            let styleID = "menubar-clock-month-icon-style-\(style.rawValue)"
            #expect(
                AccessibilityRenderProbe.pressControl(identifier: styleID, in: host),
                "formal radio \(style.rawValue)"
            )
            for _ in 0..<80 {
                if state.menuBarClockPreferences.settings.monthIconStyle == style { break }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            try #require(state.menuBarClockPreferences.settings.monthIconStyle == style)
            let radio = try #require(
                AccessibilityRenderProbe.visibleButton(forIdentifier: styleID, in: host)
            )
            #expect(radio.state == .on, "formal radio \(style.rawValue) must be selected")
            for other in MenuBarMonthIconStyle.allCases where other != style {
                let otherID = "menubar-clock-month-icon-style-\(other.rawValue)"
                let otherRadio = try #require(
                    AccessibilityRenderProbe.visibleButton(forIdentifier: otherID, in: host)
                )
                #expect(otherRadio.state == .off, "\(other.rawValue) must be off when \(style.rawValue) on")
            }
            controller.preferencesChanged()
            let expected = MenuBarMonthIconRenderer.image(month: 11, style: style)
            var matched: NSImage?
            for _ in 0..<80 {
                if let image = controller.statusItemButtonForTesting()?.image,
                   MenuBarMonthIconBitmap.equals(image, expected)
                {
                    matched = image
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            let image = try #require(matched)
            try #require(image.isTemplate == (style != .calendarPage))
            // Preview draws from product wall-clock Date(); do not require month 11.
            // Wait until a preview bitmap appears and differs from previously captured
            // styles so a stale image cannot pass the pairwise checks below.
            let previousPreviews = Array(previewImages.values)
            var preview: NSImage?
            for _ in 0..<80 {
                host.layoutSubtreeIfNeeded()
                preview = AccessibilityRenderProbe.imageViewImage(
                    forIdentifier: "menubar-clock-month-icon-preview",
                    in: host
                )
                if let preview {
                    let differsFromPrevious = previousPreviews.allSatisfy {
                        !MenuBarMonthIconBitmap.equals(preview, $0)
                    }
                    if previousPreviews.isEmpty || differsFromPrevious { break }
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(10))
            }
            let previewImage = try #require(preview)
            images[style] = image
            previewImages[style] = previewImage
        }
        for lhs in MenuBarMonthIconStyle.allCases {
            for rhs in MenuBarMonthIconStyle.allCases where lhs != rhs {
                let left = MenuBarMonthIconRenderer.image(month: 11, style: lhs)
                let right = MenuBarMonthIconRenderer.image(month: 11, style: rhs)
                #expect(!MenuBarMonthIconBitmap.equals(left, right), "renderer \(lhs) vs \(rhs)")
                #expect(!MenuBarMonthIconBitmap.equals(images[lhs]!, images[rhs]!), "button \(lhs) vs \(rhs)")
                #expect(
                    !MenuBarMonthIconBitmap.equals(previewImages[lhs]!, previewImages[rhs]!),
                    "preview \(lhs) vs \(rhs)"
                )
            }
        }
        #expect(Set(images.keys) == Set(MenuBarMonthIconStyle.allCases))
        #expect(Set(previewImages.keys) == Set(MenuBarMonthIconStyle.allCases))

        #expect(
            AccessibilityRenderProbe.pressControl(
                identifier: "menubar-clock-month-icon-toggle",
                in: host
            )
        )
        for _ in 0..<40 {
            host.layoutSubtreeIfNeeded()
            let previewGone = AccessibilityRenderProbe.imageViewImage(
                forIdentifier: "menubar-clock-month-icon-preview",
                in: host
            ) == nil
            if state.menuBarClockPreferences.settings.showMonthIcon == false,
               controller.statusItemButtonForTesting()?.image == nil,
               previewGone
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(state.menuBarClockPreferences.settings.showMonthIcon == false)
        #expect(controller.statusItemButtonForTesting()?.image == nil)
        #expect(
            AccessibilityRenderProbe.imageViewImage(
                forIdentifier: "menubar-clock-month-icon-preview",
                in: host
            ) == nil
        )
    }

    @Test func twoLineTopSecondsUsesOneSecondTicker() async throws {
        let suite = "clock-top-ss-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = MenuBarClockPreferences(defaults: defaults)
        var settings = preferences.settings
        settings.layout = .twoLine
        settings.style = .custom
        // Only the top row carries seconds — ticker must still be 1s.
        settings.topPattern = "HH:mm:ss"
        settings.bottomPattern = "M月d日"
        preferences.settings = settings
        #expect(MenuBarClockFormat.displaysSeconds(preferences.settings))

        let clock = ManualMenuBarClockClock(now: sample)
        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: clock
        )
        controller.attach(preferences: preferences, clock: clock)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }
        let button = try #require(controller.statusItemButtonForTesting())
        let before = (button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
            .first?.rootView.top) ?? ""
        let next = MenuBarClockFormat.nextRefresh(after: sample, settings: preferences.settings)
        #expect(next.timeIntervalSince(sample) <= 1.0 + 0.01)
        for _ in 0..<40 { await Task.yield() }
        clock.advance(to: next)
        for _ in 0..<80 {
            let top = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
                .first?.rootView.top
            if let top, top != before { break }
            await Task.yield()
        }
        let after = button.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
            .first?.rootView.top
        #expect(after != before)
    }
}
