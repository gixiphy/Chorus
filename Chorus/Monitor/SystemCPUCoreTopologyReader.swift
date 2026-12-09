import ChorusCore
import Darwin
import Foundation
import IOKit

/// Resolves Mach processor-array indices to ``CoreKind`` via sysctl perf levels,
/// Mach `PROCESSOR_BASIC_INFO.slot_num`, and IODeviceTree `logical-cpu-id` /
/// `cluster-type` (non-public data contract, public IOKit read path).
struct SystemCPUCoreTopologyReader: Sendable {
    struct PerfLevel: Sendable, Equatable {
        var index: Int
        var logicalCPU: Int
        var name: String?
        var kind: CoreKind?
    }

    struct RegistryCPU: Sendable, Equatable {
        var logicalCPUId: Int
        var clusterType: String?
    }

    /// Pure mapping used by production and tests.
    static func resolveKinds(
        expectedCount: Int,
        machSlots: [Int],
        registry: [RegistryCPU],
        levels: [PerfLevel],
        logicalCPUTotal: Int?
    ) -> [CoreKind] {
        let unknown = Array(repeating: CoreKind.unknown, count: max(expectedCount, 0))
        guard expectedCount > 0,
              machSlots.count == expectedCount,
              Set(machSlots).count == expectedCount
        else {
            return unknown
        }
        if let logicalCPUTotal, logicalCPUTotal != expectedCount {
            return unknown
        }

        let levelSum = levels.reduce(0) { $0 + max($1.logicalCPU, 0) }
        guard !levels.isEmpty, levelSum == expectedCount else { return unknown }

        let byId = Dictionary(uniqueKeysWithValues: registry.map { ($0.logicalCPUId, $0) })
        guard byId.count == registry.count else { return unknown }
        guard machSlots.allSatisfy({ byId[$0] != nil }) else { return unknown }

        let efficiencyLevel = levels.first { $0.kind == .efficiency }
        let namedNonE = levels.filter { $0.kind == .performance || $0.kind == .super }

        var kinds = Array(repeating: CoreKind.unknown, count: expectedCount)
        var eSlots: [Int] = []
        var nonESlots: [Int] = []

        for (index, slot) in machSlots.enumerated() {
            guard let entry = byId[slot] else { return unknown }
            let cluster = (entry.clusterType ?? "").uppercased()
            if cluster == "E" {
                eSlots.append(index)
                kinds[index] = .efficiency
            } else {
                nonESlots.append(index)
            }
        }

        if let efficiencyLevel {
            guard eSlots.count == efficiencyLevel.logicalCPU else { return unknown }
        } else if !eSlots.isEmpty {
            // Registry claims E cores but sysctl has no Efficiency level.
            return unknown
        }

        // Registry P (or blank non-E) is only a non-E candidate. Assign when
        // exactly one known non-E sysctl level remains and counts match.
        if namedNonE.count == 1, let sole = namedNonE.first {
            guard nonESlots.count == sole.logicalCPU, let kind = sole.kind else {
                // Keep verified E; leave the rest unknown.
                return kinds
            }
            for index in nonESlots {
                kinds[index] = kind
            }
            return kinds
        }

        // S/P both present (or zero named non-E): keep verified E, mark rest unknown.
        return kinds
    }

    func read(expectedCount: Int) -> [CoreKind] {
        guard expectedCount > 0 else { return [] }
        let unknown = Array(repeating: CoreKind.unknown, count: expectedCount)
        guard let machSlots = readMachSlots(), machSlots.count == expectedCount else {
            return unknown
        }
        let registry = readRegistryCPUs()
        let levels = readPerfLevels()
        let logicalTotal = sysctlInt("hw.logicalcpu")
        return Self.resolveKinds(
            expectedCount: expectedCount,
            machSlots: machSlots,
            registry: registry,
            levels: levels,
            logicalCPUTotal: logicalTotal
        )
    }

    // MARK: - sysctl

    func readPerfLevels() -> [PerfLevel] {
        guard let count = sysctlInt("hw.nperflevels"), count > 0 else { return [] }
        var levels: [PerfLevel] = []
        levels.reserveCapacity(count)
        for index in 0..<count {
            let logical = sysctlInt("hw.perflevel\(index).logicalcpu") ?? 0
            let name = sysctlString("hw.perflevel\(index).name")
            levels.append(PerfLevel(
                index: index,
                logicalCPU: logical,
                name: name,
                kind: Self.kind(fromPerfLevelName: name)
            ))
        }
        return levels
    }

    static func kind(fromPerfLevelName name: String?) -> CoreKind? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "efficiency": return .efficiency
        case "performance": return .performance
        case "super": return .super
        default: return nil
        }
    }

    private func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname(name, &value, &size, nil, 0)
        guard status == 0 else { return nil }
        return Int(value)
    }

    private func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: - Mach PROCESSOR_BASIC_INFO

    func readMachSlots() -> [Int]? {
        var processorCount: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_BASIC_INFO,
            &processorCount,
            &infoArray,
            &infoCount
        )
        guard result == KERN_SUCCESS, let infoArray, processorCount > 0 else { return nil }
        defer {
            let byteCount = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: infoArray), byteCount)
        }

        let count = Int(processorCount)
        let expectedIntegers = count * (MemoryLayout<processor_basic_info_data_t>.size
            / MemoryLayout<integer_t>.size)
        guard Int(infoCount) >= expectedIntegers else { return nil }

        let basic = UnsafeRawPointer(infoArray)
            .bindMemory(to: processor_basic_info_data_t.self, capacity: count)
        var slots: [Int] = []
        slots.reserveCapacity(count)
        for index in 0..<count {
            slots.append(Int(basic[index].slot_num))
        }
        return slots.count == count ? slots : nil
    }

    // MARK: - IORegistry IODeviceTree CPUs

    func readRegistryCPUs() -> [RegistryCPU] {
        let matching = IOServiceMatching("IOPlatformDevice")
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS
        else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var cpus: [RegistryCPU] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let name = ioName(service), name.hasPrefix("cpu") else { continue }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(
                service, &props, kCFAllocatorDefault, 0
            ) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any]
            else {
                continue
            }
            guard let logicalId = intValue(dict["logical-cpu-id"]) else { continue }
            let cluster = stringValue(dict["cluster-type"])
            cpus.append(RegistryCPU(logicalCPUId: logicalId, clusterType: cluster))
        }
        return cpus
    }

    private func ioName(_ service: io_registry_entry_t) -> String? {
        let capacity = MemoryLayout<io_name_t>.size
        let name = UnsafeMutablePointer<CChar>.allocate(capacity: capacity)
        defer { name.deallocate() }
        name.initialize(repeating: 0, count: capacity)
        guard IORegistryEntryGetName(service, name) == KERN_SUCCESS else { return nil }
        return String(decoding: UnsafeBufferPointer(start: name, count: capacity).map {
            UInt8(bitPattern: $0)
        }, as: UTF8.self)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let number = raw as? NSNumber { return number.intValue }
        if let data = raw as? Data, !data.isEmpty {
            return data.withUnsafeBytes { buffer -> Int? in
                if buffer.count >= 4 {
                    return Int(buffer.load(as: UInt32.self))
                }
                if buffer.count >= 1 {
                    return Int(buffer.load(as: UInt8.self))
                }
                return nil
            }
        }
        return nil
    }

    private func stringValue(_ raw: Any?) -> String? {
        if let value = raw as? String { return value }
        if let data = raw as? Data {
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
        return nil
    }
}
