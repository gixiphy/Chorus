import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorCadence")
struct SystemMonitorCadenceTests {
    private func inputs(
        enabled: Bool = true,
        menuOpen: Bool = false,
        sectionExpanded: Bool = false,
        metrics: Set<SystemMonitorMetric> = SystemMonitorConfiguration.default.enabledMetrics,
        statusItemDetailOpen: Bool = true
    ) -> SystemMonitorCadenceInputs {
        SystemMonitorCadenceInputs(
            enabled: enabled,
            menuOpen: menuOpen,
            sectionExpanded: sectionExpanded,
            configuration: SystemMonitorConfiguration(
                enabledMetrics: metrics
            ),
            statusItemDetailOpen: statusItemDetailOpen
        )
    }

    @Test func adapterDemandFollowsBatteryDisclosureInTheOpenPopover() {
        var input = SystemMonitorCadenceInputs(
            enabled: true, menuOpen: false, sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.battery]),
            statusItemEnabled: true, statusItemVisible: true, statusItemMetrics: [.battery],
            detailExpanded: [.battery]
        )
        func demand(_ input: SystemMonitorCadenceInputs) -> Bool? {
            guard case .active(let schedule) = SystemMonitorCadence.plan(input) else { return nil }
            return schedule.readsPowerAdapter
        }
        #expect(demand(input) == false)
        input.statusItemDetailOpen = true
        #expect(demand(input) == true)
        input.detailExpanded = []
        #expect(demand(input) == false)
        input.detailExpanded = [.battery]
        input.configuration.enabledMetrics = [.thermal]
        #expect(demand(input) == false)
    }

    @Test func lifecycleRequiresAllConditions() {
        #expect(SystemMonitorCadence.plan(inputs(enabled: false)) == .idle)
        #expect(SystemMonitorCadence.plan(inputs(statusItemDetailOpen: false)) == .idle)
        #expect(SystemMonitorCadence.plan(inputs(metrics: [])) == .idle)
        // menuOpen / sectionExpanded alone must not create a consumer (b144).
        #expect(SystemMonitorCadence.plan(inputs(
            menuOpen: true,
            sectionExpanded: true,
            statusItemDetailOpen: false
        )) == .idle)
        if case .active = SystemMonitorCadence.plan(inputs()) {
            // ok
        } else {
            Issue.record("expected active plan")
        }
    }

    @Test func sourcesFollowEnabledMetricsAndPeriods() {
        guard case .active(let diskOnly) = SystemMonitorCadence.plan(
            inputs(metrics: [.disk])
        ) else {
            Issue.record("expected active"); return
        }
        #expect(diskOnly.sources == [.disk])
        #expect(diskOnly.tick == 60)

        guard case .active(let noPower) = SystemMonitorCadence.plan(
            inputs(metrics: [.cpu, .gpu, .memory, .disk, .network])
        ) else {
            Issue.record("expected active"); return
        }
        #expect(!noPower.sources.contains(.power))

        guard case .active(let detailFast) = SystemMonitorCadence.plan(inputs()) else {
            Issue.record("expected active"); return
        }
        #expect(detailFast.period(of: .power) == 10)
        #expect(detailFast.period(of: .fast) == 2)
        #expect(detailFast.tick == 2)
        #expect(detailFast.period(of: .processes) == 3)
        #expect(detailFast.period(of: .smc) == 5)
    }

    @Test func dueUsesQuarterSecondTolerance() {
        guard case .active(let schedule) = SystemMonitorCadence.plan(inputs()) else {
            Issue.record("expected active"); return
        }
        #expect(schedule.due(now: 0, lastRead: [:]) == schedule.sources)

        let last: [SystemMonitorSource: Double] = [.fast: 0]
        #expect(!schedule.due(now: 1.7, lastRead: last).contains(.fast))
        #expect(schedule.due(now: 1.8, lastRead: last).contains(.fast))
    }

    @Test func shouldRebuildBaselineUsesThreeTimesPeriod() {
        #expect(SystemMonitorCadence.shouldRebuildBaseline(gap: 6.1, period: 2))
        #expect(!SystemMonitorCadence.shouldRebuildBaseline(gap: 6, period: 2))
        #expect(SystemMonitorCadence.shouldRebuildBaseline(gap: 15.1, period: 5))
        #expect(!SystemMonitorCadence.shouldRebuildBaseline(gap: 8.05, period: 8))
        #expect(!SystemMonitorCadence.shouldRebuildBaseline(gap: 3.01, period: 3))
    }

    @Test func periodsMapMatchesPeriodOf() {
        guard case .active(let schedule) = SystemMonitorCadence.plan(inputs()) else {
            Issue.record("expected active"); return
        }
        for source in schedule.sources {
            #expect(schedule.periods[source] == schedule.period(of: source))
        }
        #expect(Set(schedule.periods.keys) == schedule.sources)
    }

    @Test func planEqualityTracksInterval() {
        // Same demand → equal plan; changing consumers changes the period.
        let a = SystemMonitorCadence.plan(inputs())
        let b = SystemMonitorCadence.plan(inputs())
        #expect(a == b)

        let statusOnly = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.cpu]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.cpu],
            statusItemDetailOpen: false
        ))
        #expect(a != statusOnly)
        guard case .active(let detail) = a, case .active(let status) = statusOnly else {
            Issue.record("expected active plans"); return
        }
        #expect(detail.period(of: .fast) == 2)
        #expect(status.period(of: .fast) == 5)
    }

    @Test func statusItemOnlyFastFloorsAtFiveSeconds() {
        func statusPlan(
            occluded: Bool = false,
            detailOpen: Bool = false,
            widget: Bool = false,
            metrics: Set<SystemMonitorMetric> = [.cpu]
        ) -> SystemMonitorPlan {
            SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
                enabled: true,
                menuOpen: false,
                sectionExpanded: false,
                configuration: SystemMonitorConfiguration(
                    enabledMetrics: [.cpu, .disk, .battery]
                ),
                statusItemEnabled: true,
                statusItemVisible: true,
                statusItemOccluded: occluded,
                statusItemMetrics: metrics,
                statusItemDetailOpen: detailOpen,
                desktopWidgetVisible: widget,
                desktopWidgetMetrics: [.cpu]
            ))
        }

        guard case .active(let visible) = statusPlan() else {
            Issue.record("expected active"); return
        }
        #expect(visible.period(of: .fast) == 5)
        #expect(visible.periods[.fast] == 5)
        #expect(visible.tick == 5)

        guard case .active(let occluded) = statusPlan(occluded: true) else {
            Issue.record("expected active"); return
        }
        #expect(occluded.period(of: .fast) == 20)

        // Detail open uses automatic 2 s; the fastest shared demand wins.
        guard case .active(let detail) = statusPlan(occluded: true, detailOpen: true) else {
            Issue.record("expected active"); return
        }
        #expect(detail.period(of: .fast) == 2)

        // Widget keeps its own rhythm independent of the status-item floor.
        guard case .active(let widgetOnly) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk]),
            desktopWidgetVisible: true,
            desktopWidgetMetrics: [.cpu]
        )) else {
            Issue.record("expected active"); return
        }
        #expect(widgetOnly.period(of: .fast) == 2)
    }

    @Test func statusItemWithoutFastMetricsOmitsFastSource() {
        guard case .active(let diskOnly) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.disk]
        )) else {
            Issue.record("expected active"); return
        }
        #expect(diskOnly.sources == [.disk])
        #expect(diskOnly.periods[.fast] == nil)

        guard case .active(let batteryOnly) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.battery]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.battery]
        )) else {
            Issue.record("expected active"); return
        }
        #expect(batteryOnly.sources == [.power])
    }

    @Test func desktopWidgetVisibleConsumesWidgetMetrics() {
        let inputs = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk]),
            desktopWidgetVisible: true,
            desktopWidgetMetrics: [.cpu, .memory]
        )
        guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
            Issue.record("expected active"); return
        }
        #expect(schedule.sources.contains(.fast))
        #expect(schedule.period(of: .fast) == 2)
        #expect(schedule.metrics.contains(.cpu))
        #expect(schedule.metrics.contains(.memory))
        #expect(!schedule.metrics.contains(.disk))

        // Widget + visible item: shared fast takes the fastest demand (widget 2 s).
        guard case .active(let both) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.cpu]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.cpu],
            desktopWidgetVisible: true,
            desktopWidgetMetrics: [.cpu]
        )) else {
            Issue.record("expected active"); return
        }
        #expect(both.period(of: .fast) == 2)

        // Closing detail while item remains restores the 5 s item cadence.
        guard case .active(let afterDetail) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.cpu]),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemMetrics: [.cpu],
            statusItemDetailOpen: false
        )) else {
            Issue.record("expected active"); return
        }
        #expect(afterDetail.period(of: .fast) == 5)
    }
}
