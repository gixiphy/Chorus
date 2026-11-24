import Foundation

public enum SystemMonitorDelta {
    /// Separate up/down rates across already-classified interfaces.
    /// Empty `current` → 0/0. No comparable interface → nil.
    public static func networkRate(
        previous: [NetworkInterfaceCounters],
        current: [NetworkInterfaceCounters],
        elapsed: Double
    ) -> NetworkRate? {
        guard elapsed.isFinite, elapsed > 0 else { return nil }
        if current.isEmpty {
            return NetworkRate(downBytesPerSecond: 0, upBytesPerSecond: 0)
        }

        let previousByKey = Dictionary(
            uniqueKeysWithValues: previous.map { (key($0), $0) }
        )
        var down: UInt64 = 0
        var up: UInt64 = 0
        var comparableCount = 0

        for iface in current {
            guard let prior = previousByKey[key(iface)] else { continue }
            guard iface.received >= prior.received, iface.sent >= prior.sent else { continue }
            down += iface.received - prior.received
            up += iface.sent - prior.sent
            comparableCount += 1
        }

        guard comparableCount > 0 else { return nil }
        return NetworkRate(
            downBytesPerSecond: Double(down) / elapsed,
            upBytesPerSecond: Double(up) / elapsed
        )
    }

    /// used = (active+wired+compressor)×pageSize, clamped to total.
    public static func memoryUsage(
        pageSize: UInt64,
        active: UInt64,
        wired: UInt64,
        compressor: UInt64,
        total: UInt64,
        swapUsed: UInt64
    ) -> MemoryUsage {
        let pages = active &+ wired &+ compressor
        let rawUsed = pageSize == 0 ? UInt64(0) : pages &* pageSize
        let used = min(rawUsed, total)
        let compressedBytes = pageSize == 0 ? UInt64(0) : compressor &* pageSize
        let wiredBytes = pageSize == 0 ? UInt64(0) : wired &* pageSize
        let appBytes = pageSize == 0 ? UInt64(0) : active &* pageSize
        return MemoryUsage(
            totalBytes: total,
            usedBytes: used,
            compressedBytes: compressedBytes,
            swapUsedBytes: swapUsed,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            cachedBytes: nil
        )
    }

    private static func key(_ iface: NetworkInterfaceCounters) -> String {
        "\(iface.index):\(iface.name)"
    }
}
