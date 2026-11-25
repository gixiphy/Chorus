import ChorusCore
import Foundation
import IOKit

struct SystemGPUReadResult: Sendable {
    let reading: SystemLoadReading
    let partialSupport: Bool
    let detail: SystemMonitorGPUDetail?
}

struct SystemGPUReader: Sendable {
    /// Probe GPU utilization via IOKit. `previouslyUnsupported` skips re-walk until
    /// forced (mode restart / wake / topology change).
    func read(forceProbe: Bool = false, previouslyUnsupported: Bool = false) -> SystemGPUReadResult {
        if previouslyUnsupported && !forceProbe {
            return SystemGPUReadResult(reading: .unsupported, partialSupport: false, detail: nil)
        }

        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("AGXAccelerator") else {
            return SystemGPUReadResult(reading: .unsupported, partialSupport: false, detail: nil)
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return SystemGPUReadResult(reading: .unavailable, partialSupport: false, detail: nil)
        }
        defer { IOObjectRelease(iterator) }

        var readableValues: [Double] = []
        var details: [SystemMonitorGPUDetail] = []
        var sawDevice = false
        var unreadableCount = 0

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            sawDevice = true
            guard let stats = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any]
            else {
                unreadableCount += 1
                continue
            }
            if let value = Self.utilization(statistics: stats) {
                readableValues.append(value)
                details.append(Self.detail(statistics: stats))
            } else {
                unreadableCount += 1
            }
        }

        if !sawDevice {
            return SystemGPUReadResult(reading: .unsupported, partialSupport: false, detail: nil)
        }
        // Device present but stats briefly unreadable — transient, not permanent.
        if readableValues.isEmpty {
            return SystemGPUReadResult(reading: .unavailable, partialSupport: false, detail: nil)
        }

        let bestIndex = readableValues.indices.max(by: { readableValues[$0] < readableValues[$1] }) ?? 0
        return SystemGPUReadResult(
            reading: .value(readableValues[bestIndex]),
            partialSupport: unreadableCount > 0,
            detail: details.indices.contains(bestIndex) ? details[bestIndex] : nil
        )
    }

    /// Pure parser seam for fixture tests. Rejects Bool / CFBoolean and out-of-range values.
    static func utilization(statistics: [String: Any]) -> Double? {
        percentValue(statistics["Device Utilization %"])
    }

    static func detail(statistics: [String: Any]) -> SystemMonitorGPUDetail {
        SystemMonitorGPUDetail(
            rendererPercent: percentValue(statistics["Renderer Utilization %"]),
            tilerPercent: percentValue(statistics["Tiler Utilization %"]),
            inUseSystemMemoryBytes: memoryBytes(statistics["In use system memory"]),
            allocSystemMemoryBytes: memoryBytes(statistics["Alloc system memory"])
        )
    }

    private static func percentValue(_ raw: Any?) -> Double? {
        guard let raw else { return nil }
        if raw is Bool { return nil }
        if CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID() { return nil }

        if let number = raw as? NSNumber {
            let value = number.doubleValue
            guard value.isFinite, (0...100).contains(value) else { return nil }
            return value
        }
        if let value = raw as? Int {
            guard (0...100).contains(value) else { return nil }
            return Double(value)
        }
        if let value = raw as? Double {
            guard value.isFinite, (0...100).contains(value) else { return nil }
            return value
        }
        return nil
    }

    private static func memoryBytes(_ raw: Any?) -> UInt64? {
        guard let raw else { return nil }
        if raw is Bool { return nil }
        if CFGetTypeID(raw as CFTypeRef) == CFBooleanGetTypeID() { return nil }
        if let number = raw as? NSNumber {
            let value = number.int64Value
            guard value >= 0 else { return nil }
            return UInt64(value)
        }
        if let value = raw as? Int {
            guard value >= 0 else { return nil }
            return UInt64(value)
        }
        if let value = raw as? UInt64 {
            return value
        }
        return nil
    }
}
