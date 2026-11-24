import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorStatusItem")
struct SystemMonitorStatusItemTests {
    @Test func defaultsAndTruncatesMetrics() throws {
        #expect(SystemMonitorStatusItemConfiguration.default.enabled == false)
        #expect(SystemMonitorStatusItemConfiguration.default.metrics == [.cpu, .memory])

        let json = """
        {"enabled":true,"metrics":["cpu","memory","network","gpu"]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SystemMonitorStatusItemConfiguration.self, from: json)
        #expect(decoded.enabled)
        #expect(decoded.metrics == [.cpu, .memory])
    }

    @Test func statusTitleUsesDashWhenMissing() {
        let title = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: nil,
            configuration: .init(enabled: true, metrics: [.cpu, .memory])
        )
        #expect(title == "CPU — · 記 —")

        let withCPU = SystemMonitorStatusItemFormatting.statusTitle(
            snapshot: SystemMonitorSnapshot(cpu: 23.4),
            configuration: .init(enabled: true, metrics: [.cpu, .memory])
        )
        #expect(withCPU.hasPrefix("CPU 23%"))
        #expect(withCPU.contains("記 —"))
    }

    @Test func cadenceStatusItemConsumerAndOcclusion() {
        let base = SystemMonitorCadenceInputs(
            enabled: true,
            menuOpen: false,
            sectionExpanded: false,
            configuration: SystemMonitorConfiguration(
                enabledMetrics: [.cpu, .memory, .disk],
                interval: .two
            ),
            statusItemEnabled: true,
            statusItemVisible: true,
            statusItemOccluded: false,
            statusItemMetrics: [.cpu, .memory]
        )
        guard case .active(let visible) = SystemMonitorCadence.plan(base) else {
            Issue.record("expected active"); return
        }
        #expect(visible.sources == [.fast])
        #expect(visible.period(of: .fast) == 2)
        #expect(visible.periods[.fast] == 2)

        var occluded = base
        occluded.statusItemOccluded = true
        guard case .active(let slow) = SystemMonitorCadence.plan(occluded) else {
            Issue.record("expected active"); return
        }
        #expect(slow.period(of: .fast) == 8)
        #expect(slow.periods[.fast] == 8)

        for (interval, expected) in [
            (SystemMonitorInterval.one, 8.0),
            (.two, 8.0),
            (.five, 20.0),
        ] {
            var inputs = base
            inputs.configuration.interval = interval
            inputs.statusItemOccluded = true
            guard case .active(let schedule) = SystemMonitorCadence.plan(inputs) else {
                Issue.record("expected active for \(interval)"); continue
            }
            #expect(schedule.period(of: .fast) == expected)
            #expect(schedule.periods[.fast] == expected)
        }

        var off = base
        off.statusItemEnabled = false
        #expect(SystemMonitorCadence.plan(off) == .idle)

        var both = base
        both.menuOpen = true
        both.sectionExpanded = true
        both.statusItemOccluded = true
        both.configuration.interval = .one
        guard case .active(let union) = SystemMonitorCadence.plan(both) else {
            Issue.record("expected union"); return
        }
        #expect(union.sources.contains(.fast))
        #expect(union.sources.contains(.disk))
        #expect(union.period(of: .fast) == 1)
    }
}
