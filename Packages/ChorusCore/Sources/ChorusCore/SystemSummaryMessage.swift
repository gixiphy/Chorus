import Foundation

/// Query for a peer's numeric system summary.
/// Requires both sides to advertise `SystemSummary.capability` in hello.
public struct SystemSummaryQuery: Codable, Sendable, Equatable {
    public let id: UUID

    public init(id: UUID = UUID()) {
        self.id = id
    }
}

/// Numeric-only system summary exchanged over the peer channel.
/// No process names, SSID, or other identifying strings.
public struct SystemSummary: Codable, Sendable, Equatable {
    public static let capability = "systemSummary.v1"

    public var queryID: UUID?
    public var sampledAt: Date
    public var cpu: Double?
    public var gpu: Double?
    public var memoryUsedPercent: Double?
    public var diskAvailableBytes: UInt64?
    /// Used percent of the volume (0…100); nil when total is unknown.
    public var diskUsedPercent: Double?
    public var networkDown: Double?
    public var networkUp: Double?
    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var thermal: SystemMonitorThermal?
    /// Only `true` for a UPS source; absent for internal battery / legacy peers.
    public var isUPS: Bool?
    /// Actual AC state; absent from legacy peers, which fall back to `isCharging`.
    public var onAC: Bool?

    public init(
        queryID: UUID? = nil,
        sampledAt: Date,
        cpu: Double? = nil,
        gpu: Double? = nil,
        memoryUsedPercent: Double? = nil,
        diskAvailableBytes: UInt64? = nil,
        diskUsedPercent: Double? = nil,
        networkDown: Double? = nil,
        networkUp: Double? = nil,
        batteryPercent: Int? = nil,
        isCharging: Bool? = nil,
        thermal: SystemMonitorThermal? = nil,
        isUPS: Bool? = nil,
        onAC: Bool? = nil
    ) {
        self.queryID = queryID
        self.sampledAt = sampledAt
        self.cpu = cpu
        self.gpu = gpu
        self.memoryUsedPercent = memoryUsedPercent
        self.diskAvailableBytes = diskAvailableBytes
        self.diskUsedPercent = diskUsedPercent
        self.networkDown = networkDown
        self.networkUp = networkUp
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.thermal = thermal
        self.isUPS = isUPS
        self.onAC = onAC
    }

    public init(report: SystemStatsReport, queryID: UUID? = nil) {
        self.queryID = queryID
        self.sampledAt = report.sampledAt
        self.cpu = report.cpu
        self.gpu = report.gpu
        if let memory = report.memory, memory.totalBytes > 0 {
            self.memoryUsedPercent = Double(memory.usedBytes) / Double(memory.totalBytes) * 100
        } else {
            self.memoryUsedPercent = nil
        }
        self.diskAvailableBytes = report.disk?.availableBytes
        if let disk = report.disk, disk.totalBytes > 0 {
            self.diskUsedPercent =
                Double(disk.totalBytes - disk.availableBytes) / Double(disk.totalBytes) * 100
        } else {
            self.diskUsedPercent = nil
        }
        self.networkDown = report.network?.downBytesPerSecond
        self.networkUp = report.network?.upBytesPerSecond
        self.batteryPercent = report.battery?.percent
        self.isCharging = report.battery?.isCharging
        self.thermal = report.thermal
        self.isUPS = report.battery?.isUPS
        self.onAC = report.battery?.onAC
    }

    /// Snapshot shape for the same combined-column pipeline as the local status item.
    public func asStatusSnapshot() -> SystemMonitorSnapshot {
        let memory: MemoryUsage? = {
            guard let percent = memoryUsedPercent, percent.isFinite else { return nil }
            let clamped = min(max(percent, 0), 100)
            let total: UInt64 = 100
            let used = UInt64(clamped.rounded())
            return MemoryUsage(
                totalBytes: total,
                usedBytes: min(used, total),
                compressedBytes: 0,
                swapUsedBytes: 0
            )
        }()
        let disk: DiskCapacity? = {
            guard let percent = diskUsedPercent, percent.isFinite else { return nil }
            let clamped = min(max(percent, 0), 100)
            let total: UInt64 = 100
            let used = UInt64(clamped.rounded())
            return DiskCapacity(
                availableBytes: total &- min(used, total),
                totalBytes: total
            )
        }()
        let network: NetworkRate? = {
            guard networkDown != nil || networkUp != nil else { return nil }
            return NetworkRate(
                downBytesPerSecond: networkDown ?? 0,
                upBytesPerSecond: networkUp ?? 0
            )
        }()
        let power: PowerReading? = {
            let isUPS = isUPS == true
            let battery: BatteryDetail? = {
                guard batteryPercent != nil || isUPS else { return nil }
                return BatteryDetail(
                    percent: batteryPercent,
                    isCharging: isCharging,
                    // UPS keeps its actual (possibly unknown) AC state;
                    // other sources fall back to `isCharging` for legacy peers.
                    onAC: isUPS ? onAC : (onAC ?? isCharging),
                    minutesToEmpty: nil,
                    minutesToFull: nil
                )
            }()
            guard battery != nil || thermal != nil else { return nil }
            return PowerReading(
                hasInternalBattery: isUPS ? false : batteryPercent != nil,
                battery: battery,
                thermal: thermal ?? .unknown
            )
        }()
        let gpuValue: SystemMonitorGPU? = gpu.map { .percent($0) }
        return SystemMonitorSnapshot(
            cpu: cpu,
            gpu: gpuValue,
            memory: memory,
            network: network,
            power: power,
            disk: disk,
            // Peer summaries have rates only — use the network glyph, not wifi.slash.
            primaryInterfaceIsEthernet: network != nil ? true : nil
        )
    }
}

extension SystemMonitorMetric {
    /// Fixed M1 seven metrics for peer summary sharing (independent of local toggles).
    public static let peerSummaryMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]
}
