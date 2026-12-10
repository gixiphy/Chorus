import ChorusCore
import Foundation

struct SystemDiskReader: Sendable {
    func read() -> DiskCapacity? {
        capacity(for: URL(fileURLWithPath: "/"))
    }

    /// Local non-hidden volumes (including external); root first, aliases deduped.
    func readVolumes() -> [DiskVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeIsLocalKey,
            .volumeIsRootFileSystemKey,
            .volumeIsEjectableKey,
            .volumeIsRemovableKey,
            .volumeIsInternalKey,
            .volumeIdentifierKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
            .volumeLocalizedNameKey,
            .isVolumeKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            if let root = capacity(for: URL(fileURLWithPath: "/")) {
                return [
                    DiskVolumeInfo(
                        id: "/",
                        path: "/",
                        capacity: root,
                        isRoot: true,
                        isExternal: false
                    ),
                ]
            }
            return []
        }

        var collected: [DiskVolumeInfo] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            // Require local volumes; keep external physical volumes (not internal).
            guard values.volumeIsLocal == true else { continue }
            guard let capacity = capacity(from: values, fallbackName: url.lastPathComponent) else {
                continue
            }
            let path = url.path
            let isRoot = values.volumeIsRootFileSystem == true || path == "/"
            // External physical volumes report volumeIsInternal == false; keep them (F5).
            let isExternal = !isRoot && values.volumeIsInternal == false
            let id: String = {
                if let identifier = values.volumeIdentifier {
                    return String(describing: identifier)
                }
                return path
            }()
            collected.append(
                DiskVolumeInfo(
                    id: id,
                    path: path,
                    capacity: capacity,
                    isRoot: isRoot,
                    isExternal: isExternal
                )
            )
        }
        return SystemMonitorDelta.orderedDiskVolumes(collected)
    }

    private func capacity(for url: URL) -> DiskCapacity? {
        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
            .volumeLocalizedNameKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        return capacity(from: values, fallbackName: url.lastPathComponent)
    }

    private func capacity(
        from values: URLResourceValues,
        fallbackName: String
    ) -> DiskCapacity? {
        guard let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity,
              total > 0
        else {
            return nil
        }
        let clampedAvailable = UInt64(min(max(0, available), Int64(total)))
        let rawAvailable = values.volumeAvailableCapacity.map { UInt64(max(0, $0)) }
        let name = values.volumeLocalizedName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        return DiskCapacity(
            availableBytes: clampedAvailable,
            totalBytes: UInt64(total),
            volumeName: name,
            rawAvailableBytes: rawAvailable.map { min($0, UInt64(total)) }
        )
    }
}
