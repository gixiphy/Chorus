import Foundation

/// In-memory 24h ring buffers for system-monitor sparklines (not persisted across relaunch).
public struct SystemMonitorHistory: Sendable, Equatable {
    public enum Series: String, Sendable, CaseIterable, Hashable {
        case cpu, gpu, memoryUsed, memoryUsedPercent, memoryPressure
        case netDown, netUp, diskFree, diskRead, diskWrite, battery
        case thermal, tempC, processCount
    }

    /// 5-minute buckets → 288 slots = 24 hours.
    public static let longCapacity = 288
    public static let longBucketSeconds: TimeInterval = 5 * 60
    /// Short buffer: roughly 2 minutes at ~2s sampling (header sparklines).
    public static let shortCapacity = 60
    /// Detail 5-minute window: 300 one-second buckets.
    public static let recentCapacity = 300
    public static let recentBucketSeconds: TimeInterval = 1

    public enum DetailWindow: String, Sendable, Equatable, CaseIterable {
        case recent
        case day
    }

    public struct Sample: Sendable, Equatable {
        public var sum: Double
        public var count: Int
        public var average: Double { sum / Double(count) }
    }

    public struct Buffer: Sendable, Equatable {
        public let capacity: Int
        public let bucketSeconds: TimeInterval
        public private(set) var epoch: Date?
        /// Absolute bucket index → running sum / count.
        public private(set) var samples: [Int: Sample] = [:]

        public init(capacity: Int, bucketSeconds: TimeInterval) {
            self.capacity = capacity
            self.bucketSeconds = bucketSeconds
        }

        public static func == (lhs: Buffer, rhs: Buffer) -> Bool {
            lhs.capacity == rhs.capacity
                && lhs.bucketSeconds == rhs.bucketSeconds
                && lhs.epoch == rhs.epoch
                && lhs.samples == rhs.samples
        }

        public mutating func append(_ value: Double?, at date: Date) {
            guard let value, value.isFinite else { return }
            if epoch == nil { epoch = date }
            guard let epoch else { return }
            let bucket = Int(floor(date.timeIntervalSince(epoch) / bucketSeconds))
            guard bucket >= 0 else { return }
            var entry = samples[bucket] ?? Sample(sum: 0, count: 0)
            entry.sum += value
            entry.count += 1
            samples[bucket] = entry
            prune(keepingThrough: bucket)
        }

        private mutating func prune(keepingThrough newest: Int) {
            let oldestAllowed = newest - capacity + 1
            for key in samples.keys where key < oldestAllowed {
                samples.removeValue(forKey: key)
            }
        }

        /// Chronological oldest→newest; gaps inside the span are nil.
        public func orderedValues() -> [Double?] {
            guard let newest = samples.keys.max() else { return [] }
            let oldest = max(samples.keys.min() ?? newest, newest - capacity + 1)
            return (oldest...newest).map { bucket in
                samples[bucket]?.average
            }
        }

        public var nonNilCount: Int {
            samples.count
        }

        /// Min / average / max over non-nil bucket averages. Empty → nil.
        public func statistics() -> (min: Double, average: Double, max: Double)? {
            let points = orderedValues().compactMap { $0 }
            guard let first = points.first else { return nil }
            var minValue = first
            var maxValue = first
            var sum = 0.0
            for point in points {
                minValue = min(minValue, point)
                maxValue = max(maxValue, point)
                sum += point
            }
            return (minValue, sum / Double(points.count), maxValue)
        }
    }

    public private(set) var long: [Series: Buffer]
    public private(set) var short: [Series: Buffer]
    /// Independent 5-minute (1s) buffers for detail history charts.
    public private(set) var recent: [Series: Buffer]

