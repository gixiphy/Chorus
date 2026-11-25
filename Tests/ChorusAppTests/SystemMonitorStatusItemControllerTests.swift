import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

@MainActor
@Suite("SystemMonitorStatusItemController")
struct SystemMonitorStatusItemControllerTests {
    @Test func defaultsCreateWhenEnabledAndToggleRemoves() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        controller.attach(store: store, preferences: preferences)
        // Migration defaults: module + status item on → created once.
        #expect(hosting.created == 1)
        #expect(hosting.alive == 1)
        #expect(hosting.handles.first?.autosaveName == SystemMonitorStatusItemController.autosaveName)

        controller.preferencesChanged()
        #expect(hosting.created == 1)

        preferences.enabled = false
        controller.preferencesChanged()
        #expect(hosting.alive == 0)
        #expect(hosting.removed == 1)
    }

    @Test func clickTogglesDetailAndSchedulesFullSources() async throws {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-click-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .disk, .battery],
            interval: .two
        )
        let sampler = RecordingPeriodsSampler()
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )
        controller.attach(store: store, preferences: preferences)
        store.statusItemVisibilityChanged(visible: true, occluded: false)

        controller.performClickForTesting()
        for _ in 0..<40 {
            let calls = await sampler.callNames()
            if calls.contains(where: { $0.contains("disk") || $0.contains("power") }) { break }
            ticker.releaseOne()
            try await Task.sleep(for: .milliseconds(5))
        }
        let openCalls = await sampler.callNames()
        #expect(openCalls.contains(where: { $0.contains("disk") }))
        #expect(openCalls.contains(where: { $0.contains("power") }))

        controller.performClickForTesting()
        try await Task.sleep(for: .milliseconds(20))
        // After close, plan drops back toward .fast-only for the title consumer.
        let closedPlan = SystemMonitorCadence.plan(
            SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: preferences.configuration,
                statusItemEnabled: true,
                statusItemVisible: true,
                statusItemDetailOpen: false
            )
        )
        guard case .active(let schedule) = closedPlan else {
            Issue.record("expected active after close"); return
        }
        #expect(schedule.sources == [.fast])
    }

    @Test func openPopoverTracksLiveStoreSnapshotChanges() {
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-live-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory, .disk],
            interval: .two
        )
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 10, memory: MemoryUsage(
            totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
        )))
        controller.attach(store: store, preferences: preferences)

        controller.performClickForTesting()
        #expect(controller.popoverBoundSnapshotForTesting()?.disk == nil)

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 10,
            memory: MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ),
            disk: DiskCapacity(availableBytes: 400, totalBytes: 1000)
        ))

        // Panel must follow the store while open — not the snapshot copied at open.
        #expect(controller.popoverBoundSnapshotForTesting()?.disk?.availableBytes == 400)
        #expect(controller.popoverBoundSnapshotForTesting()?.disk?.totalBytes == 1000)
    }

    @Test("formalStatusItemShowsSampledDigitsNotStaticDashes")
    func formalStatusItemShowsSampledDigitsNotStaticDashes() async {
        // Fi 1505: six menu-bar columns stuck on "—" — formal stacked view must
        // redraw when the store gets a sample (observation, not only the timer).
        let hosting = FakeStatusHosting()
        let controller = SystemMonitorStatusItemController(hosting: hosting)
        let suite = "test-status-digits-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.enabled = true
        var status = preferences.statusItem
        status.enabled = true
        status.metrics = [.cpu, .memory, .gpu, .network, .thermal, .disk]
        preferences.statusItem = status

        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true) // block live samples so injected snapshot wins
        let store = SystemMonitorStore(preferences: preferences, sampler: sampler)
        controller.attach(store: store, preferences: preferences)
        // False occlusion must not freeze UI (refresh loop stays on; store still samples).
        store.statusItemVisibilityChanged(visible: true, occluded: true)

        for _ in 0..<40 {
            if controller.displayedTitleForTesting().contains("—") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(controller.displayedTitleForTesting().contains("—"))

        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 42,
            gpu: .percent(11),
            memory: MemoryUsage(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                compressedBytes: 0,
                swapUsedBytes: 0
            ),
            network: NetworkRate(downBytesPerSecond: 1_250_000, upBytesPerSecond: 40_000),
            power: PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .nominal
            ),
            disk: DiskCapacity(availableBytes: 200_000_000_000, totalBytes: 500_000_000_000)
        ))

        for _ in 0..<80 {
            if controller.displayedTitleForTesting().contains("42") { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        await sampler.releaseSample()

        let title = controller.displayedTitleForTesting()
        #expect(title.contains("CPU"))
        #expect(title.contains("42"), "observation must refresh formal columns after sample; got \(title)")
        #expect(title.contains("MEM"))
        #expect(title.contains("GPU"))
        #expect(title.contains("11"))
        #expect(title.contains("NET"))
        #expect(title.contains("DISK"))
        #expect(title.contains("TEMP"))
        let columns = controller.stackColumnsForTesting()
        #expect(columns.count == 6)
        #expect(columns.contains { $0.header == "CPU" && $0.value.contains("42") })
        #expect(columns.contains { $0.header == "MEM" && $0.value != "—" })
        #expect(columns.contains { $0.header == "GPU" && $0.value.contains("11") })
        #expect(columns.contains { $0.header == "NET" && $0.value != "—" })
        #expect(columns.contains { $0.header == "DISK" && $0.value != "—" })
        #expect(columns.contains { $0.header == "TEMP" && $0.value == "正常" })
    }

    @Test("formalStatusItemHostingRendersSampledProbeTokens")
    func formalStatusItemHostingRendersSampledProbeTokens() async {
        let suite = "test-status-probe-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemMonitorPreferences(defaults: defaults)
        var status = preferences.statusItem
        status.enabled = true
        status.metrics = [.cpu, .memory, .gpu, .network, .thermal, .disk]
        preferences.statusItem = status
        let store = SystemMonitorStore(
            preferences: preferences,
            sampler: FakeSystemMonitorSampler()
        )
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            cpu: 7,
            gpu: .percent(3),
            memory: MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ),
            network: NetworkRate(downBytesPerSecond: 1000, upBytesPerSecond: 100),
            power: PowerReading(hasInternalBattery: false, battery: nil, thermal: .fair),
            disk: DiskCapacity(availableBytes: 50, totalBytes: 100)
        ))
        let columns = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: store.snapshot,
            configuration: preferences.statusItem,
            smcCelsius: nil
        )
        let sink = ChorusRenderProbeSink()
        let host = NSHostingView(
            rootView: ChorusRenderProbeHost(
                sink: sink,
                content: SystemMonitorStatusItemView(columns: columns)
            )
        )
        let window = AccessibilityRenderProbe.attachToWindow(
            host,
            size: CGSize(width: 400, height: 40)
        )
        defer { window.close() }
        for _ in 0..<40 {
            if sink.tokens.contains(where: { $0.hasPrefix("status-item-value-CPU:") }) { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-CPU:") && $0.contains("7") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-MEM:") && !$0.hasSuffix(":—") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-GPU:") && $0.contains("3") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-NET:") && !$0.hasSuffix(":—") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-DISK:") && !$0.hasSuffix(":—") }))
        #expect(sink.tokens.contains(where: { $0.hasPrefix("status-item-value-TEMP:") && $0.contains("偏高") }))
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
        if request.metrics.contains(.disk) {
            partial.disk = .sampled(DiskCapacity(availableBytes: 400, totalBytes: 1000))
        }
        if request.metrics.contains(.battery) || request.metrics.contains(.thermal) {
            partial.power = .sampled(PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 80, isCharging: false, onAC: false,
                    minutesToEmpty: 120, minutesToFull: nil
                ),
                thermal: .nominal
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
