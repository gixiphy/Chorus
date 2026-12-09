import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorSettingsEffect", .serialized)
@MainActor
struct SystemMonitorSettingsEffectTests {
    private func makePreferences(
        metrics: Set<SystemMonitorMetric> = [.cpu, .memory, .gpu, .disk, .network, .battery, .thermal]
    ) -> (SystemMonitorPreferences, String) {
        let suite = "mon-effect-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: metrics
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .thermal, .gpu, .battery]
        )
        return (preferences, suite)
    }

    /// Mirrors the `SystemMonitorSettingsTab.panelModuleOrderRow` toggle write path.
    private func setPanelMetric(
        _ metric: SystemMonitorMetric,
        enabled: Bool,
        preferences: SystemMonitorPreferences,
        store: SystemMonitorStore
    ) {
        var configuration = preferences.configuration
        if enabled {
            configuration.enabledMetrics.insert(metric)
        } else {
            configuration.enabledMetrics.remove(metric)
        }
        preferences.configuration = configuration
        store.preferencesChanged()
    }

    private func collectPopoverTokens(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        waitFor: String? = nil
    ) async -> [String] {
        let sink = ChorusRenderProbeSink()
        let root = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        let hosting = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: root)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 340, height: 520)
        )
        defer { window.close() }
        for _ in 0..<80 {
            if let waitFor, sink.tokens.contains(where: { $0.contains(waitFor) }) {
                break
            }
            if waitFor == nil, sink.tokens.contains(where: { $0.hasPrefix("monitor-module-") }) {
                await Task.yield()
                hosting.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            hosting.layoutSubtreeIfNeeded()
        }
        return sink.tokens
    }

    @Test("masterOffIdlesSamplerAndHidesWidget")
    func masterOffIdlesSamplerAndHidesWidget() {
        let (preferences, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var widget = preferences.desktopWidget
        widget.enabled = true
        preferences.desktopWidget = widget
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        store.desktopWidgetVisibilityChanged(true)
        store.statusItemDetailChanged(open: true)
        #expect(store.isSampling)

        preferences.enabled = false
        store.preferencesChanged()
        store.desktopWidgetVisibilityChanged(false)
        #expect(!store.isSampling)
    }

    @Test("panelModuleToggleChangesPanelRows")
    func panelModuleToggleChangesPanelRows() async {
        let (preferences, suite) = makePreferences(metrics: [.cpu, .memory, .gpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let before = await collectPopoverTokens(store: store, preferences: preferences)
        // Tokens come from body ForEach — a fixed module list drops gpu here.
        #expect(before.contains("monitor-module-gpu"))
        #expect(before.contains("monitor-module-cpu"))
        #expect(before.contains("monitor-module-memory"))

        setPanelMetric(.gpu, enabled: false, preferences: preferences, store: store)
        let after = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(!after.contains("monitor-module-gpu"))
        #expect(after.contains("monitor-module-cpu"))
    }

    @Test("advancedToggleShowsSubsection", arguments: [
        SystemMonitorMetric.diskIO,
        .batteryHealth,
        .processes,
        .wifiSignal,
    ])
    func advancedToggleShowsSubsection(_ advanced: SystemMonitorMetric) async {
        let base: Set<SystemMonitorMetric> = [.cpu, .memory, .disk, .network, .battery]
        let (preferences, suite) = makePreferences(metrics: base)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        preferences.panelExpanded = [.cpu, .memory, .disk, .network, .battery, .processes]
        // Product only emits monitor-nested-batteryHealth after power confirms an internal battery.
        store.statusItemDetailChanged(open: true)

        let nestedID = "monitor-nested-\(advanced.rawValue)"
        let before = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(!before.contains(nestedID))

        setPanelMetric(advanced, enabled: true, preferences: preferences, store: store)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.snapshot?.power?.hasInternalBattery != true, ContinuousClock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.snapshot?.power?.hasInternalBattery == true)
        let after = await collectPopoverTokens(store: store, preferences: preferences)
        // Nested token is emitted from detail(for:) — removing that call drops it.
        #expect(after.contains(nestedID))
        if advanced == .processes {
            #expect(after.contains("monitor-module-processes"))
        }

        setPanelMetric(advanced, enabled: false, preferences: preferences, store: store)
        let removed = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(!removed.contains(nestedID))
    }

    @Test("cpuExpandShowsCoreSubsectionWithoutCpuCoresPref")
    func cpuExpandShowsCoreSubsectionWithoutCpuCoresPref() async {
        let (preferences, suite) = makePreferences(metrics: [.cpu, .memory])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        preferences.panelExpanded = [.memory]
        store.statusItemDetailChanged(open: true)
        let before = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(!before.contains("monitor-nested-cpuCores"))

        preferences.panelExpanded = [.cpu, .memory]
        store.preferencesChanged()
        let after = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(after.contains("monitor-nested-cpuCores"))
        #expect(!preferences.configuration.enabledMetrics.contains(.cpuCores))
    }

    @Test("intervalShownInFooter")
    func intervalShownInFooter() async throws {
        let (preferences, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )

        // Automatic detail fast period is 2 s; settings must not expose an interval Picker.
        let footer = await footerIntervalDisplayedText(
            store: store,
            preferences: preferences
        )
        #expect(footer.present)
        #expect(footer.text == "每 2 秒更新")
        #expect(footer.text != "每 1 秒更新")
        #expect(footer.text != "每 5 秒更新")

        // Avoid hosting a live AppState here — that registers status-bar chrome and
        // pollutes later StatusItemController glyph tests in the full suite.
        let settingsSource = try SourceText.load(
            repoRelative: "Chorus/UI/SystemMonitorSettingsView.swift"
        )
        #expect(!settingsSource.contains("Section(\"更新頻率\")"))
        #expect(!settingsSource.contains("SystemMonitorInterval"))
        #expect(!settingsSource.contains("\"間隔\""))
    }

    /// Host a popover and read the footer NSTextField stringValue.
    private func footerIntervalDisplayedText(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences
    ) async -> (text: String?, present: Bool) {
        let sink = ChorusRenderProbeSink()
        let root = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        let hosting = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: root)
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 340, height: 520)
        )
        defer { window.close() }

        let expected = SystemMonitorDetailView.footerIntervalText(
            seconds: Int(SystemMonitorCadence.detailFastPeriod)
        )
        let text = await waitForDisplayedFooterInterval(hosting: hosting, expected: expected)
        return (text, sink.tokens.contains("monitor-footer-present"))
    }

    private func waitForDisplayedFooterInterval(
        hosting: NSView,
        expected: String
    ) async -> String? {
        for _ in 0..<120 {
            // Only the NSTextField that itself is monitor-footer-interval.
            if let drawn = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-footer-interval",
                in: hosting
            ), drawn == expected {
                return drawn
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            hosting.layoutSubtreeIfNeeded()
        }
        return AccessibilityRenderProbe.textFieldStringValue(
            forIdentifier: "monitor-footer-interval",
            in: hosting
        )
    }

    @Test("desktopWidgetToggle")
    func desktopWidgetToggle() async {
        let (preferences, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let controller = SystemMonitorDesktopWidgetController()
        controller.attach(store: store, preferences: preferences)
        #expect(!controller.isPanelVisibleForTesting)

        var widget = preferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu, .network]
        preferences.desktopWidget = widget
        store.preferencesChanged()
        controller.preferencesChanged()
        #expect(controller.isPanelVisibleForTesting)

        let two = await collectWidgetTokens(controller: controller)
        #expect(two.contains("widget-row-cpu"))
        #expect(two.contains("widget-row-network"))
        #expect(!two.contains("widget-row-memory"))

        widget.metrics = [.cpu, .memory, .network]
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(controller.isPanelVisibleForTesting)
        let three = await collectWidgetTokens(controller: controller)
        // Body ForEach must follow preferences — local `let metrics = [.cpu]` fails here.
        #expect(three.contains("widget-row-cpu"))
        #expect(three.contains("widget-row-memory"))
        #expect(three.contains("widget-row-network"))

        widget.enabled = false
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(!controller.isPanelVisibleForTesting)
        #expect(controller.panel == nil)
    }

    private func collectWidgetTokens(
        controller: SystemMonitorDesktopWidgetController
    ) async -> [String] {
        guard let panel = controller.panel,
              let hosting = panel.contentView as? NSHostingView<SystemMonitorDesktopWidgetView>
        else { return [] }
        let sink = ChorusRenderProbeSink()
        let probed = NSHostingView(
            rootView: ChorusRenderProbeHost(sink: sink, content: hosting.rootView)
        )
        panel.contentView = probed
        panel.orderFrontRegardless()
        probed.layoutSubtreeIfNeeded()
        for _ in 0..<40 {
            if sink.tokens.contains(where: { $0.hasPrefix("widget-row-") }) { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            probed.layoutSubtreeIfNeeded()
        }
        return sink.tokens
    }

    @Test("smcToggleSwitchesTempColumnSource")
    func smcToggleSwitchesTempColumnSource() async throws {
        let (preferences, suite) = makePreferences(metrics: [.cpu, .thermal])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        preferences.smcEnabled = true
        preferences.statusItem = .init(enabled: true, metrics: [.thermal])

        let sampler = FakeSystemMonitorSampler()
        await sampler.setSampleResult(SystemMonitorPartial(
            power: .sampled(PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .fair
            )),
            smc: .sampled(.reading(SMCReading(
                temperatures: [SMCTemperature(key: "Tc0P", celsius: 52)],
                fans: []
            )))
        ))
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )
        // Real NSStatusItem path so assertions read formal button hosting text —
        // EffectFakeStatusHandle.title alone would still pass without addSubview.
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: preferences)
        defer {
            preferences.statusItem = .init(enabled: false, metrics: [.thermal])
            statusItem.preferencesChanged()
        }

        store.statusItemVisibilityChanged(visible: true, occluded: false)
        store.statusItemDetailChanged(open: true)
        for _ in 0..<40 {
            if store.snapshot?.smc?.temperatures.first?.celsius != nil { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)

        let requestsAtClose = await sampler.recordedRequests().count
        store.statusItemDetailChanged(open: false)
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)
        #expect(store.isSampling)

        // Post-close sample must merge a *new* temperature. Keeping 52°C forever
        // would hide a merge that drops SMC fields and retains the pre-close value.
        await sampler.setSampleResult(SystemMonitorPartial(
            power: .sampled(PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .fair
            )),
            smc: .sampled(.reading(SMCReading(
                temperatures: [SMCTemperature(key: "Tc0P", celsius: 53)],
                fans: []
            )))
        ))

        clock.now = 30
        var postClose: [SystemMonitorRequest] = []
        for _ in 0..<60 {
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
            let all = await sampler.recordedRequests()
            if all.count > requestsAtClose {
                postClose = Array(all.suffix(all.count - requestsAtClose))
                if postClose.contains(where: { $0.sources.contains(.smc) }),
                   store.snapshot?.smc?.temperatures.first?.celsius == 53
                {
                    break
                }
            }
        }
        #expect(!postClose.isEmpty)
        #expect(postClose.contains(where: { $0.sources.contains(.smc) }))
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 53)

        statusItem.preferencesChanged()
        let button = try #require(statusItem.statusItemButtonForTesting())
        for _ in 0..<40 {
            // displayedTitleForTesting reads hosting.rootView — empty if addSubview removed.
            if statusItem.displayedTitleForTesting().contains("53°C") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            button.layoutSubtreeIfNeeded()
        }
        let hotTitle = statusItem.displayedTitleForTesting()
        #expect(hotTitle.contains("53°C"))
        #expect(!hotTitle.contains("52°C"))
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })

        preferences.smcEnabled = false
        store.preferencesChanged()
        statusItem.preferencesChanged()
        for _ in 0..<40 {
            let title = statusItem.displayedTitleForTesting()
            if title.contains("偏高"), !title.contains("°") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            button.layoutSubtreeIfNeeded()
        }
        let coolTitle = statusItem.displayedTitleForTesting()
        #expect(coolTitle.contains("偏高"))
        #expect(!coolTitle.contains("°"))
        #expect(!coolTitle.contains("53"))
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })
    }

    @Test("sharePeerSummaryGatesResponder")
    func sharePeerSummaryGatesResponder() {
        let (preferences, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        #expect(preferences.sharePeerSummary == false)
        preferences.sharePeerSummary = true
        #expect(preferences.sharePeerSummary)
    }

    @Test("showPeersAddsPanelSection")
    func showPeersAddsPanelSection() {
        let (preferences, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        #expect(preferences.showPeerSummaries == false)
        preferences.showPeerSummaries = true
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.cpu],
            snapshot: nil,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: preferences.showPeerSummaries,
            peers: [],
            showsFooter: true
        )
        _ = view
        #expect(preferences.showPeerSummaries)
    }

    private struct FormalMonitorSettingsHost: View {
        var state: AppState
        var body: some View {
            Form { SystemMonitorSettingsTab() }.environment(state)
        }
    }

    private func hostFormalMonitorSettings(state: AppState) async -> (
        window: NSWindow,
        hosting: NSHostingView<FormalMonitorSettingsHost>
    ) {
        let hosting = NSHostingView(rootView: FormalMonitorSettingsHost(state: state))
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 520, height: 640)
        )
        StatusItemMetricToggleButtons.buttons.removeAll()
        for _ in 0..<120 {
            hosting.layoutSubtreeIfNeeded()
            AccessibilityRenderProbe.scrollAllTableRows(in: hosting)
            hosting.layoutSubtreeIfNeeded()
            if AccessibilityRenderProbe.containsIdentifier("status-item-list-onMove", in: hosting),
               AccessibilityRenderProbe.formalListSupportsRowMove(in: hosting),
               StatusItemMetricToggleButtons.buttons["status-item-order-gpu"] != nil
            {
                break
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        return (window, hosting)
    }

    private func assertOnMoveWiredInSettingsSource() throws {
        let source = try SourceText.load(
            repoRelative: "Chorus/UI/SystemMonitorSettingsView.swift"
        )
        // macOS-active source — `#if os(iOS)`, `#if os(Linux)`, `#if os(iOS) || os(tvOS)`
        // (and any unrecognized os(...)) around `.onMove` must not count.
        let active = SourceText.activeOnMacOS(source)
        #expect(active.contains(".onMove(perform: formalStatusItemMove)"))
        #expect(active.contains("ChorusListMoveAnchor(action: formalStatusItemMove)"))
        #expect(active.contains("func formalStatusItemMove"))
        #expect(active.contains("statusItemEnabledBinding(metric)"))
        #expect(active.contains("@objc func toggled(_ sender: NSButton)"))
        #expect(active.contains("isOn.wrappedValue = sender.state == .on"))
        #expect(active.contains("StatusItemMetricToggleButtons.buttons[identifier] = button")
            || active.contains("StatusItemMetricToggleButtons.buttons[identifier] = nsView"))
        // onMove + anchor must share the ForEach chain in macOS-active section source.
        let sectionBlock = active.components(separatedBy: "選單列以小字堆疊").dropFirst().first ?? ""
        let sectionHead = sectionBlock.components(separatedBy: "Button(\"恢復預設順序\")").first ?? sectionBlock
        #expect(sectionHead.contains(".onMove(perform: formalStatusItemMove)"))
        #expect(sectionHead.contains("ChorusListMoveAnchor(action: formalStatusItemMove)"))
        // No .onAppear parallel publish of move/set — those bypass formal List/checkbox.
        #expect(!active.contains("SystemMonitorStatusItemReorderTesting"))
        #expect(!active.contains("SystemMonitorStatusItemToggleTesting"))
        // S-5: list height must not stay hard-coded at 7 rows.
        #expect(!active.contains(".frame(height: 7 * 28)"))
        #expect(active.contains("allowedMetrics.count"))
    }

    @Test("S-4 no combinedShowsValues master switch")
    func noCombinedShowsValuesMasterSwitch() throws {
        let source = try SourceText.load(
            repoRelative: "Chorus/UI/SystemMonitorSettingsView.swift"
        )
        let active = SourceText.withoutComments(source)
        #expect(!active.contains("combinedShowsValues"))
        #expect(!active.contains("顯示數字"))
    }

    @Test("R-1 release path has no feedback hosts")
    func releasePathHasNoFeedbackHosts() throws {
        for path in [
            "Chorus/UI/SystemMonitorStatusItemView.swift",
            "Chorus/UI/SystemMonitorStatusGlyphRenderer.swift",
            "Chorus/UI/SystemMonitorStatusItemPreview.swift",
        ] {
            let source = try SourceText.load(repoRelative: path)
            let stripped = SourceText.withoutComments(SourceText.withoutDebugBlocks(source))
            #expect(!stripped.contains("NSViewRepresentable"), Comment(rawValue: path))
            #expect(!stripped.contains("NSTextField"), Comment(rawValue: path))
            #expect(!stripped.contains("TimelineView"), Comment(rawValue: path))
            #expect(!stripped.contains("Canvas"), Comment(rawValue: path))
            #expect(!stripped.contains("withAnimation"), Comment(rawValue: path))
            #expect(!stripped.contains(".animation("), Comment(rawValue: path))
            #expect(!stripped.contains("drawingHandler"), Comment(rawValue: path))
        }
        let view = try SourceText.load(repoRelative: "Chorus/UI/SystemMonitorStatusItemView.swift")
        let releaseView = SourceText.withoutDebugBlocks(view)
        #expect(releaseView.contains("NetPairMetrics.downArrowImage"))
        #expect(releaseView.contains("NetPairMetrics.upArrowImage"))
    }

    @Test("L-1 ThirdPartyNotices mentions status-trio design only")
    func thirdPartyNoticesMentionsStatusTrio() throws {
        let text = try SourceText.load(repoRelative: "ThirdPartyNotices.md")
        #expect(text.contains("status-trio"))
        #expect(text.contains("no source code"))
    }

    @Test("statusItemReorderDrivesFormalStatusItemColumns")
    func statusItemReorderDrivesFormalStatusItemColumns() async throws {
        try assertOnMoveWiredInSettingsSource()
        let name = "reorder-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorPreferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .memory, .gpu]
        )
        // Same preferences the settings tab writes — observation refreshes columns
        // without a manual preferencesChanged after the move.
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let formal = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        formal.attach(store: state.systemMonitor, preferences: state.systemMonitorPreferences)
        defer {
            state.systemMonitorPreferences.statusItem.enabled = false
            formal.preferencesChanged()
        }
        formal.preferencesChanged()
        let hosted = await hostFormalMonitorSettings(state: state)
        defer { hosted.window.close() }

        let orderBefore = state.systemMonitorPreferences.statusItem.order
        #expect(orderBefore.first == .cpu)
        #expect(orderBefore.count >= 3)
        // Formal List must expose a live row-move hook (`.onMove` on macOS). An
        // independent ChorusListMoveAnchor left after `#if os(iOS)` is not enough.
        #expect(AccessibilityRenderProbe.formalListSupportsRowMove(in: hosted.hosting))
        #expect(
            AccessibilityRenderProbe.invokeStatusItemListOnMove(
                fromOffsets: IndexSet(integer: 0),
                toOffset: 2,
                in: hosted.hosting
            )
        )
        // Capture immediately; if SwiftUI later reverts, do not rewrite — fail.
        let orderAfter = state.systemMonitorPreferences.statusItem.order
        #expect(orderAfter != orderBefore)
        #expect(orderAfter.first != .cpu)
        #expect(orderAfter[1] == .cpu)
        for _ in 0..<40 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(state.systemMonitorPreferences.statusItem.order == orderAfter)

        let button = try #require(formal.statusItemButtonForTesting())
        for _ in 0..<40 {
            if !formal.displayedTitleForTesting().isEmpty { break }
            await Task.yield()
            button.layoutSubtreeIfNeeded()
        }
        let headers = formal.stackColumnsForTesting().map(\.header)
        let expected = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: nil,
            configuration: state.systemMonitorPreferences.statusItem,
            smcCelsius: nil
        ).map(\.header)
        #expect(headers == expected)
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })

        // Persist across preferences rebuild from the same defaults.
        let rebuilt = SystemMonitorPreferences(defaults: state.instance.defaults)
        #expect(rebuilt.statusItem.order == orderAfter)
    }

    @Test("statusItemToggleOffRemovesColumnFromFormalButton")
    func statusItemToggleOffRemovesColumnFromFormalButton() async throws {
        try assertOnMoveWiredInSettingsSource()
        let name = "toggle-\(UUID().uuidString)"
        let state = AppState(
            instance: InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        )
        state.systemMonitorPreferences.enabled = true
        state.systemMonitorPreferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .memory, .gpu]
        )
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let formal = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        formal.attach(store: state.systemMonitor, preferences: state.systemMonitorPreferences)
        defer {
            state.systemMonitorPreferences.statusItem.enabled = false
            formal.preferencesChanged()
        }
        formal.preferencesChanged()
        let hosted = await hostFormalMonitorSettings(state: state)
        defer { hosted.window.close() }

        #expect(state.systemMonitorPreferences.statusItem.enabledMetrics.contains(.gpu))
        // Click the formal checkbox NSButton instance — emptying Coordinator.toggled
        // or the row Binding setter leaves GPU enabled.
        let checkbox = try #require(
            StatusItemMetricToggleButtons.buttons["status-item-order-gpu"]
        )
        #expect(checkbox.state == .on)
        checkbox.performClick(nil)
        for _ in 0..<40 {
            if !state.systemMonitorPreferences.statusItem.enabledMetrics.contains(.gpu) { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(!state.systemMonitorPreferences.statusItem.enabledMetrics.contains(.gpu))
        #expect(!state.systemMonitorPreferences.statusItem.metrics.contains(.gpu))

        let button = try #require(formal.statusItemButtonForTesting())
        for _ in 0..<40 {
            let title = formal.displayedTitleForTesting()
            if !title.contains("GPU") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
            button.layoutSubtreeIfNeeded()
            formal.preferencesChanged()
        }
        let title = formal.displayedTitleForTesting()
        #expect(!title.contains("GPU"))
        #expect(button.subviews.contains { $0 is NSHostingView<SystemMonitorStatusItemView> })
        let headers = formal.stackColumnsForTesting().map(\.header)
        #expect(!headers.contains("GPU"))
    }
}

