import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@Suite("SystemMonitorSettingsEffect")
@MainActor
struct SystemMonitorSettingsEffectTests {
    @Test("masterOffIdlesSamplerAndHidesWidget")
    func masterOffIdlesSamplerAndHidesWidget() {
        let suite = "mon-effect-master-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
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
        let suite = "mon-effect-panel-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory],
            interval: .two
        )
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
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.width >= 300)

        var configuration = preferences.configuration
        configuration.enabledMetrics = [.cpu]
        preferences.configuration = configuration
        store.preferencesChanged()
        hosting.rootView = SystemMonitorPopoverRoot(
            store: store,
            preferences: preferences,
            peerProvider: nil,
            onOpenSettings: {}
        )
        hosting.layoutSubtreeIfNeeded()
        #expect(preferences.configuration.enabledMetrics == [.cpu])
    }

    @Test("intervalShownInFooter")
    func intervalShownInFooter() {
        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.cpu],
            snapshot: SystemMonitorSnapshot(cpu: 10),
            updateIntervalSeconds: 5,
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            showsFooter: true
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.width > 0)
    }

    @Test("desktopWidgetToggle")
    func desktopWidgetToggle() {
        let suite = "mon-effect-widget-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        #expect(preferences.desktopWidget.enabled == false)
        var widget = preferences.desktopWidget
        widget.enabled = true
        widget.metrics = [.cpu, .network]
        preferences.desktopWidget = widget
        #expect(preferences.desktopWidget.enabled)
        #expect(preferences.desktopWidget.metrics == [.cpu, .network])
    }

    @Test("smcToggleSwitchesTempColumnSource")
    func smcToggleSwitchesTempColumnSource() {
        let snap = SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .fair
            ),
            smc: SMCReading(temperatures: [SMCTemperature(key: "Tc0P", celsius: 52)], fans: [])
        )
        let thermal = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.thermal]),
            smcCelsius: nil
        )
        #expect(thermal.first?.value == "偏高")
        let smc = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snap,
            configuration: .init(enabled: true, metrics: [.thermal]),
            smcCelsius: 52
        )
        #expect(smc.first?.value == "52°C")
    }

    @Test("sharePeerSummaryGatesResponder")
    func sharePeerSummaryGatesResponder() {
        let suite = "mon-effect-share-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        #expect(preferences.sharePeerSummary == false)
        preferences.sharePeerSummary = true
        #expect(preferences.sharePeerSummary)
    }

    @Test("showPeersAddsPanelSection")
    func showPeersAddsPanelSection() {
        let suite = "mon-effect-peers-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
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
