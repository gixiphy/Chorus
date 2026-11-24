import ChorusCore
import Foundation
import IOKit

struct SystemDiskIOReader: Sendable {
    func read() -> (read: UInt64, write: UInt64)? {
        let matching = IOServiceMatching("IOBlockStorageDriver")
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var statistics: [[String: Any]] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["Statistics"] as? [String: Any] {
                statistics.append(stats)
            }
            service = IOIteratorNext(iterator)
        }
        return Self.totals(statistics: statistics)
    }

    static func totals(statistics: [[String: Any]]) -> (read: UInt64, write: UInt64)? {
        guard !statistics.isEmpty else { return nil }
        var read: UInt64 = 0
        var write: UInt64 = 0
        var sawAny = false
        for stats in statistics {
            if let value = uint64Value(stats["Bytes (Read)"]) {
                read += value
                sawAny = true
            }
            if let value = uint64Value(stats["Bytes (Write)"]) {
                write += value
                sawAny = true
            }
        }
        return sawAny ? (read, write) : nil
    }

    private static func uint64Value(_ raw: Any?) -> UInt64? {
        if let value = raw as? UInt64 { return value }
        if let value = raw as? Int, value >= 0 { return UInt64(value) }
        if let number = raw as? NSNumber { return number.uint64Value }
        return nil
    }
}
