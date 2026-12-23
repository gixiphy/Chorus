import AppKit
import ChorusCore
import Foundation
import Observation
import SwiftUI

@MainActor
protocol StatusItemHandle: AnyObject {
    var title: String { get set }
    var buttonWindow: NSWindow? { get }
    var autosaveName: String? { get set }
    func setButtonAction(target: AnyObject?, action: Selector?)
    func performClick()
}

@MainActor
protocol StatusItemHosting: AnyObject {
    func make() -> StatusItemHandle
    func remove(_ handle: StatusItemHandle)
}

final class NSStatusItemHandle: StatusItemHandle {
    let item: NSStatusItem
    var title: String {
        get { item.button?.title ?? "" }
        set { item.button?.title = newValue }
    }
    var buttonWindow: NSWindow? { item.button?.window }
    var autosaveName: String? {
        get { item.autosaveName }
        set { item.autosaveName = newValue }
    }

    init(_ item: NSStatusItem) {
        self.item = item
    }

    func setButtonAction(target: AnyObject?, action: Selector?) {
        item.button?.target = target
        item.button?.action = action
        item.menu = nil
    }

    func performClick() {
        item.button?.performClick(nil)
    }
}

final class NSStatusBarHosting: StatusItemHosting {
    func make() -> StatusItemHandle {
        NSStatusItemHandle(NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength))
    }

    func remove(_ handle: StatusItemHandle) {
        guard let real = handle as? NSStatusItemHandle else { return }
        // Collapse length before removal so soft-hide (clear icon/text, keep
        // registered item) cannot pretend the prior item left the bar.
        real.item.length = 0
        NSStatusBar.system.removeStatusItem(real.item)
    }
}

/// Test-only handle that stores an NSMenu for assertions.
@MainActor
final class FakeMenuStatusHandle: StatusItemHandle {
    var title: String = ""
    var buttonWindow: NSWindow? { nil }
    var autosaveName: String?
    var menu: NSMenu?
    private var target: AnyObject?
    private var action: Selector?

    func setButtonAction(target: AnyObject?, action: Selector?) {
        self.target = target
        self.action = action
    }

    func performClick() {
        guard let target, let action else { return }
        _ = target.perform(action)
    }
}

@MainActor
final class SystemMonitorStatusItemController: NSObject, NSPopoverDelegate {
    static let autosaveName = "chorus.statusItem.monitor"

    private let hosting: StatusItemHosting
    private var handle: StatusItemHandle?
    private var preferences: SystemMonitorPreferences?
    private var store: SystemMonitorStore?
    private var observation: NSKeyValueObservation?
    private var appearanceObservation: NSKeyValueObservation?
    private var backingObservers: [NSObjectProtocol] = []
    private var popover: NSPopover?
    private var detailOpen = false
    /// Bridge window used when the status-item window is occluded and `show`
    /// relative to the button leaves `isShown == false` / no content window.
    private var popoverBridgeWindow: NSWindow?
    private var peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?
    private var onOpenSettings: () -> Void = {}
    private var isObserving = false
    /// Stable across refreshes so geometry reporters keep one token.
    private var statusItemReportToken = UUID()
    /// Reused across refreshes — never tear down / recreate on the 500 ms tick.
    private var hostedStatusView: NSHostingView<SystemMonitorStatusItemView>?
    private var lastDisplayedRender: SystemMonitorStatusRender?
    private var lastAppliedLength: CGFloat?
    private var lastBackingScale: CGFloat?
    private var currentAppearance: SystemMonitorStatusAppearance = .light
    /// Test seam: counts `refreshTitle` invocations after appearance KVO.
    private(set) var refreshTitleCountForTesting = 0

    /// Test seam: times an `NSHostingView` was created for the status-item button.
    private(set) var hostingViewCreateCountForTesting = 0
    /// Test seam: times `item.length` was assigned a new value.
    private(set) var itemLengthSetCountForTesting = 0

