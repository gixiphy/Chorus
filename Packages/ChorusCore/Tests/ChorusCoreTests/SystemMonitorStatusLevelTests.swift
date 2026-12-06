import Foundation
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

    // MARK: - C: columns use levels

    @Test("C-1 combined cpuGPU tints from levels")
    func c1CombinedCPUGPU() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.cpuGPU]
        config.setDisplayMode(.iconAndValue, for: .cpuGPU)
        let levels = SystemMonitorStatusLevels(
            cpu: .caution,
            gpu: .critical,
            memory: .unavailable,
            disk: .unavailable
        )
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(cpu: 10, gpu: .percent(10)),
            configuration: config,
            levels: levels
        ).first
        #expect(col?.tint == .caution)
        #expect(col?.secondaryTint == .critical)
        #expect(col?.rings?.outer.tint == .caution)
        #expect(col?.rings?.inner.tint == .critical)
    }

    @Test("C-2 combined memoryDisk tints from levels")
    func c2CombinedMemoryDisk() {
        var config = SystemMonitorStatusItemConfiguration.newInstall
        config.enabledGroups = [.memoryDisk]
        config.setDisplayMode(.iconAndValue, for: .memoryDisk)
        let levels = SystemMonitorStatusLevels(
            cpu: .unavailable,
            gpu: .unavailable,
            memory: .critical,
            disk: .normal
        )
        let col = SystemMonitorStatusItemFormatting.stackColumns(
            snapshot: SystemMonitorSnapshot(
                memory: MemoryUsage(
                    totalBytes: 100, usedBytes: 50, compressedBytes: 0, swapUsedBytes: 0,
                    pressure: .normal
                ),
                disk: DiskCapacity(availableBytes: 50, totalBytes: 100)
            ),
            configuration: config,
            levels: levels
        ).first
        #expect(col?.tint == .critical)
        #expect(col?.secondaryTint == .normal)
        #expect(col?.rings?.outer.tint == .critical)
        #expect(col?.rings?.inner.tint == .normal)
    }

    @Test("C-3 module valueOnly keeps status tint")
    func c3ValueOnlyKeepsTint() {
        let levels = SystemMonitorStatusLevels(
            cpu: .caution,
            gpu: .critical,
            memory: .normal,
            disk: .caution
        )
        for metric in [SystemMonitorMetric.cpu, .gpu, .memory, .disk] {
            var config = SystemMonitorStatusItemConfiguration(
                enabled: true,
                metrics: [metric]
            )
            config.setDisplayMode(.valueOnly, for: metric)
            let col = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    cpu: 70,
                    gpu: .percent(90),
                    memory: MemoryUsage(
                        totalBytes: 100, usedBytes: 20, compressedBytes: 0, swapUsedBytes: 0,
                        pressure: .normal
                    ),
                    disk: DiskCapacity(availableBytes: 20, totalBytes: 100)
                ),
                configuration: config,
                levels: levels
            ).first
            switch metric {
            case .cpu: #expect(col?.tint == .caution)
            case .gpu: #expect(col?.tint == .critical)
            case .memory: #expect(col?.tint == .normal)
            case .disk: #expect(col?.tint == .caution)
            default: Issue.record("unexpected metric")
            }
        }
    }

    @Test("C-4 explicit levels override stateless classify")
    func c4LevelsOverrideStateless() {
        var config = SystemMonitorStatusItemConfiguration(
            enabled: true,
            metrics: [.cpu]
        )
        config.setDisplayMode(.iconAndValue, for: .cpu)
        let snap = SystemMonitorSnapshot(cpu: 57)
        let forced = SystemMonitorStatusLevels(cpu: .caution)
        #expect(
            SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: snap, configuration: config, levels: forced
            ).first?.tint == .caution
        )
        #expect(
            SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: snap, configuration: config
            ).first?.tint == .normal
        )
    }

    @Test("C-5 battery thermal wifi tints unchanged across modes")
    func c5BatteryThermalWiFiRegression() {
        for mode in SystemMonitorStatusDisplayMode.allCases {
            var batteryConfig = SystemMonitorStatusItemConfiguration(
                enabled: true, metrics: [.battery]
            )
            batteryConfig.setDisplayMode(mode, for: .battery)
            let battery = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 19, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: .nominal
                    )
                ),
                configuration: batteryConfig
            ).first
            #expect(battery?.tint == .critical)

            var thermalConfig = SystemMonitorStatusItemConfiguration(
                enabled: true, metrics: [.thermal]
            )
            thermalConfig.setDisplayMode(mode, for: .thermal)
            let thermal = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    power: PowerReading(
                        hasInternalBattery: true,
                        battery: BatteryDetail(
                            percent: 80, isCharging: false, onAC: false,
                            minutesToEmpty: nil, minutesToFull: nil
                        ),
                        thermal: .fair
                    )
                ),
                configuration: thermalConfig
            ).first
            #expect(thermal?.tint == .warning)

            var wifiConfig = SystemMonitorStatusItemConfiguration(
                enabled: true, metrics: [.wifiSignal]
            )
            wifiConfig.setDisplayMode(mode, for: .wifiSignal)
            let wifi = SystemMonitorStatusItemFormatting.stackColumns(
                snapshot: SystemMonitorSnapshot(
                    wifi: WiFiSignal(rssi: -80, noise: -90, channel: nil, band: nil, txRateMbps: nil)
                ),
                configuration: wifiConfig
            ).first
            #expect(wifi?.tint == .warning)
        }
    }

    @Test("C-6 peerSummaryColumns memory without pressure is primary")
    func c6PeerSummaryMemoryPrimary() {
        let summary = SystemSummary(
            sampledAt: Date(timeIntervalSince1970: 0),
            cpu: 70,
            memoryUsedPercent: 80,
            diskUsedPercent: 50
        )
        let columns = SystemMonitorStatusItemFormatting.peerSummaryColumns(from: summary)
        let cpuGPU = columns.first { $0.group == .cpuGPU }
        let memoryDisk = columns.first { $0.group == .memoryDisk }
        #expect(cpuGPU?.tint == .caution)
        #expect(memoryDisk?.tint == .primary)
    }
}
