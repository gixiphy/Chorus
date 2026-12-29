import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

/// AI 額度選單列圖示的顯示方式。
enum QuotaDisplayMode: Hashable, Sendable {
    case rotate
    case sideBySide
    case service(QuotaService)

    private static let servicePrefix = "service:"

    /// 沒有值或無法辨識時一律輪顯。
    init(storageValue: String?) {
        switch storageValue {
        case "sideBySide":
            self = .sideBySide
        case let value? where value.hasPrefix(Self.servicePrefix):
            let raw = String(value.dropFirst(Self.servicePrefix.count))
            self = QuotaService(rawValue: raw).map(Self.service) ?? .rotate
        default:
            self = .rotate
        }
    }

    var storageValue: String {
        switch self {
        case .rotate: "rotate"
        case .sideBySide: "sideBySide"
        case let .service(service): Self.servicePrefix + service.rawValue
        }
    }

    /// 這個方式是否可能把該服務畫在選單列上。
    func shows(_ service: QuotaService) -> Bool {
        if case let .service(fixed) = self { return fixed == service }
        return true
    }
}

/// 外圈採用的視窗。
struct QuotaRingValue: Hashable, Sendable {
    var service: QuotaService
    /// 被採用的列在 `readings[service]` 中的位置。
    var rowIndex: Int
    var kind: QuotaWindowKind
    var used: Double
    var expiresAt: Date
    var failure: QuotaFailure?
    /// 這個視窗已經過的時間比例（0–100）。沒有重置時間時為 nil。
    var elapsed: Double?

    /// 已過時間的整數百分比下一次改變的時間。
    var nextElapsedChange: Date? {
        guard let elapsed else { return nil }
        let duration = Double(kind.duration)
        let start = expiresAt.addingTimeInterval(-duration)
        let next = (elapsed.rounded() + 0.5) / 100
        return start.addingTimeInterval(next * duration + 0.01)
    }
}

/// 一枚雙圈圖示的內容。`service` 為 nil 時是沒有任何讀數的入口圖示。
struct QuotaRing: Hashable, Sendable {
    var service: QuotaService?
    var value: QuotaRingValue?

    static let placeholder = QuotaRing(service: nil, value: nil)
}

enum QuotaRingSelection {
    /// 取第一個仍有有效視窗的列，再取該列已用最高的視窗。同值取較短的視窗。
    static func value(
        for service: QuotaService,
        readings: [QuotaReading],
        failure: QuotaFailure? = nil,
        now: Date
    ) -> QuotaRingValue? {
        for (index, reading) in readings.enumerated() where reading.service == service && !reading.isAntigravityClaude {
            let valid = reading.windows.filter { window in
                window.used.isFinite && (0...100).contains(window.used)
                    && !window.isExpired(capturedAt: reading.capturedAt, now: now)
            }
            guard let best = valid.max(by: { lhs, rhs in
                lhs.used != rhs.used ? lhs.used < rhs.used : lhs.kind.duration > rhs.kind.duration
            }) else { continue }
            let deadline = best.resets ?? reading.capturedAt + best.kind.duration
            let expiresAt = Date(timeIntervalSince1970: Double(deadline))
            let elapsed = best.resets.map { _ -> Double in
                let fraction = 1 - expiresAt.timeIntervalSince(now) / Double(best.kind.duration)
                return min(max(fraction, 0), 1) * 100
            }
            return QuotaRingValue(
                service: service,
                rowIndex: index,
                kind: best.kind,
                used: best.used,
                expiresAt: expiresAt,
                failure: failure,
                elapsed: elapsed
            )
        }
        return nil
    }

    /// 有有效讀數的服務，依 `QuotaService.allCases` 排序。
    static func available(
        readings: [QuotaService: [QuotaReading]],
        failures: [QuotaService: QuotaFailure],
        now: Date
    ) -> [QuotaRingValue] {
        QuotaService.allCases.compactMap { service in
            value(for: service, readings: readings[service] ?? [], failure: failures[service], now: now)
        }
    }
}

/// 輪顯的位置與下一次換圖時間。
struct QuotaRotation: Equatable, Sendable {
    static let interval: TimeInterval = 5

    private(set) var current: QuotaService?
    private(set) var nextChange: Date?

