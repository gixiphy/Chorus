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
        interval: SystemMonitorInterval = .two,
        statusItemDetailOpen: Bool = true
    ) -> SystemMonitorCadenceInputs {
        SystemMonitorCadenceInputs(
            enabled: enabled,
            menuOpen: menuOpen,
            sectionExpanded: sectionExpanded,
            configuration: SystemMonitorConfiguration(
                enabledMetrics: metrics,
                interval: interval
            ),
            statusItemDetailOpen: statusItemDetailOpen
        )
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

        guard case .active(let five) = SystemMonitorCadence.plan(
            inputs(interval: .five)
        ) else {
            Issue.record("expected active"); return
        }
        #expect(five.period(of: .power) == 10)
        #expect(five.period(of: .fast) == 5)
        #expect(five.tick == 5)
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
        let a = SystemMonitorCadence.plan(inputs(interval: .two))
        let b = SystemMonitorCadence.plan(inputs(interval: .two))
        let c = SystemMonitorCadence.plan(inputs(interval: .one))
        #expect(a == b)
        #expect(a != c)
    }

    @Test func statusItemOnlyFastFloorsAtFiveSeconds() {
        func statusPlan(
            interval: SystemMonitorInterval,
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
                    enabledMetrics: [.cpu, .disk, .battery],
                    interval: interval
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

        guard case .active(let visible) = statusPlan(interval: .one) else {
            Issue.record("expected active"); return
        }
        #expect(visible.period(of: .fast) == 5)
        #expect(visible.periods[.fast] == 5)
        #expect(visible.tick == 5)

        guard case .active(let occluded) = statusPlan(interval: .two, occluded: true) else {
            Issue.record("expected active"); return
        }
        #expect(occluded.period(of: .fast) == 20)

        // Detail open keeps the configured interval; the fastest shared demand wins.
        guard case .active(let detail) = statusPlan(interval: .one, occluded: true, detailOpen: true) else {
            Issue.record("expected active"); return
        }
        #expect(detail.period(of: .fast) == 1)

        // Widget keeps its own rhythm independent of the status-item floor.
        guard case .active(let widgetOnly) = SystemMonitorCadence.plan(SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk], interval: .two),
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
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk], interval: .two),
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
            configuration: SystemMonitorConfiguration(enabledMetrics: [.battery], interval: .two),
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
            configuration: SystemMonitorConfiguration(enabledMetrics: [.disk], interval: .two),
            desktopWidgetVisible: true,
            desktopWidgetMetrics: [.cpu, .memory]
        )
        guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
            Issue.record("expected active"); return
        }
        #expect(schedule.sources.contains(.fast))
        #expect(schedule.metrics.contains(.cpu))
        #expect(schedule.metrics.contains(.memory))
        #expect(!schedule.metrics.contains(.disk))
    }
}
