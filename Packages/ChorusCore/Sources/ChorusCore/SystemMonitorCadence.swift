import Foundation

public struct SystemMonitorCadenceInputs: Sendable, Equatable {
    public var enabled: Bool
    public var menuOpen: Bool
    public var sectionExpanded: Bool
    public var configuration: SystemMonitorConfiguration
    /// M2: secondary status item consumer (defaults keep M1 behaviour).
    public var statusItemEnabled: Bool
    public var statusItemVisible: Bool
    public var statusItemOccluded: Bool
    public var statusItemMetrics: Set<SystemMonitorMetric>
    /// Experimental SMC readout for detail panel and status-item TEMP (°C).
    public var smcEnabled: Bool
    /// Once true for this run, Cadence omits `.smc` until preferences stop/retry.
    public var smcBlocked: Bool
    /// Status-item detail popover open: schedule like menu + section expanded.
    public var statusItemDetailOpen: Bool
    /// Desktop widget consumer (b144).
    public var desktopWidgetVisible: Bool
    public var desktopWidgetMetrics: Set<SystemMonitorMetric>

    public init(
        enabled: Bool,
        menuOpen: Bool,
        sectionExpanded: Bool,
        configuration: SystemMonitorConfiguration,
        statusItemEnabled: Bool = false,
        statusItemVisible: Bool = false,
        statusItemOccluded: Bool = false,
        statusItemMetrics: Set<SystemMonitorMetric> = [.cpu, .memory],
        smcEnabled: Bool = false,
        smcBlocked: Bool = false,
        statusItemDetailOpen: Bool = false,
        desktopWidgetVisible: Bool = false,
        desktopWidgetMetrics: Set<SystemMonitorMetric> = [.cpu, .memory, .network]
    ) {
        self.enabled = enabled
        self.menuOpen = menuOpen
        self.sectionExpanded = sectionExpanded
        self.configuration = configuration
        self.statusItemEnabled = statusItemEnabled
        self.statusItemVisible = statusItemVisible
        self.statusItemOccluded = statusItemOccluded
        self.statusItemMetrics = statusItemMetrics
        self.smcEnabled = smcEnabled
        self.smcBlocked = smcBlocked
        self.statusItemDetailOpen = statusItemDetailOpen
        self.desktopWidgetVisible = desktopWidgetVisible
        self.desktopWidgetMetrics = desktopWidgetMetrics
    }
}

public struct SystemMonitorSchedule: Sendable, Equatable {
    public var sources: Set<SystemMonitorSource>
    public var metrics: Set<SystemMonitorMetric>
    public var interval: SystemMonitorInterval
    /// Override for `.fast` period (status item occlusion / min interval).
    public var fastPeriodOverride: Double?
    /// After the first tick that introduces a rate metric, schedule the next
    /// fast sample this many seconds later so differential values warm quickly.
    public var warmupFollowUp: Double
    /// Fixed at plan time so the sampling loop reuses one generation's
    /// periods and tick instead of rebuilding them on every tick.
    public let periods: [SystemMonitorSource: Double]
    public let tick: Double

    public init(
        sources: Set<SystemMonitorSource>,
        metrics: Set<SystemMonitorMetric>,
        interval: SystemMonitorInterval,
        fastPeriodOverride: Double? = nil,
        warmupFollowUp: Double = 1
    ) {
        self.sources = sources
        self.metrics = metrics
        self.interval = interval
        self.fastPeriodOverride = fastPeriodOverride
        self.warmupFollowUp = warmupFollowUp
        let periods = Dictionary(uniqueKeysWithValues: sources.map {
            ($0, Self.period(of: $0, interval: interval, fastPeriodOverride: fastPeriodOverride))
        })
        self.periods = periods
        self.tick = periods.values.min() ?? interval.seconds
    }

    public func period(of source: SystemMonitorSource) -> Double {
        Self.period(of: source, interval: interval, fastPeriodOverride: fastPeriodOverride)
    }