    /// Test seam: glyph cache-miss count from the renderer.
    var glyphRenderCountForTesting: Int {
        SystemMonitorStatusGlyphRenderer.renderCountForTesting
    }

    init(hosting: StatusItemHosting = NSStatusBarHosting()) {
        self.hosting = hosting
        super.init()
    }

    func attach(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])? = nil,
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.store = store
        self.preferences = preferences
        self.peerProvider = peerProvider
        self.onOpenSettings = onOpenSettings
        reevaluate()
        observePreferences()
        observeStoreSnapshot()
    }

    func preferencesChanged() {
        reevaluate()
    }

    private func observePreferences() {
        guard let preferences else { return }
        isObserving = true
        withObservationTracking {
            _ = preferences.enabled
            _ = preferences.statusItem
            _ = preferences.smcEnabled
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.reevaluate()
                self.observePreferences()
            }
        }
    }

    /// Bind the formal status-item columns to live samples. Without this, a missed
    /// refresh-loop start (e.g. false occlusion) leaves every column stuck on "—".
    private func observeStoreSnapshot() {
        guard let store else { return }
        withObservationTracking {
            _ = store.snapshot
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObserving else { return }
                self.refreshTitle()
                self.observeStoreSnapshot()
            }
        }
    }

    /// Test seam: toggle the detail popover as if the status item button was clicked.
    func performClickForTesting() {
        guard handle != nil else { return }
        togglePopover()
    }

    /// Test seam: snapshot currently bound into the open popover root (nil if closed).
    func popoverBoundSnapshotForTesting() -> SystemMonitorSnapshot? {
        if let hosting = popover?.contentViewController as? NSHostingController<SystemMonitorPopoverRoot> {
            return hosting.rootView.presentedSnapshot
        }
        if let hosting = popover?.contentViewController?.view as? NSHostingView<SystemMonitorPopoverRoot> {
            return hosting.rootView.presentedSnapshot
        }
        return nil
    }

    /// Test seam: formal popover content view (SystemMonitorPopoverRoot hosting).
    func popoverContentViewForTesting() -> NSView? {
        popover?.contentViewController?.view
    }

    /// Test seam: formal `NSPopover.contentSize` (not a re-hosted probe window).
    func popoverContentSizeForTesting() -> NSSize? {
        popover?.contentSize
    }

    /// Test seam: formal `NSPopover.isShown` after `popover.show` (not a side window).
    func popoverIsShownForTesting() -> Bool {
        popover?.isShown ?? false
    }

    /// Last occlusion flag reported through the formal button-window path.
    private(set) var lastReportedOccludedForTesting: Bool?

    private func reevaluate() {
        guard let preferences else { return }
        let shouldShow = preferences.enabled && preferences.statusItem.enabled
        if shouldShow {
            if handle == nil {
                let created = hosting.make()
                created.autosaveName = Self.autosaveName
                handle = created
                configureButton(created)
                observeOcclusion(created)
                observeAppearance(created)
                observeBacking(created)
            }
            refreshTitle()
            reportVisibility()
        } else {
            closePopover()
            clearHostedStatusView()
            if let handle {
                observation?.invalidate()
                observation = nil
                appearanceObservation?.invalidate()
                appearanceObservation = nil
                removeBackingObservers()
                hosting.remove(handle)
                self.handle = nil
            }
            store?.statusItemVisibilityChanged(visible: false, occluded: false)
            store?.statusItemDetailChanged(open: false)
        }
    }

    private func clearHostedStatusView() {
        // Drop the reuse pointer only. Leave the view in the button hierarchy
        // until `hosting.remove` tears down the status item — NetPair effect
        // tests still read NSTextFields off that button after runCase returns.
        hostedStatusView = nil
        lastDisplayedRender = nil
        lastAppliedLength = nil
    }

    private func configureButton(_ handle: StatusItemHandle) {
        handle.setButtonAction(target: self, action: #selector(togglePopover))
    }

    @objc private func togglePopover() {
        if detailOpen {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let preferences, let store, let handle else { return }
        let button = (handle as? NSStatusItemHandle)?.item.button
        let screenHeight = button?.window?.screen?.visibleFrame.height
            ?? NSScreen.main?.visibleFrame.height
            ?? 900
        // Footer (~36) + vertical padding + 48pt margin from screen edge.
        let maxScrollHeight = max(200, screenHeight - 36 - 48)
        let root = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: peerProvider,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            maxScrollHeight: maxScrollHeight,
            onIdealHeightChange: { [weak self] height in
                self?.applyPopoverHeight(height)
            }
        )
        let controller = NSHostingController(rootView: root)
        // Keep preferredContentSize so the hosting controller reports an ideal size;
        // also sync NSPopover.contentSize from measured content (expand/collapse).
        controller.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = controller
        // HostingController can collapse preferredContentSize to ~1pt before layout;
        // reseeding after attach keeps show() from no-oping (see 4fb23ae).
        _ = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let seededHeight = max(160, controller.preferredContentSize.height)
        popover.contentSize = NSSize(
            width: SystemMonitorPanelDesign.panelWidth,
            height: seededHeight
        )
        self.popover = popover
        detailOpen = true
        store.statusItemDetailChanged(open: true)

        if let button {
            if let real = handle as? NSStatusItemHandle {
                real.item.isVisible = true
            }
            presentPopover(popover, from: button)
        }
    }

    /// Prefer the formal status-item button anchor. When that window is occluded
    /// (common under XCTest / crowded menu bars), AppKit leaves `isShown` false
    /// and never creates a content window — fall back to a clear bridge window at
    /// the same screen location so the panel can still present.
    private func presentPopover(_ popover: NSPopover, from button: NSButton) {
        popoverBridgeWindow?.orderOut(nil)
        popoverBridgeWindow = nil
        if popover.contentSize.height <= 1 {
            popover.contentSize = NSSize(
                width: SystemMonitorPanelDesign.panelWidth,
                height: 160
            )
        }
        button.window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { return }

        // Prefer clearing occlusion from our own probe windows before bridging.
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

    private func applyPopoverHeight(_ height: CGFloat) {
        guard let popover, height > 1 else { return }
        let clamped = max(80, height)
        let next = NSSize(width: SystemMonitorPanelDesign.panelWidth, height: clamped)
        // Ignore sub-point jitter so expand/collapse does not thrash layout / AX.
        guard abs(popover.contentSize.height - next.height) > 2 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let popover = self.popover else { return }
            guard abs(popover.contentSize.height - next.height) > 2 else { return }
            popover.contentSize = next
        }
    }

    private func closePopover() {
        guard popover != nil || detailOpen else { return }
        let closing = popover
        popover = nil
        detailOpen = false
        store?.statusItemDetailChanged(open: false)
        closing?.performClose(nil)
        releasePopoverRenderingResources(closing)
    }

    func popoverDidShow(_ notification: Notification) {
        detailOpen = true
        store?.statusItemDetailChanged(open: true)
    }

    func popoverDidClose(_ notification: Notification) {
        let closing = (notification.object as? NSPopover) ?? popover
        detailOpen = false
        store?.statusItemDetailChanged(open: false)
        if popover == nil || popover === closing {
            popover = nil
        }
        releasePopoverRenderingResources(closing)
    }

    /// Drop the SwiftUI hosting tree and bridge window so panel graphics resources
    /// are not retained after the transient popover hides (idle-budget batch 3).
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

    @objc private func openSettings() {
        closePopover()
        // Formal AppState deep link — must select 系統狀態; bare showSettingsWindow is not enough.
        onOpenSettings()
    }

    /// Test seam: invoke the same settings action as the panel footer button.
    func openSettingsForTesting() {
        openSettings()
    }

    private func observeOcclusion(_ handle: StatusItemHandle) {
        observation?.invalidate()
        guard let window = handle.buttonWindow else {
            reportVisibility()
            return
        }
        observation = window.observe(\.occlusionState, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.reportVisibility()
            }
        }
    }

    private func observeAppearance(_ handle: StatusItemHandle) {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        guard let button = (handle as? NSStatusItemHandle)?.item.button else { return }
        currentAppearance = Self.normalizedAppearance(button.effectiveAppearance)
        appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] button, _ in
            Task { @MainActor in
                guard let self else { return }
                let next = Self.normalizedAppearance(button.effectiveAppearance)
                guard next != self.currentAppearance else { return }
                self.currentAppearance = next
                self.refreshTitle()
            }
        }
    }

    /// Re-rasterise when the item window moves to a display of another scale.
    /// Replaces polling the backing scale on a timer; snapshot, preference and
    /// appearance changes already arrive through their own observations.
    private func observeBacking(_ handle: StatusItemHandle) {
        removeBackingObservers()
        guard let window = handle.buttonWindow else { return }
        for name in [
            NSWindow.didChangeBackingPropertiesNotification,
            NSWindow.didChangeScreenNotification,
        ] {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshTitle()
                }
            }
            backingObservers.append(observer)
        }
    }

    private func removeBackingObservers() {
        for observer in backingObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        backingObservers = []
    }

    static func normalizedAppearance(_ appearance: NSAppearance) -> SystemMonitorStatusAppearance {
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return .dark
        }
        return .light
    }

    private func reportVisibility() {
        guard handle != nil else {
            store?.statusItemVisibilityChanged(visible: false, occluded: false)
            return
        }
        let occluded: Bool
        if let window = handle?.buttonWindow {
            occluded = !window.occlusionState.contains(.visible)
        } else {
            occluded = false
        }
        // Occlusion only slows sampling cadence in the store — keep refreshing the
        // formal stacked columns so a false "occluded" cannot freeze "—" forever.
        lastReportedOccludedForTesting = occluded
        store?.statusItemVisibilityChanged(visible: true, occluded: occluded)
    }

    private func refreshTitle() {
        guard let preferences, let handle else { return }
        refreshTitleCountForTesting += 1
        let smcCelsius: Double? = {
            guard preferences.smcEnabled else { return nil }
            return store?.snapshot?.smc?.temperatures.first?.celsius
        }()
        let render = SystemMonitorStatusItemFormatting.statusRender(
            snapshot: store?.snapshot,
            configuration: preferences.statusItem,
            smcCelsius: smcCelsius,
            appearance: currentAppearance,
            levels: store?.statusLevels
        )
        if let real = handle as? NSStatusItemHandle, let button = real.item.button {
            // Unchanged content on the same display scale: do not touch the
            // button at all (not even clearing the title — every write can
            // schedule an AppKit replicant update). Release keeps a bitmap
            // (no hosting view); Debug keeps the reused hosting view. A status
            // window that moved to a display of another scale must
            // re-rasterise its glyphs and re-snap its frame.
            let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            if render == lastDisplayedRender, scale == lastBackingScale {
                #if DEBUG
                if hostedStatusView != nil { return }
                #else
                if button.image != nil { return }
                #endif
            }
            if handle.title != "" {
                handle.title = ""
            }
            lastBackingScale = scale
            let buttonHeight = max(
                button.bounds.height > 0 ? button.bounds.height : NSStatusBar.system.thickness,
                NSStatusBar.system.thickness
            )
            let barHeight = SystemMonitorStatusItemPlacement.contentHeight(buttonHeight: buttonHeight)
            let root = SystemMonitorStatusItemView(
                columns: render.columns,
                layout: render.layout,
                ring: render.ring,
                appearance: render.appearance,
                barHeight: barHeight,
                backingScale: scale <= 1.5 ? 1 : 2,
                reportToken: statusItemReportToken
            )
            #if DEBUG
            let hosting: NSHostingView<SystemMonitorStatusItemView>
            if let existing = hostedStatusView, existing.superview === button {
                existing.rootView = root
                hosting = existing
            } else {
                hostedStatusView?.removeFromSuperview()
                let created = NSHostingView(rootView: root)
                hostingViewCreateCountForTesting += 1
                button.addSubview(created)
                hostedStatusView = created
                hosting = created
            }
            let placement = SystemMonitorStatusItemPlacement(
                fitting: hosting.fittingSize,
                buttonHeight: button.bounds.height > 0 ? button.bounds.height : buttonHeight,
                backingScale: scale
            )
            let nextFrame = placement.hostingFrame
            if hosting.frame != nextFrame {
                hosting.frame = nextFrame
            }
            let nextLength = placement.itemLength
            if lastAppliedLength != nextLength {
                real.item.length = nextLength
                lastAppliedLength = nextLength
                itemLengthSetCountForTesting += 1
            }
            lastDisplayedRender = render
            #else
            // Draw off the status button. Leaving the hosting view in the button
            // makes `_updateReplicants` lay out SwiftUI on every snapshot and
            // schedule another one.
            button.subviews
                .filter { $0 is NSHostingView<SystemMonitorStatusItemView> }
                .forEach { $0.removeFromSuperview() }
            hostedStatusView = nil
            guard let image = StatusItemRasterizer.image(
                of: root,
                scale: scale,
                appearance: button.effectiveAppearance
            ) else {
                return
            }
            button.image = image
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.setAccessibilityLabel(SystemMonitorStatusItemFormatting.statusTitle(
                snapshot: store?.snapshot,
                configuration: preferences.statusItem,
                smcCelsius: smcCelsius
            ))
            let nextLength = max(image.size.width.rounded(.up) + 8, NSStatusItem.variableLength)
            if lastAppliedLength != nextLength {
                real.item.length = nextLength
                lastAppliedLength = nextLength
                itemLengthSetCountForTesting += 1
            }
            lastDisplayedRender = render
            #endif
        } else {
            // Fake / title-only handle: identical render needs no rewrite.
            if render == lastDisplayedRender { return }
            handle.title = SystemMonitorStatusItemFormatting.statusTitle(
                snapshot: store?.snapshot,
                configuration: preferences.statusItem,
                smcCelsius: smcCelsius
            )
            lastDisplayedRender = render
        }
    }

    /// Title string last shown on the status item (test seam).
    /// Prefers text from the formal `NSHostingView` stacked on the real button so
    /// removing `button.addSubview(hosting)` fails effect tests that read this.
    func displayedTitleForTesting() -> String {
        if let button = (handle as? NSStatusItemHandle)?.item.button {
            let hosted = button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> }
            if hosted {
                return SystemMonitorStatusItemFormatting.statusTitle(
                    snapshot: store?.snapshot,
                    configuration: preferences?.statusItem
                        ?? SystemMonitorStatusItemConfiguration.legacyDefault,
                    smcCelsius: preferences?.smcEnabled == true
                        ? store?.snapshot?.smc?.temperatures.first?.celsius
                        : nil
                )
            }
        }
        return handle?.title ?? ""
    }

    /// Test seam: last applied render key.
    func statusRenderForTesting() -> SystemMonitorStatusRender? {
        lastDisplayedRender
    }

    /// Real menu-bar button hosting the stacked columns (nil for fake test handles).
    func statusItemButtonForTesting() -> NSButton? {
        (handle as? NSStatusItemHandle)?.item.button
    }

    /// Formal status-item handle (NSStatusItemHandle under real hosting).
    func statusItemHandleForTesting() -> StatusItemHandle? { handle }

    /// Test seam: stacked columns currently shown.
    func stackColumnsForTesting() -> [SystemMonitorStatusColumn] {
        guard let preferences else { return [] }
        let smcCelsius: Double? = preferences.smcEnabled
            ? store?.snapshot?.smc?.temperatures.first?.celsius
            : nil
        return SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: store?.snapshot,
            configuration: preferences.statusItem,
            smcCelsius: smcCelsius,
            levels: store?.statusLevels
        )
    }
}

