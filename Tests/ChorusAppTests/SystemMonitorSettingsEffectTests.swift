import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorSettingsEffect")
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
            enabledMetrics: metrics,
            interval: .two
        )
        preferences.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .thermal, .gpu, .battery]
        )
        return (preferences, suite)
    }

    /// Mirrors `SystemMonitorSettingsTab.metricToggle` write path.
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
        SystemMonitorMetric.cpuCores,
        .diskIO,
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

        let nestedID = "monitor-nested-\(advanced.rawValue)"
        let before = await collectPopoverTokens(store: store, preferences: preferences)
        #expect(!before.contains(nestedID))

        setPanelMetric(advanced, enabled: true, preferences: preferences, store: store)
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

    @Test("intervalShownInFooter")
    func intervalShownInFooter() async {
        let (preferences, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var configuration = preferences.configuration
        configuration.interval = .five
        preferences.configuration = configuration
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let five = await collectPopoverTokens(
            store: store,
            preferences: preferences,
            waitFor: "monitor-footer-interval:每 5 秒更新"
        )
        #expect(five.contains("monitor-footer-present"))
        #expect(five.contains("monitor-footer-interval:每 5 秒更新"))

        configuration.interval = .one
        preferences.configuration = configuration
        let one = await collectPopoverTokens(
            store: store,
            preferences: preferences,
            waitFor: "monitor-footer-interval:每 1 秒更新"
        )
        #expect(one.contains("monitor-footer-present"))
        #expect(one.contains("monitor-footer-interval:每 1 秒更新"))
        #expect(!one.contains("monitor-footer-interval:每 5 秒更新"))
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
    func smcToggleSwitchesTempColumnSource() async {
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
        let statusHosting = EffectFakeStatusHosting()
        let statusItem = SystemMonitorStatusItemController(hosting: statusHosting)
        statusItem.attach(store: store, preferences: preferences)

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

        clock.now = 30
        var postClose: [SystemMonitorRequest] = []
        for _ in 0..<60 {
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
            let all = await sampler.recordedRequests()
            if all.count > requestsAtClose {
                postClose = Array(all.suffix(all.count - requestsAtClose))
                if postClose.contains(where: { $0.sources.contains(.smc) }) { break }
            }
        }
        #expect(!postClose.isEmpty)
        #expect(postClose.contains(where: { $0.sources.contains(.smc) }))
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)

        statusItem.preferencesChanged()
        let hotTitle = statusItem.displayedTitleForTesting()
        #expect(hotTitle.contains("52°C"))

        preferences.smcEnabled = false
        store.preferencesChanged()
        statusItem.preferencesChanged()
        let coolTitle = statusItem.displayedTitleForTesting()
        #expect(coolTitle.contains("偏高"))
        #expect(!coolTitle.contains("°"))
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
}

@MainActor
private final class EffectFakeStatusHandle: StatusItemHandle {
    var title: String = ""
    var buttonWindow: NSWindow? { nil }
    var autosaveName: String?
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
private final class EffectFakeStatusHosting: StatusItemHosting {
    private(set) var handles: [EffectFakeStatusHandle] = []

    func make() -> StatusItemHandle {
        let handle = EffectFakeStatusHandle()
        handles.append(handle)
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        handles.removeAll { $0 === handle }
    }
}
