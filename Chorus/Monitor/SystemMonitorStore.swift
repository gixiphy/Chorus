import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class SystemMonitorStore {
    private(set) var snapshot: SystemMonitorSnapshot?
    /// In-memory 24h sparklines; cleared on process restart.
    private(set) var history = SystemMonitorHistory()
    private(set) var isSampling = false
    /// UI flag: SMC failed for this run; Cadence omits `.smc` until stop/retry.
    private(set) var smcUnavailable = false

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var currentPlan: SystemMonitorPlan = .idle
    @ObservationIgnored private var lastRead: [SystemMonitorSource: Double] = [:]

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

    /// Test seam: replace the live snapshot without waiting for a sampler tick.
    func replaceSnapshotForTesting(_ value: SystemMonitorSnapshot?) {
        snapshot = value
        if let value {
            history.append(value)
        }
    }

    func preferencesChanged() {
        let smcNow = preferences.smcEnabled
        let enabledNow = preferences.enabled
        let shouldStopSMC =
            (lastSMCEnabled && !smcNow) || (lastModuleEnabled && !enabledNow)
        if shouldStopSMC {
            smcUnavailable = false
            if var snap = snapshot {
                snap.smc = nil
                snap.smcUnavailable = nil
                snapshot = snap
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
            statusItemMetrics: Set(preferences.statusItem.metrics),
            smcEnabled: preferences.smcEnabled,
            smcBlocked: smcUnavailable,
            statusItemDetailOpen: statusItemDetailOpen,
            desktopWidgetVisible: desktopWidgetVisible,
            desktopWidgetMetrics: Set(preferences.desktopWidget.metrics)
        )
    }

    private func reevaluate() {
        let newPlan = SystemMonitorCadence.plan(cadenceInputs())
        let retainedMetrics = retainedMetrics(for: newPlan)

        if newPlan == currentPlan, loopTask != nil || newPlan == .idle {
            snapshot = snapshot?.retaining(retainedMetrics)
            return
        }

        generation &+= 1
        loopTask?.cancel()
        loopTask = nil
        lastRead = [:]
        currentPlan = newPlan

        switch newPlan {
        case .idle:
            snapshot = nil
            isSampling = false
        case .active(let schedule):
            isSampling = true
            snapshot = snapshot?.retaining(retainedMetrics)
            let token = generation
            loopTask = Task { [weak self] in
                guard let self else { return }
                await self.smcStopTask?.value
                await self.sampler.reset()
                while !Task.isCancelled, self.generation == token {
                    let t = self.now()
                    let due = schedule.due(now: t, lastRead: self.lastRead)
                    if !due.isEmpty {
                        let partial = await self.sampler.sample(
                            SystemMonitorRequest(
                                sources: due,
                                metrics: schedule.metrics,
                                interval: schedule.interval,
                                periods: schedule.periods
                            )
                        )
                        guard !Task.isCancelled, self.generation == token else { return }
                        var merged = (self.snapshot ?? .empty).merging(partial)
                        // Prefer Dispatch memory-pressure events, then sysctl (already on
                        // partial.memory), else leave nil.
                        if var memory = merged.memory {
                            let dispatchLevel = MemoryPressureMonitor.shared.level
                            // Dispatch source may still be at default .normal before any event;
                            // only override when the monitor has observed a real event OR
                            // pressure is still nil (fill from Dispatch effective level).
                            if memory.pressure == nil {
                                memory.pressure = Self.mapPressure(dispatchLevel)
                            }
                            // availablePercent stays from sysctl when sampler set it.
                            merged.memory = memory
                        }
                        self.snapshot = merged
                        self.history.append(merged)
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
                    do {
                        try await self.sleep(.seconds(schedule.tick))
                    } catch {
                        return
                    }
                    guard self.generation == token else { return }
                }
            }
        }
    }

    private func retainedMetrics(for plan: SystemMonitorPlan) -> Set<SystemMonitorMetric> {
        switch plan {
        case .idle:
            var metrics = preferences.configuration.enabledMetrics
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
