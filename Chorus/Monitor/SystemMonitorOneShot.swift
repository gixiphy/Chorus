import ChorusCore
import Foundation

actor SystemMonitorOneShot {
    private let sampler: SystemMonitorSampling
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Double

    private var inFlight: [Set<SystemMonitorMetric>: Task<SystemStatsReport, Never>] = [:]
    private var cache: [Set<SystemMonitorMetric>: (report: SystemStatsReport, at: Double)] = [:]

    init(
        sampler: SystemMonitorSampling = SystemMonitorSampler(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.sampler = sampler
        self.sleep = sleep
        self.now = now
    }

    func report(metrics: Set<SystemMonitorMetric>) async -> SystemStatsReport {
        let sanitized = Self.sanitize(metrics)
        if let cached = cache[sanitized], now() - cached.at <= 2 {
            return cached.report
        }
        if let existing = inFlight[sanitized] {
            return await existing.value
        }

        let task = Task { [sanitized] in
            await self.sampleFresh(metrics: sanitized)
        }
        inFlight[sanitized] = task
        let report = await task.value
        inFlight[sanitized] = nil
        cache[sanitized] = (report, now())
        return report
    }

    private func sampleFresh(metrics: Set<SystemMonitorMetric>) async -> SystemStatsReport {
        await sampler.reset()
        let sources = Self.sources(for: metrics)
        var periods: [SystemMonitorSource: Double] = [:]
        for source in sources {
            periods[source] = source == .fast ? 1 : SystemMonitorSchedule(
                sources: [source],
                metrics: metrics,
                interval: .one
            ).period(of: source)
        }
        if sources.contains(.fast) {
            periods[.fast] = 1
        }

        let firstRequest = SystemMonitorRequest(
            sources: sources,
            metrics: metrics,
            interval: .one,
            periods: periods
        )
        var snapshot = SystemMonitorSnapshot.empty.merging(await sampler.sample(firstRequest))

        if sources.contains(.fast) {
            try? await sleep(.seconds(1))
            let second = SystemMonitorRequest(
                sources: [.fast],
                metrics: metrics.intersection([.cpu, .gpu, .memory, .network, .cpuCores, .diskIO]),
                interval: .one,
                periods: [.fast: 1]
            )
            if !second.metrics.isEmpty {
                snapshot = snapshot.merging(await sampler.sample(second))
            }
        }

        return SystemStatsReport(snapshot: snapshot, metrics: metrics).filtered(to: metrics)
    }

    static func sanitize(_ metrics: Set<SystemMonitorMetric>) -> Set<SystemMonitorMetric> {
        metrics.subtracting([.processes, .temperatures, .fans])
    }

    static func sources(for metrics: Set<SystemMonitorMetric>) -> Set<SystemMonitorSource> {
        var sources = Set<SystemMonitorSource>()
        if metrics.contains(where: { [.cpu, .gpu, .memory, .network, .cpuCores, .diskIO].contains($0) }) {
            sources.insert(.fast)
        }
        if metrics.contains(.battery) || metrics.contains(.thermal) {
            sources.insert(.power)
        }
        if metrics.contains(.disk) {
            sources.insert(.disk)
        }
        if metrics.contains(.batteryHealth) {
            sources.insert(.batteryHealth)
        }
        if metrics.contains(.wifiSignal) {
            sources.insert(.wifi)
        }
        return sources
    }

    static func statsResponse(
        enabled: Bool,
        report: SystemStatsReport
    ) -> AutomationHTTPTransport.Response {
        guard enabled else {
            return .init(
                status: 409,
                json: AutomationHTTPTransport.errorJSON("monitor_disabled", "系統狀態模組未開啟")
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(report),
              let json = String(data: data, encoding: .utf8)
        else {
            return .init(
                status: 500,
                json: AutomationHTTPTransport.errorJSON("encodeFailed", "無法編碼系統狀態")
            )
        }
        return .init(status: 200, json: json)
    }
}

extension AppState {
    func systemStatsResponse() async -> AutomationHTTPTransport.Response {
        let enabled = systemMonitorPreferences.enabled
        guard enabled else {
            return SystemMonitorOneShot.statsResponse(
                enabled: false,
                report: SystemStatsReport(sampledAt: Date())
            )
        }
        var metrics = systemMonitorPreferences.configuration.enabledMetrics
        metrics = SystemMonitorOneShot.sanitize(metrics)
        let report = await systemMonitorOneShot.report(metrics: metrics)
        return SystemMonitorOneShot.statsResponse(enabled: true, report: report)
    }
}
