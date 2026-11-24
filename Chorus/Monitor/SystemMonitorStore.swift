import ChorusCore
import Foundation
import Observation

@MainActor
@Observable
final class SystemMonitorStore {
    private(set) var snapshot: SystemMonitorSnapshot?
    private(set) var isSampling = false

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var currentPlan: SystemMonitorPlan = .idle
    @ObservationIgnored private var lastRead: [SystemMonitorSource: Double] = [:]

    @ObservationIgnored private let preferences: SystemMonitorPreferences
    @ObservationIgnored private let sampler: any SystemMonitorSampling
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Double
    @ObservationIgnored private var menuOpen = false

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
    }

    func menuVisibilityChanged(_ open: Bool) {
        menuOpen = open
        reevaluate()
    }

    func preferencesChanged() {
        reevaluate()
    }

    private func cadenceInputs() -> SystemMonitorCadenceInputs {
        SystemMonitorCadenceInputs(
            enabled: preferences.enabled,
            menuOpen: menuOpen,
            sectionExpanded: preferences.sectionExpanded,
            configuration: preferences.configuration
        )
    }

    private func reevaluate() {
        let newPlan = SystemMonitorCadence.plan(cadenceInputs())
        let enabledMetrics = preferences.configuration.enabledMetrics

        if newPlan == currentPlan, loopTask != nil || newPlan == .idle {
            snapshot = snapshot?.retaining(enabledMetrics)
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
            snapshot = snapshot?.retaining(enabledMetrics)
            let token = generation
            loopTask = Task { [weak self] in
                guard let self else { return }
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
                        self.snapshot = (self.snapshot ?? .empty).merging(partial)
                        for source in due {
                            self.lastRead[source] = t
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
}