    /// 依目前有效服務與時間更新輪顯，回傳要顯示的服務。
    mutating func update(services: [QuotaService], now: Date, paused: Bool) -> QuotaService? {
        guard services.count > 1 else {
            current = services.first
            nextChange = nil
            return current
        }
        if let current, let index = services.firstIndex(of: current) {
            if !paused, let nextChange, now >= nextChange {
                self.current = services[(index + 1) % services.count]
                self.nextChange = now.addingTimeInterval(Self.interval)
            }
        } else {
            current = Self.successor(of: current, in: services)
            nextChange = nil
        }
        if paused {
            nextChange = nil
        } else if nextChange.map({ $0.timeIntervalSince(now) > Self.interval }) ?? true {
            nextChange = now.addingTimeInterval(Self.interval)
        }
        return current
    }

    mutating func reset() {
        current = nil
        nextChange = nil
    }

    /// 目前服務失效時接續原順序中的下一個。
    private static func successor(of previous: QuotaService?, in services: [QuotaService]) -> QuotaService? {
        let order = QuotaService.allCases
        guard let previous, let start = order.firstIndex(of: previous) else { return services.first }
        for offset in 1..<order.count {
            let candidate = order[(start + offset) % order.count]
            if services.contains(candidate) { return candidate }
        }
        return services.first
    }
}

