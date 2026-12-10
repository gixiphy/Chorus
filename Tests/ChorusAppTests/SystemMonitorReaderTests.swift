import ChorusCore
import Foundation
import IOKit.ps
import Testing
@testable import Chorus

@Suite("SystemMonitorReader")
struct SystemMonitorReaderTests {
    @Test func adapterReadsOnlyKnownFields() {
        #expect(BatteryDetailReader.parseAdapter([:]) == nil)
        #expect(BatteryDetailReader.parseAdapter([
            kIOPSPowerAdapterWattsKey as String: 0,
            kIOPSNameKey as String: "  ",
        ]) == nil)
        #expect(BatteryDetailReader.parseAdapter([
            kIOPSPowerAdapterWattsKey as String: 67,
        ]) == PowerAdapterDetail(watts: 67, name: nil))
        #expect(BatteryDetailReader.parseAdapter([
            kIOPSNameKey as String: " USB-C ",
        ]) == PowerAdapterDetail(watts: nil, name: "USB-C"))
    }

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
            kIOPSPowerSourceStateKey as String: kIOPSACPowerValue as String,
            kIOPSTimeToEmptyKey as String: 180,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.hasInternalBattery == false)
        #expect(result.detail?.percent == 90)
        #expect(result.detail?.onAC == true)
        #expect(result.detail?.minutesToEmpty == 180)
    }

    @Test func batteryParseNeitherInternalNorUPS() {
        let description: [String: Any] = [
            kIOPSTypeKey as String: "AC Power",
            kIOPSPowerSourceStateKey as String: kIOPSACPowerValue as String,
        ]
        let result = BatteryDetailReader.parse(descriptions: [description])
        #expect(result.hasInternalBattery == false)
        #expect(result.detail == nil)
    }

    @Test func batteryParseInternalPreferredOverUPS() {
        let ups: [String: Any] = [
            kIOPSTypeKey as String: kIOPSUPSType as String,
            kIOPSCurrentCapacityKey as String: 90,
            kIOPSMaxCapacityKey as String: 100,
            kIOPSPowerSourceStateKey as String: kIOPSACPowerValue as String,
        ]
        let internalBattery: [String: Any] = [
            kIOPSTypeKey as String: kIOPSInternalBatteryType as String,
            kIOPSCurrentCapacityKey as String: 70,
            kIOPSMaxCapacityKey as String: 100,
            kIOPSIsChargingKey as String: false,
            kIOPSPowerSourceStateKey as String: kIOPSBatteryPowerValue as String,
            kIOPSTimeToEmptyKey as String: 240,
        ]
        let result = BatteryDetailReader.parse(descriptions: [ups, internalBattery])
        #expect(result.hasInternalBattery)
        #expect(result.detail?.percent == 70)
        #expect(result.detail?.onAC == false)
        #expect(result.detail?.minutesToEmpty == 240)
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

    @Test func threadCountMachSeamInjection() {
        // Inject at the formal Mach boundary of SystemThreadCountReader.
        // Summing readable PIDs would never produce these exact values.
        let reader = SystemThreadCountReader(loadInfoProvider: {
            SystemThreadCountReader.LoadInfo(threadCount: 5451, taskCount: 884)
        })
        let counts = reader.read()
        #expect(counts == SystemTaskCounts(threads: 5451, tasks: 884))
    }

    @Test func memoryCachedLiveRead() {
        let usage = SystemMemoryReader().read()
        #expect(usage?.cachedBytes != nil)
        #expect((usage?.appBytes ?? 1) <= (usage?.totalBytes ?? 0))
    }

    @Test func memoryActivityMonitorWiringInjection() throws {
        // Inject known pages at host_statistics boundary of formal SystemMemoryReader.
        let page: UInt64 = 4096
        let reader = SystemMemoryReader(vmPagesProvider: {
            SystemMemoryReader.VMPages(
                pageSize: page,
                internalPages: 100,
                purgeablePages: 20,
                externalPages: 30,
                activePages: 999, // must NOT be treated as internal
                wiredPages: 10,
                compressorPages: 5,
                totalBytes: 1_000_000_000,
                swapUsedBytes: 0
            )
        })
        let usage = try #require(reader.read())
        let expected = SystemMonitorDelta.memoryUsage(
            pageSize: page,
            internalPages: 100,
            purgeablePages: 20,
            externalPages: 30,
            wired: 10,
            compressor: 5,
            total: 1_000_000_000,
            swapUsed: 0
        )
        #expect(usage.appBytes == expected.appBytes)
        #expect(usage.cachedBytes == expected.cachedBytes)
        #expect(usage.usedBytes == expected.usedBytes)
        // If active were used as internal: app = 999-20, which must not match.
        #expect(usage.appBytes == 80 * page)
        #expect(usage.cachedBytes == 50 * page)
        #expect(usage.usedBytes == min(1_000_000_000, (80 + 10 + 5) * page))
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
        // Ethernet classifier is type-based; unknown BSD names are not Ethernet.
        #expect(!SystemNetworkReader.isEthernetInterface("__chorus_missing_iface__"))
        let selected = SystemNetworkReader.selectInterfaces(rows: rows, allowlist: [])
        #expect(selected.map(\.name) == ["en10"])
    }
}