    public init() {
        var longMap: [Series: Buffer] = [:]
        var shortMap: [Series: Buffer] = [:]
        var recentMap: [Series: Buffer] = [:]
        for series in Series.allCases {
            longMap[series] = Buffer(capacity: Self.longCapacity, bucketSeconds: Self.longBucketSeconds)
            shortMap[series] = Buffer(capacity: Self.shortCapacity, bucketSeconds: 1)
            recentMap[series] = Buffer(
                capacity: Self.recentCapacity,
                bucketSeconds: Self.recentBucketSeconds
            )
        }
        long = longMap
        short = shortMap
        recent = recentMap
    }

    public mutating func append(_ snapshot: SystemMonitorSnapshot, at date: Date = Date()) {
        appendFast(snapshot, at: date)
        appendPower(snapshot, at: date)
        appendDisk(snapshot, at: date)
        appendProcesses(snapshot, at: date)
        appendSMC(snapshot, at: date)
    }

    /// Append only the series served by `sources`, so a fast tick carrying
    /// retained slow values does not rewrite (and re-weight) slow series.
    public mutating func append(
        _ snapshot: SystemMonitorSnapshot,
        sources: Set<SystemMonitorSource>,
        at date: Date = Date()
    ) {
        if sources.contains(.fast) {
            appendFast(snapshot, at: date)
        }
        if sources.contains(.power) {
            appendPower(snapshot, at: date)
        }
        if sources.contains(.disk) {
            appendDisk(snapshot, at: date)
        }
        if sources.contains(.processes) {
            appendProcesses(snapshot, at: date)
        }
        if sources.contains(.smc) {
            appendSMC(snapshot, at: date)
        }
    }

    private mutating func appendFast(_ snapshot: SystemMonitorSnapshot, at date: Date) {
        append(.cpu, snapshot.cpu, at: date)
        if case .percent(let gpu) = snapshot.gpu {
            append(.gpu, gpu, at: date)
        }
        if let memory = snapshot.memory, memory.totalBytes > 0 {
            append(.memoryUsed, Double(memory.usedBytes), at: date)
            if let percent = memory.usedPercent {
                append(.memoryUsedPercent, percent, at: date)
            }
            if let pressure = memory.pressurePercent {
                append(.memoryPressure, pressure, at: date)
            }
        }
        if let network = snapshot.network {
            append(.netDown, network.downBytesPerSecond, at: date)
            append(.netUp, network.upBytesPerSecond, at: date)
        }
        if let diskIO = snapshot.diskIO {
            append(.diskRead, diskIO.readBytesPerSecond, at: date)
            append(.diskWrite, diskIO.writeBytesPerSecond, at: date)
        }
    }

    private mutating func appendPower(_ snapshot: SystemMonitorSnapshot, at date: Date) {
        if let battery = snapshot.power?.battery?.percent {
            append(.battery, Double(battery), at: date)
        }
        if let thermal = snapshot.power?.thermal {
            append(.thermal, Double(thermal.level), at: date)
        }
    }

    private mutating func appendDisk(_ snapshot: SystemMonitorSnapshot, at date: Date) {
        if let disk = snapshot.disk {
            append(.diskFree, Double(disk.availableBytes), at: date)
        }
    }

    private mutating func appendProcesses(_ snapshot: SystemMonitorSnapshot, at date: Date) {
        if let tasks = snapshot.taskCounts?.tasks, tasks >= 0 {
            append(.processCount, Double(tasks), at: date)
        }
    }

    private mutating func appendSMC(_ snapshot: SystemMonitorSnapshot, at date: Date) {
        append(.tempC, SystemMonitorThermalPanel.hottestCelsius(snapshot.smc), at: date)
    }

    public mutating func append(_ series: Series, _ value: Double?, at date: Date) {
        if var longBuffer = long[series] {
            longBuffer.append(value, at: date)
            long[series] = longBuffer
        }
        if var shortBuffer = short[series] {
            shortBuffer.append(value, at: date)
            short[series] = shortBuffer
        }
        if var recentBuffer = recent[series] {
            recentBuffer.append(value, at: date)
            recent[series] = recentBuffer
        }
    }

