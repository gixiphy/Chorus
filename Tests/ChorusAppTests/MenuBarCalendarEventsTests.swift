import AppKit
import ChorusCore
import EventKit
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("MenuBarCalendarEvents", .serialized)
@MainActor
struct MenuBarCalendarEventsTests {
    private let sample = Date(timeIntervalSince1970: 1_795_586_709)

    @Test("disabledDoesNotRequestAccess")
    func disabledDoesNotRequestAccess() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .notDetermined
        let suite = "cal-events-off-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        #expect(preferences.settings.calendarEventsEnabled == false)

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        controller.performClickForTesting()
        _ = try #require(controller.popoverContentViewForTesting())
        #expect(fake.requestAccessCallCount == 0)
        #expect(controller.upcomingEventsForTesting.isEmpty)
    }

    @Test("deniedStillShowsClockAndExplanation")
    func deniedStillShowsClockAndExplanation() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .denied
        let suite = "cal-events-denied-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        #expect(hosting.handles.count == 1)
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 500),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.layoutSubtreeIfNeeded()
        defer { window.close() }

        #expect(AccessibilityRenderProbe.containsIdentifier("menubar-calendar-title", in: content))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-denied",
            in: content
        ))
        #expect(fake.requestAccessCallCount == 0)
    }

    @Test("authorizedListsUpcomingEvents")
    func authorizedListsUpcomingEvents() async throws {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = [
            MenuBarUpcomingEvent(
                id: "e1",
                title: "設計審查",
                start: sample.addingTimeInterval(3600),
                end: sample.addingTimeInterval(7200),
                isAllDay: false,
                calendarTitle: "工作",
                calendarIdentifier: "work"
            ),
            MenuBarUpcomingEvent(
                id: "e2",
                title: "晚餐",
                start: sample.addingTimeInterval(86_400),
                end: sample.addingTimeInterval(90_000),
                isAllDay: false,
                calendarTitle: "個人",
                calendarIdentifier: "personal"
            ),
        ]
        let suite = "cal-events-on-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true
        preferences.settings.upcomingEventDays = 7
        preferences.settings.upcomingEventLimit = 8

        let hosting = RecordingStatusHosting(label: "clock") { _ in }
        let controller = MenuBarClockStatusItemController(
            hosting: hosting,
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        content.layoutSubtreeIfNeeded()
        defer { window.close() }

        #expect(controller.upcomingEventsForTesting.count == 2)
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-e1",
            in: content
        ))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-e2",
            in: content
        ))
    }

    @Test("settingsToggleRequestsAccessOnce")
    func settingsToggleRequestsAccessOnce() async throws {
        let name = "cal-settings-req-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .notDetermined
        fake.authorizeOnRequest = true
        state.menuBarClockStatusItem.setEventsStoreForTesting(fake)
        #expect(state.menuBarClockPreferences.settings.calendarEventsEnabled == false)

        // Source lock: visible Toggle Binding must write through Coordinator.
        let clockSource = try SourceText.load(
            repoRelative: "Chorus/UI/MenuBarClockSettingsSection.swift"
        )
        let activeClock = SourceText.withoutComments(clockSource)
        #expect(activeClock.contains("MenuBarCalendarEventsToggle("))
        #expect(activeClock.contains("menubar-calendar-events-toggle"))
        #expect(activeClock.contains("@objc func toggled(_ sender: NSButton)"))
        #expect(activeClock.contains("isOn.wrappedValue = sender.state == .on"))
        #expect(activeClock.contains("isTransparent = false"))
        #expect(activeClock.contains("MenuBarCalendarAccessRequestTesting.beforeRequest"))
        #expect(activeClock.contains("calendarEventsEnabled else"))
        #expect(activeClock.contains("requestAccessIfNeeded()"))
        #expect(!activeClock.contains("menubar-calendar-events-toggle-probe"))

        MenuBarCalendarEventsToggleButtons.button = nil
        let host = NSHostingView(
            rootView: DateTimeSettingsTab().environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 560, height: 900)
        )
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.visibleButton(
                forIdentifier: "menubar-calendar-events-toggle",
                in: host
            ) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Must be the same instance the host draws — static field alone is not enough.
        let fromHost = try #require(
            AccessibilityRenderProbe.visibleButton(
                forIdentifier: "menubar-calendar-events-toggle",
                in: host
            )
        )
        let checkbox = try #require(MenuBarCalendarEventsToggleButtons.button)
        #expect(fromHost === checkbox)
        #expect(fromHost.isTransparent == false)
        #expect(fromHost.isHidden == false)
        #expect(fromHost.alphaValue >= 0.01)
        #expect(checkbox.state == .off)
        #expect(fake.requestAccessCallCount == 0)

        // Only the visible formal checkbox Binding — no preference write, no probe.
        fromHost.performClick(nil)
        for _ in 0..<80 {
            if fake.requestAccessCallCount > 0 { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(state.menuBarClockPreferences.settings.calendarEventsEnabled == true)
        #expect(fake.requestAccessCallCount >= 1)
        #expect(fake.accessStatus() == .authorized)

        // Already authorized — further requestAccessIfNeeded must not increment.
        let before = fake.requestAccessCallCount
        _ = await fake.requestAccessIfNeeded()
        #expect(fake.requestAccessCallCount == before)
    }

    @Test("disablingBeforeQueuedRequestSkipsAccess")
    func disablingBeforeQueuedRequestSkipsAccess() async throws {
        let name = "cal-settings-race-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .notDetermined
        fake.authorizeOnRequest = true
        state.menuBarClockStatusItem.setEventsStoreForTesting(fake)
        #expect(state.menuBarClockPreferences.settings.calendarEventsEnabled == false)

        MenuBarCalendarEventsToggleButtons.button = nil
        let host = NSHostingView(
            rootView: DateTimeSettingsTab().environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 560, height: 900)
        )
        defer { window.close() }
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.visibleButton(
                forIdentifier: "menubar-calendar-events-toggle",
                in: host
            ) != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        let checkbox = try #require(
            AccessibilityRenderProbe.visibleButton(
                forIdentifier: "menubar-calendar-events-toggle",
                in: host
            )
        )
        #expect(fake.requestAccessCallCount == 0)

        // Click enables → onChange queues Task; hook flips off after yield,
        // before requestAccess. Never-opened alone is not enough.
        MenuBarCalendarAccessRequestTesting.beforeRequest = {
            var settings = state.menuBarClockPreferences.settings
            settings.calendarEventsEnabled = false
            state.menuBarClockPreferences.settings = settings
        }
        defer { MenuBarCalendarAccessRequestTesting.beforeRequest = nil }

        checkbox.performClick(nil)
        for _ in 0..<100 {
            if state.menuBarClockPreferences.settings.calendarEventsEnabled == false {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        // Drain any leftover Task work after the disable.
        for _ in 0..<40 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(state.menuBarClockPreferences.settings.calendarEventsEnabled == false)
        #expect(fake.requestAccessCallCount == 0)
    }

    @Test("openDateTimeSettingsSelectsTabBeforePresent")
    func openDateTimeSettingsSelectsTabBeforePresent() async throws {
        try assertDateTimeOpenSettingsWiring()
        let name = "datetime-tab-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        // Do not register a test spy — that papered over an empty scene closure.
        #expect(state.openSettingsAction == nil)
        #expect(state.openSettingsSource == .none)
        state.settingsSelectedTab = .dock
        state.openDateTimeSettings()

        #expect(state.settingsTabAtPresentForTesting == .dateTime)
        #expect(state.settingsSelectedTab == .dateTime)
        #expect(state.openDateTimeSettingsRequested == true)
        // Formal Settings Tab content must paint DateTimeSettingsTab — rootView
        // case alone is not enough if Tab ignores .dateTime.
        try await assertDateTimeSettingsTabRendered(state: state)
    }

    @Test("generalTabNoLongerHostsClockSection")
    func generalTabNoLongerHostsClockSection() async throws {
        try assertDateTimeOpenSettingsWiring()
        let settingsSource = try SourceText.load(repoRelative: "Chorus/UI/SettingsView.swift")
        let active = SourceText.activeOnMacOS(settingsSource)
        let clockSectionSource = try SourceText.load(
            repoRelative: "Chorus/UI/MenuBarClockSettingsSection.swift"
        )
        let activeClock = SourceText.withoutComments(clockSectionSource)

        let generalBody = active
            .components(separatedBy: "struct GeneralSettingsTab")
            .dropFirst()
            .first?
            .components(separatedBy: "struct DateTimeSettingsTab")
            .first ?? ""
        let dateBody = active
            .components(separatedBy: "struct DateTimeSettingsTab")
            .dropFirst()
            .first?
            .components(separatedBy: "private struct DisplaySettingsTab")
            .first ?? ""

        #expect(!generalBody.contains("MenuBarClockSettingsSection"))
        #expect(dateBody.contains("MenuBarClockSettingsSection"))
        #expect(dateBody.contains("settings-tab-datetime"))
        #expect(active.contains("case .dateTime: DateTimeSettingsTab()"))
        #expect(activeClock.contains("menubar-calendar-events-toggle"))
        #expect(activeClock.contains("顯示即將到來的行程"))

        // Runtime: General must not host the clock toggle.
        let name = "general-no-clock-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        let generalHost = NSHostingView(
            rootView: Form { GeneralSettingsTab() }.environment(state)
        )
        let generalWindow = AccessibilityRenderProbe.attachToWindow(
            generalHost,
            size: CGSize(width: 560, height: 700)
        )
        defer { generalWindow.close() }
        generalHost.layoutSubtreeIfNeeded()
        #expect(!AccessibilityRenderProbe.containsIdentifier("menubar-clock-toggle", in: generalHost))
        // Formal SettingsView Tab for .dateTime must still paint DateTimeSettingsTab.
        try await assertDateTimeSettingsTabRendered(state: state)
    }

    @Test("upcomingListDedupesAndGroupsInFormalPopover")
    func upcomingListDedupesAndGroupsInFormalPopover() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 12))!
        let nov29 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 19))!
        let nov29AllDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29))!
        let dec1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 20))!

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = [
            MenuBarUpcomingEvent(
                id: "c1",
                title: "X-ReCHORD 2026",
                start: nov29,
                end: nov29.addingTimeInterval(7_200),
                isAllDay: false,
                calendarTitle: "gix94749@gmail.com",
                calendarIdentifier: "email-cal",
                calendarSourceTitle: "Google"
            ),
            MenuBarUpcomingEvent(
                id: "c2",
                title: "X-ReCHORD 2026",
                start: dec1,
                end: dec1.addingTimeInterval(7_200),
                isAllDay: false,
                calendarTitle: "gix94749@gmail.com",
                calendarIdentifier: "email-cal",
                calendarSourceTitle: "Google"
            ),
            MenuBarUpcomingEvent(
                id: "b-email",
                title: "Cindy Yan的生日",
                start: nov29AllDay,
                end: nov29AllDay.addingTimeInterval(86_400),
                isAllDay: true,
                calendarTitle: "gix94749@gmail.com",
                calendarIdentifier: "email-cal",
                calendarSourceTitle: "Google"
            ),
            MenuBarUpcomingEvent(
                id: "b-birth",
                title: "Cindy Yan的生日",
                start: nov29AllDay,
                end: nov29AllDay.addingTimeInterval(86_400),
                isAllDay: true,
                calendarTitle: "生日",
                calendarIdentifier: "birth-cal",
                isBirthdayCalendar: true
            ),
        ]

        let suite = "cal-upcoming-ui-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MenuBarClockPreferences(defaults: defaults)
        preferences.settings.calendarEventsEnabled = true
        preferences.settings.upcomingEventDays = 14
        preferences.settings.upcomingEventLimit = 8

        let controller = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: ManualMenuBarClockClock(now: now),
            eventsStore: fake
        )
        controller.attach(preferences: preferences, eventsStore: fake)
        defer {
            preferences.settings.enabled = false
            controller.preferencesChanged()
        }
        controller.performClickForTesting()
        let content = try #require(controller.popoverContentViewForTesting())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 560),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content
        window.orderFrontRegardless()
        defer { window.close() }
        content.layoutSubtreeIfNeeded()

        // Count title NSTextFields only — AX label+value would double-count one row.
        let titleIDs = [
            "menubar-calendar-upcoming-row-b-birth",
            "menubar-calendar-upcoming-row-b-email",
            "menubar-calendar-upcoming-row-c1",
            "menubar-calendar-upcoming-row-c2",
        ]
        let titleValues = titleIDs.compactMap {
            AccessibilityRenderProbe.textFieldStringValue(forIdentifier: $0, in: content)
        }
        #expect(titleValues.allSatisfy { !$0.contains("@") })
        let cindyCount = titleValues.filter { $0.contains("Cindy Yan的生日") }.count
        #expect(cindyCount == 1)

        // Calendar labels must also be free of email — reading titles alone is not enough.
        let calendarIDs = titleIDs.map { "\($0)-calendar" }
        let calendarValues = calendarIDs.compactMap {
            AccessibilityRenderProbe.textFieldStringValue(forIdentifier: $0, in: content)
        }
        #expect(!calendarValues.isEmpty)
        #expect(calendarValues.allSatisfy { !$0.contains("@") })
        #expect(calendarValues.contains(where: { $0 == "生日" || $0 == "Google" }))
        // Visible text that is an email must fail — dropping @ from the AX id alone
        // while leaving the stringValue must not pass.
        #expect(AccessibilityRenderProbe.texts(in: content).allSatisfy { !$0.contains("@") })

        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-day-2026-11-29",
            in: content
        ))
        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-day-2026-12-01",
            in: content
        ))
        let day29 = try #require(
            AccessibilityRenderProbe.frame(
                forIdentifier: "menubar-calendar-upcoming-day-2026-11-29",
                in: content
            )
        )
        let day01 = try #require(
            AccessibilityRenderProbe.frame(
                forIdentifier: "menubar-calendar-upcoming-day-2026-12-01",
                in: content
            )
        )
        #expect(content.bounds.contains(day29))

        // Each event must sit under its own day header — listing all headers then a
        // flat event list must fail this interleaving check.
        func frame(_ id: String) -> CGRect? {
            AccessibilityRenderProbe.frame(forIdentifier: id, in: content)
        }
        let cindyID = AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-b-birth",
            in: content
        ) ? "menubar-calendar-upcoming-row-b-birth" : "menubar-calendar-upcoming-row-b-email"
        let cindyFrame = try #require(frame(cindyID))
        let c1Frame = try #require(frame("menubar-calendar-upcoming-row-c1"))
        let c2Frame = try #require(frame("menubar-calendar-upcoming-row-c2"))
        // Formal order: 11/29 header → birthday → c1 → 12/1 header → c2.
        // All headers first, or parking c1 under 12/1, must fail these axis checks.
        #expect(c1Frame.width > 1 && c1Frame.height > 1)
        #expect(c2Frame.width > 1 && c2Frame.height > 1)
        #expect(abs(cindyFrame.midY - day29.midY) < abs(cindyFrame.midY - day01.midY))
        #expect(abs(c2Frame.midY - day01.midY) < abs(c2Frame.midY - day29.midY))
        #expect((day29.midY - cindyFrame.midY) * (cindyFrame.midY - day01.midY) > 0)
        #expect((day29.midY - c1Frame.midY) * (c1Frame.midY - day01.midY) > 0)
        // Same-axis succession: 11/29 → birthday → c1 → 12/1 (c1 between birthday and 12/1).
        #expect((day29.midY - cindyFrame.midY) * (cindyFrame.midY - c1Frame.midY) > 0)
        #expect((cindyFrame.midY - c1Frame.midY) * (c1Frame.midY - day01.midY) > 0)
        // c2 is on the far side of 12/1 from 11/29 (product < 0), and nearer 12/1.
        #expect((day01.midY - c2Frame.midY) * (day01.midY - day29.midY) < 0)

        #expect(AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-b-birth-time",
            in: content
        ) || AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-upcoming-row-b-email-time",
            in: content
        ))
        #expect(AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "menubar-calendar-upcoming-row-c1-time",
            in: content
        ) != nil)
    }

    @Test("makeEventMapsBirthdayAndSource")
    func makeEventMapsBirthdayAndSource() throws {
        let store = EKEventStore()
        // EKCalendar.type is get-only; map a non-persisted calendar for sourceTitle,
        // and use a real birthday calendar when the machine has one.
        let local = EKCalendar(for: .event, eventStore: store)
        local.title = "工作"
        let localEvent = EKEvent(eventStore: store)
        localEvent.title = "設計審查"
        localEvent.startDate = sample
        localEvent.endDate = sample.addingTimeInterval(3_600)
        localEvent.isAllDay = false
        localEvent.calendar = local
        let localMapped = EventKitMenuBarCalendarEventsStore.makeEvent(from: localEvent)
        #expect(localMapped.calendarTitle == "工作")
        // Never read EKCalendar.source directly — IUO traps when access is denied.
        let localSourceTitle = (local.value(forKey: "source") as? EKSource)?.title
        #expect(localMapped.calendarSourceTitle == localSourceTitle)
        let localTypeRaw = (local.value(forKey: "type") as? NSNumber)?.intValue
            ?? (local.value(forKey: "type") as? Int)
        let localIsBirthday = localTypeRaw.flatMap(EKCalendarType.init(rawValue:)) == .birthday
        #expect(localMapped.isBirthdayCalendar == localIsBirthday)

        guard let birthday = store.calendars(for: .event).first(where: { $0.type == .birthday }) else {
            // Unconfirmed: no birthday calendar on this machine — sourceTitle path still locked above.
            return
        }
        let event = EKEvent(eventStore: store)
        event.title = "測試生日"
        event.startDate = sample
        event.endDate = sample.addingTimeInterval(86_400)
        event.isAllDay = true
        event.calendar = birthday
        let mapped = EventKitMenuBarCalendarEventsStore.makeEvent(from: event)
        #expect(mapped.isBirthdayCalendar == true)
        #expect(mapped.calendarTitle == birthday.title)
        let birthdaySourceTitle = (birthday.value(forKey: "source") as? EKSource)?.title
        #expect(mapped.calendarSourceTitle == birthdaySourceTitle)
    }

    @Test("nextEventRemovedFromMenuBar")
    func nextEventRemovedFromMenuBar() async throws {
        let suite = "cal-next-removed-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyJSON = """
        {"enabled":true,"style":"preset","preset":"zhStandard","calendarEventsEnabled":true,"showNextEventInMenuBar":true,"upcomingEventDays":7,"upcomingEventLimit":8}
        """.data(using: .utf8)!
        defaults.set(legacyJSON, forKey: "chorus.menuBarClock")

        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .authorized
        fake.events = [
            MenuBarUpcomingEvent(
                id: "next-1",
                title: "X-ReCHORD",
                start: sample.addingTimeInterval(600),
                end: sample.addingTimeInterval(3_600),
                isAllDay: false,
                calendarTitle: "工作",
                calendarIdentifier: "work"
            ),
        ]

        let preferences = MenuBarClockPreferences(defaults: defaults)
        #expect(preferences.settings.calendarEventsEnabled == true)

        let singleController = MenuBarClockStatusItemController(
            hosting: MenuBarClockHosting(),
            clock: ManualMenuBarClockClock(now: sample),
            eventsStore: fake
        )
        singleController.attach(preferences: preferences, eventsStore: fake)
        defer {
            preferences.settings.enabled = false
            singleController.preferencesChanged()
        }
        let singleButton = try #require(singleController.statusItemButtonForTesting())
        #expect(!(singleButton.title.contains("X-ReCHORD")))
        #expect(!AccessibilityRenderProbe.containsText("X-ReCHORD", in: singleButton))

        var twoLine = preferences.settings
        twoLine.layout = .twoLine
        twoLine.style = .custom
        twoLine.topPattern = "M月d日"
        twoLine.bottomPattern = "HH:mm"
        preferences.settings = twoLine
        singleController.preferencesChanged()
        let twoLineButton = try #require(singleController.statusItemButtonForTesting())
        #expect(!AccessibilityRenderProbe.containsText("X-ReCHORD", in: twoLineButton))
        let hosted = twoLineButton.subviews.compactMap { $0 as? NSHostingView<MenuBarClockTwoLineView> }
        #expect(hosted.count == 1)
        #expect(!(hosted.first?.rootView.top.contains("X-ReCHORD") ?? false))
        #expect(!(hosted.first?.rootView.bottom.contains("X-ReCHORD") ?? false))
    }

    @Test("settingsHasNoNextEventToggle")
    func settingsHasNoNextEventToggle() async throws {
        let name = "cal-no-next-toggle-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.menuBarClockPreferences.settings.calendarEventsEnabled = true
        let host = NSHostingView(
            rootView: DateTimeSettingsTab().environment(state)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 560, height: 900)
        )
        defer { window.close() }
        for _ in 0..<40 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(!AccessibilityRenderProbe.containsIdentifier(
            "menubar-calendar-menubar-next-toggle",
            in: host
        ))
        #expect(!AccessibilityRenderProbe.containsText("選單列顯示下一場行程", in: host))

        let sectionSource = try SourceText.load(
            repoRelative: "Chorus/UI/MenuBarClockSettingsSection.swift"
        )
        let active = SourceText.withoutComments(sectionSource)
        #expect(!active.contains("menubar-calendar-menubar-next-toggle"))
        #expect(!active.contains("showNextEventInMenuBar"))
    }

    @Test("legacyKeyScrubbedOnLoad")
    func legacyKeyScrubbedOnLoad() throws {
        let suite = "cal-scrub-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyJSON = """
        {"enabled":true,"calendarEventsEnabled":true,"showNextEventInMenuBar":true}
        """.data(using: .utf8)!
        defaults.set(legacyJSON, forKey: "chorus.menuBarClock")
        _ = MenuBarClockPreferences(defaults: defaults)
        let data = try #require(defaults.data(forKey: "chorus.menuBarClock"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["showNextEventInMenuBar"] == nil)
        let text = String(data: data, encoding: .utf8) ?? ""
        #expect(!text.contains("showNextEventInMenuBar"))
    }

    @Test("calendarUsageMentionsSceneTrigger")
    func calendarUsageMentionsSceneTrigger() {
        let keys = [
            "NSCalendarsUsageDescription",
            "NSCalendarsFullAccessUsageDescription",
        ]
        for key in keys {
            let value = Bundle.main.object(forInfoDictionaryKey: key) as? String
            #expect(value?.contains("套用場景") == true, "\(key) missing 套用場景")
        }
    }

    @Test("occurrenceKeyUsesIdentifierOrOccurrenceDate")
    func occurrenceKeyUsesIdentifierOrOccurrenceDate() {
        let identifier = "event-1"
        #expect(
            EventKitMenuBarCalendarEventsStore.occurrenceKey(
                identifier: identifier, recurringDate: nil
            ) == identifier
        )
        let occurrence = Date(timeIntervalSince1970: 1_795_586_709)
        let keyed = EventKitMenuBarCalendarEventsStore.occurrenceKey(
            identifier: identifier, recurringDate: occurrence
        )
        #expect(keyed != identifier)
        #expect(keyed.contains(identifier))
        #expect(keyed.contains("\(occurrence.timeIntervalSince1970)"))
    }

    @Test("fakeOngoingEventsEmptyWhenUnauthorized")
    func fakeOngoingEventsEmptyWhenUnauthorized() {
        let fake = FakeMenuBarCalendarEventsStore()
        fake.status = .denied
        fake.events = [
            MenuBarUpcomingEvent(
                id: "e1",
                title: "Standup",
                start: sample.addingTimeInterval(-60),
                end: sample.addingTimeInterval(600),
                isAllDay: false,
                calendarTitle: "工作",
                calendarIdentifier: "work"
            ),
        ]
        #expect(fake.ongoingEvents(now: sample, calendarIDs: ["work"]).isEmpty)
        #expect(fake.ongoingEventsCallCount == 1)
    }

    @Test("nextEventSymbolsRemovedFromSource")
    func nextEventSymbolsRemovedFromSource() throws {
        let paths = [
            "Chorus/MenuBarClock/MenuBarClockStatusItemController.swift",
            "Chorus/MenuBarClock/MenuBarClockPreferences.swift",
            "Chorus/UI/MenuBarClockSettingsSection.swift",
            "Packages/ChorusCore/Sources/ChorusCore/MenuBarClock/MenuBarClockSettings.swift",
        ]
        for path in paths {
            let source = try SourceText.load(repoRelative: path)
            let active = SourceText.withoutComments(source)
            #expect(!active.contains("showNextEventInMenuBar"), "still in \(path)")
            #expect(!active.contains("nextEventMenuBarHint"), "still in \(path)")
        }
    }
}

/// Comment-stripped / macOS-active wiring for Date & Time deep links.
/// Empty `registerOpenSettingsFromEnvironment {}`, or a Tab that ignores
/// `DateTimeSettingsTab` while leaving `rootView`'s case, must fail.
@MainActor
func assertDateTimeOpenSettingsWiring() throws {
    let appSource = try SourceText.load(repoRelative: "Chorus/App/ChorusApp.swift")
    let activeApp = SourceText.withoutComments(appSource)
    #expect(activeApp.contains("ChorusMenuBarExtraLabel(appState: appState)"))
    #expect(activeApp.contains(".background(OpenSettingsRegistrar(appState: appState))"))
    // Closure body must call environment openSettings — empty `{}` must not pass.
    let registrar = activeApp
        .components(separatedBy: "struct OpenSettingsRegistrar")
        .dropFirst()
        .first ?? ""
    let registrarCompact = registrar
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined()
    #expect(registrarCompact.contains("registerOpenSettingsFromEnvironment{openSettings()}"))

    let settingsSource = try SourceText.load(repoRelative: "Chorus/UI/SettingsView.swift")
    let activeSettings = SourceText.activeOnMacOS(settingsSource)
    #expect(activeSettings.contains("case .dateTime: DateTimeSettingsTab()"))
    let settingsViewBody = activeSettings
        .components(separatedBy: "struct SettingsView")
        .dropFirst()
        .first?
        .components(separatedBy: "enum SettingsTab")
        .first ?? ""
    // Tab content must be exactly tab.rootView — no .dateTime → EmptyView branch.
    #expect(settingsViewBody.contains("tab.rootView"))
    #expect(settingsViewBody.contains("ForEach(SettingsTab.allCases"))
    let settingsCompact = settingsViewBody
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined()
    #expect(settingsCompact.contains(
        "Tab(tab.title,systemImage:tab.systemImage,value:tab){tab.rootView}"
    ))
    let dateTab = activeSettings
        .components(separatedBy: "struct DateTimeSettingsTab")
        .dropFirst()
        .first?
        .components(separatedBy: "private struct DisplaySettingsTab")
        .first ?? ""
    #expect(dateTab.contains("MenuBarClockSettingsSection()"))
    #expect(dateTab.contains("settings-tab-datetime"))

    let appStateSource = try SourceText.load(repoRelative: "Chorus/App/AppState.swift")
    let activeState = SourceText.withoutComments(appStateSource)
    #expect(activeState.contains("func openDateTimeSettings()"))
    #expect(activeState.contains("settingsSelectedTab = .dateTime"))
    #expect(activeState.contains("openSettingsAction()"))
    let presentBody = activeState
        .components(separatedBy: "private func presentSettingsWindow()")
        .dropFirst()
        .first?
        .components(separatedBy: "init(instance:")
        .first ?? ""
    #expect(presentBody.contains("openSettingsAction()"))
}

/// Paint `DateTimeSettingsTab` (what `tab.rootView` yields for `.dateTime`).
/// Source locks require SettingsView Tab content to be exactly `tab.rootView` and
/// `case .dateTime: DateTimeSettingsTab()`, so a blank Tab branch cannot pass.
@MainActor
func assertDateTimeSettingsTabRendered(state: AppState) async throws {
    state.settingsSelectedTab = .dateTime
    MenuBarCalendarEventsToggleButtons.button = nil
    let host = NSHostingView(
        rootView: DateTimeSettingsTab().environment(state)
    )
    let window = AccessibilityRenderProbe.attachToWindow(
        host,
        size: CGSize(width: 560, height: 900)
    )
    defer { window.close() }
    for _ in 0..<80 {
        host.layoutSubtreeIfNeeded()
        if AccessibilityRenderProbe.visibleButton(
            forIdentifier: "menubar-calendar-events-toggle",
            in: host
        ) != nil
        {
            break
        }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(10))
    }
    // Formal NSButton from MenuBarClockSettingsSection — EmptyView / blank Tab fails.
    // (`settings-tab-datetime` is source-locked on DateTimeSettingsTab; Form AX id is flaky.)
    let fromHost = try #require(
        AccessibilityRenderProbe.visibleButton(
            forIdentifier: "menubar-calendar-events-toggle",
            in: host
        )
    )
    #expect(fromHost.isTransparent == false)
    #expect(MenuBarCalendarEventsToggleButtons.button === fromHost)
}
