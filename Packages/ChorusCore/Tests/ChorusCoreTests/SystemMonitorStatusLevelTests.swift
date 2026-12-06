import Testing
@testable import ChorusCore

@Suite("SystemMonitorStatusLevels")
struct SystemMonitorStatusLevelTests {
    private let cpu = SystemMonitorStatusThresholdSet.default.cpu
    private let disk = SystemMonitorStatusThresholdSet.default.disk

    // MARK: - L: stateless classify

    @Test("L-1 CPU band classify")
    func l1CPUClassify() {
        #expect(cpu.classify(0) == .normal)
        #expect(cpu.classify(59.9) == .normal)
        #expect(cpu.classify(60) == .caution)
        #expect(cpu.classify(70) == .caution)
        #expect(cpu.classify(85) == .caution)
        #expect(cpu.classify(85.01) == .critical)
        #expect(cpu.classify(100) == .critical)
        #expect(cpu.classify(.nan) == nil)
        #expect(cpu.classify(.infinity) == nil)
    }

    @Test("L-2 disk band classify")
    func l2DiskClassify() {
        #expect(disk.classify(79.9) == .normal)
        #expect(disk.classify(80) == .caution)
        #expect(disk.classify(90) == .caution)
        #expect(disk.classify(90.01) == .critical)
    }

    // MARK: - H: hysteresis

    @Test("H-1 CPU green into yellow")
    func h1CPUIntoYellow() {
        #expect(cpu.next(from: nil, value: 59) == .normal)
        #expect(cpu.next(from: .normal, value: 60) == .caution)
    }

    @Test("H-2 CPU yellow back to green")
    func h2CPUYellowToGreen() {
        #expect(cpu.next(from: .caution, value: 57) == .caution)
        #expect(cpu.next(from: .caution, value: 55.0) == .caution)
        #expect(cpu.next(from: .caution, value: 54.99) == .normal)
    }

    @Test("H-3 CPU yellow into red")
    func h3CPUYellowToRed() {
        #expect(cpu.next(from: .caution, value: 85) == .caution)
        #expect(cpu.next(from: .caution, value: 85.01) == .critical)
    }

    @Test("H-4 CPU red back to yellow")
    func h4CPURedToYellow() {
        #expect(cpu.next(from: .critical, value: 82) == .critical)
        #expect(cpu.next(from: .critical, value: 80.01) == .critical)
        #expect(cpu.next(from: .critical, value: 80.0) == .caution)
    }

    @Test("H-5 CPU red to green and green to red")
    func h5CPURedGreenJumps() {
        #expect(cpu.next(from: .critical, value: 54) == .normal)
        #expect(cpu.next(from: .normal, value: 90) == .critical)
    }

    @Test("H-6 boundary chatter only flips once")
    func h6BoundaryChatter() {
        var current: SystemMonitorStatusLevel? = nil
        let sequence: [Double] = [59, 61, 59, 61, 58, 61]
        let expected: [SystemMonitorStatusLevel] = [.normal, .caution, .caution, .caution, .caution, .caution]
        var results: [SystemMonitorStatusLevel] = []
        for value in sequence {
            current = cpu.next(from: current, value: value)
            results.append(current!)
        }
        #expect(results == expected)
    }

    @Test("H-7 repeated values are idempotent")
    func h7Idempotent() {
        var current: SystemMonitorStatusLevel? = .caution
        for _ in 0..<10 {
            current = cpu.next(from: current, value: 57)
            #expect(current == .caution)
        }
    }

    @Test("H-8 non-finite resets state")
    func h8NonFiniteResets() {
        #expect(cpu.next(from: .caution, value: .nan) == nil)
        #expect(cpu.next(from: nil, value: 57) == .normal)
    }

    @Test("H-9 GPU and CPU track independently")
    func h9IndependentTracking() {
        var tracker = SystemMonitorStatusLevelTracker()
        let yellowCPU = SystemMonitorSnapshot(cpu: 70, gpu: .percent(20))
        let levels = tracker.update(yellowCPU)
        #expect(levels.cpu == .caution)
        #expect(levels.gpu == .normal)
    }

    @Test("H-10 disk hysteresis")
    func h10DiskHysteresis() {
        #expect(disk.next(from: nil, value: 80) == .caution)
        #expect(disk.next(from: .caution, value: 79) == .caution)
        #expect(disk.next(from: .caution, value: 78.0) == .caution)
        #expect(disk.next(from: .caution, value: 77.99) == .normal)
        #expect(disk.next(from: .normal, value: 90.01) == .critical)
        #expect(disk.next(from: .critical, value: 88.01) == .critical)
        #expect(disk.next(from: .critical, value: 88.0) == .caution)
    }

    // MARK: - M: memory pressure

    @Test("M-1 memory pressure mapping")
    func m1MemoryPressure() {
        #expect(SystemMonitorStatusThresholds.memoryPressure(.normal) == .normal)
        #expect(SystemMonitorStatusThresholds.memoryPressure(.warning) == .caution)
        #expect(SystemMonitorStatusThresholds.memoryPressure(.critical) == .critical)
        #expect(SystemMonitorStatusThresholds.memoryPressure(nil) == .primary)
    }

    @Test("M-2 memory ignores used percent")
    func m2MemoryIgnoresPercent() {
        var tracker = SystemMonitorStatusLevelTracker()
        let highUsedNormal = SystemMonitorSnapshot(
            memory: MemoryUsage(
                totalBytes: 100,
                usedBytes: 95,
                compressedBytes: 0,
                swapUsedBytes: 0,
                pressure: .normal
            )
        )
        #expect(tracker.update(highUsedNormal).memory == .normal)

        let lowUsedCritical = SystemMonitorSnapshot(
            memory: MemoryUsage(
                totalBytes: 100,
                usedBytes: 5,
                compressedBytes: 0,
                swapUsedBytes: 0,
                pressure: .critical
            )
        )
        #expect(tracker.update(lowUsedCritical).memory == .critical)
    }

    // MARK: - D: disk used percent

    @Test("D-1 disk uses used percent not free capacity")
    func d1DiskUsedPercent() {
        var tracker = SystemMonitorStatusLevelTracker()
        let fourTB = SystemMonitorSnapshot(
            disk: DiskCapacity(availableBytes: 600_000_000_000, totalBytes: 4_000_000_000_000)
        )
        #expect(tracker.update(fourTB).disk == .caution)

        let hundredGB = SystemMonitorSnapshot(
            disk: DiskCapacity(availableBytes: 25_000_000_000, totalBytes: 100_000_000_000)
        )
        #expect(tracker.update(hundredGB).disk == .normal)
    }

    @Test("D-2 diskUsedPercent zero total is NaN / unavailable")
    func d2DiskZeroTotal() {
        let percent = SystemMonitorStatusLevels.diskUsedPercent(
            DiskCapacity(availableBytes: 0, totalBytes: 0)
        )
        #expect(percent.isNaN)
        var tracker = SystemMonitorStatusLevelTracker()
        let levels = tracker.update(
            SystemMonitorSnapshot(disk: DiskCapacity(availableBytes: 0, totalBytes: 0))
        )
        #expect(levels.disk == .unavailable)
    }
}