    /// Prefer 24h buffer when it has enough points; otherwise short buffer.
    /// Nil gaps are compacted so 5-second sampling into 1-second buckets cannot
    /// leave isolated stub segments for the sparkline renderer.
    public func sparklineValues(for series: Series, minimumLongPoints: Int = 3) -> [Double?] {
        let raw: [Double?]
        if let longBuffer = long[series], longBuffer.nonNilCount >= minimumLongPoints {
            raw = longBuffer.orderedValues()
        } else {
            raw = short[series]?.orderedValues() ?? []
        }
        return raw.compactMap { $0 }.map { Optional($0) }
    }

    /// Bridge normal sampling intervals into the one-second recent buckets.
    /// Missing ticks and longer gaps still break the line.
    public static func recentMaxBridgeableEmptyBuckets(for series: Series) -> Int {
        let period: TimeInterval
        switch series {
        case .battery, .thermal: period = SystemMonitorCadence.powerPeriod
        case .tempC: period = SystemMonitorCadence.smcPeriod
        case .diskFree: period = SystemMonitorCadence.diskPeriod
        case .processCount: period = SystemMonitorCadence.processPeriod
        case .cpu, .gpu, .memoryUsed, .memoryUsedPercent, .memoryPressure, .netDown, .netUp, .diskRead, .diskWrite:
            // Include visible status-item samples recorded before the popover opened.
            period = SystemMonitorCadence.statusItemVisibleFastPeriod
        }
        return max(0, Int(period / recentBucketSeconds) - 1)
    }

    /// 0…1 unit along the chart axis (0 = range.lowerBound, 1 = range.upperBound).
    public static func detailNormalizedUnit(
        value: Double,
        range: ClosedRange<Double>
    ) -> Double {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    /// Detail-panel history series for the selected window (keeps nil gaps).
    public func detailValues(for series: Series, window: DetailWindow) -> [Double?] {
        switch window {
        case .recent:
            return recent[series]?.orderedValues() ?? []
        case .day:
            return long[series]?.orderedValues() ?? []
        }
    }

    /// How many adjacent non-nil pairs a detail chart can stroke when short empty
    /// runs (normal slow sampling into fine buckets) are bridged.
    public static func drawableAdjacentPairCount(
        _ values: [Double?],
        maxBridgeableEmptyBuckets: Int
    ) -> Int {
        var count = 0
        var lastDrawableIndex: Int?
        var emptyRun = 0
        for (index, value) in values.enumerated() {
            guard let value, value.isFinite else {
                emptyRun += 1
                if emptyRun > maxBridgeableEmptyBuckets {
                    lastDrawableIndex = nil
                }
                continue
            }
            emptyRun = 0
            if let previous = lastDrawableIndex, index > previous {
                count += 1
            }
            lastDrawableIndex = index
        }
        return count
    }

    public func detailStatistics(
        for series: Series,
        window: DetailWindow
    ) -> (min: Double, average: Double, max: Double)? {
        switch window {
        case .recent:
            return recent[series]?.statistics()
        case .day:
            return long[series]?.statistics()
        }
    }

    /// Shared Y range for dual-line rate charts (network / disk I/O).
    public func detailRateRange(
        primary: Series,
        secondary: Series?,
        window: DetailWindow
    ) -> ClosedRange<Double> {
        var points = detailValues(for: primary, window: window).compactMap { $0 }
        if let secondary {
            points.append(contentsOf: detailValues(for: secondary, window: window).compactMap { $0 })
        }
        let lo = 0.0
        let hi = max(points.max() ?? 1, 1)
        return lo...hi
    }
}

extension SystemMonitorThermal {
    /// 0…3 scale for sparklines when SMC °C is unavailable.
    public var level: Int {
        switch self {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        case .unknown: return 0
        }
    }
}
