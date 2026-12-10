import AppKit
import ChorusCore
import Foundation
import SwiftUI
import Testing
@testable import Chorus

actor FakeSystemMonitorSampler: SystemMonitorSampling {
    private(set) var calls: [String] = []
    private(set) var sampleRequests: [SystemMonitorRequest] = []
    private var sampleGate: CheckedContinuation<Void, Never>?
    private var holdNextSample = false
    private var sampleResult = SystemMonitorPartial(
        cpu: .sampled(12),
        gpu: .sampled(.percent(20)),
        memory: .sampled(MemoryUsage(
            totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
        )),
        network: .sampled(NetworkRate(downBytesPerSecond: 1, upBytesPerSecond: 2)),
        power: .sampled(PowerReading(
            hasInternalBattery: true,
            battery: BatteryDetail(
                percent: 80, isCharging: false, onAC: true,
                minutesToEmpty: 60, minutesToFull: nil
            ),
            thermal: .nominal
        )),
        disk: .sampled(DiskCapacity(availableBytes: 50, totalBytes: 100))
    )

    func setHoldNextSample(_ hold: Bool) {
        holdNextSample = hold
    }

    func releaseSample() {
        sampleGate?.resume()
        sampleGate = nil
    }

    func sample(_ request: SystemMonitorRequest) async -> SystemMonitorPartial {
        sampleRequests.append(request)
        let sources = request.sources.map(\.rawValue).sorted().joined(separator: ",")
        let fast = request.periods[.fast].map { String(Int($0)) } ?? "-"
        calls.append(
            "sample(sources:\(sources);fast:\(fast);metrics:\(request.metrics.count))"
        )
        if holdNextSample {
            holdNextSample = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                sampleGate = continuation
            }
        }
        // Only return SMC / temperature when the request actually asked for `.smc`.
        // A shared 52°C partial for every source would mask panel-close regressions
        // that clear temperature then merge a non-SMC tick back to °C.
        guard request.sources.contains(.smc) else {
            var stripped = sampleResult
            stripped.smc = .notSampled
            return stripped
        }
        return sampleResult
    }

    func reset() async {
        calls.append("reset")
    }

    func stopSMC() async {
        calls.append("stopSMC")
    }

    func setSampleResult(_ partial: SystemMonitorPartial) {
        sampleResult = partial
    }

    func callNames() -> [String] { calls }

    func recordedRequests() -> [SystemMonitorRequest] { sampleRequests }
}

final class ControllableTicker: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Error>] = []

    func sleep(_: Duration) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(continuation)
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            for waiter in pending {
                waiter.resume(throwing: CancellationError())
            }
        }
    }

    func releaseOne() {
        lock.lock()
        let waiter = waiters.isEmpty ? nil : waiters.removeFirst()
        lock.unlock()
        waiter?.resume()
    }
}

/// Honors sleep Duration against a MutableClock — releasing early cannot skip a 5s tick.
/// Also records every Duration passed to `sleep` so tests can lock the warmup
/// follow-up to 1s (clock-interval alone can be faked by advancing between hooks).
final class ClockBoundTicker: @unchecked Sendable {
    private let clock: MutableClock
    private let lock = NSLock()
    private var waiters: [(deadline: Double, continuation: CheckedContinuation<Void, Error>)] = []
    private var _sleepSeconds: [Double] = []

    init(clock: MutableClock) {
        self.clock = clock
    }

    /// Seconds actually passed to `sleep(_:)` — not fake-clock deltas between samples.
    var recordedSleepSeconds: [Double] {
        lock.lock(); defer { lock.unlock() }
        return _sleepSeconds
    }

