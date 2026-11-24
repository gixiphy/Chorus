import Foundation

public struct SystemMonitorCadenceInputs: Sendable, Equatable {
    public var enabled: Bool
    public var menuOpen: Bool
    public var sectionExpanded: Bool
    public var configuration: SystemMonitorConfiguration

    public init(
        enabled: Bool,
        menuOpen: Bool,
        sectionExpanded: Bool,
        configuration: SystemMonitorConfiguration
    ) {
        self.enabled = enabled
        self.menuOpen = menuOpen
        self.sectionExpanded = sectionExpanded
        self.configuration = configuration
    }
}

public struct SystemMonitorSchedule: Sendable, Equatable {
    public var sources: Set<SystemMonitorSource>
    public var metrics: Set<SystemMonitorMetric>
    public var interval: SystemMonitorInterval

    public init(
        sources: Set<SystemMonitorSource>,
        metrics: Set<SystemMonitorMetric>,
        interval: SystemMonitorInterval
    ) {
        self.sources = sources
        self.metrics = metrics
        self.interval = interval
    }

    public func period(of source: SystemMonitorSource) -> Double {
        switch source {
        case .fast:
            return interval.seconds
        case .power:
            return max(interval.seconds, 10)
        case .disk:
            return 60
        }
    }

    public var periods: [SystemMonitorSource: Double] {
        Dictionary(uniqueKeysWithValues: sources.map { ($0, period(of: $0)) })
    }

    public var tick: Double {
        sources.map(period(of:)).min() ?? interval.seconds
    }

    public func due(
        now: Double,
        lastRead: [SystemMonitorSource: Double]
    ) -> Set<SystemMonitorSource> {
        Set(sources.filter { source in
            guard let previous = lastRead[source] else { return true }
            return now - previous >= period(of: source) - 0.25
        })
    }
}

public enum SystemMonitorPlan: Sendable, Equatable {
    case idle
    case active(SystemMonitorSchedule)
}

public enum SystemMonitorCadence {
    public static func plan(_ inputs: SystemMonitorCadenceInputs) -> SystemMonitorPlan {
        guard inputs.enabled,
              inputs.menuOpen,
              inputs.sectionExpanded,
              !inputs.configuration.enabledMetrics.isEmpty
        else {
            return .idle
        }

        let metrics = inputs.configuration.enabledMetrics
        var sources = Set<SystemMonitorSource>()
        if metrics.contains(where: { [.cpu, .gpu, .memory, .network].contains($0) }) {
            sources.insert(.fast)
        }
        if metrics.contains(.battery) || metrics.contains(.thermal) {
            sources.insert(.power)
        }
        if metrics.contains(.disk) {
            sources.insert(.disk)
        }
        guard !sources.isEmpty else { return .idle }

        return .active(SystemMonitorSchedule(
            sources: sources,
            metrics: metrics,
            interval: inputs.configuration.interval
        ))
    }

    public static func shouldRebuildBaseline(gap: Double, period: Double) -> Bool {
        gap > 3 * period
    }
}
