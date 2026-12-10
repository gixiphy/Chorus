import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorPreferences")
struct SystemMonitorPreferencesTests {
    @Test func defaultsAreEnabledWithDirectMenuBarMigration() {
        let suite = "test-monitor-prefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.enabled == true)
        #expect(prefs.sectionExpanded == true)
        #expect(prefs.configuration == .default)
        #expect(prefs.statusItem.enabled == true)
        #expect(prefs.statusItem.metrics == [.cpu, .thermal, .gpu, .battery])
        // P-2: fresh suite (no statusItem key) uses .newInstall combined rings.
        #expect(prefs.statusItem.presentation == .combined)
        for group in SystemMonitorStatusGroup.allCases {
            #expect(prefs.statusItem.displayMode(for: group) == .iconAndValue)
        }
        #expect(defaults.object(forKey: "chorus.monitor.statusItem") != nil)
        #expect(prefs.smcEnabled == false)
        #expect(prefs.sharePeerSummary == false)
        #expect(prefs.showPeerSummaries == false)
        #expect(prefs.desktopWidget.enabled == false)
        #expect(defaults.bool(forKey: "chorus.monitor.directMenuBarApplied") == true)

        // Second launch keeps combined (not re-treated as legacy).
        let again = SystemMonitorPreferences(defaults: defaults)
        #expect(again.statusItem.presentation == .combined)
    }