    func sleep(_ duration: Duration) async throws {
        let seconds = Double(duration.components.seconds)
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000.0
        let deadline = clock.now + seconds
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                // Record Duration here (sync context) — not the fake-clock gap.
                _sleepSeconds.append(seconds)
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append((deadline, continuation))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            for waiter in pending {
                waiter.continuation.resume(throwing: CancellationError())
            }
        }
    }

    /// Resume waiters whose fake-clock deadline has been reached.
    func releaseDue() {
        lock.lock()
        let now = clock.now
        let due = waiters.filter { $0.deadline <= now + 1e-9 }
        waiters.removeAll { $0.deadline <= now + 1e-9 }
        lock.unlock()
        for waiter in due {
            waiter.continuation.resume()
        }
    }

    /// Event-driven advance: only when someone is parked in sleep(), jump the
    /// fake clock to the earliest deadline and resume it. Returns false if idle.
    @discardableResult
    func advanceToNextDeadline() -> Bool {
        lock.lock()
        let next = waiters.map(\.deadline).min()
        lock.unlock()
        guard let next else { return false }
        if clock.now < next { clock.now = next }
        releaseDue()
        return true
    }
}

final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Double
    init(_ now: Double) { _now = now }
    var now: Double {
        get { lock.lock(); defer { lock.unlock() }; return _now }
        set { lock.lock(); defer { lock.unlock() }; _now = newValue }
    }
    func value() -> Double { now }
}

final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64
    init(_ value: UInt64) { self.value = value }
    func bump(by delta: UInt64) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        let current = value
        value += delta
        return current
    }
}

@MainActor
@Suite("SystemMonitorStore", .serialized)
struct SystemMonitorStoreTests {
    private func makePreferences(
        enabled: Bool = true,
        expanded: Bool = true,
        metrics: Set<SystemMonitorMetric> = SystemMonitorConfiguration.default.enabledMetrics
    ) -> (SystemMonitorPreferences, String) {
        let suite = "test-monitor-store-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let prefs = SystemMonitorPreferences(defaults: defaults)
        prefs.enabled = enabled
        prefs.sectionExpanded = expanded
        prefs.configuration = SystemMonitorConfiguration(
            enabledMetrics: metrics
        )
        return (prefs, suite)
    }

