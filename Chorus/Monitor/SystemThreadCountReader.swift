import ChorusCore
import Darwin
import Foundation

struct SystemThreadCountReader: Sendable {
    /// Mach load-info seam. Production uses `processor_set_statistics`;
    /// tests inject fixed thread/task counts at this boundary.
    struct LoadInfo: Sendable, Equatable {
        var threadCount: Int32
        var taskCount: Int32
    }

    private let loadInfoProvider: (@Sendable () -> LoadInfo?)?

    init(loadInfoProvider: (@Sendable () -> LoadInfo?)? = nil) {
        self.loadInfoProvider = loadInfoProvider
    }

    /// processor_set_statistics(PROCESSOR_SET_LOAD_INFO); unprivileged on macOS 26/27.
    func read() -> SystemTaskCounts? {
        let info: LoadInfo
        if let loadInfoProvider {
            guard let provided = loadInfoProvider() else { return nil }
            info = provided
        } else {
            guard let live = Self.readLiveLoadInfo() else { return nil }
            info = live
        }
        guard info.threadCount > 0 else { return nil }
        return SystemTaskCounts(threads: Int(info.threadCount), tasks: Int(info.taskCount))
    }

    private static func readLiveLoadInfo() -> LoadInfo? {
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
        return LoadInfo(threadCount: info.thread_count, taskCount: info.task_count)
    }
}