    private static func period(
        of source: SystemMonitorSource,
        interval: SystemMonitorInterval,
        fastPeriodOverride: Double?
    ) -> Double {
        switch source {
        case .fast:
            return fastPeriodOverride ?? interval.seconds
        case .power:
            return max(interval.seconds, 10)
        case .disk:
            return 60
        case .batteryHealth:
            return 60
        case .processes:
            return max(interval.seconds, 3)
        case .wifi:
            return 10
        case .smc:
            return max(interval.seconds, 5)
        }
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
        guard inputs.enabled else { return .idle }

        // b144: main menu is no longer a monitor consumer; only the status-item
        // detail popover schedules the full metric set. menuOpen / sectionExpanded
        // remain on the inputs struct for API compatibility but are ignored here.
        let menuConsumer = inputs.statusItemDetailOpen
        let statusConsumer = inputs.statusItemEnabled && inputs.statusItemVisible
        let widgetConsumer = inputs.desktopWidgetVisible
        guard menuConsumer || statusConsumer || widgetConsumer else { return .idle }

        let allMetrics = inputs.configuration.enabledMetrics
        let allowedStatus = SystemMonitorStatusItemConfiguration.allowedMetrics
        let effectiveStatusMetrics: Set<SystemMonitorMetric> = {
            let intersection = inputs.statusItemMetrics.intersection(allowedStatus)
            return intersection.isEmpty ? [.cpu, .thermal, .gpu, .battery] : intersection
        }()
        // TEMP column needs °C while the status item is visible, not only when
        // the detail panel is open — otherwise closing the panel drops SMC.
        let statusItemWantsSMC = statusConsumer
            && effectiveStatusMetrics.contains(.thermal)
            && inputs.smcEnabled
            && !inputs.smcBlocked
        let smcConsumer = (menuConsumer || statusItemWantsSMC) && inputs.smcEnabled && !inputs.smcBlocked
        guard !allMetrics.isEmpty || statusConsumer || smcConsumer || widgetConsumer else { return .idle }

        var sources = Set<SystemMonitorSource>()
        var metrics = Set<SystemMonitorMetric>()
        var fastPeriod: Double?

        if menuConsumer {
            metrics.formUnion(allMetrics)
            if allMetrics.contains(where: {
                [.cpu, .gpu, .memory, .network, .cpuCores, .diskIO].contains($0)
            }) {
                sources.insert(.fast)
            }
            if allMetrics.contains(.battery) || allMetrics.contains(.thermal) {
                sources.insert(.power)
            }
            if allMetrics.contains(.disk) {
                sources.insert(.disk)
            }
            if allMetrics.contains(.batteryHealth) {
                sources.insert(.batteryHealth)
            }
            if allMetrics.contains(.processes) {
                sources.insert(.processes)
            }
            if allMetrics.contains(.wifiSignal) {
                sources.insert(.wifi)
            }
            if inputs.smcEnabled, !inputs.smcBlocked {
                sources.insert(.smc)
                metrics.insert(.temperatures)
                metrics.insert(.fans)
            }
            if sources.contains(.fast) {
                fastPeriod = inputs.configuration.interval.seconds
            }
        }

        if statusConsumer {
            metrics.formUnion(effectiveStatusMetrics)
            // Only fast-served fields need the fast source; a disk- or
            // battery-only item keeps just its slow source.
            let statusNeedsFast = !effectiveStatusMetrics.isDisjoint(
                with: [.cpu, .gpu, .memory, .network]
            )
            if statusNeedsFast {
                sources.insert(.fast)
            }
            if effectiveStatusMetrics.contains(.battery) || effectiveStatusMetrics.contains(.thermal) {
                sources.insert(.power)
            }
            if effectiveStatusMetrics.contains(.disk) {
                sources.insert(.disk)
            }
            if effectiveStatusMetrics.contains(.wifiSignal) {
                sources.insert(.wifi)
            }
            if statusItemWantsSMC {
                sources.insert(.smc)
                metrics.insert(.temperatures)
                metrics.insert(.fans)
            }
            if statusNeedsFast {
                // Menu-bar-only sampling floors at 5 s; an open detail panel
                // (handled above) still wins with the configured interval.
                let base = max(inputs.configuration.interval.seconds, 5)
                let statusFast = inputs.statusItemOccluded ? base * 4 : base
                if let existing = fastPeriod {
                    fastPeriod = min(existing, statusFast)
                } else {
                    fastPeriod = statusFast
                }
            }
        }

        if widgetConsumer {
            let widgetMetrics = inputs.desktopWidgetMetrics.intersection([.cpu, .memory, .network])
            metrics.formUnion(widgetMetrics.isEmpty ? [.cpu, .memory, .network] : widgetMetrics)
            sources.insert(.fast)
            let base = max(inputs.configuration.interval.seconds, 2)
            if let existing = fastPeriod {
                fastPeriod = min(existing, base)
            } else {
                fastPeriod = base
            }
        }

        guard !sources.isEmpty else { return .idle }

        return .active(SystemMonitorSchedule(
            sources: sources,
            metrics: metrics,
            interval: inputs.configuration.interval,
            fastPeriodOverride: sources.contains(.fast) ? fastPeriod : nil
        ))
    }

    public static func shouldRebuildBaseline(gap: Double, period: Double) -> Bool {
        gap > 3 * period
    }
}
