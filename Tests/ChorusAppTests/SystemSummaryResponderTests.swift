import ChorusCore
import Foundation
import Testing
@testable import Chorus

@MainActor
@Suite("SystemSummaryResponder")
struct SystemSummaryResponderTests {
    @Test func sharingOffReturnsNilWithoutFetching() async {
        var fetches = 0
        let responder = SystemSummaryResponder(
            sharingEnabled: { false },
            fetch: { _ in
                fetches += 1
                return SystemStatsReport(sampledAt: Date())
            }
        )
        let result = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        #expect(result == nil)
        #expect(fetches == 0)
    }

    @Test func sharingOnReturnsSummaryWithQueryIDAndFixedMetrics() async {
        var lastMetrics: Set<SystemMonitorMetric> = []
        let query = SystemSummaryQuery()
        let responder = SystemSummaryResponder(
            sharingEnabled: { true },
            fetch: { metrics in
                lastMetrics = metrics
                return SystemStatsReport(sampledAt: Date(), cpu: 33)
            }
        )
        let result = await responder.respond(to: query, from: "peer-a")
        #expect(result?.queryID == query.id)
        #expect(result?.cpu == 33)
        #expect(lastMetrics == SystemMonitorMetric.peerSummaryMetrics)
    }

    @Test func samePeerWithin10SecondsFetchesOnce() async {
        var fetches = 0
        var clock = 0.0
        let responder = SystemSummaryResponder(
            sharingEnabled: { true },
            fetch: { _ in
                fetches += 1
                return SystemStatsReport(sampledAt: Date(), cpu: Double(fetches))
            },
            now: { clock }
        )
        let first = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        clock = 5
        let second = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        #expect(fetches == 1)
        #expect(first?.cpu == 1)
        #expect(second?.cpu == 1)
        clock = 11
        let third = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        #expect(fetches == 2)
        #expect(third?.cpu == 2)
    }

    @Test func sharingIndependentOfModuleEnabledFlag() async {
        // Sharing closure is the only gate; module enabled is not consulted here.
        let responder = SystemSummaryResponder(
            sharingEnabled: { true },
            fetch: { _ in SystemStatsReport(sampledAt: Date(), cpu: 7) }
        )
        let result = await responder.respond(to: SystemSummaryQuery(), from: "peer-b")
        #expect(result?.cpu == 7)
    }

    @Test func summaryCapablePeersFiltersByCapability() {
        let peers = ControlCoordinator.summaryCapablePeers(
            connected: ["a", "b", "c"],
            records: [
                (peerID: "a", capabilities: [SystemSummary.capability]),
                (peerID: "b", capabilities: ["devices.v1"]),
                (peerID: "c", capabilities: [SystemSummary.capability, "als"]),
                (peerID: "d", capabilities: [SystemSummary.capability]),
            ]
        )
        #expect(peers == ["a", "c"])
    }

    @Test func sharingRevokedDuringFetchReturnsNilAndDoesNotCache() async {
        var sharing = true
        var fetches = 0
        let responder = SystemSummaryResponder(
            sharingEnabled: { sharing },
            fetch: { _ in
                fetches += 1
                sharing = false                         // 取樣途中撤銷
                return SystemStatsReport(sampledAt: Date(), cpu: 33)
            },
            now: { 100 }                                // 固定時間：第二、三次查詢都在 10 秒快取窗內
        )
        // peer-a 快取起始為空
        let first = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        #expect(first == nil)
        #expect(fetches == 1)

        // 分享仍為 false：再查一次不得回 cpu=33，也不得再 fetch
        let second = await responder.respond(to: SystemSummaryQuery(), from: "peer-a")
        #expect(second == nil)
        #expect(second?.cpu != 33)
        #expect(fetches == 1)
    }
}
