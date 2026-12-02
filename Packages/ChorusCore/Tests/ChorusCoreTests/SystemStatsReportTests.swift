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

    @Test func upsReportRetainsSourceThroughFilter() throws {
        let snapshot = SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: false,
                battery: BatteryDetail(
                    percent: 100, isCharging: false, onAC: true,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .nominal
            )
        )
        let report = SystemStatsReport(snapshot: snapshot, metrics: [.battery, .thermal])
        #expect(report.battery?.percent == 100)
        #expect(report.battery?.isUPS == true)
        #expect(report.battery?.onAC == true)

        let data = try JSONEncoder().encode(report)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let batteryObject = object?["battery"] as? [String: Any]
        #expect(batteryObject?["isUPS"] as? Bool == true)

        let filtered = report.filtered(to: [.battery])
        #expect(filtered.battery?.isUPS == true)
        #expect(filtered.battery?.percent == 100)
        #expect(filtered.battery?.onAC == true)
        #expect(filtered.battery?.isCharging == false)

        let removed = report.filtered(to: [.thermal])
        #expect(removed.battery == nil)
        #expect(removed.thermal == .nominal)
    }

    @Test func internalBatteryReportOmitsUPSFlag() throws {
        let snapshot = SystemMonitorSnapshot(
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 80, isCharging: false, onAC: true,
                    minutesToEmpty: 60, minutesToFull: nil
                ),
                thermal: .nominal
            )
        )
        let report = SystemStatsReport(snapshot: snapshot, metrics: [.battery])
        #expect(report.battery?.isUPS == nil)
        let data = try JSONEncoder().encode(report)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let batteryObject = object?["battery"] as? [String: Any]
        #expect(batteryObject?["isUPS"] == nil)
        let filtered = report.filtered(to: [.battery])
        #expect(filtered.battery?.isUPS == nil)
        #expect(filtered.battery?.percent == 80)
    }

    @Test func legacyBatteryDTOWithoutUPSKeyDecodes() throws {
        let dtoJSON = Data(#"{"percent":80,"isCharging":false,"onAC":true}"#.utf8)
        let dto = try JSONDecoder().decode(SystemStatsReport.BatteryDetailDTO.self, from: dtoJSON)
        #expect(dto.percent == 80)
        #expect(dto.isUPS == nil)

        let reportJSON = Data(#"{"schema":1,"sampledAt":0,"battery":{"percent":62,"isCharging":false,"onAC":false}}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let report = try decoder.decode(SystemStatsReport.self, from: reportJSON)
        #expect(report.battery?.percent == 62)
        #expect(report.battery?.isUPS == nil)
    }
}