/// Popover root that re-reads the observable store (and peers) on each view update.
struct SystemMonitorPopoverRoot: View {
    var store: SystemMonitorStore
    var preferences: SystemMonitorPreferences
    var peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?
    var onOpenSettings: () -> Void
    var maxScrollHeight: CGFloat = 420
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    var presentedSnapshot: SystemMonitorSnapshot? { store.snapshot }

    /// Same detail view `body` hosts — effect tests must read these inputs, not a parallel helper.
    var detailView: SystemMonitorDetailView {
        SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: preferences.configuration.enabledMetrics,
            panelModuleOrder: preferences.configuration.panelModuleOrder,
            snapshot: store.snapshot,
            statusLevels: store.statusLevels,
            history: store.history,
            panelExpanded: Binding(
                get: { preferences.panelExpanded },
                set: {
                    preferences.panelExpanded = $0
                    // Expand/collapse drives cadence `.cpuCores` demand.
                    store.preferencesChanged()
                }
            ),
            panelSystemExpanded: Binding(
                get: { preferences.panelSystemExpanded },
                set: { preferences.panelSystemExpanded = $0 }
            ),
            processSortMode: Binding(
                get: { preferences.processSortMode },
                set: { preferences.processSortMode = $0 }
            ),
            updateIntervalSeconds: Int(SystemMonitorCadence.detailFastPeriod),
            smcEnabled: preferences.smcEnabled,
            smcUnavailable: store.smcUnavailable,
            smcUnavailableReason: store.snapshot?.smcUnavailable,
            fanTakeoverStatus: preferences.fanTakeoverStatusLine ?? FanTakeoverStatusText.panelLine(
                enabled: preferences.fanTakeoverEnabled,
                capability: preferences.fanTakeoverCapability
            ),
            fanTakeoverShowsHandBack: preferences.fanTakeoverShowsHandBack,
            onFanTakeoverHandBack: preferences.fanTakeoverHandBackAction,
            showPeerSummaries: preferences.showPeerSummaries,
            peers: peerProvider?() ?? [],
            onToggleExpanded: nil,
            onOpenSettings: onOpenSettings,
            showsFooter: true,
            maxScrollHeight: maxScrollHeight,
            onIdealHeightChange: onIdealHeightChange
        )
    }

    var body: some View {
        detailView
            .padding(.vertical, 4)
            .chorusPanelSurface()
    }
}

