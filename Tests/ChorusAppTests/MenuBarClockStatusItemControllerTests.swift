import AppKit
import ChorusCore
import Foundation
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
}
