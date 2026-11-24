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
}