    private func waitFor(
        _ sampler: FakeSystemMonitorSampler,
        callCount: Int,
        timeoutMs: Int = 200
    ) async {
        for _ in 0..<timeoutMs {
            if await sampler.callNames().count >= callCount { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    @Test func openingDetailDoesNotBlankNetwork() async {
        // Status has network only; opening detail adds cpu. Metric-only plan change
        // must keep network baselines (no sampler reset) so the rate stays visible.
        let (prefs, suite) = makePreferences(metrics: [.network, .cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.network]
        )
        let clock = MutableClock(0)
        let received = CounterBox(100)
        let sampler = SystemMonitorSampler(
            now: clock.value,
            cpuReadHook: { CPUTicks(user: 1, system: 1, nice: 0, idle: 1) },
            networkReadHook: {
                let value = received.bump(by: 200)
                return [
                    NetworkInterfaceCounters(index: 1, name: "en0", received: value, sent: 50)
                ]
            }
        )
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: clock.value
        )
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        for _ in 0..<500 {
            if store.snapshot != nil { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        clock.now = 2
        // Release until the rate lands — a single releaseOne can race the sleep.
        for _ in 0..<500 {
            if store.snapshot?.network != nil { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.network != nil)
        let beforeRate = store.snapshot?.network?.downBytesPerSecond
        store.statusItemDetailChanged(open: true)
        // Retaining on metric-only expand must keep the prior rate immediately.
        #expect(store.snapshot?.network != nil)
        #expect(store.snapshot?.network?.downBytesPerSecond == beforeRate)
        clock.now = 3
        for _ in 0..<500 {
            let hasCPU = store.snapshot?.cpu != nil
                || store.snapshot?.states[.cpu] == SystemMonitorReadState.warmingUp
            let networkReady = store.snapshot?.network != nil
                && store.snapshot?.states[.network] != SystemMonitorReadState.warmingUp
            if hasCPU && networkReady { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.network != nil)
        #expect(store.snapshot?.states[.network] != SystemMonitorReadState.warmingUp)
        guard let network = store.snapshot?.network else { return }
        let expectedHeadline =
            "↓\(SystemMonitorFormatting.rate(network.downBytesPerSecond))"
            + "\n↑\(SystemMonitorFormatting.rate(network.upBytesPerSecond))"

        let view = SystemMonitorDetailView(
            enabled: true,
            sectionExpanded: true,
            metrics: [.network],
            snapshot: store.snapshot,
            // Collapsed so the retained rate is read from the header summary;
            // expanded rows hide it (detail 下行/上行 carries the same rates).
            panelExpanded: .constant([]),
            smcEnabled: false,
            smcUnavailable: false,
            smcUnavailableReason: nil,
            showPeerSummaries: false,
            peers: [],
            onOpenSettings: {},
            showsFooter: false
        )
        let hosting = NSHostingView(rootView: view)
        let window = AccessibilityRenderProbe.attachToWindow(
            hosting,
            size: CGSize(width: 320, height: 240)
        )
        defer { window.close() }
        var headline: String?
        for _ in 0..<20 {
            hosting.layoutSubtreeIfNeeded()
            headline = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-headline-network",
                in: hosting
            )
            if headline == expectedHeadline { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(headline == expectedHeadline)
    }

    @Test func panelOpenDoesNotResetCPUBaseline() async {
        let (prefs, suite) = makePreferences(metrics: [.cpu, .cpuCores])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        let clock = MutableClock(0)
        let ticks = CounterBox(10)
        let sampler = SystemMonitorSampler(
            now: clock.value,
            cpuReadHook: {
                let base = ticks.bump(by: 5)
                return CPUTicks(user: base, system: base, nice: 0, idle: base)
            }
        )
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: clock.value
        )
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        for _ in 0..<200 {
            if store.snapshot != nil { break }
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        // ControllableTicker no-ops if releaseOne races ahead of sleep registration —
        // keep releasing while advancing the clock until CPU resolves.
        for step in 0..<200 {
            if store.snapshot?.cpu != nil { break }
            clock.now = Double(step + 1)
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        let beforeCPU = store.snapshot?.cpu
        #expect(beforeCPU != nil)
        store.statusItemDetailChanged(open: true)
        for step in 0..<200 {
            if store.snapshot?.cpu != nil { break }
            clock.now = Double(200 + step + 1)
            ticker.releaseOne()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.snapshot?.cpu != nil)
        #expect(store.snapshot?.cpu == beforeCPU)
        #expect(store.snapshot?.states[.cpu] != SystemMonitorReadState.warmingUp)
    }

    @Test func cpuCoresResolveWithinTwoSecondsAfterPanelOpen() async throws {
        let (prefs, suite) = makePreferences(metrics: [.cpu, .cpuCores])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.configuration = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .cpuCores]
        )
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        prefs.panelExpanded = [.cpu]
        prefs.showPeerSummaries = false
        let clock = MutableClock(0)
        let coreTicks = CounterBox(0)
        let cpuTicks = CounterBox(10)
        let coreCount = 4
        struct CoreRead: Sendable { let at: Double; let sleepsBefore: Int }
        final class CoreReads: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [CoreRead] = []
            func append(_ value: CoreRead) {
                lock.lock(); values.append(value); lock.unlock()
            }
            func snapshot() -> [CoreRead] {
                lock.lock(); defer { lock.unlock() }; return values
            }
        }
        let coreReads = CoreReads()
        // Duration-honoring, event-driven ticker: swapping warmupFollowUp sleep for 0.5s or 5s fails.
        let ticker = ClockBoundTicker(clock: clock)
        let sampler = SystemMonitorSampler(
            now: clock.value,
            cpuReadHook: {
                let base = cpuTicks.bump(by: 5)
                return CPUTicks(user: base, system: base, nice: 0, idle: base)
            },
            coreLoadReadHook: {
                coreReads.append(CoreRead(
                    at: clock.now,
                    sleepsBefore: ticker.recordedSleepSeconds.count
                ))
                let base = coreTicks.bump(by: 5)
                return (0..<coreCount).map { _ in
                    CPUTicks(user: base, system: base, nice: 0, idle: base)
                }
            }
        )
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: clock.value
        )
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: prefs)
        defer {
            prefs.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        // Warm status-item CPU first (cores are panel-only until detail opens).
        for _ in 0..<800 {
            if store.snapshot?.cpu != nil { break }
            ticker.advanceToNextDeadline()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.cpu != nil)

        let sleepsAtOpen = ticker.recordedSleepSeconds.count
        // Formal button opens the popover — adds cpuCores and arms 1s warmup follow-up.
        statusItem.performClickForTesting()
        let content = try #require(statusItem.popoverContentViewForTesting())
        #expect(content is NSHostingView<SystemMonitorPopoverRoot>)

        for _ in 0..<800 {
            if store.snapshot?.cpuCores?.values.count == coreCount,
               store.snapshot?.states[.cpuCores] != .warmingUp
            {
                break
            }
            ticker.advanceToNextDeadline()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.cpuCores?.values.count == coreCount)
        #expect(store.snapshot?.states[.cpuCores] != .warmingUp)

        // Event-driven advance only moves the fake clock while the store is parked in sleep, so hook gaps equal the requested Duration exactly.
        // Snapshot reads first, then sleeps, so every read's stamp ≤ sleeps.count.
        let reads = coreReads.snapshot()
        let sleeps = ticker.recordedSleepSeconds
        let context = "reads=\(reads.map { ($0.at, $0.sleepsBefore) }) sleeps=\(sleeps) sleepsAtOpen=\(sleepsAtOpen)"

        // A1: baseline + value read, all after panel open (cores are panel-only).
        try #require(reads.count >= 2, "\(context)")
        let lastRead = try #require(reads.last, "\(context)")
        try #require(reads.allSatisfy { $0.sleepsBefore >= sleepsAtOpen }, "\(context)")
        try #require(
            zip(reads, reads.dropFirst()).allSatisfy { $0.sleepsBefore <= $1.sleepsBefore },
            "\(context)"
        )
        try #require(lastRead.sleepsBefore <= sleeps.count, "\(context)")

        // A2: some consecutive core-read pair is separated by exactly one 1.0s sleep
        // (the warmup follow-up wake itself produced the core read).
        let warmupPairs = zip(reads, reads.dropFirst()).filter { a, b in
            let between = sleeps[a.sleepsBefore..<b.sleepsBefore]
            return between.count == 1 && between.allSatisfy { abs($0 - 1.0) < 1e-9 }
        }
        #expect(!warmupPairs.isEmpty, "A2 expected one exact 1s sleep between core reads; \(context)")

        // A3: with event-driven advance the hook-time gap equals the Duration exactly.
        #expect(
            warmupPairs.allSatisfy { abs(($1.at - $0.at) - 1.0) < 1e-9 },
            "A3 expected exact 1s core sample gap; \(context)"
        )

        // A4: "within two seconds" — fake time slept from open to the resolving read.
        let postOpen = Array(sleeps[sleepsAtOpen..<lastRead.sleepsBefore])
        #expect(postOpen.reduce(0, +) <= 2.0 + 1e-9, "A4 budget; postOpen=\(postOpen) \(context)")
        #expect(!postOpen.contains { abs($0 - 0.5) < 1e-9 }, "A4 no 0.5s; \(context)")
        #expect(!postOpen.contains { abs($0 - 5.0) < 1e-9 }, "A4 no 5s tick; \(context)")

        // Core count must appear on the formal panel row — not store-only.
        let warming = SystemMonitorPlainText.text(for: .warmingUp, metric: .cpuCores)
        var countText: String?
        for _ in 0..<60 {
            content.layoutSubtreeIfNeeded()
            countText = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-cpuCores-count",
                in: content
            )
            if countText == "\(coreCount)" { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(countText == "\(coreCount)")
        #expect(
            AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-cpuCores-state",
                in: content
            ) != warming
        )
        // Formal nested row must be present (fixed「取樣中…」or removed row fails).
        #expect(
            AccessibilityRenderProbe.containsIdentifier("monitor-nested-cpuCores", in: content)
                || AccessibilityRenderProbe.containsIdentifier("monitor-cpuCores-count", in: content)
                || AccessibilityRenderProbe.containsIdentifier("monitor-cpuCores-bars", in: content)
                || AccessibilityRenderProbe.containsIdentifier("monitor-cpuCores-group-unknown", in: content)
                || AccessibilityRenderProbe.containsIdentifier("monitor-cpuCores-bars-unknown", in: content)
        )
    }

