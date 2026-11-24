import ChorusCore
import Foundation

/// Answers peer system-summary queries when sharing is enabled.
@MainActor
final class SystemSummaryResponder {
    private let sharingEnabled: () -> Bool
    private let fetch: (Set<SystemMonitorMetric>) async -> SystemStatsReport
    private let now: () -> Double
    private var cache: [String: (summary: SystemSummary, at: Double)] = [:]

    init(
        sharingEnabled: @escaping () -> Bool,
        fetch: @escaping (Set<SystemMonitorMetric>) async -> SystemStatsReport,
        now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.sharingEnabled = sharingEnabled
        self.fetch = fetch
        self.now = now
    }

    /// Convenience for production: preferences + one-shot.
    convenience init(
        preferences: SystemMonitorPreferences,
        oneShot: SystemMonitorOneShot
    ) {
        self.init(
            sharingEnabled: { preferences.sharePeerSummary },
            fetch: { metrics in await oneShot.report(metrics: metrics) }
        )
    }

    func respond(to query: SystemSummaryQuery, from peerID: String) async -> SystemSummary? {
        guard sharingEnabled() else { return nil }
        let t = now()
        if let cached = cache[peerID], t - cached.at <= 10 {
            var summary = cached.summary
            summary.queryID = query.id
            return summary
        }
        let report = await fetch(SystemMonitorMetric.peerSummaryMetrics)
        guard sharingEnabled() else { return nil }
        let summary = SystemSummary(report: report, queryID: query.id)
        cache[peerID] = (summary, t)
        return summary
    }
}
