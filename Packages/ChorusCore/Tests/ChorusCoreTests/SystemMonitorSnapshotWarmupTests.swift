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
