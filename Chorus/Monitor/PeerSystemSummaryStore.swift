import ChorusCore
import Foundation
import Observation

/// In-memory cache of peer system summaries (60s TTL).
@MainActor
@Observable
final class PeerSystemSummaryStore {
    struct Entry: Sendable, Equatable {
        var summary: SystemSummary
        var receivedAt: Double
    }

    @ObservationIgnored private var entries: [String: Entry] = [:]
    @ObservationIgnored private let now: () -> Double

    init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    func receive(_ summary: SystemSummary, from peerID: String) {
        entries[peerID] = Entry(summary: summary, receivedAt: now())
    }

    func peerClosed(_ peerID: String) {
        entries.removeValue(forKey: peerID)
    }

    /// Active (non-expired) summaries. Prunes stale entries on read.
    var active: [(peerID: String, summary: SystemSummary, ageSeconds: Double)] {
        let t = now()
        entries = entries.filter { t - $0.value.receivedAt <= 60 }
        return entries.map { peerID, entry in
            (peerID, entry.summary, t - entry.receivedAt)
        }
        .sorted { $0.peerID < $1.peerID }
    }

    func summary(for peerID: String) -> SystemSummary? {
        active.first { $0.peerID == peerID }?.summary
    }
}
