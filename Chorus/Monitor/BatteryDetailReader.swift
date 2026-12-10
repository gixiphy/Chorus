import ChorusCore
import Foundation
import IOKit.ps

struct BatteryDetailReader: Sendable {
    func read() -> (hasInternalBattery: Bool, detail: BatteryDetail?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return (false, nil)
        }
        var descriptions: [[String: Any]] = []
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any]
            else { continue }
            descriptions.append(description)
        }
        return Self.parse(descriptions: descriptions)
    }

    func readAdapter() -> PowerAdapterDetail? {
        guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return Self.parseAdapter(details)
    }

    static func parseAdapter(_ details: [String: Any]) -> PowerAdapterDetail? {
        let rawWatts = details[kIOPSPowerAdapterWattsKey as String] as? Int
        let watts = rawWatts.flatMap { $0 > 0 ? $0 : nil }
        let rawName = (details[kIOPSNameKey as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.flatMap { $0.isEmpty ? nil : $0 }
        guard watts != nil || name != nil else { return nil }
        return PowerAdapterDetail(watts: watts, name: name)
    }

    /// Prefer internal battery when present; otherwise surface UPS detail via public IOPowerSources.
    static func parse(descriptions: [[String: Any]]) -> (hasInternalBattery: Bool, detail: BatteryDetail?) {
        var hasInternalBattery = false
        var internalDetail: BatteryDetail?
        var upsDetail: BatteryDetail?

        for description in descriptions {
            let type = description[kIOPSTypeKey as String] as? String
            if type == (kIOPSInternalBatteryType as String) {
                hasInternalBattery = true
                internalDetail = detail(from: description)
            } else if type == (kIOPSUPSType as String) {
                upsDetail = detail(from: description)
            }
        }

        return (hasInternalBattery, hasInternalBattery ? internalDetail : upsDetail)
    }

    private static func detail(from description: [String: Any]) -> BatteryDetail {
        var percent: Int?
        if let current = intValue(description[kIOPSCurrentCapacityKey as String]) {
            if let maxCapacity = intValue(description[kIOPSMaxCapacityKey as String]),
               maxCapacity > 0, maxCapacity != 100 {
                percent = min(
                    100,
                    Swift.max(0, Int((Double(current) / Double(maxCapacity) * 100).rounded()))
                )
            } else {
                percent = min(100, Swift.max(0, current))
            }
        }

        let isCharging = description[kIOPSIsChargingKey as String] as? Bool
        var onAC: Bool?
        if let state = description[kIOPSPowerSourceStateKey as String] as? String {
            if state == (kIOPSACPowerValue as String) {
                onAC = true
            } else if state == (kIOPSBatteryPowerValue as String) {
                onAC = false
            }
        }

        let minutesToEmpty = positiveMinutes(description[kIOPSTimeToEmptyKey as String])
        let minutesToFull = positiveMinutes(description[kIOPSTimeToFullChargeKey as String])

        return BatteryDetail(
            percent: percent,
            isCharging: isCharging,
            onAC: onAC,
            minutesToEmpty: minutesToEmpty,
            minutesToFull: minutesToFull
        )
    }

    private static func positiveMinutes(_ raw: Any?) -> Int? {
        guard let value = intValue(raw), value >= 0 else { return nil }
        return value
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let number = raw as? NSNumber { return number.intValue }
        return nil
    }
}
