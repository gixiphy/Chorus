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
    /// Detail-panel disclosure set (from `SystemMonitorPreferences.panelExpanded`).
    /// When CPU is enabled and expanded under a detail consumer, cadence adds `.cpuCores`.
    public var detailExpanded: Set<SystemMonitorMetric>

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
        desktopWidgetMetrics: Set<SystemMonitorMetric> = [.cpu, .memory, .network],
        detailExpanded: Set<SystemMonitorMetric> = []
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
        self.detailExpanded = detailExpanded
    }
}

public struct SystemMonitorSchedule: Sendable, Equatable {
    public var sources: Set<SystemMonitorSource>
    public var metrics: Set<SystemMonitorMetric>
    /// Override for `.fast` period (status item / detail / widget demand).
    public var fastPeriodOverride: Double?
    /// After the first tick that introduces a rate metric, schedule the next
    /// fast sample this many seconds later so differential values warm quickly.
    public var warmupFollowUp: Double
    public var readsPowerAdapter: Bool
    /// Fixed at plan time so the sampling loop reuses one generation's
    /// periods and tick instead of rebuilding them on every tick.
    public let periods: [SystemMonitorSource: Double]
    public let tick: Double

    public init(
        sources: Set<SystemMonitorSource>,
        metrics: Set<SystemMonitorMetric>,
        fastPeriodOverride: Double? = nil,
        warmupFollowUp: Double = 1,
        readsPowerAdapter: Bool = false
    ) {
        self.sources = sources
        self.metrics = metrics
        self.fastPeriodOverride = fastPeriodOverride
        self.warmupFollowUp = warmupFollowUp
        self.readsPowerAdapter = readsPowerAdapter
        let periods = Dictionary(uniqueKeysWithValues: sources.map {
            ($0, Self.period(of: $0, fastPeriodOverride: fastPeriodOverride))
        })
        self.periods = periods
        self.tick = periods.values.min() ?? SystemMonitorCadence.detailFastPeriod
    }

    public func period(of source: SystemMonitorSource) -> Double {
        Self.period(of: source, fastPeriodOverride: fastPeriodOverride)
    }

    private static func period(
        of source: SystemMonitorSource,
        fastPeriodOverride: Double?
    ) -> Double {
        switch source {
        case .fast:
            return fastPeriodOverride ?? SystemMonitorCadence.detailFastPeriod
        case .power:
            return SystemMonitorCadence.powerPeriod
        case .disk:
            return SystemMonitorCadence.diskPeriod
        case .batteryHealth:
            return SystemMonitorCadence.batteryHealthPeriod
        case .processes:
            return SystemMonitorCadence.processPeriod
        case .wifi:
            return SystemMonitorCadence.wifiPeriod
        case .smc:
            return SystemMonitorCadence.smcPeriod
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
    /// Visible status-item fast period when fast fields are enabled.
    public static let statusItemVisibleFastPeriod: Double = 5
    /// Occluded status-item fast period (visible × 4).
    public static let statusItemOccludedFastPeriod: Double = 20
    /// Detail popover / panel fast period.
    public static let detailFastPeriod: Double = 2
    /// Desktop widget fast period.
    public static let widgetFastPeriod: Double = 2
    public static let processPeriod: Double = 3
    public static let smcPeriod: Double = 5
    public static let powerPeriod: Double = 10
    public static let wifiPeriod: Double = 10
    public static let diskPeriod: Double = 60
    public static let batteryHealthPeriod: Double = 60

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
            // Strip legacy `.cpuCores` / demand-only `.memoryTop` prefs, then
            // re-add only when the parent disclosure is open (expand-to-sample).
            var panelMetrics = allMetrics
            panelMetrics.remove(.cpuCores)
            panelMetrics.remove(.memoryTop)
            let wantsCPUCores =
                panelMetrics.contains(.cpu) && inputs.detailExpanded.contains(.cpu)
            if wantsCPUCores {
                panelMetrics.insert(.cpuCores)
            }
            let wantsMemoryTop =
                panelMetrics.contains(.memory) && inputs.detailExpanded.contains(.memory)
            if wantsMemoryTop {
                panelMetrics.insert(.memoryTop)
            }
            // Processes metric stays enabled for header／taskCounts; PID scan is expand-gated.
            let wantsProcessTop =
                panelMetrics.contains(.processes) && inputs.detailExpanded.contains(.processes)
            metrics.formUnion(panelMetrics)
            if panelMetrics.contains(where: {
                [.cpu, .gpu, .memory, .network, .cpuCores, .diskIO].contains($0)
            }) {
                sources.insert(.fast)
            }
            if panelMetrics.contains(.battery) || panelMetrics.contains(.thermal) {
                sources.insert(.power)
            }
            if panelMetrics.contains(.disk) {
                sources.insert(.disk)
            }
            if panelMetrics.contains(.batteryHealth) {
                sources.insert(.batteryHealth)
            }
            // One shared PID scan for memory footprint Top-5 and/or CPU Top-5.
            if wantsMemoryTop || wantsProcessTop {
                sources.insert(.processes)
            }
            if panelMetrics.contains(.wifiSignal) {
                sources.insert(.wifi)
            }
            if inputs.smcEnabled, !inputs.smcBlocked {
                sources.insert(.smc)
                metrics.insert(.temperatures)
                metrics.insert(.fans)
            }
            if sources.contains(.fast) {
                fastPeriod = detailFastPeriod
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
                let statusFast = inputs.statusItemOccluded
                    ? statusItemOccludedFastPeriod
                    : statusItemVisibleFastPeriod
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
            if let existing = fastPeriod {
                fastPeriod = min(existing, widgetFastPeriod)
            } else {
                fastPeriod = widgetFastPeriod
            }
        }

        guard !sources.isEmpty else { return .idle }

        return .active(SystemMonitorSchedule(
            sources: sources,
            metrics: metrics,
            fastPeriodOverride: sources.contains(.fast) ? fastPeriod : nil,
            readsPowerAdapter: menuConsumer && allMetrics.contains(.battery)
                && inputs.detailExpanded.contains(.battery)
        ))
    }

    public static func shouldRebuildBaseline(gap: Double, period: Double) -> Bool {
        gap > 3 * period
    }
}
