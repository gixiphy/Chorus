import ChorusCore
import Darwin
import Foundation

struct SystemThreadCountReader: Sendable {
    /// processor_set_statistics(PROCESSOR_SET_LOAD_INFO); unprivileged on macOS 26/27.
    func read() -> SystemTaskCounts? {
        var pset: processor_set_name_t = 0
        let host = mach_host_self()
        guard processor_set_default(host, &pset) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, pset) }

        var info = processor_set_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<processor_set_load_info>.size / MemoryLayout<natural_t>.size
        )
        let kr = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                processor_set_statistics(pset, PROCESSOR_SET_LOAD_INFO, rebound, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        guard info.thread_count > 0 else { return nil }
        return SystemTaskCounts(threads: Int(info.thread_count), tasks: Int(info.task_count))
    }
}
