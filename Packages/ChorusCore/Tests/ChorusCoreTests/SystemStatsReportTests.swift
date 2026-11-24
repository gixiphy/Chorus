import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemStatsReport")
struct SystemStatsReportTests {
    @Test func schemaOmitsDisabledAndHasNoProcessesKey() throws {
        let snapshot = SystemMonitorSnapshot(
            cpu: 23,
            gpu: .percent(10),
            memory: MemoryUsage(totalBytes: 1000, usedBytes: 400, compressedBytes: 0, swapUsedBytes: 0),
            network: NetworkRate(downBytesPerSecond: 100, upBytesPerSecond: 50),
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 80,
                    isCharging: false,
                    onAC: false,
                    minutesToEmpty: 120,
                    minutesToFull: nil
                ),
                thermal: .nominal
            ),
            disk: DiskCapacity(availableBytes: 500, totalBytes: 1000),
            processes: [ProcessUsage(pid: 1, name: "secret", cpuPercent: 99)]
        )
        let report = SystemStatsReport(snapshot: snapshot, metrics: [.cpu, .memory])
        #expect(report.schema == 1)
        #expect(report.cpu == 23)
        #expect(report.memory?.usedBytes == 400)
        #expect(report.gpu == nil)
        #expect(report.disk == nil)
        #expect(report.network == nil)
        #expect(report.battery == nil)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(report)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["cpu"] != nil)
        #expect(object?["memory"] != nil)
        #expect(object?["gpu"] == nil)
        #expect(object?["processes"] == nil)
        #expect(String(data: data, encoding: .utf8)?.contains("secret") != true)
    }

    @Test func describeLinesUsesFormatting() {
        let report = SystemStatsReport(
            sampledAt: Date(timeIntervalSince1970: 0),
            cpu: 37.5,
            network: SystemStatsReport.NetworkRateDTO(
                downBytesPerSecond: 1_500_000,
                upBytesPerSecond: 0
            )
        )
        let lines = report.describeLines()
        #expect(lines.contains("CPU 38%"))
        #expect(lines.contains { $0.contains("1.5 MB/s") })
    }

    @Test func jsonRoundTripAndFilter() throws {
        let report = SystemStatsReport(
            sampledAt: Date(timeIntervalSince1970: 1_700_000_000),
            cpu: 10,
            memory: SystemStatsReport.MemoryUsageDTO(from: MemoryUsage(
                totalBytes: 8,
                usedBytes: 4,
                compressedBytes: 0,
                swapUsedBytes: 0
            )),
            thermal: .fair
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(report)
        let decoded = try decoder.decode(SystemStatsReport.self, from: data)
        #expect(decoded.cpu == 10)
        #expect(decoded.thermal == .fair)

        let filtered = report.filtered(to: [.cpu])
        #expect(filtered.cpu == 10)
        #expect(filtered.memory == nil)
        #expect(filtered.thermal == nil)
    }
}
