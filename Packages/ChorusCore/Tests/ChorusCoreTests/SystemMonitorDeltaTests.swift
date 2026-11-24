import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorDelta")
struct SystemMonitorDeltaTests {
    private func iface(
        index: UInt32 = 1,
        name: String = "en0",
        received: UInt64,
        sent: UInt64
    ) -> NetworkInterfaceCounters {
        NetworkInterfaceCounters(index: index, name: name, received: received, sent: sent)
    }

    @Test func networkRateSeparatesUpAndDown() {
        let previous = [iface(received: 100, sent: 50)]
        let current = [iface(received: 300, sent: 150)]
        let rate = SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: 2
        )
        #expect(rate?.downBytesPerSecond == 100)
        #expect(rate?.upBytesPerSecond == 50)
    }

    @Test func networkRateRejectsNonPositiveElapsed() {
        let previous = [iface(received: 0, sent: 0)]
        let current = [iface(received: 10, sent: 10)]
        #expect(SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: 0) == nil)
        #expect(SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: -1) == nil)
        #expect(SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: .nan) == nil)
    }

    @Test func emptyCurrentNetworkIsZeroZero() {
        let rate = SystemMonitorDelta.networkRate(
            previous: [iface(received: 1, sent: 1)],
            current: [],
            elapsed: 1
        )
        #expect(rate?.downBytesPerSecond == 0)
        #expect(rate?.upBytesPerSecond == 0)
    }

    @Test func regressingInterfaceIsSkipped() {
        let previous = [
            iface(index: 1, name: "en0", received: 100, sent: 100),
            iface(index: 2, name: "en1", received: 50, sent: 50),
        ]
        let current = [
            iface(index: 1, name: "en0", received: 80, sent: 80), // regress
            iface(index: 2, name: "en1", received: 150, sent: 70),
        ]
        let rate = SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: 1
        )
        #expect(rate?.downBytesPerSecond == 100)
        #expect(rate?.upBytesPerSecond == 20)
    }

    @Test func newInterfaceWithoutBaselineIsSkipped() {
        let previous = [iface(index: 1, name: "en0", received: 10, sent: 10)]
        let current = [
            iface(index: 1, name: "en0", received: 20, sent: 30),
            iface(index: 9, name: "en9", received: 999, sent: 999),
        ]
        let rate = SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: 1
        )
        #expect(rate?.downBytesPerSecond == 10)
        #expect(rate?.upBytesPerSecond == 20)
    }

    @Test func noComparableInterfacesReturnsNil() {
        let previous = [iface(index: 1, name: "en0", received: 10, sent: 10)]
        let current = [iface(index: 2, name: "en1", received: 20, sent: 20)]
        #expect(SystemMonitorDelta.networkRate(
            previous: previous, current: current, elapsed: 1) == nil)
    }

    @Test func memoryUsageClampsUsedAndHandlesZeroPageSize() {
        let usage = SystemMonitorDelta.memoryUsage(
            pageSize: 4096,
            active: 10,
            wired: 5,
            compressor: 5,
            total: 40_000,
            swapUsed: 100
        )
        #expect(usage.usedBytes == 40_000) // 20*4096=81920 clamped to total
        #expect(usage.compressedBytes == 5 * 4096)
        #expect(usage.swapUsedBytes == 100)

        let zeroPage = SystemMonitorDelta.memoryUsage(
            pageSize: 0, active: 10, wired: 10, compressor: 10, total: 1000, swapUsed: 0
        )
        #expect(zeroPage.usedBytes == 0)
        #expect(zeroPage.totalBytes == 1000)
    }
}
