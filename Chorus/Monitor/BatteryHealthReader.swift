import ChorusCore
import Foundation
import IOKit

struct BatteryHealthReader: Sendable {
    func read() -> BatteryHealth? {
        let matching = IOServiceMatching("AppleSmartBattery")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any]
        else {
            return nil
        }
        return Self.parse(dict)
    }

    static func parse(_ props: [String: Any]) -> BatteryHealth? {
        let nested = props["BatteryData"] as? [String: Any]
        let cycleCount = intValue(props["CycleCount"]) ?? intValue(nested?["CycleCount"])
        let designCapacity = intValue(props["DesignCapacity"])
            ?? intValue(nested?["DesignCapacity"])
        let maxCapacity = intValue(props["AppleRawMaxCapacity"])
            ?? intValue(props["NominalChargeCapacity"])
            ?? intValue(nested?["AppleRawMaxCapacity"])
            ?? intValue(nested?["NominalChargeCapacity"])
        let healthPercent: Int? = {
            guard let maxCapacity, let designCapacity else { return nil }
            return SystemMonitorDelta.batteryHealthPercent(max: maxCapacity, design: designCapacity)
        }()

        var watts: Double?
        if let voltage = intValue(props["Voltage"]),
           let amperage = intValue(props["Amperage"]) {
            // Voltage is mV, Amperage is mA (signed; discharge negative).
            watts = abs(Double(voltage) * Double(amperage) / 1_000_000.0)
        }

        if cycleCount == nil, designCapacity == nil, maxCapacity == nil, watts == nil {
            return nil
        }
        return BatteryHealth(
            cycleCount: cycleCount,
            designCapacity: designCapacity,
            maxCapacity: maxCapacity,
            healthPercent: healthPercent,
            watts: watts
        )
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let number = raw as? NSNumber { return number.intValue }
        return nil
    }
}
