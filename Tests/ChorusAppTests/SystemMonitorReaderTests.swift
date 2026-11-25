import ChorusCore
import Foundation
import IOKit.ps
import Testing
@testable import Chorus

@Suite("SystemMonitorReader")
struct SystemMonitorReaderTests {
    @Test func batteryParseEmptyHasNoInternalBattery() {
        let result = BatteryDetailReader.parse(descriptions: [])
        #expect(result.hasInternalBattery == false)
        #expect(result.detail == nil)
    }

    @Test func batteryParseChargingInternalBattery() {
        let description: [String: Any] = [
            kIOPSTypeKey as String: kIOPSInternalBatteryType as String,
            kIOPSIsChargingKey as String: true,
            kIOPSTimeToFullChargeKey as String: 45,
            kIOPSCurrentCapacityKey as String: 80,
            kIOPSMaxCapacityKey as String: 100,
            kIOPSPowerSourceStateKey as String: kIOPSACPowerValue as String,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.hasInternalBattery)
        #expect(result.detail?.isCharging == true)
        #expect(result.detail?.minutesToFull == 45)
        #expect(result.detail?.onAC == true)
        #expect(result.detail?.percent == 80)
    }

    @Test func batteryParseNegativeTimeToEmptyIsNil() {
        let description: [String: Any] = [
            kIOPSTypeKey as String: kIOPSInternalBatteryType as String,
            kIOPSTimeToEmptyKey as String: -1,
            kIOPSCurrentCapacityKey as String: 50,
            kIOPSMaxCapacityKey as String: 100,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.detail?.minutesToEmpty == nil)
    }

    @Test func batteryParseUPSOnlyIsNotInternal() {
        let description: [String: Any] = [
            kIOPSTypeKey as String: kIOPSUPSType as String,
            kIOPSCurrentCapacityKey as String: 90,
            kIOPSMaxCapacityKey as String: 100,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.hasInternalBattery == false)
        #expect(result.detail == nil)
    }

    @Test func batteryParseScalesWhenMaxNotHundred() {
        let description: [String: Any] = [
            kIOPSTypeKey as String: kIOPSInternalBatteryType as String,
            kIOPSCurrentCapacityKey as String: 50,
            kIOPSMaxCapacityKey as String: 200,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.detail?.percent == 25)
    }

    @Test func memoryLiveReadSmoke() {
        let usage = SystemMemoryReader().read()
        #expect(usage != nil)
        #expect((usage?.totalBytes ?? 0) > 0)
        #expect((usage?.usedBytes ?? 1) <= (usage?.totalBytes ?? 0))
    }

    @Test func diskLiveReadSmoke() {
        let capacity = SystemDiskReader().read()
        #expect(capacity != nil)
        #expect((capacity?.totalBytes ?? 0) > 0)
        #expect((capacity?.availableBytes ?? 1) <= (capacity?.totalBytes ?? 0))
    }

    @Test func threadCountLiveReadUnprivileged() {
        let counts = SystemThreadCountReader().read()
        #expect(counts != nil)
        #expect((counts?.threads ?? 0) > 0)
        #expect((counts?.threads ?? 0) >= (counts?.tasks ?? 1))
    }

    @Test func memoryCachedLiveRead() {
        let usage = SystemMemoryReader().read()
        #expect(usage?.cachedBytes != nil)
        #expect((usage?.appBytes ?? 1) <= (usage?.totalBytes ?? 0))
    }

    @Test func pressureSysctlLiveRead() {
        let reading = SystemMemoryPressureReader().read()
        #expect(reading != nil)
    }

    @Test func batteryHealthParsesNestedBatteryData() {
        let health = BatteryHealthReader.parse([
            "Voltage": 12000,
            "Amperage": -500,
            "BatteryData": [
                "DesignCapacity": 6249,
                "AppleRawMaxCapacity": 5747,
                "CycleCount": 89,
            ] as [String: Any],
        ])
        #expect(health?.healthPercent == 92)
        #expect(health?.cycleCount == 89)
    }

    @Test func gpuDetailParsesRendererTiler() {
        let detail = SystemGPUReader.detail(statistics: [
            "Device Utilization %": 40,
            "Renderer Utilization %": 55,
            "Tiler Utilization %": 12,
            "In use system memory": 1_048_576,
            "Alloc system memory": 2_097_152,
        ])
        #expect(detail.rendererPercent == 55)
        #expect(detail.tilerPercent == 12)
        #expect(detail.inUseSystemMemoryBytes == 1_048_576)
        #expect(detail.allocSystemMemoryBytes == 2_097_152)
    }

    @Test func networkFallbackToEnInterfaces() {
        let rows = [
            NetworkInterfaceCounters(index: 10, name: "en10", received: 100, sent: 50),
            NetworkInterfaceCounters(index: 99, name: "utun0", received: 1, sent: 1),
        ]
        let selected = SystemNetworkReader.selectInterfaces(rows: rows, allowlist: [])
        #expect(selected.map(\.name) == ["en10"])
    }
}
