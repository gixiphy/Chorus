import ChorusCore
import Darwin
import Foundation

struct SystemProcessReader: Sendable {
    private static let maxPIDs = 2000

    func read() -> [Int32: (cpuNanos: UInt64, name: String)]? {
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

        var result: [Int32: (cpuNanos: UInt64, name: String)] = [:]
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

            var nameBuffer = [CChar](repeating: 0, count: Int(MAXCOMLEN) + 1)
            let nameLen = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let name: String
            if nameLen > 0 {
                name = String(cString: nameBuffer)
            } else {
                name = "pid-\(pid)"
            }
            result[pid] = (nanos, name)
        }
        return result.isEmpty ? nil : result
    }
}
