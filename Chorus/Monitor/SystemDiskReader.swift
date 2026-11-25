import ChorusCore
import Foundation

struct SystemDiskReader: Sendable {
    func read() -> DiskCapacity? {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
            .volumeLocalizedNameKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity,
              total > 0
        else {
            return nil
        }
        let rawAvailable = values.volumeAvailableCapacity.map { UInt64(max(0, $0)) }
        return DiskCapacity(
            availableBytes: UInt64(max(0, available)),
            totalBytes: UInt64(total),
            volumeName: values.volumeLocalizedName,
            rawAvailableBytes: rawAvailable
        )
    }
}
