import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorSnapshot")
struct SystemMonitorSnapshotWarmupTests {
    @Test func warmingUpKeepsPreviousValue() {
        let previous = NetworkRate(downBytesPerSecond: 100, upBytesPerSecond: 50)
        let snap = SystemMonitorSnapshot(network: previous)
        let merged = snap.merging(SystemMonitorPartial(
            network: .notSampled,
            states: [.network: .warmingUp]
        ))
        #expect(merged.network == previous)
        #expect(merged.states[.network] == .warmingUp)

        let cleared = merged.merging(SystemMonitorPartial(
            network: .sampled(NetworkRate(downBytesPerSecond: 10, upBytesPerSecond: 5))
        ))
        #expect(cleared.network?.downBytesPerSecond == 10)
        #expect(cleared.states[.network] == nil)
    }

    @Test func cpuCoresWarmingUpClearsPreviousLoads() {
        let ready = SystemMonitorSnapshot(
            cpuCores: CoreLoads(values: [10, 20], kinds: [.efficiency, .performance])
        )
        #expect(ready.cpuCores?.values.count == 2)

        // State-only warmingUp (no sampled field) must still drop stale cores.
        let stateOnly = ready.merging(SystemMonitorPartial(
            states: [.cpuCores: .warmingUp]
        ))
        #expect(stateOnly.cpuCores == nil)
        #expect(stateOnly.states[.cpuCores] == .warmingUp)

        // Sampler path: sampled(nil) + warmingUp.
        let fromSampler = ready.merging(SystemMonitorPartial(
            cpuCores: .sampled(nil),
            states: [.cpuCores: .warmingUp]
        ))
        #expect(fromSampler.cpuCores == nil)
        #expect(fromSampler.states[.cpuCores] == .warmingUp)
    }

    @Test func stickyUnavailablesSurviveSentinelSamples() {
        let merged = SystemMonitorSnapshot.empty.merging(SystemMonitorPartial(
            gpu: .sampled(.unsupported),
            power: .sampled(PowerReading(
                hasInternalBattery: false,
                battery: nil,
                thermal: .unknown
            )),
            states: [
                .gpu: .unavailable(.gpuNotExposed),
                .battery: .unavailable(.noInternalBattery),
            ]
        ))
        #expect(merged.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(merged.states[.battery] == .unavailable(.noInternalBattery))
        #expect(merged.gpu == .unsupported)
        #expect(merged.power?.hasInternalBattery == false)
    }
}
