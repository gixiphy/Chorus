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
        #expect(prefs.smcEnabled == false)
        #expect(prefs.sharePeerSummary == false)
        #expect(prefs.showPeerSummaries == false)
        #expect(prefs.desktopWidget.enabled == false)
        #expect(defaults.bool(forKey: "chorus.monitor.directMenuBarApplied") == true)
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
            enabledMetrics: [.cpu],
            interval: .five
        )

        let reader = SystemMonitorPreferences(defaults: defaults)
        #expect(reader.enabled == true)
        #expect(reader.sectionExpanded == false)
        #expect(reader.configuration.enabledMetrics == [.cpu])
        #expect(reader.configuration.interval == .five)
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
        writer.configuration = SystemMonitorConfiguration(enabledMetrics: [], interval: .one)
        let reader = SystemMonitorPreferences(defaults: defaults)
        #expect(reader.configuration.enabledMetrics.isEmpty)
        #expect(reader.configuration.interval == .one)
    }
}
