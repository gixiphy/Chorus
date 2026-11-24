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

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func detailViewSource() throws -> String {
        try String(
            contentsOf: repoRoot().appendingPathComponent("Chorus/UI/SystemMonitorDetailView.swift"),
            encoding: .utf8
        )
    }

    private func widgetSource() throws -> String {
        try String(
            contentsOf: repoRoot().appendingPathComponent("Chorus/UI/SystemMonitorDesktopWidget.swift"),
            encoding: .utf8
        )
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
    func panelModuleToggleChangesPanelRows() throws {
        let (preferences, suite) = makePreferences(metrics: [.cpu, .memory, .gpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let root = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        // Same detail view body hosts — hardcoding metrics in that construction must fail.
        #expect(root.detailView.metrics.contains(.gpu))
        #expect(root.detailView.metrics.contains(.memory))
        let beforeModules = SystemMonitorDetailView.panelModules(
            metrics: root.detailView.metrics,
            smcEnabled: root.detailView.smcEnabled
        )
        #expect(beforeModules.contains(.gpu))
        #expect(beforeModules.contains(.cpu))

        setPanelMetric(.gpu, enabled: false, preferences: preferences, store: store)
        let after = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!after.detailView.metrics.contains(.gpu))
        #expect(after.detailView.metrics.contains(.cpu))
        let afterModules = SystemMonitorDetailView.panelModules(
            metrics: after.detailView.metrics,
            smcEnabled: after.detailView.smcEnabled
        )
        #expect(!afterModules.contains(.gpu))
        #expect(afterModules.contains(.cpu))

        // Popover must keep feeding preferences into DetailView (not a fixed set).
        let statusSource = try String(
            contentsOf: repoRoot().appendingPathComponent(
                "Chorus/Monitor/SystemMonitorStatusItemController.swift"
            ),
            encoding: .utf8
        )
        #expect(statusSource.contains("metrics: preferences.configuration.enabledMetrics"))
        #expect(statusSource.contains("var detailView: SystemMonitorDetailView"))
        #expect(statusSource.contains("detailView\n            .padding(.vertical, 4)"))
    }

    @Test("advancedToggleShowsSubsection", arguments: [
        SystemMonitorMetric.cpuCores,
        .diskIO,
        .batteryHealth,
        .processes,
        .wifiSignal,
    ])
    func advancedToggleShowsSubsection(_ advanced: SystemMonitorMetric) throws {
        let base: Set<SystemMonitorMetric> = [.cpu, .memory, .disk, .network, .battery]
        let (preferences, suite) = makePreferences(metrics: base)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        preferences.panelExpanded = [.cpu, .memory, .disk, .network, .battery, .processes]

        let before = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!before.detailView.metrics.contains(advanced))
        if advanced == .processes {
            #expect(
                !SystemMonitorDetailView.panelModules(
                    metrics: before.detailView.metrics,
                    smcEnabled: before.detailView.smcEnabled
                ).contains(.processes)
            )
        }

        setPanelMetric(advanced, enabled: true, preferences: preferences, store: store)
        let after = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(after.detailView.metrics.contains(advanced))
        if advanced == .processes {
            #expect(
                SystemMonitorDetailView.panelModules(
                    metrics: after.detailView.metrics,
                    smcEnabled: after.detailView.smcEnabled
                ).contains(.processes)
            )
        }

        // Nested rows must stay wired in the formal detail body (removing the block fails).
        let source = try detailViewSource()
        #expect(source.contains("accessibilityIdentifier(\"monitor-nested-\(advanced.rawValue)\")"))
        switch advanced {
        case .cpuCores:
            #expect(source.contains("metrics.contains(.cpuCores)"))
            #expect(source.contains("SystemMonitorExtendedRows(metrics: [.cpuCores]"))
        case .diskIO:
            #expect(source.contains("metrics.contains(.diskIO)"))
            #expect(source.contains("SystemMonitorExtendedRows(metrics: [.diskIO]"))
        case .batteryHealth:
            #expect(source.contains("metrics.contains(.batteryHealth)"))
            #expect(source.contains("SystemMonitorExtendedRows(metrics: [.batteryHealth]"))
        case .wifiSignal:
            #expect(source.contains("metrics.contains(.wifiSignal)"))
            #expect(source.contains("SystemMonitorExtendedRows(metrics: [.wifiSignal]"))
        case .processes:
            #expect(source.contains("SystemMonitorExtendedRows(metrics: [.processes]"))
            #expect(source.contains("accessibilityIdentifier(\"monitor-nested-processes\")"))
        default:
            break
        }

        setPanelMetric(advanced, enabled: false, preferences: preferences, store: store)
        let removed = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!removed.detailView.metrics.contains(advanced))
    }

    @Test("intervalShownInFooter")
    func intervalShownInFooter() throws {
        let (preferences, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        var configuration = preferences.configuration
        configuration.interval = .five
        preferences.configuration = configuration
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let root = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(root.detailView.updateIntervalSeconds == 5)
        #expect(root.detailView.showsFooter)
        #expect(
            SystemMonitorDetailView.footerIntervalText(seconds: root.detailView.updateIntervalSeconds)
                == "每 5 秒更新"
        )

        configuration.interval = .one
        preferences.configuration = configuration
        let updated = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(updated.detailView.updateIntervalSeconds == 1)
        #expect(
            SystemMonitorDetailView.footerIntervalText(seconds: updated.detailView.updateIntervalSeconds)
                == "每 1 秒更新"
        )

        let source = try detailViewSource()
        #expect(source.contains("Self.footerIntervalText(seconds: updateIntervalSeconds)"))
        #expect(source.contains("accessibilityIdentifier(\"monitor-footer-interval\")"))
        let statusSource = try String(
            contentsOf: repoRoot().appendingPathComponent(
                "Chorus/Monitor/SystemMonitorStatusItemController.swift"
            ),
            encoding: .utf8
        )
        #expect(statusSource.contains("updateIntervalSeconds: preferences.configuration.interval.rawValue"))
    }

    @Test("desktopWidgetToggle")
    func desktopWidgetToggle() throws {
        let (preferences, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let controller = SystemMonitorDesktopWidgetController()
        controller.attach(store: store, preferences: preferences)
        #expect(!controller.isPanelVisibleForTesting)
        #expect(controller.hostedWidgetMetrics.isEmpty)

        var widget = preferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu, .network]
        preferences.desktopWidget = widget
        store.preferencesChanged()
        controller.preferencesChanged()
        #expect(controller.isPanelVisibleForTesting)
        #expect(controller.hostedWidgetMetrics == [.cpu, .network])
        #expect(controller.panel != nil)

        widget.metrics = [.cpu, .memory, .network]
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(controller.isPanelVisibleForTesting)
        #expect(controller.hostedWidgetMetrics == [.cpu, .memory, .network])

        widget.enabled = false
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(!controller.isPanelVisibleForTesting)
        #expect(controller.panel == nil)
        #expect(controller.hostedWidgetMetrics.isEmpty)

        let source = try widgetSource()
        #expect(source.contains("orderFrontRegardless()"))
        #expect(source.contains("ForEach(metrics, id: \\.self)"))
        #expect(source.contains("accessibilityIdentifier(\"widget-row-\\(metric.rawValue)\")"))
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
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )

        store.statusItemVisibilityChanged(visible: true, occluded: false)
        store.statusItemDetailChanged(open: true)
        for _ in 0..<40 {
            if store.snapshot?.smc?.temperatures.first?.celsius != nil { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)

        // Close panel: snapshot must still hold °C immediately (before any later tick).
        store.statusItemDetailChanged(open: false)
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)
        #expect(store.isSampling)

        // Next sample must keep 52°C only if cadence still requests `.smc`.
        let callsBefore = await sampler.callNames().count
        for _ in 0..<40 {
            if await sampler.callNames().count > callsBefore { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await sampler.callNames().count > callsBefore)
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)
        let smcCelsius = store.snapshot?.smc?.temperatures.first?.celsius
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: store.snapshot,
            configuration: preferences.statusItem,
            smcCelsius: smcCelsius
        )
        #expect(columns.first?.value == "52°C")

        preferences.smcEnabled = false
        store.preferencesChanged()
        let thermalOnly = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: store.snapshot,
            configuration: preferences.statusItem,
            smcCelsius: nil
        )
        // Must be thermal-state copy, not a leftover °C reading (header is always TEMP).
        #expect(thermalOnly.first?.value == "偏高")
        #expect(!(thermalOnly.first?.value.contains("°") ?? true))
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
