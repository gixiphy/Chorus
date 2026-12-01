import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemSummaryMessage")
struct SystemSummaryMessageTests {
    @Test func capabilityAndProtocolVersion() {
        #expect(SystemSummary.capability == "systemSummary.v1")
        #expect(ChorusProtocol.version == 1)
    }

    @Test func envelopeRoundTripQueryAndSummary() throws {
        let queryID = UUID()
        let query = SystemSummaryQuery(id: queryID)
        let summary = SystemSummary(
            queryID: queryID,
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            cpu: 12.5,
            gpu: 40,
            memoryUsedPercent: 55.5,
            diskAvailableBytes: 128_000_000_000,
            networkDown: 1_500_000,
            networkUp: 200_000,
            batteryPercent: 80,
            isCharging: true,
            thermal: .nominal
        )

        for message in [SyncMessage.systemSummaryQuery(query), .systemSummary(summary)] {
            let data = try EnvelopeCoding.encode(Envelope(msg: message))
            guard case let .success(decoded) = EnvelopeCoding.decode(data) else {
                Issue.record("decode failed for \(message)")
                continue
            }
            #expect(decoded.v == ChorusProtocol.version)
            switch (message, decoded.msg) {
            case let (.systemSummaryQuery(a), .systemSummaryQuery(b)):
                #expect(a == b)
            case let (.systemSummary(a), .systemSummary(b)):
                #expect(a == b)
            default:
                Issue.record("type mismatch")
            }
        }
    }

    @Test func fullSummaryEncodesUnder1KB() throws {
        let summary = SystemSummary(
            queryID: UUID(),
            sampledAt: Date(),
            cpu: 99.9,
            gpu: 88.8,
            memoryUsedPercent: 77.7,
            diskAvailableBytes: UInt64.max / 4,
            networkDown: 9_999_999_999,
            networkUp: 8_888_888_888,
            batteryPercent: 100,
            isCharging: false,
            thermal: .critical
        )
        let data = try EnvelopeCoding.encode(Envelope(msg: .systemSummary(summary)))
        #expect(data.count < 1024)
    }

    @Test func summaryFromReportHasNoStringStoredProperties() {
        let report = SystemStatsReport(
            sampledAt: Date(),
            cpu: 10,
            gpu: 20,
            memory: .init(totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0),
            disk: .init(availableBytes: 50, totalBytes: 100),
            network: .init(downBytesPerSecond: 1, upBytesPerSecond: 2),
            battery: .init(
                percent: 70, isCharging: false, onAC: true,
                minutesToEmpty: 60, minutesToFull: nil
            ),
            thermal: .fair
        )
        let summary = SystemSummary(report: report, queryID: UUID())
        #expect(summary.cpu == 10)
        #expect(summary.memoryUsedPercent == 40)
        #expect(summary.diskAvailableBytes == 50)
        #expect(summary.diskUsedPercent == 50)
        #expect(summary.networkDown == 1)
        #expect(summary.batteryPercent == 70)
        #expect(summary.thermal == .fair)
        let snap = summary.asStatusSnapshot()
        #expect(snap.cpu == 10)
        #expect(snap.memory?.usedBytes == 40)
        #expect(snap.disk?.totalBytes == 100)
        #expect(snap.primaryInterfaceIsEthernet == true)

        for child in Mirror(reflecting: summary).children {
            #expect(!(child.value is String))
            let mirror = Mirror(reflecting: child.value)
            if mirror.displayStyle == .optional, let wrapped = mirror.children.first?.value {
                #expect(!(wrapped is String))
            }
        }
    }

    @Test func legacyPingStillDecodes() throws {
        let data = try EnvelopeCoding.encode(Envelope(msg: .ping(42)))
        guard case let .success(decoded) = EnvelopeCoding.decode(data) else {
            Issue.record("ping decode failed")
            return
        }
        guard case let .ping(value) = decoded.msg else {
            Issue.record("expected ping")
            return
        }
        #expect(value == 42)
    }
}
