import ChorusCore
import Darwin
import Foundation

struct SystemProcessReader: Sendable {
    private static let maxPIDs = 2000

    /// libproc's `proc_name` rejects buffers under `2 * MAXCOMLEN` (32 bytes) with ENOMEM;
    /// the old `MAXCOMLEN + 1` (17) buffer made every Top-processes row fall back to the pid.
    static let nameBufferSize = Int(2 * MAXCOMLEN) + 1

    func read() -> [Int32: ProcessSample]? {
        let uid = getuid()
        var capacity = Self.maxPIDs
        var pids = [pid_t](repeating: 0, count: capacity)
        var count = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(MemoryLayout<pid_t>.size * capacity))
        if count <= 0 {
            return nil
        }
        if count > capacity {
            capacity = min(Int(count), Self.maxPIDs)
            pids = [pid_t](repeating: 0, count: capacity)
            count = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(MemoryLayout<pid_t>.size * capacity))
            guard count > 0 else { return nil }
        }

        let pidCount = min(Int(count) / MemoryLayout<pid_t>.size, Self.maxPIDs, pids.count)
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else {
            return nil
        }

        var result: [Int32: ProcessSample] = [:]
        result.reserveCapacity(pidCount)
        for index in 0..<pidCount {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var info = proc_taskinfo()
            let infoSize = Int32(MemoryLayout<proc_taskinfo>.size)
            let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, infoSize)
            guard got == infoSize else { continue }

            let ticks = info.pti_total_user &+ info.pti_total_system
            let nanos = ticks / UInt64(timebase.denom) * UInt64(timebase.numer)
                + (ticks % UInt64(timebase.denom)) * UInt64(timebase.numer) / UInt64(timebase.denom)

            result[pid] = ProcessSample(
                cpuNanos: nanos,
                name: Self.processName(pid),
                memoryBytes: Self.physicalFootprint(pid)
            )
        }
        return result.isEmpty ? nil : result
    }

    static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: nameBufferSize)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self)
        guard !name.isEmpty else { return nil }
        // p_name stops near 2*MAXCOMLEN; recover long names (e.g. "Google Chrome Helper
        // (Renderer)") from the executable path when the short one is its prefix.
        if bytes.count >= Int(2 * MAXCOMLEN) - 2, let full = executableName(pid), full.hasPrefix(name) {
            return full
        }
        return name
    }

    static func executableName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let last = (String(decoding: bytes, as: UTF8.self) as NSString).lastPathComponent
        return last.isEmpty ? nil : last
    }

    /// `ri_phys_footprint`: the figure Activity Monitor shows in its Memory column.
    static func physicalFootprint(_ pid: pid_t) -> UInt64? {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { raw in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, raw)
            }
        }
        guard status == 0 else { return nil }
        return usage.ri_phys_footprint
    }
}