    @Test("P-1 upgrade from b151 stays modules")
    func upgradeFromB151StaysModules() throws {
        let suite = "test-monitor-prefs-b151-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let b151 = Data(#"{"enabled":true,"order":["cpu","thermal","gpu","battery","memory","disk","network"],"metrics":["cpu","thermal","gpu","battery"]}"#.utf8)
        defaults.set(b151, forKey: "chorus.monitor.statusItem")
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.statusItem.presentation == .modules)
        #expect(prefs.statusItem.metrics == [.cpu, .thermal, .gpu, .battery])
        #expect(defaults.bool(forKey: "chorus.monitor.directMenuBarApplied") == true)
        #expect(prefs.statusItem.presentation == .modules)
    }

    @Test("P-3 corrupt or non-Data statusItem uses legacyDefault")
    func corruptStatusItemUsesLegacyDefault() {
        let suite = "test-monitor-prefs-corrupt-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data([0xFF, 0x00]), forKey: "chorus.monitor.statusItem")
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.statusItem.presentation == .modules)

        let suite2 = "test-monitor-prefs-garbage-\(UUID().uuidString)"
        let defaults2 = UserDefaults(suiteName: suite2)!
        defer { defaults2.removePersistentDomain(forName: suite2) }
        defaults2.set("garbage", forKey: "chorus.monitor.statusItem")
        let prefs2 = SystemMonitorPreferences(defaults: defaults2)
        #expect(prefs2.statusItem.presentation == .modules)
        #expect(prefs2.statusItem.presentation != .combined)
    }

    @Test func migrationForcesEnabledEvenWhenPreviouslyFalse() {
        let suite = "test-monitor-prefs-migrate-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: "chorus.monitor.enabled")
        let encoded = try! JSONEncoder().encode(
            SystemMonitorStatusItemConfiguration(enabled: false, metrics: [.cpu, .network])
        )
        defaults.set(encoded, forKey: "chorus.monitor.statusItem")

        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.enabled == true)
        #expect(prefs.statusItem.enabled == true)
        #expect(prefs.statusItem.metrics == [.cpu, .network])
        // directMenuBarApplied only flips enabled — presentation stays modules.
        #expect(prefs.statusItem.presentation == .modules)
        #expect(prefs.smcEnabled == false)

        prefs.enabled = false
        prefs.statusItem = .init(enabled: false, metrics: [.memory])
        let again = SystemMonitorPreferences(defaults: defaults)
        #expect(again.enabled == false)
        #expect(again.statusItem.enabled == false)
        #expect(again.statusItem.metrics == [.memory])
    }

    @Test func smcEnabledRoundTripsAndDefaultsFalse() {
        let suite = "test-monitor-prefs-smc-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let writer = SystemMonitorPreferences(defaults: defaults)
        #expect(writer.smcEnabled == false)
        writer.smcEnabled = true
        let reader = SystemMonitorPreferences(defaults: defaults)
        #expect(reader.smcEnabled == true)
    }

    @Test func valuesRoundTripAcrossInstances() {
        let suite = "test-monitor-prefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let writer = SystemMonitorPreferences(defaults: defaults)
        writer.enabled = true
        writer.sectionExpanded = false
        writer.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu]
        )

        let reader = SystemMonitorPreferences(defaults: defaults)
        #expect(reader.enabled == true)
        #expect(reader.sectionExpanded == false)
        #expect(reader.configuration.enabledMetrics == [.cpu])
        #expect(reader.configuration.panelModuleOrder == SystemMonitorConfiguration.defaultPanelModuleOrder)

        // Legacy defaults with 1/2/5 all decode into the same automatic strategy.
        for raw in [1, 2, 5] {
            let legacy = Data(
                #"{"enabledMetrics":["cpu","memory"],"interval":\#(raw),"panelModuleOrder":["memory","cpu","gpu","disk","network","battery","thermal","cpuCores","diskIO","batteryHealth","processes","wifiSignal"]}"#
                    .utf8
            )
            defaults.set(legacy, forKey: "chorus.monitor.configuration")
            let loaded = SystemMonitorPreferences(defaults: defaults)
            #expect(loaded.configuration.enabledMetrics == [.cpu, .memory])
            #expect(loaded.configuration.panelModuleOrder.first == .memory)
            let reencoded = try! JSONEncoder().encode(loaded.configuration)
            let object = try! JSONSerialization.jsonObject(with: reencoded) as? [String: Any]
            #expect(object?["interval"] == nil)
        }
    }

    @Test func corruptConfigurationFallsBackToDefault() {
        let suite = "test-monitor-prefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data([0xFF]), forKey: "chorus.monitor.configuration")
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.configuration == .default)
    }

    @Test func emptyEnabledMetricsPersistsAsEmpty() {
        let suite = "test-monitor-prefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let writer = SystemMonitorPreferences(defaults: defaults)
        writer.configuration = SystemMonitorConfiguration(enabledMetrics: [])
        let reader = SystemMonitorPreferences(defaults: defaults)
        #expect(reader.configuration.enabledMetrics.isEmpty)
        let data = defaults.data(forKey: "chorus.monitor.configuration")!
        let object = try! JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["interval"] == nil)
    }

    @Test("process sort mode defaults to CPU and persists all four tabs")
    func processSortModePersists() {
        let suite = "test-monitor-prefs-sort-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.processSortMode == .cpu)
        #expect(SystemMonitorPreferences.ProcessSortMode.allCases.map(\.rawValue) == ["cpu", "memory", "disk", "energy"])
        for mode in SystemMonitorPreferences.ProcessSortMode.allCases {
            prefs.processSortMode = mode
            #expect(SystemMonitorPreferences(defaults: defaults).processSortMode == mode)
            #expect(defaults.string(forKey: "chorus.monitor.processSortMode") == mode.rawValue)
        }
        defaults.set("obsolete", forKey: "chorus.monitor.processSortMode")
        #expect(SystemMonitorPreferences(defaults: defaults).processSortMode == .cpu)
    }

    @Test func systemDisclosurePersistsIndependently() {
        let suite = "test-monitor-prefs-system-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["memory", "processes"], forKey: "chorus.monitor.panelExpanded")
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(!prefs.panelSystemExpanded)
        prefs.panelSystemExpanded = true
        let reopened = SystemMonitorPreferences(defaults: defaults)
        #expect(reopened.panelSystemExpanded)
        reopened.panelSystemExpanded = false
        #expect(!SystemMonitorPreferences(defaults: defaults).panelSystemExpanded)
        #expect(defaults.object(forKey: "chorus.monitor.panelSystemExpanded") as? Bool == false)
        #expect(defaults.stringArray(forKey: "chorus.monitor.panelExpanded") == ["memory", "processes"])
    }
}
