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
    public var networkDown: Double?
    public var networkUp: Double?
    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var thermal: SystemMonitorThermal?

    public init(
        queryID: UUID? = nil,
        sampledAt: Date,
        cpu: Double? = nil,
        gpu: Double? = nil,
        memoryUsedPercent: Double? = nil,
        diskAvailableBytes: UInt64? = nil,
        networkDown: Double? = nil,
        networkUp: Double? = nil,
        batteryPercent: Int? = nil,
        isCharging: Bool? = nil,
        thermal: SystemMonitorThermal? = nil
    ) {
        self.queryID = queryID
        self.sampledAt = sampledAt
        self.cpu = cpu
        self.gpu = gpu
        self.memoryUsedPercent = memoryUsedPercent
        self.diskAvailableBytes = diskAvailableBytes
        self.networkDown = networkDown
        self.networkUp = networkUp
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.thermal = thermal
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
        self.networkDown = report.network?.downBytesPerSecond
        self.networkUp = report.network?.upBytesPerSecond
        self.batteryPercent = report.battery?.percent
        self.isCharging = report.battery?.isCharging
        self.thermal = report.thermal
    }
}

extension SystemMonitorMetric {
    /// Fixed M1 seven metrics for peer summary sharing (independent of local toggles).
    public static let peerSummaryMetrics: Set<SystemMonitorMetric> = [
        .cpu, .gpu, .memory, .disk, .network, .battery, .thermal,
    ]
}