/// Where the formal status-item hosting view sits on the status-item button.
///
/// Every edge lands on the pixel grid of the button's own display *and* of
/// the replicant macOS shows on other displays (the main display's 2x pixels
/// downsampled, centred on that display's menu bar):
/// - content height is an even number of points, so centring it on any
///   even-height menu bar (replicants) leaves a whole-point top;
/// - the vertical offset on the button itself is snapped to the button's
///   backing pixels (a 33pt notch bar keeps its exact .5pt centre at 2x,
///   a 1x bar rounds it);
/// - width and item length are whole points, so the hosted columns and every
///   status item to the left of this one stay on whole points.
struct SystemMonitorStatusItemPlacement: Equatable {
    var hostingFrame: CGRect
    var itemLength: CGFloat

    /// Height the SwiftUI root lays out in (`barHeight`): the largest even
    /// whole-point height that fits the button.
    static func contentHeight(buttonHeight: CGFloat) -> CGFloat {
        max(2, (buttonHeight / 2).rounded(.down) * 2)
    }

    init(fitting: CGSize, buttonHeight: CGFloat, backingScale: CGFloat = 2) {
        let scale = max(1, backingScale.rounded())
        let width = fitting.width.rounded(.up)
        let height = min(fitting.height.rounded(.up), Self.contentHeight(buttonHeight: buttonHeight))
        let centred = buttonHeight > 0 ? (buttonHeight - height) / 2 : 0
        let originY = (centred * scale).rounded() / scale
        hostingFrame = CGRect(x: 0, y: originY, width: width, height: height)
        itemLength = max(width + 8, NSStatusItem.variableLength)
    }
}
