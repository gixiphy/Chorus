import Foundation
import Testing
@testable import ChorusCore

@Suite("SystemMonitorHistory")
struct SystemMonitorHistoryTests {
    @Test("ringOverwritesAfterCapacity")
    func ringOverwritesAfterCapacity() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<(SystemMonitorHistory.longCapacity + 10) {
            let at = start.addingTimeInterval(Double(i) * SystemMonitorHistory.longBucketSeconds)
            history.append(.cpu, Double(i), at: at)
        }
        let values = history.long[.cpu]?.orderedValues() ?? []
        #expect(values.count <= SystemMonitorHistory.longCapacity)
        #expect(values.compactMap { $0 }.count <= SystemMonitorHistory.longCapacity)
        // Newest value should be the last appended.
        #expect(values.compactMap { $0 }.last == Double(SystemMonitorHistory.longCapacity + 9))
    }

    @Test("sameBucketAverages")
    func sameBucketAverages() {
        var buffer = SystemMonitorHistory.Buffer(capacity: 10, bucketSeconds: 60)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        buffer.append(10, at: start)
        buffer.append(30, at: start.addingTimeInterval(10))
        let values = buffer.orderedValues()
        #expect(values.count == 1)
        #expect(values.first == 20)
    }

    @Test("emptyBucketsAreNil")
    func emptyBucketsAreNil() {
        var buffer = SystemMonitorHistory.Buffer(capacity: 10, bucketSeconds: 60)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        buffer.append(1, at: start)
        buffer.append(2, at: start.addingTimeInterval(180)) // buckets 0 and 3
        let values = buffer.orderedValues()
        #expect(values.count == 4)
        #expect(values[0] == 1)
        #expect(values[1] == nil)
        #expect(values[2] == nil)
        #expect(values[3] == 2)
    }

    @Test("shortBufferFallbackWhenLongSparse")
    func shortBufferFallbackWhenLongSparse() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(.cpu, 11, at: start)
        history.append(.cpu, 22, at: start.addingTimeInterval(1))
        let spark = history.sparklineValues(for: .cpu, minimumLongPoints: 3)
        #expect(spark.compactMap { $0 } == [11, 22])
    }

    @Test("fiveSecondSamplingCompactsOneSecondNilGaps")
    func fiveSecondSamplingCompactsOneSecondNilGaps() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(.cpu, 10, at: start)
        history.append(.cpu, 20, at: start.addingTimeInterval(5))
        history.append(.cpu, 30, at: start.addingTimeInterval(10))
        let spark = history.sparklineValues(for: .cpu, minimumLongPoints: 3)
        #expect(spark.compactMap { $0 } == [10, 20, 30])
        #expect(spark.allSatisfy { $0 != nil })
    }

    @Test("snapshotAppendWithSourcesOnlyWritesDueSeries")
    func snapshotAppendWithSourcesOnlyWritesDueSeries() {
        var history = SystemMonitorHistory()
        let snap = SystemMonitorSnapshot(
            cpu: 34,
            memory: MemoryUsage(
                totalBytes: 100, usedBytes: 40, compressedBytes: 0, swapUsedBytes: 0
            ),
            network: NetworkRate(downBytesPerSecond: 100, upBytesPerSecond: 50),
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 76, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .nominal
            ),
            disk: DiskCapacity(availableBytes: 100, totalBytes: 200),
            processes: [ProcessUsage(pid: 1, name: "a", cpuPercent: 1)],
            taskCounts: SystemTaskCounts(threads: 900, tasks: 350)
        )
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(snap, sources: [.fast], at: at)
        #expect(history.short[.cpu]?.nonNilCount == 1)
        #expect(history.short[.netDown]?.nonNilCount == 1)
        #expect(history.short[.diskFree]?.nonNilCount == 0)
        #expect(history.short[.battery]?.nonNilCount == 0)
        #expect(history.short[.processCount]?.nonNilCount == 0)

        // A later fast tick carrying retained slow values must not rewrite them.
        history.append(snap, sources: [.fast], at: at.addingTimeInterval(5))
        #expect(history.short[.diskFree]?.nonNilCount == 0)

        history.append(snap, sources: [.disk, .power, .processes], at: at.addingTimeInterval(10))
        #expect(history.short[.diskFree]?.nonNilCount == 1)
        #expect(history.short[.battery]?.nonNilCount == 1)
        #expect(history.short[.processCount]?.nonNilCount == 1)
    }

    @Test("unsupportedGPUDoesNotWriteFakeZeroHistory")
    func unsupportedGPUDoesNotWriteFakeZeroHistory() {
        var history = SystemMonitorHistory()
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(
            SystemMonitorSnapshot(cpu: 10, gpu: .unsupported),
            sources: [.fast],
            at: at
        )
        #expect(history.short[.cpu]?.nonNilCount == 1)
        #expect(history.short[.gpu]?.nonNilCount ?? 0 == 0)

        history.append(
            SystemMonitorSnapshot(cpu: 12, gpu: .percent(7)),
            sources: [.fast],
            at: at.addingTimeInterval(5)
        )
        #expect(history.short[.gpu]?.nonNilCount == 1)
        #expect(history.sparklineValues(for: .gpu, minimumLongPoints: 1).compactMap { $0 } == [7])
    }

    @Test("memoryUsedPercentSeriesKeepsBytesAndSkipsZeroTotal")
    func memoryUsedPercentSeriesKeepsBytesAndSkipsZeroTotal() {
        var history = SystemMonitorHistory()
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(
            SystemMonitorSnapshot(
                memory: MemoryUsage(
                    totalBytes: 10_000,
                    usedBytes: 2_500,
                    compressedBytes: 0,
                    swapUsedBytes: 0
                )
            ),
            sources: [.fast],
            at: at
        )
        #expect(history.short[.memoryUsed]?.orderedValues().last == 2_500)
        #expect(history.short[.memoryUsedPercent]?.orderedValues().last == 25)
        #expect(history.recent[.memoryUsedPercent]?.orderedValues().last == 25)

        history.append(
            SystemMonitorSnapshot(
                memory: MemoryUsage(
                    totalBytes: 0,
                    usedBytes: 100,
                    compressedBytes: 0,
                    swapUsedBytes: 0
                )
            ),
            sources: [.fast],
            at: at.addingTimeInterval(2)
        )
        #expect(history.short[.memoryUsedPercent]?.nonNilCount == 1)
        #expect(history.short[.memoryUsed]?.nonNilCount == 1)
    }

    @Test("snapshotAppendFillsSeries")
    func snapshotAppendFillsSeries() {
        var history = SystemMonitorHistory()
        let snap = SystemMonitorSnapshot(
            cpu: 34,
            gpu: .percent(18),
            memory: MemoryUsage(
                totalBytes: 18_000_000_000,
                usedBytes: 10_000_000_000,
                compressedBytes: 1,
                swapUsedBytes: 0,
                pressure: .warning
            ),
            network: NetworkRate(downBytesPerSecond: 100, upBytesPerSecond: 50),
            power: PowerReading(
                hasInternalBattery: true,
                battery: BatteryDetail(
                    percent: 76, isCharging: false, onAC: false,
                    minutesToEmpty: nil, minutesToFull: nil
                ),
                thermal: .nominal
            ),
            disk: DiskCapacity(availableBytes: 100, totalBytes: 200),
            processes: [ProcessUsage(pid: 1, name: "a", cpuPercent: 1)],
            taskCounts: SystemTaskCounts(threads: 900, tasks: 350)
        )
        history.append(snap, at: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(history.short[.cpu]?.nonNilCount == 1)
        #expect(history.short[.memoryPressure]?.nonNilCount == 1)
        #expect(history.short[.processCount]?.orderedValues().last == 350)
        #expect(history.recent[.cpu]?.nonNilCount == 1)
        var missingCounts = snap
        missingCounts.taskCounts = nil
        var invalidCounts = snap
        invalidCounts.taskCounts = SystemTaskCounts(threads: 900, tasks: -1)
        var missingHistory = SystemMonitorHistory()
        missingHistory.append(missingCounts)
        missingHistory.append(invalidCounts)
        #expect(missingHistory.short[.processCount]?.nonNilCount == 0)
    }

    @Test("recentBufferBoundedAndDetailStatsSkipNils")
    func recentBufferBoundedAndDetailStatsSkipNils() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<(SystemMonitorHistory.recentCapacity + 5) {
            history.append(.cpu, Double(i), at: start.addingTimeInterval(Double(i)))
        }
        let recent = history.detailValues(for: .cpu, window: .recent)
        #expect(recent.count <= SystemMonitorHistory.recentCapacity)
        #expect(recent.compactMap { $0 }.last == Double(SystemMonitorHistory.recentCapacity + 4))

        var gappy = SystemMonitorHistory()
        gappy.append(.cpu, 10, at: start)
        gappy.append(.cpu, 30, at: start.addingTimeInterval(2))
        let stats = gappy.detailStatistics(for: .cpu, window: .recent)
        #expect(stats?.min == 10)
        #expect(stats?.max == 30)
        #expect(stats?.average == 20)
    }

    @Test("detailTwoSecondSamplingDrawsRecentLine")
    func detailTwoSecondSamplingDrawsRecentLine() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Detail fast cadence is 2s into 1s recent buckets → alternating value/nil.
        for i in 0..<10 {
            history.append(
                .cpu,
                Double(10 + i),
                at: start.addingTimeInterval(Double(i) * SystemMonitorCadence.detailFastPeriod)
            )
        }
        let values = history.detailValues(for: .cpu, window: .recent)
        #expect(values.compactMap { $0 }.count == 10)
        let unbridged = SystemMonitorHistory.drawableAdjacentPairCount(
            values,
            maxBridgeableEmptyBuckets: 0
        )
        #expect(unbridged == 0)
        let bridged = SystemMonitorHistory.drawableAdjacentPairCount(
            values,
            maxBridgeableEmptyBuckets: SystemMonitorHistory.recentMaxBridgeableEmptyBuckets(for: .cpu)
        )
        #expect(bridged == 9)
        #expect(
            SystemMonitorHistory.recentMaxBridgeableEmptyBuckets(for: .cpu)
                == Int(SystemMonitorCadence.statusItemVisibleFastPeriod
                    / SystemMonitorHistory.recentBucketSeconds) - 1
        )
    }

    @Test("statusItemFiveSecondSamplingDrawsRecentLine")
    func statusItemFiveSecondSamplingDrawsRecentLine() {
        // Status-item visible fast period is 5s into 1s recent buckets; bridge must
        // cover those empty runs or the 5-minute chart breaks into stubs (F6).
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let period = SystemMonitorCadence.statusItemVisibleFastPeriod
        for i in 0..<10 {
            history.append(
                .cpu,
                Double(10 + i),
                at: start.addingTimeInterval(Double(i) * period)
            )
        }
        let values = history.detailValues(for: .cpu, window: .recent)
        #expect(values.compactMap { $0 }.count == 10)
        let bridged = SystemMonitorHistory.drawableAdjacentPairCount(
            values,
            maxBridgeableEmptyBuckets: SystemMonitorHistory.recentMaxBridgeableEmptyBuckets(for: .cpu)
        )
        #expect(bridged == 9)
    }

    @Test("longerRecentGapsStillBreakStroke")
    func longerRecentGapsStillBreakStroke() {
        // Beyond status-item visible fast period: six empty 1s buckets stay breaks.
        let values: [Double?] = [10, nil, nil, nil, nil, nil, nil, 20]
        #expect(
            SystemMonitorHistory.drawableAdjacentPairCount(
                values,
                maxBridgeableEmptyBuckets: SystemMonitorHistory.recentMaxBridgeableEmptyBuckets(for: .cpu)
            ) == 0
        )
    }

    @Test(arguments: [SystemMonitorHistory.Series.battery, .tempC])
    func slowSeriesBridgeRegularSamplesButBreakOnMissedTick(_ series: SystemMonitorHistory.Series) {
        let period = series == .battery ? SystemMonitorCadence.powerPeriod : SystemMonitorCadence.smcPeriod
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var history = SystemMonitorHistory()
        for tick in [0, 1, 3] {
            history.append(series, Double(50 + tick), at: start.addingTimeInterval(Double(tick) * period))
        }
        #expect(SystemMonitorHistory.drawableAdjacentPairCount(
            history.detailValues(for: series, window: .recent),
            maxBridgeableEmptyBuckets: SystemMonitorHistory.recentMaxBridgeableEmptyBuckets(for: series)
        ) == 1)
    }

    @Test func smcHistoryUsesHottestFiniteTemperature() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var history = SystemMonitorHistory()
        var snapshot = SystemMonitorSnapshot(smc: SMCReading(
            temperatures: [
                SMCTemperature(key: "TCMb", celsius: 32),
                SMCTemperature(key: "TG0D", celsius: 65),
                SMCTemperature(key: "TB0T", celsius: .nan),
            ],
            fans: []
        ))
        history.append(snapshot, sources: [.smc], at: start)
        snapshot.smc = SMCReading(temperatures: [], fans: [SMCFan(index: 0, rpm: 0)])
        history.append(snapshot, sources: [.smc], at: start.addingTimeInterval(5))
        #expect(history.detailValues(for: .tempC, window: .recent) == [65])
    }

    @Test("memoryUsedPercentChartUnitMatchesZeroToHundredAxis")
    func memoryUsedPercentChartUnitMatchesZeroToHundredAxis() {
        // Stats Min77/Avg80/Max83 must plot near the top of a 0...100 axis (F6).
        let unit = SystemMonitorHistory.detailNormalizedUnit(value: 80, range: 0...100)
        #expect(abs(unit - 0.8) < 0.0001)
        #expect(SystemMonitorHistory.detailNormalizedUnit(value: 0.8, range: 0...100) < 0.01)
        let memory = MemoryUsage(
            totalBytes: 26_000_000_000,
            usedBytes: 20_800_000_000,
            compressedBytes: 0,
            swapUsedBytes: 0
        )
        #expect(abs((memory.usedPercent ?? 0) - 80) < 0.1)
    }

    @Test("fastAppendRecordsDiskIOAndNetworkRateRange")
    func fastAppendRecordsDiskIOAndNetworkRateRange() {
        var history = SystemMonitorHistory()
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        history.append(
            SystemMonitorSnapshot(
                network: NetworkRate(downBytesPerSecond: 1_000, upBytesPerSecond: 250),
                diskIO: DiskIORate(readBytesPerSecond: 4_000, writeBytesPerSecond: 500)
            ),
            sources: [.fast],
            at: at
        )
        #expect(history.recent[.diskRead]?.orderedValues().last == 4_000)
        #expect(history.recent[.diskWrite]?.orderedValues().last == 500)
        let range = history.detailRateRange(
            primary: .netDown,
            secondary: .netUp,
            window: .recent
        )
        #expect(range.lowerBound == 0)
        #expect(range.upperBound == 1_000)
    }

    @Test("dayWindowReturnsLongBufferValuesAndStatistics")
    func dayWindowReturnsLongBufferValuesAndStatistics() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let bucket = SystemMonitorHistory.longBucketSeconds
        history.append(.cpu, 10, at: start)
        // Skip one 5-minute bucket so the day window keeps a nil gap.
        history.append(.cpu, 30, at: start.addingTimeInterval(bucket * 2))
        history.append(.cpu, 20, at: start.addingTimeInterval(bucket * 3))

        let values = history.detailValues(for: .cpu, window: .day)
        #expect(values == [10, nil, 30, 20])
        let stats = history.detailStatistics(for: .cpu, window: .day)
        #expect(stats?.min == 10)
        #expect(stats?.average == 20)
        #expect(stats?.max == 30)
    }

    @Test("dayWindowRateRangeUsesLongBufferPrimaryAndSecondary")
    func dayWindowRateRangeUsesLongBufferPrimaryAndSecondary() {
        var history = SystemMonitorHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let bucket = SystemMonitorHistory.longBucketSeconds
        history.append(.netDown, 1_000, at: start)
        history.append(.netUp, 200, at: start)
        // Two long buckets later is outside the 5-minute recent window.
        history.append(.netDown, 100, at: start.addingTimeInterval(bucket * 2))
        history.append(.netUp, 40, at: start.addingTimeInterval(bucket * 2))

        let day = history.detailRateRange(
            primary: .netDown,
            secondary: .netUp,
            window: .day
        )
        let recent = history.detailRateRange(
            primary: .netDown,
            secondary: .netUp,
            window: .recent
        )
        #expect(day == 0...1_000)
        #expect(recent == 0...100)
        #expect(day != recent)
    }
}
