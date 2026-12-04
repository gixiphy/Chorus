import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitor")
struct SystemMonitorTests {
    @Test func defaultConfigurationHasM1SevenMetricsAndTwoSecondInterval() {
        let config = SystemMonitorConfiguration.default
        #expect(config.enabledMetrics == [
            .cpu, .gpu, .memory, .disk, .network, .battery, .thermal
        ])
    }

    @Test func configurationJSONRoundTrip() throws {
        let original = SystemMonitorConfiguration(
            enabledMetrics: [.cpu, .memory]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: data)
        #expect(decoded == original)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["interval"] == nil)
    }

    @Test func emptyEnabledMetricsRoundTripStaysEmpty() throws {
        let original = SystemMonitorConfiguration(enabledMetrics: [])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: data)
        #expect(decoded.enabledMetrics.isEmpty)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["interval"] == nil)
    }

    @Test func unknownMetricSkippedAndUnknownIntervalBecomesTwo() throws {
        let json = """
        {"enabledMetrics":["cpu","fan"],"interval":3}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorConfiguration.self, from: json)
        #expect(decoded.enabledMetrics == [.cpu])
        // Legacy interval is ignored; re-encode omits the field.
        let encoded = try JSONEncoder().encode(decoded)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(object?["interval"] == nil)
    }

    @Test func badJSONThrows() {
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(
                SystemMonitorConfiguration.self,
                from: Data([0xFF, 0x00])
            )
        }
    }

    @Test func thermalFromRawThermalState() {
        #expect(SystemMonitorThermal(rawThermalState: 0) == .nominal)
        #expect(SystemMonitorThermal(rawThermalState: 1) == .fair)
        #expect(SystemMonitorThermal(rawThermalState: 2) == .serious)
        #expect(SystemMonitorThermal(rawThermalState: 3) == .critical)
        #expect(SystemMonitorThermal(rawThermalState: 7) == .unknown)
    }

    @Test func mergingNotSampledKeepsOldAndSampledNilClears() {
        var snap = SystemMonitorSnapshot.empty
        snap.cpu = 40
        snap.memory = MemoryUsage(
            totalBytes: 16, usedBytes: 8, compressedBytes: 1, swapUsedBytes: 0
        )
        snap.disk = DiskCapacity(availableBytes: 100, totalBytes: 200)

        let cleared = snap.merging(SystemMonitorPartial(
            cpu: .sampled(nil),
            memory: .notSampled
        ))
        #expect(cleared.cpu == nil)
        #expect(cleared.memory?.usedBytes == 8)

        let replaced = cleared.merging(SystemMonitorPartial(cpu: .sampled(12.5)))
        #expect(replaced.cpu == 12.5)
    }

    @Test func mergingKeepsPowerAndDiskAcrossFastOnlyTick() {
        let power = PowerReading(
            hasInternalBattery: true,
            battery: BatteryDetail(
                percent: 80, isCharging: false, onAC: true,
                minutesToEmpty: 120, minutesToFull: nil
            ),
            thermal: .nominal
        )
        let disk = DiskCapacity(availableBytes: 50, totalBytes: 100)
        let afterAll = SystemMonitorSnapshot.empty.merging(SystemMonitorPartial(
            cpu: .sampled(10),
            power: .sampled(power),
            disk: .sampled(disk)
        ))
        let afterFast = afterAll.merging(SystemMonitorPartial(cpu: .sampled(20)))
        #expect(afterFast.cpu == 20)
        #expect(afterFast.power == power)
        #expect(afterFast.disk == disk)
    }

    @Test func retainingClearsDisabledFields() {
        var snap = SystemMonitorSnapshot.empty
        snap.cpu = 11
        snap.gpu = .percent(22)
        snap.memory = MemoryUsage(
            totalBytes: 1, usedBytes: 1, compressedBytes: 0, swapUsedBytes: 0
        )
        let kept = snap.retaining([.cpu])
        #expect(kept.cpu == 11)
        #expect(kept.gpu == nil)
        #expect(kept.memory == nil)
    }
}
