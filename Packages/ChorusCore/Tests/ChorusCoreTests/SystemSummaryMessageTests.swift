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

    @Test func upsSummaryFromReportPreservesIdentityAndAC() {
        let report = SystemStatsReport(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            battery: .init(
                percent: 100, isCharging: false, onAC: true,
                minutesToEmpty: nil, minutesToFull: nil, isUPS: true
            ),
            thermal: .nominal
        )
        let summary = SystemSummary(report: report)
        #expect(summary.isUPS == true)
        #expect(summary.onAC == true)
        #expect(summary.isCharging == false)
        #expect(summary.batteryPercent == 100)
        let snap = summary.asStatusSnapshot()
        #expect(snap.power?.hasInternalBattery == false)
        #expect(snap.power?.battery?.percent == 100)
        #expect(snap.power?.battery?.onAC == true)
        #expect(snap.power?.battery?.isCharging == false)
        let col = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
            .first(where: { $0.group == .batteryThermal })
        #expect(col?.header == "UPS")
        #expect(col?.value == "100%")
        #expect(col?.rings?.outer.isOnAC == true)
        #expect(col?.rings?.outer.isCharging == false)
    }

    @Test func nonUPSSummaryFromReportAlwaysCarriesOnAC() {
        let report = SystemStatsReport(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            battery: .init(
                percent: 70, isCharging: false, onAC: true,
                minutesToEmpty: 60, minutesToFull: nil
            ),
            thermal: .fair
        )
        let summary = SystemSummary(report: report)
        #expect(summary.isUPS == nil)
        #expect(summary.onAC == true)
        #expect(summary.isCharging == false)
        let snap = summary.asStatusSnapshot()
        #expect(snap.power?.hasInternalBattery == true)
        #expect(snap.power?.battery?.onAC == true)
        let col = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
            .first(where: { $0.group == .batteryThermal })
        #expect(col?.header == "BAT")
        #expect(col?.value == "70%")
        #expect(col?.rings?.outer.isOnAC == true)
    }

    @Test func upsDischargingAndMissingPercentPeerColumns() {
        let discharging = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            batteryPercent: 62, isCharging: false, thermal: .nominal,
            isUPS: true, onAC: false
        )
        let dischargeCol = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: discharging)
            .first(where: { $0.group == .batteryThermal })
        #expect(dischargeCol?.header == "UPS")
        #expect(dischargeCol?.value == "62%")
        #expect(dischargeCol?.rings?.outer.isOnAC == false)
        #expect(dischargeCol?.rings?.outer.level
            == SystemMonitorStatusQuantization.percentBucket(62))

        let missing = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            batteryPercent: nil, isCharging: false, thermal: .nominal,
            isUPS: true, onAC: true
        )
        let missingSnap = missing.asStatusSnapshot()
        #expect(missingSnap.power?.hasInternalBattery == false)
        #expect(missingSnap.power?.battery != nil)
        #expect(missingSnap.power?.battery?.percent == nil)
        #expect(missingSnap.power?.battery?.onAC == true)
        let missingCol = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: missing)
            .first(where: { $0.group == .batteryThermal })
        #expect(missingCol?.header == "UPS")
        #expect(missingCol?.value == "—")
    }

    @Test func upsSummaryPreservesUnknownAC() {
        let summary = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            batteryPercent: 50, isCharging: false, thermal: .nominal,
            isUPS: true, onAC: nil
        )
        let snap = summary.asStatusSnapshot()
        #expect(snap.power?.battery?.onAC == nil)
        #expect(snap.power?.hasInternalBattery == false)
    }

    @Test func legacySummaryJSONFallsBackToIsChargingForAC() throws {
        let json = Data(#"{"sampledAt":700000000,"batteryPercent":80,"isCharging":true,"thermal":"nominal"}"#.utf8)
        let summary = try JSONDecoder().decode(SystemSummary.self, from: json)
        #expect(summary.isUPS == nil)
        #expect(summary.onAC == nil)
        let snap = summary.asStatusSnapshot()
        #expect(snap.power?.hasInternalBattery == true)
        #expect(snap.power?.battery?.onAC == true)
        let col = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
            .first(where: { $0.group == .batteryThermal })
        #expect(col?.header == "BAT")
        #expect(col?.value == "80%")
    }

    @Test func newSummaryJSONReadableByLegacyShape() throws {
        struct LegacyShape: Decodable {
            var batteryPercent: Int?
            var isCharging: Bool?
        }
        let summary = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            batteryPercent: 62, isCharging: false, thermal: .nominal,
            isUPS: true, onAC: false
        )
        let data = try JSONEncoder().encode(summary)
        let legacy = try JSONDecoder().decode(LegacyShape.self, from: data)
        #expect(legacy.batteryPercent == 62)
        #expect(legacy.isCharging == false)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["isUPS"] as? Bool == true)
        #expect(object?["onAC"] as? Bool == false)
    }

    @Test func localAndPeerUPSColumnsMatchThroughReportAndSummary() throws {
        let snapshot = SystemMonitorSnapshot(
            cpu: 10,
            power: PowerReading(
                hasInternalBattery: false,
                battery: BatteryDetail(
                    percent: 62, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .fair
            )
        )
        let report = SystemStatsReport(
            snapshot: snapshot, metrics: SystemMonitorMetric.peerSummaryMetrics
        ).filtered(to: SystemMonitorMetric.peerSummaryMetrics)
        let summary = SystemSummary(report: report)
        let data = try JSONEncoder().encode(summary)
        let decoded = try JSONDecoder().decode(SystemSummary.self, from: data)
        let peerCol = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: decoded)
            .first(where: { $0.group == .batteryThermal })
        let localCol = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: snapshot, configuration: .peerSummaryCombined
        ).first(where: { $0.group == .batteryThermal })
        #expect(peerCol?.header == localCol?.header)
        #expect(peerCol?.header == "UPS")
        #expect(peerCol?.value == localCol?.value)
        #expect(peerCol?.rings?.outer == localCol?.rings?.outer)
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