/// AI 額度自己的選單列圖示，點開是獨立的詳情頁。
@MainActor
final class QuotaStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.quota"
    private static let imageCacheLimit = 16

    private struct ImageKey: Hashable {
        var rings: [QuotaRingGlyph.Content]
        var dark: Bool
        var scale: CGFloat
    }

    private let hosting: StatusItemHosting
    private let now: () -> Date
    private var handle: StatusItemHandle?
    private var store: QuotaStore?
    private var settings: SettingsStore?
    private var popover: NSPopover?
    /// Bridge window when the status-item window is occluded and button-relative show fails.
    private var popoverBridgeWindow: NSWindow?

    private var observationGeneration = 0
    private var mode: QuotaDisplayMode?
    private var rotation = QuotaRotation()
    private var rings: [QuotaRing] = []
    private var updateTask: Task<Void, Never>?
    private var nextUpdate: Date?
    private var screensAsleep = false
    private var imageCache: [ImageKey: NSImage] = [:]
    private var appliedKey: ImageKey?
    private var appliedLabel: String?
    private var appearanceObservation: NSKeyValueObservation?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    var statusHandleForTesting: StatusItemHandle? { handle }
    var popoverForTesting: NSPopover? { popover }
    var ringsForTesting: [QuotaRing] { rings }
    var nextUpdateForTesting: Date? { updateTask == nil ? nil : nextUpdate }

    init(hosting: StatusItemHosting = NSStatusBarHosting(), now: @escaping () -> Date = { Date() }) {
        self.hosting = hosting
        self.now = now
        super.init()
    }

    func attach(store: QuotaStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
        reevaluate()
        observe()
    }

    func preferencesChanged() {
        reevaluate()
    }

    func tickForTesting() {
        updateRings()
    }

    func setScreensAsleepForTesting(_ asleep: Bool) {
        setScreensAsleep(asleep)
    }

    private func observe() {
        guard let settings, let store else { return }
        observationGeneration += 1
        let generation = observationGeneration
        withObservationTracking {
            _ = settings.quotaEnabled
            _ = settings.quotaDisplayMode
            _ = store.readings
            _ = store.failures
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observationGeneration == generation else { return }
                self.reevaluate()
                self.observe()
            }
        }
    }

    private func reevaluate() {
        guard let settings else { return }
        if settings.quotaEnabled {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
                startObservingSystem(created)
            }
            if let real = handle as? NSStatusItemHandle, !real.item.isVisible {
                real.item.isVisible = true
            }
            updateRings()
        } else {
            stopUpdating()
            closePopover()
            if let handle {
                hosting.remove(handle)
                self.handle = nil
            }
        }
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
        guard let button = (handle as? NSStatusItemHandle)?.item.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.setAccessibilityIdentifier("status-item-quota")
    }

    // MARK: 雙圈內容與排程

    /// 只讀既有快照重算圖示，不觸發任何取數。
    private func updateRings() {
        guard let handle, let store, let settings, settings.quotaEnabled else { return }
        let date = now()
        let selected = settings.quotaDisplayMode
        if mode != selected {
            mode = selected
            rotation.reset()
        }

        let available = QuotaRingSelection.available(readings: store.readings, failures: store.failures, now: date)
        let expiring: [QuotaRingValue]
        switch selected {
        case let .service(service):
            let value = available.first { $0.service == service }
            rings = [QuotaRing(service: service, value: value)]
            expiring = value.map { [$0] } ?? []
        case .sideBySide:
            rings = available.isEmpty ? [.placeholder] : available.map { QuotaRing(service: $0.service, value: $0) }
            expiring = available
        case .rotate:
            let paused = popover != nil || screensAsleep
            let current = rotation.update(services: available.map(\.service), now: date, paused: paused)
            if let value = available.first(where: { $0.service == current }) {
                rings = [QuotaRing(service: value.service, value: value)]
            } else {
                rings = [.placeholder]
            }
            expiring = available
        }

        apply(to: handle)
        let deadlines = expiring.map(\.expiresAt)
            + rings.compactMap { $0.value?.nextElapsedChange }
            + expiring.compactMap { QuotaText.nextRemainingChange($0.expiresAt, now: date) }
            + (rotation.nextChange.map { [$0] } ?? [])
        schedule(screensAsleep ? nil : deadlines.min(), from: date)
    }

    private func schedule(_ deadline: Date?, from date: Date) {
        if deadline == nextUpdate, updateTask != nil { return }
        updateTask?.cancel()
        updateTask = nil
        nextUpdate = deadline
        guard let deadline else { return }
        let delay = max(0.05, deadline.timeIntervalSince(date))
        updateTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100))
            guard !Task.isCancelled, let self else { return }
            self.updateTask = nil
            self.nextUpdate = nil
            self.updateRings()
        }
    }

    private func apply(to handle: StatusItemHandle) {
        let label = QuotaText.ringLabel(rings)
        guard let item = (handle as? NSStatusItemHandle)?.item, let button = item.button else {
            if handle.title != label { handle.title = label }
            return
        }
        if appliedLabel != label {
            button.toolTip = label
            button.setAccessibilityLabel(label)
            appliedLabel = label
        }

        let appearance = button.effectiveAppearance
        let backing = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let key = ImageKey(
            rings: rings.map { QuotaRingGlyph.Content($0, now: now()) },
            dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
            scale: backing <= 1.5 ? 1 : 2
        )
        guard key != appliedKey || button.image == nil else { return }
        appliedKey = key

        let image: NSImage
        if let cached = imageCache[key] {
            image = cached
        } else if let rendered = StatusItemRasterizer.image(
            of: QuotaRingStrip(rings: key.rings), scale: key.scale, appearance: appearance
        ) {
            if imageCache.count >= Self.imageCacheLimit { imageCache.removeAll() }
            imageCache[key] = rendered
            image = rendered
        } else {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            button.image = NSImage(systemSymbolName: QuotaDetailView.symbolName, accessibilityDescription: label)?
                .withSymbolConfiguration(config)
            item.length = NSStatusItem.variableLength
            return
        }
        button.image = image
        let length = ceil(image.size.width) + 8
        if item.length != length { item.length = length }
    }

    private func startObservingSystem(_ handle: StatusItemHandle) {
        if let button = (handle as? NSStatusItemHandle)?.item.button {
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.redraw() }
            }
            // 視窗可能稍後才建立，所以不限定來源，觸發時再比對。
            for name in [NSWindow.didChangeBackingPropertiesNotification, NSWindow.didChangeScreenNotification] {
                listen(NotificationCenter.default, name) { controller, window in
                    guard let window, window === controller.handle?.buttonWindow else { return }
                    controller.redraw()
                }
            }
            Task { @MainActor [weak self] in self?.redraw() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        listen(workspace, NSWorkspace.screensDidSleepNotification) { controller, _ in controller.setScreensAsleep(true) }
        listen(workspace, NSWorkspace.screensDidWakeNotification) { controller, _ in controller.setScreensAsleep(false) }
        listen(workspace, NSWorkspace.didWakeNotification) { controller, _ in controller.setScreensAsleep(false) }
        listen(NotificationCenter.default, .NSSystemClockDidChange) { controller, _ in controller.reschedule() }
    }

    /// 牆上時鐘跳動後，原本算出的等待時間不再可靠。
    private func reschedule() {
        updateTask?.cancel()
        updateTask = nil
        updateRings()
    }

    private func listen(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        _ action: @escaping @MainActor (QuotaStatusItemController, NSWindow?) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, self.handle != nil else { return }
                action(self, window)
            }
        }
        observers.append((center, token))
    }

    private func redraw() {
        guard let handle, !rings.isEmpty else { return }
        apply(to: handle)
    }

    private func setScreensAsleep(_ asleep: Bool) {
        screensAsleep = asleep
        reschedule()
    }

    private func stopUpdating() {
        updateTask?.cancel()
        updateTask = nil
        nextUpdate = nil
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        screensAsleep = false
        mode = nil
        rotation.reset()
        rings = []
        imageCache.removeAll()
        appliedKey = nil
        appliedLabel = nil
    }

    // MARK: 詳情頁

    @objc func togglePopover() {
        guard let handle, let store else { return }
        if popover != nil {
            closePopover()
            return
        }
        let button = (handle as? NSStatusItemHandle)?.item.button
        let visibleFrame = button?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let maxHeight = MenuBarCalendarView.maxPopoverHeight(visibleFrame: visibleFrame, anchorScreenRect: nil)

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let root = QuotaDetailView(store: store, maxHeight: maxHeight, displayMode: settings?.quotaDisplayMode ?? .rotate) { [weak self, weak popover] height in
            guard let self, let popover, self.popover === popover else { return }
            self.applyPopoverHeight(height)
        }
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.preferredContentSize]
        controller.view.setAccessibilityIdentifier("quota-panel")
        popover.contentViewController = controller
        let fitted = controller.sizeThatFits(in: NSSize(width: QuotaDetailView.panelWidth, height: maxHeight))
        popover.contentSize = NSSize(width: QuotaDetailView.panelWidth, height: max(160, fitted.height))
        self.popover = popover
        updateRings()

        if let button {
            presentPopover(popover, from: button)
        } else {
            // Recording/fake handles: layout content only — never counts as shown.
            controller.view.frame = NSRect(origin: .zero, size: popover.contentSize)
            controller.view.layoutSubtreeIfNeeded()
        }
    }

    private func applyPopoverHeight(_ height: CGFloat) {
        guard let popover, height > 1 else { return }
        let next = NSSize(width: QuotaDetailView.panelWidth, height: ceil(height))
        guard abs(popover.contentSize.height - next.height) > 1 else { return }
        DispatchQueue.main.async { [weak self, weak popover] in
            guard let self, let popover, self.popover === popover else { return }
            popover.contentSize = next
        }
    }

    private func presentPopover(_ popover: NSPopover, from button: NSButton) {
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { return }

        let buttonInWindow = button.convert(button.bounds, to: nil)
        let screenRect: CGRect
        if let statusWindow = button.window {
            screenRect = statusWindow.convertToScreen(buttonInWindow)
        } else if let screen = NSScreen.main {
            screenRect = CGRect(x: screen.visibleFrame.midX - 22, y: screen.visibleFrame.maxY - 24, width: 44, height: 22)
        } else {
            closePopover()
            return
        }
        let bridge = NSWindow(contentRect: screenRect, styleMask: .borderless, backing: .buffered, defer: false)
        bridge.isReleasedWhenClosed = false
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
        if !popover.isShown { closePopover() }
    }

    private func closePopover() {
        guard let closing = popover else { return }
        popover = nil
        closing.performClose(nil)
        releasePopoverResources(closing)
        updateRings()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPopover, closing === popover else { return }
        popover = nil
        releasePopoverResources(closing)
        updateRings()
    }

    /// Drop the SwiftUI tree so a closed panel keeps no TimelineView alive.
    private func releasePopoverResources(_ closing: NSPopover) {
        closing.delegate = nil
        closing.contentViewController = nil
        popoverBridgeWindow?.orderOut(nil)
        popoverBridgeWindow?.close()
        popoverBridgeWindow = nil
    }
}