    @Test func cpuCoresRowShowsUnavailableTextWhenReaderFails() async throws {
        let (prefs, suite) = makePreferences(metrics: [.cpu, .cpuCores])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        prefs.panelExpanded = [.cpu]
        let expected = SystemMonitorPlainText.text(
            for: .unavailable(.readerFailed),
            metric: .cpuCores
        )
        let warming = SystemMonitorPlainText.text(for: .warmingUp, metric: .cpuCores)

        let clock = MutableClock(0)
        let sampler = SystemMonitorSampler(
            now: clock.value,
            cpuReadHook: { CPUTicks(user: 10, system: 10, nice: 0, idle: 10) },
            coreLoadReadHook: { nil }
        )
        let ticker = ClockBoundTicker(clock: clock)
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: clock.value
        )
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let statusItem = SystemMonitorStatusItemController(hosting: NSStatusBarHosting())
        statusItem.attach(store: store, preferences: prefs)
        defer {
            prefs.statusItem.enabled = false
            statusItem.preferencesChanged()
        }
        statusItem.preferencesChanged()
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        // Formal button opens the panel; reader-nil must surface unavailable copy.
        statusItem.performClickForTesting()
        let content = try #require(statusItem.popoverContentViewForTesting())
        #expect(content is NSHostingView<SystemMonitorPopoverRoot>)
        for step in 0..<800 {
            if store.snapshot?.states[.cpuCores] == .unavailable(.readerFailed) { break }
            clock.now = Double(step) * 0.25
            ticker.releaseDue()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.states[.cpuCores] == .unavailable(.readerFailed))

