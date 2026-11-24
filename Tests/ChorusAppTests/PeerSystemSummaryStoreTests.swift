import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("PeerSystemSummaryStore")
struct PeerSystemSummaryStoreTests {
    @Test func receiveThenRead() {
        var clock = 0.0
        let store = PeerSystemSummaryStore(now: { clock })
        let summary = SystemSummary(sampledAt: Date(), cpu: 12)
        store.receive(summary, from: "peer-1")
        #expect(store.summary(for: "peer-1")?.cpu == 12)
        #expect(store.active.count == 1)
    }

    @Test func expiresAfter60SecondsOnRead() {
        var clock = 0.0
        let store = PeerSystemSummaryStore(now: { clock })
        store.receive(SystemSummary(sampledAt: Date(), cpu: 1), from: "peer-1")
        clock = 61
        #expect(store.active.isEmpty)
        #expect(store.summary(for: "peer-1") == nil)
    }

    @Test func peerClosedRemoves() {
        let store = PeerSystemSummaryStore()
        store.receive(SystemSummary(sampledAt: Date(), cpu: 9), from: "peer-1")
        store.peerClosed("peer-1")
        #expect(store.active.isEmpty)
    }
}
