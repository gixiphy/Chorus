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
        var pids = [pid_t](repeating: 0, count: Self.maxPIDs)
        let bufferSize = Int32(MemoryLayout<pid_t>.size * pids.count)
        let count = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, bufferSize)
        guard count > 0 else { return nil }
        let pidCount = min(Int(count) / MemoryLayout<pid_t>.size, pids.count)
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else {
            return nil
        }

        var result: [Int32: ProcessSample] = [:]
        result.reserveCapacity(pidCount)
        for index in 0..<pidCount {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { raw in
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, raw)
                }
            }
            guard status == 0, usage.ri_proc_start_abstime != 0 else { continue }

            // rusage reports CPU time in Mach ticks, like PROC_PIDTASKINFO.
            let ticks = usage.ri_user_time + usage.ri_system_time
            let nanos = ticks / UInt64(timebase.denom) * UInt64(timebase.numer)
                + (ticks % UInt64(timebase.denom)) * UInt64(timebase.numer) / UInt64(timebase.denom)
            result[pid] = ProcessSample(
                cpuNanos: nanos,
                name: Self.processName(pid),
                memoryBytes: usage.ri_phys_footprint,
                startIdentity: usage.ri_proc_start_abstime,
                diskBytesRead: usage.ri_diskio_bytesread,
                diskBytesWritten: usage.ri_diskio_byteswritten,
                energyNanojoules: usage.ri_energy_nj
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
}