        // Read unavailable copy from the formal popover tree — not a separately mounted row.
        var stateText: String?
        for _ in 0..<60 {
            content.layoutSubtreeIfNeeded()
            stateText = AccessibilityRenderProbe.textFieldStringValue(
                forIdentifier: "monitor-cpuCores-state",
                in: content
            )
            if stateText == expected { break }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(stateText == expected)
        #expect(stateText != warming)
        #expect(store.snapshot?.states[.cpuCores] == .unavailable(.readerFailed))
    }

    @Test func memoryPressurePrefersDispatchEventOverSysctl() async {
        MemoryPressureMonitor.shared.resetForTesting()
        defer { MemoryPressureMonitor.shared.resetForTesting() }

        let (prefs, suite) = makePreferences(metrics: [.memory])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.memory]
        )
        // Sysctl reports normal; Dispatch event reports critical — snapshot must show critical.
        let sampler = SystemMonitorSampler(
            now: { 0 },
            memoryReadHook: {
                MemoryUsage(
                    totalBytes: 100,
                    usedBytes: 40,
                    compressedBytes: 0,
                    swapUsedBytes: 0,
                    pressure: .normal,
                    availablePercent: 59
                )
            },
            memoryPressureReader: SystemMemoryPressureReader(readHook: {
                SystemMemoryPressureReading(level: .normal, availablePercent: 59)
            })
        )
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        MemoryPressureMonitor.shared.report(.critical)
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        for _ in 0..<500 {
            if store.snapshot?.memory?.pressure != nil { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.memory?.pressure == .critical)
    }

    @Test func memoryPressureNilWhenSysctlFailsAndNoEvent() async {
        MemoryPressureMonitor.shared.resetForTesting()
        defer { MemoryPressureMonitor.shared.resetForTesting() }

        let (prefs, suite) = makePreferences(metrics: [.memory])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.memory]
        )
        let sampler = SystemMonitorSampler(
            now: { 0 },
            memoryReadHook: {
                MemoryUsage(
                    totalBytes: 100,
                    usedBytes: 40,
                    compressedBytes: 0,
                    swapUsedBytes: 0
                )
            },
            memoryPressureReader: SystemMemoryPressureReader(readHook: { nil })
        )
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { _ in try await Task.sleep(for: .seconds(60)) },
            now: { 0 }
        )
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        for _ in 0..<500 {
            if store.snapshot?.memory != nil { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(store.snapshot?.memory != nil)
        #expect(store.snapshot?.memory?.pressure == nil)
    }

    @Test func disabledDoesNotSampleWhenMenuOpens() async {
        let (prefs, suite) = makePreferences(enabled: false)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { _ in try await Task.sleep(for: .seconds(60)) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(store.isSampling == false)
        #expect(await sampler.callNames().isEmpty)
    }

    @Test func enabledOpenExpandedStartsWithResetThenSample() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        let calls = await sampler.callNames()
        #expect(calls.first == "reset")
        #expect(calls.count >= 2)
        #expect(calls[1].contains("sample(sources:"))
        #expect(calls[1].contains("disk"))
        #expect(calls[1].contains("fast"))
        #expect(calls[1].contains("power"))
        #expect(calls[1].contains("fast:2"))
        #expect(store.isSampling)
    }

    @Test func closingDetailStopsAndClearsSnapshot() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        let before = await sampler.callNames().count

        store.statusItemDetailChanged(open: false)
        #expect(store.isSampling == false)
        #expect(store.snapshot == nil)

        ticker.releaseOne()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await sampler.callNames().count == before)
    }

    @Test func closingMenuStopsSampling() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        store.statusItemDetailChanged(open: false)
        #expect(store.isSampling == false)
        #expect(store.snapshot == nil)
    }

    @Test func allMetricsDisabledDoesNotSample() async {
        let (prefs, suite) = makePreferences(metrics: [])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { _ in try await Task.sleep(for: .seconds(60)) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(store.isSampling == false)
        #expect(await sampler.callNames().isEmpty)
    }

    @Test func inFlightSampleIsDroppedAfterMenuCloses() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        await sampler.setHoldNextSample(true)
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        store.statusItemDetailChanged(open: false)
        #expect(store.snapshot == nil)
        await sampler.releaseSample()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(store.snapshot == nil)
        let after = await sampler.callNames().count
        ticker.releaseOne()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await sampler.callNames().count == after)
    }

    @Test func reopeningDetailResetsAndSamplesDiskAgain() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        store.statusItemDetailChanged(open: false)
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 4)
        let calls = await sampler.callNames()
        let resets = calls.filter { $0 == "reset" }
        #expect(resets.count >= 2)
        #expect(calls.last?.contains("disk") == true)
    }

    @Test func changingIntervalRestartsLoop() async {
        // Detail open/close drives automatic 5→2→5 s period switches while
        // keeping sampler baselines (only idle→active / SMC stop resets).
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu, .memory]
        )
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        await waitFor(sampler, callCount: 2)
        let afterItem = await sampler.callNames()
        #expect(afterItem.contains(where: { $0.contains("fast:5") }))

        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 3)
        let afterDetail = await sampler.callNames()
        #expect(afterDetail.contains(where: { $0.contains("fast:2") }))
        #expect(afterDetail.filter { $0 == "reset" }.count == 1)

        store.statusItemDetailChanged(open: false)
        await waitFor(sampler, callCount: 4)
        let afterClose = await sampler.callNames()
        #expect(afterClose.contains(where: { $0.contains("fast:5") }))
        #expect(afterClose.filter { $0 == "reset" }.count == 1)
    }

    @Test func memoryOnlyDisclosureNeverRequestsProcessScanAndCollapseClearsRankings() async {
        let (prefs, suite) = makePreferences(metrics: [.memory, .processes])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.panelExpanded = [.memory]
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs, sampler: sampler, sleep: { try await ticker.sleep($0) }, now: { 0 }
        )
        defer { store.statusItemDetailChanged(open: false) }
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        #expect(await sampler.recordedRequests().allSatisfy { !$0.sources.contains(.processes) })

        prefs.panelExpanded.insert(.processes)
        await sampler.setSampleResult(SystemMonitorPartial(
            processRankings: .sampled(ProcessRankings(disk: .noActivity)),
            taskCounts: .sampled(SystemTaskCounts(threads: 900, tasks: 350))
        ))
        store.preferencesChanged()
        await waitFor(sampler, callCount: 3)
        #expect(await sampler.recordedRequests().last?.sources.contains(.processes) == true)
        #expect(store.snapshot?.processRankings?.disk == .noActivity)
        #expect(store.history.short[.processCount]?.orderedValues().last == 350)

        prefs.panelExpanded.remove(.processes)
        store.preferencesChanged()
        #expect(store.snapshot?.processRankings == nil)
        #expect(store.snapshot?.taskCounts?.tasks == 350)
    }

    @Test func disablingGPUClearsSnapshotField() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        #expect(store.snapshot?.gpu != nil)

        var metrics = prefs.configuration.enabledMetrics
        metrics.remove(.gpu)
        prefs.configuration = SystemMonitorConfiguration(
            enabledMetrics: metrics
        )
        store.preferencesChanged()
        // Metric-only plan change retains baselines and clears via retaining().
        #expect(store.snapshot?.gpu == nil)
        #expect(await sampler.callNames().filter { $0 == "reset" }.count == 1)
    }

    @Test func emptyDueDoesNotCallSample() async {
        let (prefs, suite) = makePreferences(metrics: [.disk])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let clock = MutableClock(0)
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { clock.value() }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2) // reset + first sample (disk due)
        let before = await sampler.callNames().count
        clock.now = 2
        ticker.releaseOne()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await sampler.callNames().count == before)
    }

    @Test func identicalPlanDoesNotRestart() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        store.preferencesChanged()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await sampler.callNames().filter { $0 == "reset" }.count == 1)
    }

    @Test(arguments: [true, false])
    func powerTickCarriesBatteryDisclosureDemand(_ expanded: Bool) async {
        let (prefs, suite) = makePreferences(metrics: [.battery])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.panelExpanded = expanded ? [.battery] : []
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        defer { store.statusItemDetailChanged(open: false) }
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        let request = await sampler.recordedRequests().first
        #expect(request?.sources == [.power])
        #expect(request?.periods[.power] == SystemMonitorCadence.powerPeriod)
        #expect(request?.readsPowerAdapter == expanded)
    }

    @Test func smcEnabledSchedulesSMCSource() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        let calls = await sampler.callNames()
        #expect(calls.contains(where: { $0.contains("smc") }))
    }

    @Test func idleMenuClosingSMCToggleCallsStopSMC() async {
        let (prefs, suite) = makePreferences(enabled: true)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await Task.sleep(for: $0) },
            now: { 0 }
        )
        // Menu closed → idle; flipping smc off must still stop.
        prefs.smcEnabled = false
        store.preferencesChanged()
        await waitFor(sampler, callCount: 1)
        #expect(await sampler.callNames().contains("stopSMC"))
    }

    @Test func activeSMCToggleOffStopsAndDropsSource() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        prefs.smcEnabled = false
        store.preferencesChanged()
        await waitFor(sampler, callCount: 4)
        let calls = await sampler.callNames()
        #expect(calls.contains("stopSMC"))
        #expect(calls.last?.contains("smc") != true)
    }

    @Test func falseToTrueDoesNotStopSMC() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        prefs.smcEnabled = true
        store.preferencesChanged()
        await waitFor(sampler, callCount: 4)
        #expect(await sampler.callNames().contains("stopSMC") == false)
    }

    @Test func moduleDisableStopsSMC() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        prefs.enabled = false
        store.preferencesChanged()
        await waitFor(sampler, callCount: 3)
        #expect(await sampler.callNames().contains("stopSMC"))
    }

    @Test func rapidSMCOffOnStopsBeforeReset() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        prefs.smcEnabled = false
        store.preferencesChanged()
        prefs.smcEnabled = true
        store.preferencesChanged()
        await waitFor(sampler, callCount: 5)
        let calls = await sampler.callNames()
        let stopIndex = calls.firstIndex(of: "stopSMC")
        let laterResets = calls.enumerated().compactMap { index, name -> Int? in
            guard name == "reset", let stopIndex, index > stopIndex else { return nil }
            return index
        }
        #expect(stopIndex != nil)
        #expect(!laterResets.isEmpty)
        if let stopIndex, let resetAfter = laterResets.first {
            #expect(resetAfter > stopIndex)
            let sampleAfter = calls.enumerated().first {
                $0.offset > resetAfter && $0.element.contains("smc")
            }
            #expect(sampleAfter != nil)
        }
    }

    @Test func historyOnlyAppendsDueSources() async {
        let (prefs, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.statusItem = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemVisibilityChanged(visible: true, occluded: false)
        await waitFor(sampler, callCount: 2)
        // The fake partial carries disk/power values, but only `.fast` was due:
        // retained slow series must not be rewritten on a fast tick.
        #expect(store.history.short[.cpu]?.nonNilCount == 1)
        #expect(store.history.short[.diskFree]?.nonNilCount == 0)
        #expect(store.history.short[.battery]?.nonNilCount == 0)
    }

    @Test func lastSMCConsumerLeavingStopsSession() async {
        let (prefs, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        #expect(await sampler.callNames().contains(where: { $0.contains("smc") }))
        store.statusItemDetailChanged(open: false)
        for _ in 0..<200 {
            if await sampler.callNames().contains("stopSMC") { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(await sampler.callNames().contains("stopSMC"))
    }

    @Test func peerSummaryPollOnlyWhenMenuExpandedAndShowEnabled() async {
        let (prefs, suite) = makePreferences()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.showPeerSummaries = true
        var requests = 0
        let sampler = FakeSystemMonitorSampler()
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.attachPeerSummaryRequester { requests += 1 }
        #expect(requests == 0)
        store.statusItemDetailChanged(open: true)
        #expect(requests == 1)
        prefs.showPeerSummaries = false
        store.preferencesChanged()
        let before = requests
        ticker.releaseOne()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(requests == before)
        prefs.showPeerSummaries = true
        store.preferencesChanged()
        #expect(requests == before + 1)
    }

    @Test func unavailableSMCStopsScheduling() async {
        let (prefs, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        prefs.smcEnabled = true
        let sampler = FakeSystemMonitorSampler()
        await sampler.setSampleResult(SystemMonitorPartial(
            cpu: .sampled(1),
            smc: .sampled(.unavailable(.openFailed))
        ))
        let ticker = ControllableTicker()
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: sampler,
            sleep: { try await ticker.sleep($0) },
            now: { 0 }
        )
        store.statusItemDetailChanged(open: true)
        await waitFor(sampler, callCount: 2)
        #expect(store.smcUnavailable == true)
        let afterUnavailable = await sampler.callNames().count
        ticker.releaseOne()
        try? await Task.sleep(for: .milliseconds(40))
        let later = Array(await sampler.callNames().dropFirst(afterUnavailable))
        #expect(later.contains(where: { $0.contains("smc") }) != true)
    }

    @Test("ST-1 CPU hysteresis through store statusLevels")
    func st1CPUHysteresisStatusLevels() {
        let (prefs, suite) = makePreferences(metrics: [.cpu])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: FakeSystemMonitorSampler()
        )
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 61))
        #expect(store.statusLevels.cpu == .caution)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 57))
        #expect(store.statusLevels.cpu == .caution)
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(cpu: 54.9))
        #expect(store.statusLevels.cpu == .normal)
        store.replaceSnapshotForTesting(nil)
        #expect(store.statusLevels.cpu == .unavailable)
    }

    @Test("ST-2 memory pressure warning maps to caution")
    func st2MemoryPressureWarning() {
        let (prefs, suite) = makePreferences(metrics: [.memory])
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = SystemMonitorStore(
            preferences: prefs,
            sampler: FakeSystemMonitorSampler()
        )
        store.replaceSnapshotForTesting(SystemMonitorSnapshot(
            memory: MemoryUsage(
                totalBytes: 100,
                usedBytes: 20,
                compressedBytes: 0,
                swapUsedBytes: 0,
                pressure: .warning
            )
        ))
        #expect(store.statusLevels.memory == .caution)
    }
}
