import Foundation

/// Apple Silicon core class for a Mach processor slot.
/// `super` is a reserved keyword; use ``CoreKind/super`` via backticks in switches.
public enum CoreKind: String, Sendable, Equatable, CaseIterable, Codable {
    case efficiency
    case performance
    case `super`
    case unknown
}

public struct CoreLoads: Sendable, Equatable {
    public var values: [Double?]
    /// Same length as `values`. Length mismatch or omitted kinds → all `.unknown`.
    public var kinds: [CoreKind]

    public init(_ values: [Double?]) {
        self.values = values
        self.kinds = Array(repeating: .unknown, count: values.count)
    }

    public init(values: [Double?], kinds: [CoreKind]) {
        self.values = values
        if kinds.count == values.count {
            self.kinds = kinds
        } else {
            self.kinds = Array(repeating: .unknown, count: values.count)
        }
    }

    /// Arithmetic mean of finite samples for `kind`. No valid samples → nil.
    public func average(for kind: CoreKind) -> Double? {
        let samples = zip(values, kinds).compactMap { value, sampleKind -> Double? in
            guard sampleKind == kind, let value, value.isFinite else { return nil }
            return value
        }
        guard !samples.isEmpty else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }

    /// Indices of cores matching `kind`, in Mach slot order.
    public func indices(for kind: CoreKind) -> [Int] {
        kinds.indices.filter { kinds[$0] == kind }
    }
}

/// 1 / 5 / 15 minute load averages from `getloadavg`.
public struct CPULoadAverage: Sendable, Equatable {
    public var one: Double
    public var five: Double
    public var fifteen: Double

    public init(one: Double, five: Double, fifteen: Double) {
        self.one = one
        self.five = five
        self.fifteen = fifteen
    }
}

public struct DiskIORate: Sendable, Equatable {
    public var readBytesPerSecond: Double
    public var writeBytesPerSecond: Double

    public init(readBytesPerSecond: Double, writeBytesPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }
}

public struct BatteryHealth: Sendable, Equatable {
    public var cycleCount: Int?
    public var designCapacity: Int?
    public var maxCapacity: Int?
    public var healthPercent: Int?
    public var watts: Double?

    public init(
        cycleCount: Int?,
        designCapacity: Int?,
        maxCapacity: Int?,
        healthPercent: Int?,
        watts: Double?
    ) {
        self.cycleCount = cycleCount
        self.designCapacity = designCapacity
        self.maxCapacity = maxCapacity
        self.healthPercent = healthPercent
        self.watts = watts
    }
}

public struct ProcessUsage: Sendable, Equatable {
    public var pid: Int32
    /// Process (comm) name from libproc; nil when the kernel would not give one.
    public var name: String?
    public var cpuPercent: Double
    /// Physical footprint (`ri_phys_footprint`), same basis as Activity Monitor's Memory column.
    public var memoryBytes: UInt64?

    public init(pid: Int32, name: String?, cpuPercent: Double, memoryBytes: UInt64? = nil) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

/// One raw per-process reading taken by the app-side reader.
public struct ProcessSample: Sendable, Equatable {
    public var cpuNanos: UInt64
    public var name: String?
    public var memoryBytes: UInt64?

    public init(cpuNanos: UInt64, name: String?, memoryBytes: UInt64? = nil) {
        self.cpuNanos = cpuNanos
        self.name = name
        self.memoryBytes = memoryBytes
    }
}

/// How a Top-processes row is labelled: app name (with icon) → process name → pid.
public enum ProcessDisplayName: Sendable, Equatable {
    case app(String)
    case process(String)
    case pid(Int32)

    public static func resolve(appName: String?, processName: String?, pid: Int32) -> ProcessDisplayName {
        if let appName = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !appName.isEmpty {
            return .app(appName)
        }
        if let processName = processName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !processName.isEmpty {
            return .process(processName)
        }
        return .pid(pid)
    }

    public var text: String {
        switch self {
        case .app(let name), .process(let name): return name
        case .pid(let pid): return "pid \(pid)"
        }
    }
}

/// Emphasis tier for Top-processes values. Thresholds approved 2026-12-02 (preview A).
public enum ProcessUsageLevel: Sendable, Equatable, Comparable {
    case normal, warn, hot

    public static let cpuWarnPercent: Double = 50
    public static let cpuHotPercent: Double = 100
    public static let memoryWarnBytes: UInt64 = 1 << 30
    public static let memoryHotBytes: UInt64 = 4 << 30

    public static func cpu(_ percent: Double) -> ProcessUsageLevel {
        guard percent.isFinite else { return .normal }
        if percent >= cpuHotPercent { return .hot }
        if percent >= cpuWarnPercent { return .warn }
        return .normal
    }

    public static func memory(_ bytes: UInt64?) -> ProcessUsageLevel {
        guard let bytes else { return .normal }
        if bytes >= memoryHotBytes { return .hot }
        if bytes >= memoryWarnBytes { return .warn }
        return .normal
    }
}

public struct WiFiSignal: Sendable, Equatable {
    public var rssi: Int?
    public var noise: Int?
    public var channel: Int?
    public var band: String?
    public var txRateMbps: Double?

