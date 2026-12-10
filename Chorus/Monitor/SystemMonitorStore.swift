import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class SystemMonitorStore {
    private(set) var snapshot: SystemMonitorSnapshot?
    /// Resolved CPU / GPU / memory / disk tints with hysteresis (single source for menu bar + panel).
    private(set) var statusLevels = SystemMonitorStatusLevels()
    /// In-memory 24h sparklines; cleared on process restart.
    private(set) var history = SystemMonitorHistory()
    private(set) var isSampling = false
    /// UI flag: SMC failed for this run; Cadence omits `.smc` until stop/retry.
    private(set) var smcUnavailable = false

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var currentPlan: SystemMonitorPlan = .idle
    @ObservationIgnored private var lastRead: [SystemMonitorSource: Double] = [:]
    @ObservationIgnored private var lastPlanLogAt: Double = 0
    @ObservationIgnored private var statusLevelTracker = SystemMonitorStatusLevelTracker()

    @ObservationIgnored private let preferences: SystemMonitorPreferences
    @ObservationIgnored private let sampler: any SystemMonitorSampling
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Double
    @ObservationIgnored private var menuOpen = false
    @ObservationIgnored private var statusItemVisible = false
    @ObservationIgnored private var statusItemOccluded = false
    @ObservationIgnored private var statusItemDetailOpen = false
    @ObservationIgnored private var desktopWidgetVisible = false
    @ObservationIgnored private var lastSMCEnabled: Bool
    @ObservationIgnored private var lastModuleEnabled: Bool
    /// After SMC (or module) stop, the next active loop must `reset()` once baselines are safe again.
    @ObservationIgnored private var pendingFullReset = false
    @ObservationIgnored private var pendingProcessReset = false
    @ObservationIgnored private var smcStopTask: Task<Void, Never>?
    @ObservationIgnored private var requestPeerSummaries: (() -> Void)?
    @ObservationIgnored private var peerPollTask: Task<Void, Never>?

    init(
        preferences: SystemMonitorPreferences,
        sampler: any SystemMonitorSampling,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.preferences = preferences
        self.sampler = sampler
        self.sleep = sleep
        self.now = now
        self.lastSMCEnabled = preferences.smcEnabled
        self.lastModuleEnabled = preferences.enabled
    }

    /// Assigns `snapshot` and refreshes hysteresis-backed `statusLevels`.
    /// Used instead of `didSet` because `@Observable` tracked properties reject property observers.
    private func setSnapshot(_ value: SystemMonitorSnapshot?) {
        snapshot = value
        statusLevels = statusLevelTracker.update(value)
    }

    /// Inject peer-summary requester (does not sample local metrics).
    func attachPeerSummaryRequester(_ request: @escaping () -> Void) {
        requestPeerSummaries = request
        updatePeerPoll()
    }

    func menuVisibilityChanged(_ open: Bool) {
        menuOpen = open
        reevaluate()
        updatePeerPoll()
    }

    func statusItemVisibilityChanged(visible: Bool, occluded: Bool) {
        statusItemVisible = visible
        statusItemOccluded = occluded
        reevaluate()
    }

    func statusItemDetailChanged(open: Bool) {
        statusItemDetailOpen = open
        reevaluate()
        updatePeerPoll()
    }

    func desktopWidgetVisibilityChanged(_ visible: Bool) {
        desktopWidgetVisible = visible
        reevaluate()
    }

    /// When true, sampling / snapshot seams no longer append into sparkline history.
    @ObservationIgnored private(set) var historyFrozenForTesting = false

    /// Test seam: replace the live snapshot without waiting for a sampler tick.
    func replaceSnapshotForTesting(_ value: SystemMonitorSnapshot?) {
        setSnapshot(value)
        if let value, !historyFrozenForTesting {
            history.append(value)
        }
    }

    /// Test seam: replace sparkline history without appending another snapshot sample.
    /// Freezes further history appends so dense/empty fixtures stay stable under Observation.
    func replaceHistoryForTesting(_ value: SystemMonitorHistory) {
        history = value
        historyFrozenForTesting = true
    }

    /// Test seam: inspect the cadence plan after visibility / preference changes.
    var currentPlanForTesting: SystemMonitorPlan { currentPlan }

    func preferencesChanged() {
        let smcNow = preferences.smcEnabled
        let enabledNow = preferences.enabled
        let shouldStopSMC =
            (lastSMCEnabled && !smcNow) || (lastModuleEnabled && !enabledNow)
        if shouldStopSMC {
            smcUnavailable = false
            pendingFullReset = true
            if var snap = snapshot {
                snap.smc = nil
                snap.smcUnavailable = nil
                setSnapshot(snap)
            }
            smcStopTask = Task { await sampler.stopSMC() }
        }
        lastSMCEnabled = smcNow
        lastModuleEnabled = enabledNow
        reevaluate()
        updatePeerPoll()
    }

    private func updatePeerPoll() {
        // b144: peer poll only while the status-item panel is open (main menu gone).
        let shouldPoll =
            preferences.enabled
            && statusItemDetailOpen
            && preferences.showPeerSummaries
        if shouldPoll {
            if peerPollTask == nil {
                requestPeerSummaries?()
                peerPollTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do {
                            try await self?.sleep(.seconds(10))
                        } catch {
                            return
                        }
                        guard let self, !Task.isCancelled else { return }
                        self.requestPeerSummaries?()
                    }
                }
            }
        } else {
            peerPollTask?.cancel()
            peerPollTask = nil
        }
    }

    private func cadenceInputs() -> SystemMonitorCadenceInputs {
        SystemMonitorCadenceInputs(
            enabled: preferences.enabled,
            menuOpen: menuOpen,
            sectionExpanded: preferences.sectionExpanded,
            configuration: preferences.configuration,
            statusItemEnabled: preferences.statusItem.enabled,
            statusItemVisible: statusItemVisible,
            statusItemOccluded: statusItemOccluded,
            statusItemMetrics: preferences.statusItem.requiredMetrics,
            smcEnabled: preferences.smcEnabled,
            smcBlocked: smcUnavailable,
            statusItemDetailOpen: statusItemDetailOpen,
            desktopWidgetVisible: desktopWidgetVisible,
            desktopWidgetMetrics: Set(preferences.desktopWidget.metrics),
            detailExpanded: preferences.panelExpanded
        )
    }

    private static let rateMetrics: Set<SystemMonitorMetric> = [
        .cpu, .network, .cpuCores, .diskIO,
    ]

    private func reevaluate() {
        let newPlan = SystemMonitorCadence.plan(cadenceInputs())
        let retainedMetrics = retainedMetrics(for: newPlan)

        if newPlan == currentPlan, loopTask != nil || newPlan == .idle {
            retainSnapshot(retainedMetrics, plan: newPlan)
            return
        }

        let previousPlan = currentPlan
        let previousMetrics: Set<SystemMonitorMetric> = {
            if case .active(let schedule) = previousPlan { return schedule.metrics }
            return []
        }()
        let nextMetrics: Set<SystemMonitorMetric> = {
            if case .active(let schedule) = newPlan { return schedule.metrics }
            return []
        }()
        let addedRateMetrics = nextMetrics.subtracting(previousMetrics).intersection(Self.rateMetrics)
        let previousPeriods: [SystemMonitorSource: Double]? = {
            if case .active(let schedule) = previousPlan { return schedule.periods }
            return nil
        }()
        let nextPeriods: [SystemMonitorSource: Double]? = {
            if case .active(let schedule) = newPlan { return schedule.periods }
            return nil
        }()
        let periodsChanged =
            previousPeriods != nil && nextPeriods != nil && previousPeriods != nextPeriods
        let needsFullReset: Bool = {
            switch (previousPlan, newPlan) {
            case (.idle, .active):
                return true
            case (.active, .idle):
                return false
            case (.active, .active):
                // Metric add/remove keeps baselines; sample() drops unused ones.
                // SMC/module stop arms pendingFullReset for the next active loop.
                return pendingFullReset
            case (.idle, .idle):
                return false
            }
        }()

        // Last SMC consumer gone: stop the session after the old loop ends
        // (the new loop awaits `smcStopTask` before sampling again).
        let previousSources: Set<SystemMonitorSource> = {
            if case .active(let schedule) = previousPlan { return schedule.sources }
            return []
        }()
        let nextSources: Set<SystemMonitorSource> = {
            if case .active(let schedule) = newPlan { return schedule.sources }
            return []
        }()
        if nextSources.contains(.processes), !previousSources.contains(.processes) {
            pendingProcessReset = true
            lastRead.removeValue(forKey: .processes)
        }
        if previousSources.contains(.smc), !nextSources.contains(.smc) {
            smcStopTask = Task { await sampler.stopSMC() }
        }

        generation &+= 1
        let previousLoop = loopTask
        loopTask?.cancel()
        loopTask = nil
        // Keep lastRead across metric-only plan changes so steady sources don't
        // all fire at once; clear when leaving/entering idle, on period change,
        // or when a rate metric was just added (needs an immediate warmup tick).
        if case .idle = previousPlan { lastRead = [:] }
        if case .idle = newPlan { lastRead = [:] }
        if periodsChanged || needsFullReset { lastRead = [:] }
        if !addedRateMetrics.isEmpty {
            lastRead.removeValue(forKey: .fast)
        }
        currentPlan = newPlan
        logPlanRestart(newPlan)

        switch newPlan {
        case .idle:
            setSnapshot(nil)
            isSampling = false
            // Still drain the previous loop so a mid-flight sample cannot
            // mutate baselines / snapshot after we cleared them.
            if previousLoop != nil {
                Task { _ = await previousLoop?.value }
            }
        case .active(let schedule):
            isSampling = true
            retainSnapshot(retainedMetrics, plan: newPlan)
            // Seed survives the await below if another MainActor turn clears
            // `snapshot` (idle) before the first sample merges.
            let seedSnapshot = snapshot
            let token = generation
            // Fixed for this generation; do not rebuild per tick.
            let periods = schedule.periods
            let tick = schedule.tick
            let warmupNeeded = needsFullReset || !addedRateMetrics.isEmpty || periodsChanged
            loopTask = Task { [weak self] in
                guard let self else { return }
                // Sampler baselines are not actor-isolated; wait for the
                // cancelled loop so two sample() calls never interleave.
                _ = await previousLoop?.value
                await self.smcStopTask?.value
                if needsFullReset {
                    self.pendingProcessReset = false
                    await self.sampler.reset()
                    self.pendingFullReset = false
                } else if self.pendingProcessReset, !Task.isCancelled, self.generation == token {
                    self.pendingProcessReset = false
                    await self.sampler.resetProcessBaseline()
                }
                var pendingWarmupFollowUp = warmupNeeded
                while !Task.isCancelled, self.generation == token {
                    let t = self.now()
                    let due = schedule.due(now: t, lastRead: self.lastRead)
                    if !due.isEmpty {
                        let partial = await self.sampler.sample(
                            SystemMonitorRequest(
                                sources: due,
                                metrics: schedule.metrics,
                                periods: periods,
                                readsPowerAdapter: schedule.readsPowerAdapter
                            )
                        )
                        guard !Task.isCancelled, self.generation == token else { return }
                        // Render fixtures pin both history and snapshot; live samples
                        // must not widen/narrow headlines between baseline and dense.
                        if self.historyFrozenForTesting {
                            for source in due {
                                self.lastRead[source] = t
                            }
                        } else {
                            var merged = (self.snapshot ?? seedSnapshot ?? .empty).merging(partial)
                            // Plan §1.3: Dispatch event → sysctl → nil.
                            // Never fill governor's initial .normal when no event was received.
                            if var memory = merged.memory {
                                if MemoryPressureMonitor.shared.hasReceivedEvent {
                                    memory.pressure = Self.mapPressure(
                                        MemoryPressureMonitor.shared.level
                                    )
                                }
                                // Else keep sampler/sysctl pressure, or leave nil.
                                merged.memory = memory
                            }
                            self.setSnapshot(merged)
                            self.history.append(merged, sources: due)
                            for source in due {
                                self.lastRead[source] = t
                            }
                            if case .sampled(let status) = partial.smc,
                               case .unavailable? = status {
                                self.smcUnavailable = true
                                self.reevaluate()
                                return
                            }
                        }
                    }
                    let sleepSeconds: Double
                    if pendingWarmupFollowUp, due.contains(.fast) {
                        sleepSeconds = schedule.warmupFollowUp
                        pendingWarmupFollowUp = false
                        // Drop the just-written fast stamp so the 1s wake
                        // schedules another fast sample — not a full period nap.
                        self.lastRead.removeValue(forKey: .fast)
                    } else {
                        sleepSeconds = tick
                    }
                    do {
                        try await self.sleep(.seconds(sleepSeconds))
                    } catch {
                        return
                    }
                    guard self.generation == token else { return }
                }
            }
        }
    }

    private func logPlanRestart(_ plan: SystemMonitorPlan) {
        let t = now()
        guard t - lastPlanLogAt >= 10 else { return }
        lastPlanLogAt = t
        switch plan {
        case .idle:
            DiagnosticLog.shared.write(
                level: .info,
                category: "monitor",
                message: "plan restart gen=\(generation) idle"
            )
        case .active(let schedule):
            let metrics = schedule.metrics.map(\.rawValue).sorted().joined(separator: ",")
            let fast = schedule.fastPeriodOverride ?? SystemMonitorCadence.detailFastPeriod
            DiagnosticLog.shared.write(
                level: .info,
                category: "monitor",
                message: "plan restart gen=\(generation) metrics=\(metrics) fast=\(fast)s"
            )
        }
    }

    private func retainSnapshot(_ metrics: Set<SystemMonitorMetric>, plan: SystemMonitorPlan) {
        var retained = snapshot?.retaining(metrics)
        if case .active(let schedule) = plan, !schedule.sources.contains(.processes) {
            retained?.processRankings = nil
        }
        setSnapshot(retained)
    }

    private func retainedMetrics(for plan: SystemMonitorPlan) -> Set<SystemMonitorMetric> {
        switch plan {
        case .idle:
            var metrics = preferences.configuration.enabledMetrics
            // Legacy cpuCores prefs must not retain per-core samples while idle.
            metrics.remove(.cpuCores)
            if preferences.smcEnabled, !smcUnavailable {
                metrics.insert(.temperatures)
                metrics.insert(.fans)
            }
            return metrics
        case .active(let schedule):
            return schedule.metrics
        }
    }

    private static func mapPressure(_ level: MemoryPressureMonitor.Level) -> MemoryPressureLevel {
        switch level {
        case .normal: return .normal
        case .warning: return .warning
        case .critical: return .critical
        }
    }
}
