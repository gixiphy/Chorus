import AppKit
import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorStatusItemController")
struct SystemMonitorStatusItemControllerTests {
    @Test func defaultsDoNotCreateAndToggleCreatesOnce() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        controller.attach(store: store, preferences: preferences)
        #expect(hosting.created == 0)

        preferences.enabled = true
        var status = preferences.statusItem
        status.enabled = true
        preferences.statusItem = status
        controller.preferencesChanged()
        #expect(hosting.created == 1)
        #expect(hosting.alive == 1)

        controller.preferencesChanged()
        #expect(hosting.created == 1)

        preferences.enabled = false
        controller.preferencesChanged()
        #expect(hosting.alive == 0)
        #expect(hosting.removed == 1)
    }

    @Test func statusItemVisibleKeepsSamplingWhenMenuClosed() async throws {
        let suite = "test-status-sample-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        preferences.sectionExpanded = false
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .network],
            interval: .two
        )
        var status = preferences.statusItem
        status.enabled = true
        status.metrics = [.cpu, .memory]
        preferences.statusItem = status

        let sampler = RecordingPeriodsSampler()
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )

        store.statusItemVisibilityChanged(visible: true, occluded: true)
        for _ in 0..<40 {
            let calls = await sampler.callNames()
            if calls.contains(where: { $0.hasPrefix("sample") }) { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        var periods = await sampler.lastPeriods
        #expect(periods[.fast] == 8)

        clock.now = 8.05
        ticker.releaseOne()
        for _ in 0..<40 {
            let cpu = await sampler.lastCPU
            if cpu != nil { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        periods = await sampler.lastPeriods
        #expect(periods[.fast] == 8)
        let cpu = await sampler.lastCPU
        #expect(cpu != nil)

        store.statusItemVisibilityChanged(visible: false, occluded: false)
        let before = await sampler.callNames().count
        ticker.releaseOne()
        try await Task.sleep(for: .milliseconds(20))
        let after = await sampler.callNames().count
        #expect(after == before)
        #expect(store.isSampling == false)
    }
}

@MainActor
private final class FakeStatusHandle: StatusItemHandle {
    var title: String = ""
    var buttonWindow: NSWindow? { nil }
}

@MainActor
private final class FakeStatusHosting: StatusItemHosting {
    private(set) var created = 0
    private(set) var removed = 0
    private(set) var handles: [FakeStatusHandle] = []
    var alive: Int { handles.count }

    func make() -> StatusItemHandle {
        created += 1
        let handle = FakeStatusHandle()
        handles.append(handle)
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        removed += 1
        handles.removeAll { $0 === handle }
    }
}

actor RecordingPeriodsSampler: SystemMonitorSampling {
    private(set) var calls: [String] = []
    private(set) var lastPeriods: [SystemMonitorSource: Double] = [:]
    private(set) var lastCPU: Double?
    private var tick = 0

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        lastPeriods = request.periods
        calls.append("sample:\(request.sources.map(\.rawValue).sorted().joined(separator: ","))")
        tick += 1
        var partial = SystemMonitorPartial()
        if request.metrics.contains(.cpu) {
            if tick == 1 {
                partial.cpu = .sampled(nil)
                lastCPU = nil
            } else {
                partial.cpu = .sampled(25)
                lastCPU = 25
            }
        }
        if request.metrics.contains(.network) {
            partial.network = .sampled(
                tick == 1
                    ? nil
                    : NetworkRate(downBytesPerSecond: 1, upBytesPerSecond: 1)
            )
        }
        if request.metrics.contains(.memory) {
            partial.memory = .sampled(MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ))
        }
        return partial
    }

    func reset() async {
        calls.append("reset")
        tick = 0
        lastCPU = nil
    }

    func stopSMC() async {}

    func callNames() -> [String] { calls }
}