    public init(
        rssi: Int?,
        noise: Int?,
        channel: Int?,
        band: String?,
        txRateMbps: Double?
    ) {
        self.rssi = rssi
        self.noise = noise
        self.channel = channel
        self.band = band
        self.txRateMbps = txRateMbps
    }

    /// Relative signal bar 0…1 from RSSI, linear clamp −90…−30 dBm (plan slice 3).
    public var signalBarFraction: Double? {
        Self.signalBarFraction(rssi: rssi)
    }

    public static func signalBarFraction(rssi: Int?) -> Double? {
        guard let rssi else { return nil }
        let clamped = min(-30, max(-90, Double(rssi)))
        return (clamped - (-90)) / (-30 - (-90))
    }
}

extension SystemMonitorDelta {
    /// Dedupe mounted volumes by identifier; root (`/`) first; keep externals.
    public static func orderedDiskVolumes(_ volumes: [DiskVolumeInfo]) -> [DiskVolumeInfo] {
        var byKey: [String: DiskVolumeInfo] = [:]
        var keysInOrder: [String] = []
        for volume in volumes {
            let key = volume.id.isEmpty ? volume.path : volume.id
            if let existing = byKey[key] {
                // Prefer the root filesystem entry when APFS aliases share an id.
                if (volume.isRoot || volume.path == "/") && !(existing.isRoot || existing.path == "/") {
                    byKey[key] = volume
                }
                continue
            }
            byKey[key] = volume
            keysInOrder.append(key)
        }
        let unique = keysInOrder.compactMap { byKey[$0] }
        let root = unique.filter { $0.isRoot || $0.path == "/" }
        let others = unique.filter { !($0.isRoot || $0.path == "/") }
        return root + others
    }
}

extension SystemMonitorDelta {
    /// Per-core busy percent via `SystemLoadDelta.cpu`. Core count mismatch → nil.
    /// A core whose counters regress contributes `nil` for that slot.
    public static func coreLoads(
        previous: [CPUTicks],
        current: [CPUTicks]
    ) -> CoreLoads? {
        guard previous.count == current.count, !current.isEmpty else { return nil }
        let values = zip(previous, current).map { prior, next in
            SystemLoadDelta.cpu(previous: prior, current: next)
        }
        return CoreLoads(values) // kinds attached by sampler after topology resolve
    }

    /// Top processes by CPU% over `elapsed` seconds. Missing prior / new pid skipped.
    public static func processTop(
        previous: [Int32: UInt64],
        current: [Int32: ProcessSample],
        elapsed: Double,
        limit: Int
    ) -> [ProcessUsage] {
        guard elapsed.isFinite, elapsed > 0, limit > 0 else { return [] }
        var rows: [ProcessUsage] = []
        for (pid, info) in current {
            guard let prior = previous[pid], info.cpuNanos >= prior else { continue }
            let deltaNanos = info.cpuNanos - prior
            let percent = 100.0 * Double(deltaNanos) / (elapsed * 1_000_000_000.0)
            rows.append(ProcessUsage(
                pid: pid,
                name: info.name,
                cpuPercent: percent,
                memoryBytes: info.memoryBytes
            ))
        }
        rows.sort { lhs, rhs in
            if lhs.cpuPercent == rhs.cpuPercent {
                return lhs.pid < rhs.pid
            }
            return lhs.cpuPercent > rhs.cpuPercent
        }
        return Array(rows.prefix(limit))
    }

    /// Top processes by physical footprint. Includes CPU-idle rows; skips unreadable memory.
    /// Tie-break: lower pid first. Ranking is complete before the limit is applied.
    public static func processMemoryTop(
        current: [Int32: ProcessSample],
        limit: Int
    ) -> [ProcessUsage] {
        guard limit > 0 else { return [] }
        var rows: [ProcessUsage] = []
        for (pid, info) in current {
            guard let memoryBytes = info.memoryBytes else { continue }
            rows.append(ProcessUsage(
                pid: pid,
                name: info.name,
                cpuPercent: 0,
                memoryBytes: memoryBytes
            ))
        }
        rows.sort { lhs, rhs in
            let left = lhs.memoryBytes ?? 0
            let right = rhs.memoryBytes ?? 0
            if left == right {
                return lhs.pid < rhs.pid
            }
            return left > right
        }
        return Array(rows.prefix(limit))
    }

    public static func batteryHealthPercent(max: Int, design: Int) -> Int? {
        guard design > 0 else { return nil }
        return Int((Double(max) / Double(design) * 100.0).rounded())
    }

    public static func diskIORate(
        previousRead: UInt64,
        previousWrite: UInt64,
        currentRead: UInt64,
        currentWrite: UInt64,
        elapsed: Double
    ) -> DiskIORate? {
        guard elapsed.isFinite, elapsed > 0 else { return nil }
        guard currentRead >= previousRead, currentWrite >= previousWrite else { return nil }
        return DiskIORate(
            readBytesPerSecond: Double(currentRead - previousRead) / elapsed,
            writeBytesPerSecond: Double(currentWrite - previousWrite) / elapsed
        )
    }
}
