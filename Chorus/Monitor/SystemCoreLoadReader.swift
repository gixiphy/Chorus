import ChorusCore
import Darwin
import Foundation

struct SystemCoreLoadReader: Sendable {
    func read() -> [CPUTicks]? {
        var processorCount: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &processorCount,
            &infoArray,
            &infoCount
        )
        guard result == KERN_SUCCESS, let infoArray else { return nil }
        defer {
            let byteCount = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: infoArray), byteCount)
        }

        let stride = MemoryLayout<processor_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        guard stride > 0, processorCount > 0 else { return nil }

        var cores: [CPUTicks] = []
        cores.reserveCapacity(Int(processorCount))
        for index in 0..<Int(processorCount) {
            let base = index * stride
            // Shortened Mach buffer → reader failure (do not return a shorter valid array).
            guard base + 3 < Int(infoCount) else { return nil }
            let user = UInt64(UInt32(bitPattern: infoArray[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: infoArray[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: infoArray[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: infoArray[base + Int(CPU_STATE_NICE)]))
            cores.append(CPUTicks(user: user, system: system, nice: nice, idle: idle))
        }
        guard cores.count == Int(processorCount) else { return nil }
        return cores
    }
}
