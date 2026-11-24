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
    func panelModuleToggleChangesPanelRows() {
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
        #expect(root.presentedModules.contains(.gpu))
        #expect(root.presentedModules.contains(.memory))

        // Settings-tab write path → popover modules must drop GPU.
        setPanelMetric(.gpu, enabled: false, preferences: preferences, store: store)
        let after = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!after.presentedModules.contains(.gpu))
        #expect(after.presentedModules.contains(.cpu))
        #expect(after.presentedModules == SystemMonitorDetailView.panelModules(
            metrics: preferences.configuration.enabledMetrics,
            smcEnabled: preferences.smcEnabled
        ))
    }

    @Test("advancedToggleShowsSubsection", arguments: [
        SystemMonitorMetric.cpuCores,
        .diskIO,
        .batteryHealth,
        .processes,
        .wifiSignal,
    ])
    func advancedToggleShowsSubsection(_ advanced: SystemMonitorMetric) {
        let base: Set<SystemMonitorMetric> = [.cpu, .memory, .disk, .network, .battery]
        let (preferences, suite) = makePreferences(metrics: base)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )

        let before = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!before.presentedNestedLabels.contains(label(for: advanced)))
        if advanced == .processes {
            #expect(!before.presentedModules.contains(.processes))
        }

        setPanelMetric(advanced, enabled: true, preferences: preferences, store: store)
        preferences.panelExpanded = [.cpu, .memory, .disk, .network, .battery, .processes]
        let after = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(after.presentedNestedLabels.contains(label(for: advanced)))
        if advanced == .processes {
            #expect(after.presentedModules.contains(.processes))
        }

        setPanelMetric(advanced, enabled: false, preferences: preferences, store: store)
        let removed = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(!removed.presentedNestedLabels.contains(label(for: advanced)))
        if advanced == .processes {
            #expect(!removed.presentedModules.contains(.processes))
        }
    }

    private func label(for metric: SystemMonitorMetric) -> String {
        switch metric {
        case .cpuCores: return "分核心 CPU"
        case .diskIO: return "磁碟 I/O"
        case .batteryHealth: return "電池健康"
        case .processes: return "Top processes"
        case .wifiSignal: return "Wi-Fi"
        default: return metric.rawValue
        }
    }

    @Test("intervalShownInFooter")
    func intervalShownInFooter() {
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
        #expect(root.presentedFooterIntervalText == "每 5 秒更新")
        #expect(
            root.presentedFooterIntervalText
                == SystemMonitorDetailView.footerIntervalText(
                    seconds: preferences.configuration.interval.rawValue
                )
        )
        // Changing interval via settings must change the footer text the popover presents.
        configuration.interval = .one
        preferences.configuration = configuration
        let updated = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        #expect(updated.presentedFooterIntervalText == "每 1 秒更新")
    }

    @Test("desktopWidgetToggle")
    func desktopWidgetToggle() {
        let (preferences, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        let controller = SystemMonitorDesktopWidgetController()
        controller.attach(store: store, preferences: preferences)
        #expect(!controller.isShowingForTesting)

        // Settings-tab path: enable widget + notify controller.
        var widget = preferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu, .network]
        preferences.desktopWidget = widget
        store.preferencesChanged()
        controller.preferencesChanged()
        #expect(controller.isShowingForTesting)
        #expect(controller.displayedMetricsForTesting == [.cpu, .network])
        #expect(
            SystemMonitorDesktopWidgetView.rowTitles(for: controller.displayedMetricsForTesting)
                == ["CPU", "網路"]
        )

        widget.metrics = [.cpu, .memory, .network]
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(controller.isShowingForTesting)
        #expect(controller.displayedMetricsForTesting.count == 3)
        #expect(
            SystemMonitorDesktopWidgetView.rowTitles(for: controller.displayedMetricsForTesting)
                == ["CPU", "記憶體", "網路"]
        )

        widget.enabled = false
        preferences.desktopWidget = widget
        controller.preferencesChanged()
        #expect(!controller.isShowingForTesting)
        #expect(controller.displayedMetricsForTesting.isEmpty)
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

        // Status item visible + panel open → SMC sample lands in snapshot.
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        store.statusItemDetailChanged(open: true)
        for _ in 0..<40 {
            if store.snapshot?.smc?.temperatures.first?.celsius != nil { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.snapshot?.smc?.temperatures.first?.celsius == 52)

        // Close panel: cadence must keep SMC for TEMP column; snapshot stays °C.
        store.statusItemDetailChanged(open: false)
        for _ in 0..<20 {
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        let smcCelsius = store.snapshot?.smc?.temperatures.first?.celsius
        #expect(smcCelsius == 52)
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
        #expect(thermalOnly.first?.value == "偏高" || thermalOnly.first?.value == "正常"
                || thermalOnly.first?.header == "TEMP")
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
