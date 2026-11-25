import ChorusCore
import Darwin
import Foundation

struct SystemMemoryReader: Sendable {
    /// host_statistics64(HOST_VM_INFO64) seam. Production reads live pages;
    /// tests inject known internal/purgeable/external/active at this boundary.
    struct VMPages: Sendable, Equatable {
        var pageSize: UInt64
        var internalPages: UInt64
        var purgeablePages: UInt64
        var externalPages: UInt64
        var activePages: UInt64
        var wiredPages: UInt64
        var compressorPages: UInt64
        var totalBytes: UInt64
        var swapUsedBytes: UInt64
    }

    private let vmPagesProvider: (@Sendable () -> VMPages?)?

    init(vmPagesProvider: (@Sendable () -> VMPages?)? = nil) {
        self.vmPagesProvider = vmPagesProvider
    }

    func read() -> MemoryUsage? {
        let pages: VMPages
        if let vmPagesProvider {
            guard let provided = vmPagesProvider() else { return nil }
            pages = provided
        } else {
            guard let live = Self.readLiveVMPages() else { return nil }
            pages = live
        }

        return SystemMonitorDelta.memoryUsage(
            pageSize: pages.pageSize,
            internalPages: pages.internalPages,
            purgeablePages: pages.purgeablePages,
            externalPages: pages.externalPages,
            wired: pages.wiredPages,
            compressor: pages.compressorPages,
            total: pages.totalBytes,
            swapUsed: pages.swapUsedBytes
        )
    }

    private static func readLiveVMPages() -> VMPages? {
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapStatus = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        let swapUsed = swapStatus == 0 ? UInt64(swap.xsu_used) : 0

        return VMPages(
            pageSize: UInt64(pageSize),
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            externalPages: UInt64(stats.external_page_count),
            activePages: UInt64(stats.active_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            totalBytes: ProcessInfo.processInfo.physicalMemory,
            swapUsedBytes: swapUsed
        )
    }
}
