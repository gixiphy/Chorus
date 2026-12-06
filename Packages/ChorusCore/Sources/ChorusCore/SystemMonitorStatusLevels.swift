import Foundation

/// Ordered status band for CPU / GPU / disk (green → yellow → red).
public enum SystemMonitorStatusLevel: Int, Sendable, Equatable, Comparable {
    case normal
    case caution
    case critical

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var tint: SystemMonitorStatusItemTint {
        switch self {
        case .normal: return .normal
        case .caution: return .caution
        case .critical: return .critical
        }
    }
}

/// Thresholds plus release margin for one metric.
public struct SystemMonitorStatusBand: Sendable, Equatable {
    public var cautionAtOrAbove: Double
    public var criticalAbove: Double
    public var releaseMargin: Double

    public init(cautionAtOrAbove: Double, criticalAbove: Double, releaseMargin: Double) {
        self.cautionAtOrAbove = cautionAtOrAbove
        self.criticalAbove = criticalAbove
        self.releaseMargin = releaseMargin
    }

    /// Stateless classification. Non-finite → nil (caller maps to `.unavailable`).
    public func classify(_ value: Double) -> SystemMonitorStatusLevel? {
        guard value.isFinite else { return nil }
        if value > criticalAbove { return .critical }
        if value >= cautionAtOrAbove { return .caution }
        return .normal
    }

    /// Stateful update: upgrades immediately; downgrades only after releasing by `releaseMargin`.
    public func next(
        from current: SystemMonitorStatusLevel?,
        value: Double
    ) -> SystemMonitorStatusLevel? {
        guard value.isFinite else { return nil }
        guard let raw = classify(value) else { return nil }
        guard let current else { return raw }
        if raw >= current { return raw }
        let released = classify(value + releaseMargin) ?? .normal
        return min(current, released)
    }
}

public struct SystemMonitorStatusThresholdSet: Sendable, Equatable {
    public var cpu: SystemMonitorStatusBand
    public var gpu: SystemMonitorStatusBand
    public var disk: SystemMonitorStatusBand

    public init(cpu: SystemMonitorStatusBand, gpu: SystemMonitorStatusBand, disk: SystemMonitorStatusBand) {
        self.cpu = cpu
        self.gpu = gpu
        self.disk = disk
    }

    public static let `default` = SystemMonitorStatusThresholdSet(
        cpu: SystemMonitorStatusBand(cautionAtOrAbove: 60, criticalAbove: 85, releaseMargin: 5),
        gpu: SystemMonitorStatusBand(cautionAtOrAbove: 60, criticalAbove: 85, releaseMargin: 5),
        disk: SystemMonitorStatusBand(cautionAtOrAbove: 80, criticalAbove: 90, releaseMargin: 2)
    )
}

/// Tint per metric, already resolved (incl. hysteresis when produced by a tracker).
public struct SystemMonitorStatusLevels: Sendable, Equatable {
    public var cpu: SystemMonitorStatusItemTint
    public var gpu: SystemMonitorStatusItemTint
    public var memory: SystemMonitorStatusItemTint
    public var disk: SystemMonitorStatusItemTint

    public init(
        cpu: SystemMonitorStatusItemTint = .unavailable,
        gpu: SystemMonitorStatusItemTint = .unavailable,
        memory: SystemMonitorStatusItemTint = .unavailable,
        disk: SystemMonitorStatusItemTint = .unavailable
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.disk = disk
    }

    /// Used-disk percent shared by columns and levels. `totalBytes == 0` → NaN.
    public static func diskUsedPercent(_ disk: DiskCapacity) -> Double {
        guard disk.totalBytes > 0 else { return .nan }
        return 100.0 * Double(disk.totalBytes - disk.availableBytes) / Double(disk.totalBytes)
    }

    /// Stateless mapping (peers, settings preview, title text).
    public static func stateless(
        _ snapshot: SystemMonitorSnapshot?,
        thresholds: SystemMonitorStatusThresholdSet = .default
    ) -> Self {
        let cpuTint = thresholds.cpu.classify(snapshot?.cpu ?? .nan)?.tint ?? .unavailable

        let gpuTint: SystemMonitorStatusItemTint = {
            switch snapshot?.gpu {
            case .unsupported:
                return .unavailable
            case .percent(let value):
                return thresholds.gpu.classify(value)?.tint ?? .unavailable
            case nil:
                return .unavailable
            }
        }()

        let memoryTint = SystemMonitorStatusThresholds.memoryPressure(snapshot?.memory?.pressure)

        let diskTint: SystemMonitorStatusItemTint = {
            guard let disk = snapshot?.disk else { return .unavailable }
            return thresholds.disk.classify(diskUsedPercent(disk))?.tint ?? .unavailable
        }()

        return Self(cpu: cpuTint, gpu: gpuTint, memory: memoryTint, disk: diskTint)
    }
}

/// Per-machine hysteresis tracker for CPU / GPU / disk; memory follows pressure with no margin.
public struct SystemMonitorStatusLevelTracker: Sendable {
    public var thresholds: SystemMonitorStatusThresholdSet
    private var cpuLevel: SystemMonitorStatusLevel?
    private var gpuLevel: SystemMonitorStatusLevel?
    private var diskLevel: SystemMonitorStatusLevel?

    public init(thresholds: SystemMonitorStatusThresholdSet = .default) {
        self.thresholds = thresholds
    }

    public mutating func update(_ snapshot: SystemMonitorSnapshot?) -> SystemMonitorStatusLevels {
        guard let snapshot else {
            cpuLevel = nil
            gpuLevel = nil
            diskLevel = nil
            return SystemMonitorStatusLevels()
        }

        cpuLevel = thresholds.cpu.next(from: cpuLevel, value: snapshot.cpu ?? .nan)

        switch snapshot.gpu {
        case .unsupported:
            gpuLevel = nil
        case .percent(let value):
            gpuLevel = thresholds.gpu.next(from: gpuLevel, value: value)
        case nil:
            gpuLevel = thresholds.gpu.next(from: gpuLevel, value: .nan)
        }

        if let disk = snapshot.disk {
            diskLevel = thresholds.disk.next(
                from: diskLevel,
                value: SystemMonitorStatusLevels.diskUsedPercent(disk)
            )
        } else {
            diskLevel = thresholds.disk.next(from: diskLevel, value: .nan)
        }

        return SystemMonitorStatusLevels(
            cpu: cpuLevel?.tint ?? .unavailable,
            gpu: {
                if case .unsupported = snapshot.gpu { return .unavailable }
                return gpuLevel?.tint ?? .unavailable
            }(),
            memory: SystemMonitorStatusThresholds.memoryPressure(snapshot.memory?.pressure),
            disk: diskLevel?.tint ?? .unavailable
        )
    }
}
