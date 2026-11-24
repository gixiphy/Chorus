import ChorusCore
import Foundation

extension ControlCoordinator {
    /// Pure helper: peers that are connected and advertise systemSummary.v1.
    static func summaryCapablePeers(
        connected: [String],
        records: [(peerID: String, capabilities: [String]?)]
    ) -> [String] {
        let capable = Set(
            records.compactMap { record -> String? in
                guard record.capabilities?.contains(SystemSummary.capability) == true else {
                    return nil
                }
                return record.peerID
            }
        )
        return connected.filter { capable.contains($0) }
    }

    func attachSystemSummary(
        responder: SystemSummaryResponder,
        store: PeerSystemSummaryStore
    ) {
        systemSummaryResponder = responder
        peerSystemSummaries = store
    }

    func systemSummaryPeerClosed(_ peerID: String) {
        peerSystemSummaries?.peerClosed(peerID)
    }

    func requestSystemSummaries() {
        let peers = Self.summaryCapablePeers(
            connected: sessionManager?.connectedPeerIDs ?? [],
            records: (pairedPeers?.peers ?? []).map {
                (peerID: $0.peerID, capabilities: $0.capabilities)
            }
        )
        for peerID in peers {
            sessionManager?.send(
                Envelope(msg: .systemSummaryQuery(SystemSummaryQuery())),
                to: peerID
            )
        }
    }

    func handleSystemSummaryMessage(peerID: String, _ message: SyncMessage) -> Bool {
        switch message {
        case let .systemSummaryQuery(query):
            Task { [weak self] in
                guard let self else { return }
                guard let summary = await self.systemSummaryResponder?.respond(
                    to: query,
                    from: peerID
                ) else { return }
                self.sessionManager?.send(Envelope(msg: .systemSummary(summary)), to: peerID)
            }
            return true
        case let .systemSummary(summary):
            peerSystemSummaries?.receive(summary, from: peerID)
            return true
        default:
            return false
        }
    }
}
