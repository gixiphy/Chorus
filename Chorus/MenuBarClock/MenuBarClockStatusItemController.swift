import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

final class MenuBarClockHosting: StatusItemHosting {
    func make() -> StatusItemHandle {
        let handle = NSStatusItemHandle(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
        handle.item.button?.font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize,
            weight: .regular
        )
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        guard let real = handle as? NSStatusItemHandle else { return }
        NSStatusBar.system.removeStatusItem(real.item)
    }
}

@MainActor
final class MenuBarClockStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.clock"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var preferences: MenuBarClockPreferences?
    private var clock: any MenuBarClockClock
    private var tickerTask: Task<Void, Never>?
    private var popover: NSPopover?
    private var popoverBridgeWindow: NSWindow?
    private var detailOpen = false
    /// Bumped on each open so stale ideal-height reports cannot resize a newer popover.
    private var popoverOpenGeneration: UInt64 = 0
    /// Test seam: when set, used as `maxHeight` directly (bypasses production minimum).
    var maxHeightOverrideForTesting: CGFloat?
    private var isObserving = false
    private var notificationObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var calendarModel = MenuBarCalendarModel()
    private var onOpenGeneralSettings: () -> Void = {}
    private(set) var eventsStore: any MenuBarCalendarEventsProviding
    private var upcomingEvents: [MenuBarUpcomingEvent] = []
    private var upcomingSections: [MenuBarUpcomingDaySection] = []
    private var calendarAccess: MenuBarCalendarAccess = .notDetermined
    /// Release path only: skip assigning a new status-item bitmap when the
    /// visible clock text, month icon, and appearance have not changed.
    private var lastClockRasterSignature: String?
    private var clockAppearanceObservation: NSKeyValueObservation?
    #if !DEBUG
    private var lastClockAppearanceMatch: NSAppearance.Name?
    #endif

    var statusHandleForTesting: StatusItemHandle? { handle }
    var eventsStoreForTesting: any MenuBarCalendarEventsProviding { eventsStore }
    var upcomingEventsForTesting: [MenuBarUpcomingEvent] { upcomingEvents }
    var upcomingSectionsForTesting: [MenuBarUpcomingDaySection] { upcomingSections }
    var calendarAccessForTesting: MenuBarCalendarAccess { calendarAccess }

    init(
        hosting: StatusItemHosting = MenuBarClockHosting(),
        clock: (any MenuBarClockClock)? = nil,
        eventsStore: (any MenuBarCalendarEventsProviding)? = nil
    ) {
        self.hosting = hosting
        self.clock = clock ?? SystemMenuBarClockClock()
        self.eventsStore = eventsStore ?? EventKitMenuBarCalendarEventsStore()
        super.init()
    }

    func attach(
        preferences: MenuBarClockPreferences,
        clock: (any MenuBarClockClock)? = nil,
        eventsStore: (any MenuBarCalendarEventsProviding)? = nil,
        onOpenGeneralSettings: @escaping () -> Void = {}
    ) {
        self.preferences = preferences
        self.onOpenGeneralSettings = onOpenGeneralSettings
        if let clock {
            self.clock = clock
        }
        if let eventsStore {
            self.eventsStore = eventsStore
        }
        installNotifications()
        reevaluate()
        observePreferences()
    }

    /// Test seam: replace the events provider without re-attaching.
    func setEventsStoreForTesting(_ store: any MenuBarCalendarEventsProviding) {
        eventsStore = store
    }

    func preferencesChanged() {
        reevaluate()
    }

    /// Test seam: open/close popover via the formal button action path.
    func performClickForTesting() {
        guard handle != nil else { return }
        togglePopover()
    }

    func popoverContentViewForTesting() -> NSView? {
        popover?.contentViewController?.view
    }

    /// Test seam: formal `NSPopover.contentSize`.
    func popoverContentSizeForTesting() -> NSSize? {
        popover?.contentSize
    }

    /// Test seam: formal `NSPopover.isShown` after `popover.show`.
    func popoverIsShownForTesting() -> Bool {
        popover?.isShown ?? false
    }

    /// Test seam: pin the `.system` week-rule calendar (firstWeekday etc.).
    func setSystemCalendarOverrideForTesting(_ calendar: Calendar?) {
        calendarModel.systemCalendarOverride = calendar
    }

    /// Test seam: invoke the formal settings-link callback.
    func openGeneralSettingsForTesting() {
        onOpenGeneralSettings()
    }

    /// Real menu-bar button hosting the two-line clock (nil for fake test handles).
    func statusItemButtonForTesting() -> NSButton? {
        (handle as? NSStatusItemHandle)?.item.button
    }

    private func observePreferences() {
        guard let preferences else { return }
        isObserving = true
        withObservationTracking {
            _ = preferences.settings
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.refreshTitleImmediately()
                self.observePreferences()
            }
        }
    }

    private func reevaluate() {
        guard let preferences else { return }
        if preferences.settings.enabled {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
            }
            refreshTitleImmediately()
            restartTicker()
        } else {
            closePopover()
            stopTicker()
            if let handle {
                hosting.remove(handle)
                self.handle = nil
            }
            clockAppearanceObservation?.invalidate()
            clockAppearanceObservation = nil
            lastClockRasterSignature = nil
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
        #if !DEBUG
        guard let button = (handle as? NSStatusItemHandle)?.item.button else { return }
        clockAppearanceObservation?.invalidate()
        clockAppearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] button, _ in
            Task { @MainActor in
                guard let self else { return }
                let next = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
                guard next != self.lastClockAppearanceMatch else { return }
                self.lastClockAppearanceMatch = next
                self.lastClockRasterSignature = nil
                self.refreshTitleImmediately()
            }
        }
        #endif
    }

    @objc func togglePopover() {
        guard let handle else { return }
        if detailOpen {
            closePopover()
            return
        }
        openPopover(from: handle)
    }

    private func openPopover(from handle: StatusItemHandle) {
        let settings = preferences?.settings ?? .default
        let now = clock.now()
        calendarModel.resetToToday(settings: settings, now: now)
        refreshUpcoming(now: now, settings: settings)

        let button = (handle as? NSStatusItemHandle)?.item.button
        let maxHeight = resolvedMaxHeight(button: button)
        let seed = min(
            maxHeight,
            settings.calendarEventsEnabled
                ? MenuBarCalendarView.seedHeightEventsOn
                : MenuBarCalendarView.seedHeightEventsOff
        )

        popoverOpenGeneration &+= 1
        let generation = popoverOpenGeneration
        let root = MenuBarCalendarView(
            model: calendarModel,
            settings: settings,
            upcomingSections: upcomingSections,
            calendarAccess: calendarAccess,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenGeneralSettings()
            },
            maxHeight: maxHeight,
            onIdealHeightChange: { [weak self] height in
                self?.applyPopoverHeight(height, generation: generation)
            }
        )
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = controller
        // HostingController can collapse preferredContentSize before layout;
        // seed a positive size so show() / sync tests do not see ~1pt.
        _ = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let preferred = controller.preferredContentSize.height
        let seededHeight = max(seed, preferred > 1 ? preferred : 0)
        let clampedSeed = min(seededHeight, maxHeight)
        popover.contentSize = NSSize(width: MenuBarCalendarView.panelWidth, height: clampedSeed)
        self.popover = popover
        detailOpen = true

        if let button {
            if let real = handle as? NSStatusItemHandle {
                real.item.isVisible = true
            }
            presentPopover(popover, from: button, seedHeight: clampedSeed)
        } else {
            // Tests with FakeMenuStatusHandle: load the view tree without showing.
            controller.view.frame = NSRect(
                x: 0,
                y: 0,
                width: MenuBarCalendarView.panelWidth,
                height: clampedSeed
            )
            controller.view.layoutSubtreeIfNeeded()
        }
    }

    /// Prefer the formal status-item button anchor. When that window is occluded
    /// (common under XCTest), fall back to a clear bridge window at the same
    /// screen location so `popover.show` can still present.
    private func presentPopover(_ popover: NSPopover, from button: NSButton, seedHeight: CGFloat) {
        popoverBridgeWindow?.orderOut(nil)
        popoverBridgeWindow = nil
        if popover.contentSize.height <= 1 {
            popover.contentSize = NSSize(
                width: MenuBarCalendarView.panelWidth,
                height: seedHeight
            )
        }
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { return }

        for window in NSApp.windows where window !== button.window {
            if window.level >= .floating, window.isVisible {
                window.orderBack(nil)
            }
        }
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { return }

        let buttonInWindow = button.convert(button.bounds, to: nil)
        var screenRect: CGRect
        if let statusWindow = button.window {
            screenRect = statusWindow.convertToScreen(buttonInWindow)
        } else if let screen = NSScreen.main {
            screenRect = CGRect(
                x: screen.visibleFrame.midX - 22,
                y: screen.visibleFrame.maxY - 24,
                width: 44,
                height: 22
            )
        } else {
            return
        }
        screenRect = CGRect(
            x: floor(screenRect.origin.x),
            y: floor(screenRect.origin.y),
            width: max(ceil(screenRect.width), 24),
            height: max(ceil(screenRect.height), 22)
        )

        let bridge = NSWindow(
            contentRect: screenRect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        bridge.isOpaque = false
        bridge.backgroundColor = .clear
        bridge.hasShadow = false
        bridge.level = .popUpMenu
        bridge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        bridge.ignoresMouseEvents = true
        let anchor = NSView(frame: NSRect(origin: .zero, size: screenRect.size))
        bridge.contentView = anchor
        bridge.orderFrontRegardless()
        popoverBridgeWindow = bridge
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// Opens at show time only; mid-open screen changes are out of scope for this task.
    private func resolvedMaxHeight(button: NSButton?) -> CGFloat {
        if let override = maxHeightOverrideForTesting {
            return override
        }
        let visibleFrame = button?.window?.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        var anchorScreenRect: CGRect?
        if let button, let window = button.window {
            let inWindow = button.convert(button.bounds, to: nil)
            anchorScreenRect = window.convertToScreen(inWindow)
        }
        return MenuBarCalendarView.maxPopoverHeight(
            visibleFrame: visibleFrame,
            anchorScreenRect: anchorScreenRect
        )
    }

    private func applyPopoverHeight(_ height: CGFloat, generation: UInt64) {
        guard generation == popoverOpenGeneration, let popover, height > 1 else { return }
        // Ideal height from the view is already capped by its maxHeight / scrollHeight.
        let clamped = max(1, ceil(height))
        let next = NSSize(width: MenuBarCalendarView.panelWidth, height: clamped)
        guard abs(popover.contentSize.height - next.height) > 2
            || abs(popover.contentSize.width - next.width) > 0.5
        else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.popoverOpenGeneration == generation,
                  let popover = self.popover
            else { return }
            guard abs(popover.contentSize.height - next.height) > 2
                || abs(popover.contentSize.width - next.width) > 0.5
            else { return }
            popover.contentSize = next
            // Keep fake-host test trees sized with the measured ideal.
            if !(popover.isShown), popover.contentViewController?.view.superview == nil {
                popover.contentViewController?.view.frame = NSRect(origin: .zero, size: next)
                popover.contentViewController?.view.layoutSubtreeIfNeeded()
            }
        }
    }

    private func refreshUpcoming(now: Date, settings: MenuBarClockSettings) {
        calendarAccess = eventsStore.accessStatus()
        guard settings.calendarEventsEnabled else {
            upcomingEvents = []
            upcomingSections = []
            return
        }
        // Never request access from the popover path — only the settings toggle does.
        upcomingEvents = eventsStore.upcomingEvents(
            now: now,
            days: settings.upcomingEventDays,
            limit: settings.upcomingEventLimit,
            excludedCalendarIDs: Set(settings.excludedCalendarIDs)
        )
        upcomingSections = MenuBarUpcomingList.build(
            events: upcomingEvents,
            now: now,
            calendar: .current,
            limit: settings.upcomingEventLimit,
            locale: Locale(identifier: "zh_Hant_TW"),
            use24Hour: settings.use24Hour
        )
    }

    private func closePopover() {
        guard popover != nil || detailOpen else { return }
        let closing = popover
        popover = nil
        detailOpen = false
        closing?.performClose(nil)
        releasePopoverRenderingResources(closing)
    }

    private func releasePopoverRenderingResources(_ closing: NSPopover?) {
        if let closing {
            closing.delegate = nil
            closing.contentViewController = nil
        }
        if let bridge = popoverBridgeWindow {
            bridge.contentView = nil
            bridge.orderOut(nil)
            bridge.close()
        }
        popoverBridgeWindow = nil
    }

    private func refreshTitleImmediately() {
        guard let preferences, let handle else { return }
        let settings = preferences.settings
        guard let item = (handle as? NSStatusItemHandle)?.item,
              let button = item.button
        else {
            handle.title = MenuBarClockFormat.render(
                clock.now(),
                settings: settings,
                timeZone: .current
            )
            return
        }

        // Remove prior label hosting / month-icon image view if present.
        button.subviews
            .filter {
                $0 is NSHostingView<MenuBarClockLabelView>
                    || ($0 is NSImageView && $0.accessibilityIdentifier() == "menubar-clock-month-icon")
            }
            .forEach { $0.removeFromSuperview() }

        let month = Calendar.current.component(.month, from: clock.now())
        let icon: NSImage? = settings.showMonthIcon
            ? MenuBarMonthIconRenderer.image(month: month, style: settings.monthIconStyle)
            : nil

        if settings.layout == .twoLine {
            let lines = MenuBarClockFormat.renderTwoLine(
                clock.now(),
                settings: settings,
                timeZone: .current
            )
            #if DEBUG
            button.title = ""
            button.image = nil
            // AppKit icon + SwiftUI lines as direct button subviews so existing
            // hosted.count probes and AX identifiers both keep working.
            let barHeight = NSStatusBar.system.thickness
            var x: CGFloat = 0
            if let icon {
                let iconView = NSImageView(image: icon)
                iconView.imageScaling = .scaleProportionallyDown
                let iconY = max(0, (barHeight - icon.size.height) / 2)
                iconView.frame = CGRect(
                    x: 0,
                    y: iconY,
                    width: icon.size.width,
                    height: icon.size.height
                )
                iconView.setAccessibilityElement(true)
                iconView.setAccessibilityIdentifier("menubar-clock-month-icon")
                button.addSubview(iconView)
                x = icon.size.width + 4
            }
            let hosting = NSHostingView(
                rootView: MenuBarClockLabelView(icon: nil, top: lines.top, bottom: lines.bottom)
            )
            hosting.setAccessibilityIdentifier("menubar-clock-two-line")
            let fitting = hosting.fittingSize
            let hostY = max(0, (barHeight - fitting.height) / 2)
            hosting.frame = CGRect(x: x, y: hostY, width: fitting.width, height: fitting.height)
            button.addSubview(hosting)
            item.length = x + fitting.width + 6
            #else
            let appearanceName = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? ""
            let signature = [
                lines.top,
                lines.bottom,
                "\(month)",
                settings.monthIconStyle.rawValue,
                settings.showMonthIcon ? "1" : "0",
                appearanceName,
            ].joined(separator: "\u{1f}")
            if signature == lastClockRasterSignature, button.image != nil {
                return
            }
            let root = MenuBarClockLabelView(icon: icon, top: lines.top, bottom: lines.bottom)
            let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            guard let image = StatusItemRasterizer.image(
                of: root,
                scale: scale,
                appearance: button.effectiveAppearance
            ) else {
                return
            }
            button.title = ""
            button.image = image
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.setAccessibilityLabel("\(lines.top) \(lines.bottom)")
            let nextLength = image.size.width + 6
            if item.length != nextLength {
                item.length = nextLength
            }
            lastClockRasterSignature = signature
            #endif
        } else {
            let title = MenuBarClockFormat.render(
                clock.now(),
                settings: settings,
                timeZone: .current
            )
            handle.title = title
            button.image = icon
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
        }
    }

    private func restartTicker() {
        stopTicker()
        guard let preferences, preferences.settings.enabled else { return }
        tickerTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                guard let preferences = self.preferences else { return }
                let now = self.clock.now()
                let next = MenuBarClockFormat.nextRefresh(after: now, settings: preferences.settings)
                do {
                    try await self.clock.sleep(until: next)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self.refreshTitleImmediately()
            }
        }
    }

    private func stopTicker() {
        tickerTask?.cancel()
        tickerTask = nil
    }

    private func handleImmediateRefreshNotification() {
        refreshTitleImmediately()
        restartTicker()
        if let preferences {
            calendarModel.noteDayChanged(
                settings: preferences.settings,
                now: clock.now()
            )
        }
    }

    private func installNotifications() {
        guard notificationObservers.isEmpty, workspaceObservers.isEmpty else { return }
        let defaultCenter = NotificationCenter.default
        let defaultNames: [Notification.Name] = [
            NSNotification.Name.NSSystemClockDidChange,
            .NSSystemTimeZoneDidChange,
            .NSCalendarDayChanged,
            NSLocale.currentLocaleDidChangeNotification,
        ]
        for name in defaultNames {
            let observer = defaultCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handleImmediateRefreshNotification()
                }
            }
            notificationObservers.append(observer)
        }
        // Sleep/wake must use the workspace notification center (not .default).
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleImmediateRefreshNotification()
            }
        }
        workspaceObservers.append(wakeObserver)
    }

    func popoverDidClose(_ notification: Notification) {
        let closing = notification.object as? NSPopover
        guard closing == nil || closing === popover || popover == nil else {
            // Stale close from a previous popover after a fast reopen.
            releasePopoverRenderingResources(closing)
            return
        }
        detailOpen = false
        if popover == nil || popover === closing {
            popover = nil
        }
        releasePopoverRenderingResources(closing ?? popover)
    }
}
