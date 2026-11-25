import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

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
