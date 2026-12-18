import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarCalendarPopoverHeight", .serialized)
@MainActor
struct MenuBarCalendarPopoverHeightTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)

    // MARK: - Screen max formula

    @Test("maxPopoverHeightUsesVisibleFrameBelowAnchor")
    func maxPopoverHeightUsesVisibleFrameBelowAnchor() {
        let visible = CGRect(x: 0, y: 100, width: 1440, height: 800) // maxY = 900
        let anchor = CGRect(x: 100, y: 850, width: 40, height: 22) // fully inside visible
        // Space below button = anchor.minY - visible.minY.
        let height = MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: visible,
            anchorScreenRect: anchor,
            margin: 48,
            minimum: 200
        )
        #expect(abs(height - (850 - 100 - 48)) < 0.5)
    }

    @Test("maxPopoverHeightAutoHideMenuBarStillUsesSpaceBelowAnchor")
    func maxPopoverHeightAutoHideMenuBarStillUsesSpaceBelowAnchor() {
        // Autohide: visibleFrame.maxY can sit below the status item; anchor still inside.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchor = CGRect(x: 200, y: 878, width: 44, height: 22)
        let height = MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: visible,
            anchorScreenRect: anchor,
            margin: 48,
            minimum: 200
        )
        #expect(abs(height - (878 - 0 - 48)) < 0.5)
    }

    @Test("maxPopoverHeightShortSecondaryDisplay")
    func maxPopoverHeightShortSecondaryDisplay() {
        let visible = CGRect(x: 1440, y: 200, width: 1280, height: 600)
        let anchor = CGRect(x: 1600, y: 760, width: 40, height: 22)
        let height = MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: visible,
            anchorScreenRect: anchor,
            margin: 48,
            minimum: 200
        )
        #expect(abs(height - (760 - 200 - 48)) < 0.5)
        #expect(height >= 200)
    }

    @Test("maxPopoverHeightNilScreenUsesFallback")
    func maxPopoverHeightNilScreenUsesFallback() {
        let height = MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: nil,
            anchorScreenRect: nil,
            fallbackHeight: 900,
            margin: 48,
            minimum: 200
        )
        #expect(abs(height - (900 - 48)) < 0.5)
    }

    @Test("maxPopoverHeightRespectsMinimum")
    func maxPopoverHeightRespectsMinimum() {
        let visible = CGRect(x: 0, y: 0, width: 800, height: 100)
        let anchor = CGRect(x: 10, y: 80, width: 40, height: 20)
        let height = MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: visible,
            anchorScreenRect: anchor,
            margin: 48,
            minimum: 200
        )
        #expect(abs(height - 200) < 0.5)
    }

    // MARK: - Dynamic height via RecordingStatusHosting

    @Test("heightsGrowWithUpcomingContentAndWidthStays280")
    func heightsGrowWithUpcomingContentAndWidthStays280() async throws {
        let off = try await measureHeight(eventsEnabled: false, access: .authorized, events: [])
        let empty = try await measureHeight(eventsEnabled: true, access: .authorized, events: [])
        let one = try await measureHeight(
            eventsEnabled: true,
            access: .authorized,
            events: [event(id: "one", title: "設計審查", dayOffset: 0)]
        )
        let many = try await measureHeight(
            eventsEnabled: true,
            access: .authorized,
            events: (0..<8).map { index in
                event(
                    id: "e\(index)",
                    title: "行程 \(index) 很長的標題會換行確認高度 \(index) \(index)",
                    dayOffset: index
                )
            }
        )

        #expect(abs(off.width - 280) < 0.5)
        #expect(abs(empty.width - 280) < 0.5)
        #expect(abs(one.width - 280) < 0.5)
        #expect(abs(many.width - 280) < 0.5)

        #expect(off.height < empty.height)
        #expect(empty.height <= one.height + 1)
        #expect(one.height < many.height)
    }

    @Test("reopenShrinksAfterLongList")
    func reopenShrinksAfterLongList() async throws {
        let suite = "cal-height-reopen-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true
        preferences.settings.upcomingEventLimit = 8

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = (0..<8).map { event(id: "long-\($0)", title: "長行程 \($0)", dayOffset: $0) }

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)

        let longSize = try await openAndAwaitSize(controller, closeWhenDone: true)
        #expect(abs(longSize.width - 280) < 0.5)

        fake.events = []
        let shortSize = try await openAndAwaitSize(controller, closeWhenDone: true)
        #expect(shortSize.height < longSize.height - 8)
        #expect(abs(shortSize.width - 280) < 0.5)
    }

    @Test("fastReopenDoesNotApplyStaleHeight")
    func fastReopenDoesNotApplyStaleHeight() async throws {
        let suite = "cal-height-race-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = (0..<8).map {
            event(id: "race-\($0)", title: "競態長行程 \($0) 標題", dayOffset: $0)
        }

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)

        controller.performClickForTesting()
        _ = try #require(controller.popoverContentViewForTesting())
        // Close immediately and reopen with a short list before long layout settles.
        controller.performClickForTesting()
        fake.events = [event(id: "short", title: "短", dayOffset: 0)]
        let shortSize = try await openAndAwaitSize(controller, closeWhenDone: false)
        // Give any stale async height apply a chance to fire.
        for _ in 0..<20 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        let after = try #require(controller.popoverContentSizeForTesting())
        #expect(abs(after.height - shortSize.height) <= 2)
        #expect(abs(after.width - 280) < 0.5)
        controller.performClickForTesting()
    }

    @Test("smallMaxHeightScrollsUntilSettingsButtonVisible")
    func smallMaxHeightScrollsUntilSettingsButtonVisible() async throws {
        let suite = "cal-height-scroll-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true
        preferences.settings.upcomingEventLimit = 12

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = (0..<12).map {
            event(
                id: "scroll-\($0)",
                title: "捲動行程 \($0) 需要夠長才會超出上限",
                dayOffset: $0
            )
        }

        var openedSettings = false
        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        // Bypass production minimum so a tight viewport forces scrolling.
        controller.maxHeightOverrideForTesting = 240
        controller.attach(
            preferences: preferences,
            eventsStore: fake,
            onOpenGeneralSettings: { openedSettings = true }
        )

        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 280),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        defer { window.close() }

        var size = NSSize.zero
        for _ in 0..<60 {
            content.layoutSubtreeIfNeeded()
            size = controller.popoverContentSizeForTesting() ?? .zero
            if size.height > 1, size.height <= 241 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(abs(size.width - 280) < 0.5)
        #expect(size.height <= 241)
        #expect(size.height >= 200)

        let before = try #require(
            AccessibilityRenderProbe.frame(
                forIdentifier: "menubar-calendar-open-settings",
                in: content
            )
        )
        let visibleBefore = AccessibilityRenderProbe.visibleFrame(before, in: content)
        let fullyVisibleBefore =
            visibleBefore.minY >= content.bounds.minY - 0.5
            && visibleBefore.maxY <= content.bounds.maxY + 0.5
        #expect(!fullyVisibleBefore, "settings button must start outside the capped viewport")

        let scrollView = try #require(findScrollView(in: content))
        scrollToBottom(scrollView)
        content.layoutSubtreeIfNeeded()

        let after = try #require(
            AccessibilityRenderProbe.frame(
                forIdentifier: "menubar-calendar-open-settings",
                in: content
            )
        )
        let visibleAfter = AccessibilityRenderProbe.visibleFrame(after, in: content)
        #expect(visibleAfter.minY >= content.bounds.minY - 1)
        #expect(visibleAfter.maxY <= content.bounds.maxY + 1)
        #expect(
            AccessibilityRenderProbe.press(
                identifier: "menubar-calendar-open-settings",
                in: content
            )
        )
        #expect(openedSettings)
    }

    // MARK: - Formal NSPopover show

    @Test("formalPopoverShowsWithNonTrivialHeight")
    func formalPopoverShowsWithNonTrivialHeight() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        try? await Task.sleep(for: .milliseconds(50))

        let suite = "cal-height-formal-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.enabled = true
        preferences.settings.calendarEventsEnabled = false

        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: ManualMenuBarClockClock(now: sample)
        )
        controller.attach(preferences: preferences)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }

        var button: NSButton?
        for _ in 0..<80 {
            button = controller.statusItemButtonForTesting()
            if button?.window != nil { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let statusButton = try #require(button)
        #expect(statusButton.target === controller)
        statusButton.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        statusButton.performClick(nil)

        var shown = false
        for _ in 0..<4 where !shown {
            statusButton.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            for _ in 0..<40 {
                if controller.popoverIsShownForTesting() {
                    shown = true
                    break
                }
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(15))
            }
            if !shown {
                statusButton.performClick(nil)
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
                if !controller.popoverIsShownForTesting() {
                    statusButton.performClick(nil)
                }
            }
        }
        #expect(shown)
        let size = try #require(controller.popoverContentSizeForTesting())
        #expect(abs(size.width - 280) < 0.5)
        #expect(size.height > 40)
        #expect(size.height != 1)

        let content = try #require(controller.popoverContentViewForTesting())
        for _ in 0..<40 {
            content.layoutSubtreeIfNeeded()
            let settled = controller.popoverContentSizeForTesting()?.height ?? 0
            if settled > 40,
               AccessibilityRenderProbe.containsIdentifier(
                   "menubar-calendar-open-settings",
                   in: content
               )
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(
            AccessibilityRenderProbe.containsIdentifier(
                "menubar-calendar-open-settings",
                in: content
            )
        )
        let settled = try #require(controller.popoverContentSizeForTesting())
        #expect(settled.height > 40)
        #expect(abs(settled.width - 280) < 0.5)
        controller.performClickForTesting()
        #expect(!controller.popoverIsShownForTesting())
    }

    // MARK: - Helpers

    private func event(id: String, title: String, dayOffset: Int) -> MenuBarUpcomingEvent {
        let start = sample.addingTimeInterval(TimeInterval(dayOffset) * 86_400 + 3_600)
        return MenuBarUpcomingEvent(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(3_600),
            isAllDay: false,
            calendarTitle: "工作",
            calendarIdentifier: "work"
        )
    }

    private func measureHeight(
        eventsEnabled: Bool,
        access: MenuBarCalendarAccess,
        events: [MenuBarUpcomingEvent]
    ) async throws -> NSSize {
        let suite = "cal-height-measure-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = eventsEnabled
        preferences.settings.upcomingEventLimit = 12

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = access
        fake.events = events

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        return try await openAndAwaitSize(controller, closeWhenDone: true)
    }

    private func openAndAwaitSize(
        _ controller: MenuBarClockStatusItemController,
        closeWhenDone: Bool
    ) async throws -> NSSize {
        if controller.popoverContentViewForTesting() != nil {
            controller.performClickForTesting()
        }
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        defer {
            window.close()
            if closeWhenDone, controller.popoverContentViewForTesting() != nil {
                controller.performClickForTesting()
            }
        }

        var last = NSSize.zero
        var stable = 0
        for _ in 0..<80 {
            content.layoutSubtreeIfNeeded()
            window.layoutIfNeeded()
            let size = controller.popoverContentSizeForTesting() ?? .zero
            if size.height > 40 {
                if abs(size.height - last.height) <= 1, abs(size.width - last.width) <= 0.5 {
                    stable += 1
                    if stable >= 3 { return size }
                } else {
                    stable = 0
                }
                last = size
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return try #require(controller.popoverContentSizeForTesting())
    }

    private func findScrollView(in root: NSView) -> NSScrollView? {
        if let scroll = root as? NSScrollView { return scroll }
        for child in root.subviews {
            if let found = findScrollView(in: child) { return found }
        }
        return nil
    }

    private func scrollToBottom(_ scrollView: NSScrollView) {
        guard let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        if document.isFlipped {
            clip.scroll(to: NSPoint(x: 0, y: max(0, document.bounds.height - clip.bounds.height)))
        } else {
            clip.scroll(to: NSPoint(x: 0, y: 0))
        }
        scrollView.reflectScrolledClipView(clip)
    }
}
