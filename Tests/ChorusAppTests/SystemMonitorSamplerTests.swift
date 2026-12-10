import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("SystemMonitorSampler")
struct SystemMonitorSamplerTests {
    private func request(
        sources: Set<SystemMonitorSource> = [.fast],
        metrics: Set<SystemMonitorMetric> = SystemMonitorConfiguration.default.enabledMetrics,
        periods: [SystemMonitorSource: Double]? = nil
    ) -> SystemMonitorRequest {
        let resolvedPeriods = periods ?? Dictionary(
            uniqueKeysWithValues: sources.map { source -> (SystemMonitorSource, Double) in
                (source, SystemMonitorSchedule(
                    sources: [source],
                    metrics: metrics,
                    fastPeriodOverride: source == .fast ? SystemMonitorCadence.detailFastPeriod : nil
                ).period(of: source))
            }
        )
        return SystemMonitorRequest(
            sources: sources,
            metrics: metrics,
            periods: resolvedPeriods
        )
    }

    @Test func disabledGPUAndNetworkDoNotInvokeHooks() async {
        let cpu = Counter()
        let network = Counter()
        let gpu = Counter()
        let memory = Counter()
        let sampler = SystemMonitorSampler(
            now: { 1 },
            cpuReadHook: { cpu.increment(); return CPUTicks(user: 1, system: 1, nice: 0, idle: 1) },
            networkReadHook: { network.increment(); return [] },
            gpuReadHook: { _ in gpu.increment(); return .percent(10) },
            memoryReadHook: { memory.increment(); return MemoryUsage(totalBytes: 1, usedBytes: 1, compressedBytes: 0, swapUsedBytes: 0) }
        )
        let partial = await sampler.sample(request(metrics: [.cpu, .memory]))
        #expect(cpu.value == 1)
        #expect(memory.value == 1)
        #expect(network.value == 0)
        #expect(gpu.value == 0)
        #expect(partial.gpu == .notSampled)
        #expect(partial.network == .notSampled)
    }

    @Test func powerOnlyDoesNotTouchFastBaselines() async {
        let cpu = Counter()
        let network = Counter()
        let gpu = Counter()
        let memory = Counter()
        let clock = SteadyClock(values: [1, 2, 3])
        let ticks = [
            CPUTicks(user: 10, system: 10, nice: 0, idle: 80),
            CPUTicks(user: 20, system: 20, nice: 0, idle: 160),
            CPUTicks(user: 30, system: 30, nice: 0, idle: 240),
        ]
        let tickIndex = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            cpuReadHook: {
                cpu.increment()
                let index = min(tickIndex.value, ticks.count - 1)
                tickIndex.increment()
                return ticks[index]
            },
            networkReadHook: { network.increment(); return [] },
            gpuReadHook: { _ in gpu.increment(); return .percent(1) },
            memoryReadHook: { memory.increment(); return nil },
            batteryReadHook: { (true, BatteryDetail(percent: 50, isCharging: false, onAC: true, minutesToEmpty: nil, minutesToFull: nil)) },
            thermalHook: { .nominal }
        )

        // Store always passes the full enabled metrics set, even when only .power is due.
        let enabled: Set<SystemMonitorMetric> = [.cpu, .battery, .thermal]
        _ = await sampler.sample(request(
            sources: [.fast],
            metrics: enabled,
            periods: [.fast: 1]
        ))
        let before = cpu.value
        _ = await sampler.sample(request(
            sources: [.power],
            metrics: enabled,
            periods: [.power: 10]
        ))
        #expect(cpu.value == before)
        #expect(network.value == 0)
        #expect(gpu.value == 0)
        #expect(memory.value == 0)

        let third = await sampler.sample(request(
            sources: [.fast],
            metrics: enabled,
            periods: [.fast: 1]
        ))
        if case .sampled(let value) = third.cpu {
            #expect(value != nil)
        } else {
            Issue.record("expected sampled cpu")
        }
    }

    @Test(arguments: [true, false, nil] as [Bool?])
    func adapterReadRequiresExpandedBatteryOnAC(_ onAC: Bool?) async {
        let reads = Counter()
        let adapter = PowerAdapterDetail(watts: 67, name: "USB-C")
        let sampler = SystemMonitorSampler(
            now: { 1 },
            batteryReadHook: {
                (true, BatteryDetail(
                    percent: 50, isCharging: false, onAC: onAC,
                    minutesToEmpty: nil, minutesToFull: nil
                ))
            },
            powerAdapterReadHook: { reads.increment(); return adapter }
        )
        let collapsed = await sampler.sample(SystemMonitorRequest(
            sources: [.power], metrics: [.battery], periods: [.power: 10]
        ))
        if case .sampled(let power) = collapsed.power {
            #expect(power?.battery?.adapter == nil)
        } else {
            Issue.record("Expected a collapsed battery sample")
        }
        #expect(reads.value == 0)

        let expanded = await sampler.sample(SystemMonitorRequest(
            sources: [.power], metrics: [.battery], periods: [.power: 10], readsPowerAdapter: true
        ))
        if case .sampled(let power) = expanded.power {
            #expect(power?.battery?.adapter == (onAC == true ? adapter : nil))
        } else {
            Issue.record("Expected an expanded battery sample")
        }
        #expect(reads.value == (onAC == true ? 1 : 0))
    }

    @Test func diskTickUsesInjectedVolumes() async {
        let reads = Counter()
        let capacity = DiskCapacity(availableBytes: 25, totalBytes: 100, volumeName: "Fixture")
        let volume = DiskVolumeInfo(
            id: "fixture", path: "/Volumes/Fixture", capacity: capacity, isRoot: false, isExternal: true
        )
        let sampler = SystemMonitorSampler(
            now: { 1 },
            diskReadHook: { capacity },
            diskVolumesReadHook: { reads.increment(); return [volume] }
        )
        let fast = await sampler.sample(request(metrics: [.disk]))
        #expect(fast.diskVolumes == .notSampled)
        #expect(reads.value == 0)
        let disk = await sampler.sample(request(sources: [.disk], metrics: [.disk]))
        #expect(disk.diskVolumes == .sampled([volume]))
        #expect(reads.value == 1)
    }

    @Test func firstFastCPUIsNilThenHasValue() async {
        let clock = SteadyClock(values: [1, 2])
        let ticks = [
            CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
            CPUTicks(user: 20, system: 0, nice: 0, idle: 180),
        ]
        let index = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            cpuReadHook: {
                let i = min(index.value, ticks.count - 1)
                index.increment()
                return ticks[i]
            }
        )
        let first = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        #expect(first.cpu == .notSampled)
        #expect(first.states[.cpu] == .warmingUp)
        let second = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        if case .sampled(let value) = second.cpu {
            #expect(value != nil)
        } else {
            Issue.record("expected value")
        }
    }

    @Test func baselineRebuildUsesPeriodNotInterval() async {
        // period=1, gap 3.5 > 3 → rebuild nil
        do {
            let clock = SteadyClock(values: [0, 3.5])
            let ticks = [
                CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
                CPUTicks(user: 20, system: 0, nice: 0, idle: 180),
            ]
            let index = Counter()
            let sampler = SystemMonitorSampler(
                now: clock.next,
                cpuReadHook: {
                    let i = min(index.value, ticks.count - 1)
                    index.increment()
                    return ticks[i]
                }
            )
            _ = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 1]
            ))
            let second = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 1]
            ))
            #expect(second.cpu == .notSampled)
            #expect(second.states[.cpu] == .warmingUp)
        }

        // period=5, gap 7 ≤ 15 → value
        do {
            let clock = SteadyClock(values: [0, 7])
            let ticks = [
                CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
                CPUTicks(user: 20, system: 0, nice: 0, idle: 180),
            ]
            let index = Counter()
            let sampler = SystemMonitorSampler(
                now: clock.next,
                cpuReadHook: {
                    let i = min(index.value, ticks.count - 1)
                    index.increment()
                    return ticks[i]
                }
            )
            _ = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 5]
            ))
            let second = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 5]
            ))
            if case .sampled(let value) = second.cpu {
                #expect(value != nil)
            } else {
                Issue.record("expected value for period 5")
            }
        }

        // interval=.one but period=8, gap 8.05 ≤ 24 → value
        do {
            let clock = SteadyClock(values: [0, 8.05])
            let ticks = [
                CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
                CPUTicks(user: 20, system: 0, nice: 0, idle: 180),
            ]
            let index = Counter()
            let sampler = SystemMonitorSampler(
                now: clock.next,
                cpuReadHook: {
                    let i = min(index.value, ticks.count - 1)
                    index.increment()
                    return ticks[i]
                }
            )
            _ = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 8]
            ))
            let second = await sampler.sample(request(
                metrics: [.cpu], periods: [.fast: 8]
            ))
            if case .sampled(let value) = second.cpu {
                #expect(value != nil)
            } else {
                Issue.record("expected value for occluded period")
            }
        }
    }

    @Test func disablingCPUClearsBaseline() async {
        let clock = SteadyClock(values: [0, 1, 2])
        let ticks = [
            CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
            CPUTicks(user: 20, system: 0, nice: 0, idle: 180),
            CPUTicks(user: 30, system: 0, nice: 0, idle: 270),
        ]
        let index = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            cpuReadHook: {
                let i = min(index.value, ticks.count - 1)
                index.increment()
                return ticks[i]
            }
        )
        _ = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        _ = await sampler.sample(request(metrics: [.memory], periods: [.fast: 1]))
        let again = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        #expect(again.cpu == .notSampled)
        #expect(again.states[.cpu] == .warmingUp)
    }

    @Test func nilCPUClearsBaselineForNextSample() async {
        let clock = SteadyClock(values: [0, 1, 2])
        // Sequence: establish baseline → reader fails (clears) → next read rebuilds as warming.
        let results: [CPUTicks?] = [
            CPUTicks(user: 10, system: 0, nice: 0, idle: 90),
            nil,
            CPUTicks(user: 30, system: 0, nice: 0, idle: 270),
        ]
        let index = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            cpuReadHook: {
                let i = min(index.value, results.count - 1)
                let value = results[i]
                index.increment()
                return value
            }
        )
        let first = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        #expect(first.cpu == .notSampled)
        #expect(first.states[.cpu] == .warmingUp)
        let cleared = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        #expect(cleared.cpu == .sampled(nil))
        #expect(cleared.states[.cpu] == .unavailable(.readerFailed))
        let rebuilt = await sampler.sample(request(metrics: [.cpu], periods: [.fast: 1]))
        #expect(rebuilt.cpu == .notSampled)
        #expect(rebuilt.states[.cpu] == .warmingUp)
    }

    @Test func unsupportedGPUSkipsLaterProbesUntilReset() async {
        let clock = Counter()
        let gpu = Counter()
        let sampler = SystemMonitorSampler(
            now: { Double(clock.value) },
            gpuReadHook: { _ in
                gpu.increment()
                return .unsupported
            }
        )
        // Three consecutive unsupported reads latch — first two must NOT be gpuNotExposed.
        let first = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(first.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let second = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(second.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let third = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(third.gpu == .sampled(.unsupported))
        #expect(third.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(gpu.value == 3)
        clock.increment()
        let fourth = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(fourth.gpu == .sampled(.unsupported))
        #expect(gpu.value == 3)
        await sampler.reset()
        clock.increment()
        _ = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(gpu.value == 4)
    }

    @Test func gpuTransientUnsupportedDoesNotLatch() async {
        let gpu = Counter()
        let sampler = SystemMonitorSampler(
            now: { Double(gpu.value) },
            gpuReadHook: { _ in
                gpu.increment()
                switch gpu.value {
                case 1: return .percent(20)
                case 2: return .unsupported
                default: return .percent(22)
                }
            }
        )
        _ = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        _ = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        let third = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(third.gpu == .sampled(.percent(22)))
        #expect(third.states[.gpu] == nil)
    }

    @Test func gpuReprobeClearsLatchWhenDeviceStillPresent() async {
        let clock = Counter()
        let calls = Counter()
        let sampler = SystemMonitorSampler(
            now: { Double(clock.value) },
            gpuReadHook: { previouslyUnsupported in
                calls.increment()
                if calls.value <= 3 { return .unsupported }
                // 60s force probe: device present, stats briefly unreadable.
                if previouslyUnsupported { return nil }
                return .percent(40)
            }
        )
        let s1 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s1.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let s2 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s2.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let s3 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s3.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(calls.value == 3)

        clock.set(30)
        let s4 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s4.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(calls.value == 3)

        // Cross the 60s reprobe window with device-present nil → clear latch.
        clock.set(62)
        let s5 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s5.states[.gpu] == .unavailable(.readerFailed))
        #expect(s5.gpu != .sampled(.unsupported))
        #expect(calls.value == 4)

        clock.set(63)
        let s6 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s6.gpu == .sampled(.percent(40)))
        #expect(s6.states[.gpu] == nil)
        #expect(calls.value == 5)
    }

    /// Locks `interpretGPUResult(.unavailable)` — not the hook/`interpretGPUReading(nil)` path.
    @Test func gpuReprobeViaResultHookClearsUnsupportedLatch() async {
        let clock = Counter()
        let calls = Counter()
        let sampler = SystemMonitorSampler(
            now: { Double(clock.value) },
            gpuResultHook: { forceProbe, previouslyUnsupported in
                calls.increment()
                if calls.value <= 3 {
                    return SystemGPUReadResult(
                        reading: .unsupported,
                        partialSupport: false,
                        detail: nil
                    )
                }
                if forceProbe && previouslyUnsupported {
                    // Formal reader branch: device present, stats briefly unreadable.
                    return SystemGPUReadResult(
                        reading: .unavailable,
                        partialSupport: false,
                        detail: nil
                    )
                }
                return SystemGPUReadResult(
                    reading: .value(40),
                    partialSupport: false,
                    detail: nil
                )
            }
        )
        let s1 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s1.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let s2 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s2.states[.gpu] != .unavailable(.gpuNotExposed))
        clock.increment()
        let s3 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s3.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(calls.value == 3)

        clock.set(30)
        let s4 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s4.states[.gpu] == .unavailable(.gpuNotExposed))
        #expect(calls.value == 3)

        clock.set(62)
        let s5 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        // interpretGPUResult(.unavailable) must clear gpuUnsupported — else next is sticky.
        #expect(s5.states[.gpu] == .unavailable(.readerFailed))
        #expect(s5.gpu != .sampled(.unsupported))
        #expect(calls.value == 4)

        clock.set(63)
        let s6 = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(s6.gpu == .sampled(.percent(40)))
        #expect(s6.states[.gpu] == nil)
        #expect(calls.value == 5)
    }

    @Test func devicePresentUnreadableGPUIsUnavailableNotUnsupported() async {
        let sampler = SystemMonitorSampler(
            now: { 1 },
            gpuReadHook: { _ in nil }
        )
        let partial = await sampler.sample(request(metrics: [.gpu], periods: [.fast: 2]))
        #expect(partial.states[.gpu] == .unavailable(.readerFailed))
        #expect(partial.gpu != .sampled(.unsupported))
        #expect(partial.states[.gpu] != .unavailable(.gpuNotExposed))
    }

    @Test func processesHookOnlyWhenSourceAndMetricEnabled() async {
        let processes = Counter()
        let sampler = SystemMonitorSampler(
            now: { 1 },
            processReadHook: {
                processes.increment()
                return [1: ProcessSample(cpuNanos: 0, name: "a", startIdentity: 100)]
            }
        )
        _ = await sampler.sample(request(
            sources: [.fast],
            metrics: [.cpu],
            periods: [.fast: 1]
        ))
        #expect(processes.value == 0)

        _ = await sampler.sample(request(
            sources: [.processes],
            metrics: [.cpu],
            periods: [.processes: 3]
        ))
        #expect(processes.value == 0)

        _ = await sampler.sample(request(
            sources: [.processes],
            metrics: [.processes],
            periods: [.processes: 3]
        ))
        #expect(processes.value == 1)
    }

    @Test func processBaselineUsesProcessesPeriod() async {
        // interval=.one, period=3, gap 3.01 ≤ 9 → value
        do {
            let clock = SteadyClock(values: [0, 3.01])
            let samples: [[Int32: ProcessSample]] = [
                [1: ProcessSample(cpuNanos: 0, name: "a", startIdentity: 100)],
                [1: ProcessSample(cpuNanos: 1_000_000_000, name: "a", startIdentity: 100)],
            ]
            let index = Counter()
            let sampler = SystemMonitorSampler(
                now: clock.next,
                processReadHook: {
                    let i = min(index.value, samples.count - 1)
                    index.increment()
                    return samples[i]
                }
            )
            let first = await sampler.sample(request(
                sources: [.processes],
                metrics: [.processes],
                periods: [.processes: 3]
            ))
            #expect(SystemMonitorSnapshot.empty.merging(first).processRankings?.cpu == .warmingUp)
            let second = await sampler.sample(request(
                sources: [.processes],
                metrics: [.processes],
                periods: [.processes: 3]
            ))
            #expect(SystemMonitorSnapshot.empty.merging(second).processRankings?.cpu.rows.first?.cpuPercent != nil)
        }

        // gap 9.5 > 9 → warming and rebuild
        do {
            let clock = SteadyClock(values: [0, 9.5])
            let samples: [[Int32: ProcessSample]] = [
                [1: ProcessSample(cpuNanos: 0, name: "a", startIdentity: 100)],
                [1: ProcessSample(cpuNanos: 1_000_000_000, name: "a", startIdentity: 100)],
            ]
            let index = Counter()
            let sampler = SystemMonitorSampler(
                now: clock.next,
                processReadHook: {
                    let i = min(index.value, samples.count - 1)
                    index.increment()
                    return samples[i]
                }
            )
            _ = await sampler.sample(request(
                sources: [.processes],
                metrics: [.processes],
                periods: [.processes: 3]
            ))
            let second = await sampler.sample(request(
                sources: [.processes],
                metrics: [.processes],
                periods: [.processes: 3]
            ))
            #expect(SystemMonitorSnapshot.empty.merging(second).processRankings?.cpu == .warmingUp)
        }
    }

    @Test func processTabsShareOneScanAndMemoryRanksOnFirstSample() async {
        let samples: [[Int32: ProcessSample]] = [
            [
                1: ProcessSample(cpuNanos: 0, name: "small", memoryBytes: 100, startIdentity: 100),
                2: ProcessSample(cpuNanos: 0, name: "big", memoryBytes: 9_000, startIdentity: 100),
                3: ProcessSample(cpuNanos: 5_000_000_000, name: "busy", memoryBytes: 500, startIdentity: 100, diskBytesRead: 0, diskBytesWritten: 0, energyNanojoules: 0),
            ],
            [
                1: ProcessSample(cpuNanos: 0, name: "small", memoryBytes: 100, startIdentity: 100),
                2: ProcessSample(cpuNanos: 0, name: "big", memoryBytes: 9_000, startIdentity: 100),
                3: ProcessSample(cpuNanos: 6_000_000_000, name: "busy", memoryBytes: 500, startIdentity: 100, diskBytesRead: 301, diskBytesWritten: 0, energyNanojoules: 3_010_000_000),
            ],
        ]
        let index = Counter()
        let clock = SteadyClock(values: [-1, 0, 3.01])
        let sampler = SystemMonitorSampler(
            now: clock.next,
            processReadHook: {
                let i = min(index.value, samples.count - 1)
                index.increment()
                return samples[i]
            }
        )

        let memoryOnly = await sampler.sample(request(
            sources: [.processes],
            metrics: [.memory, .memoryTop],
            periods: [.processes: 3]
        ))
        #expect(index.value == 0)
        #expect(memoryOnly.processRankings == .notSampled)

        let demand = request(sources: [.processes], metrics: [.processes], periods: [.processes: 3])
        let first = SystemMonitorSnapshot.empty.merging(await sampler.sample(demand))
        #expect(index.value == 1)
        #expect(first.processRankings?.memory.rows.map(\.pid) == [2, 3, 1])
        #expect(first.processRankings?.cpu == .warmingUp)
        #expect(first.processRankings?.disk == .warmingUp)
        #expect(first.processRankings?.energy == .warmingUp)

        let second = first.merging(await sampler.sample(demand))
        #expect(index.value == 2)
        #expect(second.processRankings?.memory.rows.map(\.pid) == [2, 3, 1])
        #expect(second.processRankings?.cpu.rows.map(\.pid) == [3])
        #expect(second.processRankings?.disk.rows.first?.diskBytesPerSecond == 100)
        #expect(second.processRankings?.energy.rows.first?.powerWatts == 1)
    }

    @Test func productionSamplerReadsThreadsAndCached() async {
        let sampler = SystemMonitorSampler()
        let partial = await sampler.sample(request(
            sources: [.fast],
            metrics: [.cpu, .memory],
            periods: [.fast: 2]
        ))
        if case .sampled(let counts) = partial.taskCounts {
            #expect(counts != nil)
            #expect((counts?.threads ?? 0) > 0)
        } else {
            Issue.record("expected taskCounts sample")
        }
        if case .sampled(let memory) = partial.memory {
            #expect(memory?.cachedBytes != nil)
        } else {
            Issue.record("expected memory sample")
        }
    }

    @Test func machSeamThreadCountsReachFormalSampler() async {
        // Inject at SystemThreadCountReader Mach boundary; formal sampler keeps that reader.
        let reader = SystemThreadCountReader(loadInfoProvider: {
            SystemThreadCountReader.LoadInfo(threadCount: 4242, taskCount: 777)
        })
        let sampler = SystemMonitorSampler(
            now: { 0 },
            threadCountReader: reader
        )
        let partial = await sampler.sample(request(
            sources: [.fast],
            metrics: [.cpu],
            periods: [.fast: 2]
        ))
        #expect(partial.taskCounts == .sampled(SystemTaskCounts(threads: 4242, tasks: 777)))
    }

    @Test func machSeamMemoryWiringReachFormalSampler() async {
        let page: UInt64 = 4096
        let memoryReader = SystemMemoryReader(vmPagesProvider: {
            SystemMemoryReader.VMPages(
                pageSize: page,
                internalPages: 100,
                purgeablePages: 20,
                externalPages: 30,
                activePages: 999,
                wiredPages: 10,
                compressorPages: 5,
                totalBytes: 1_000_000_000,
                swapUsedBytes: 0
            )
        })
        let sampler = SystemMonitorSampler(
            now: { 0 },
            memoryReader: memoryReader,
            memoryPressureReader: SystemMemoryPressureReader(readHook: { nil })
        )
        let partial = await sampler.sample(request(
            sources: [.fast],
            metrics: [.memory],
            periods: [.fast: 2]
        ))
        guard case .sampled(let memory?) = partial.memory else {
            Issue.record("expected memory sample")
            return
        }
        #expect(memory.appBytes == 80 * page)
        #expect(memory.cachedBytes == 50 * page)
        #expect(memory.usedBytes == (80 + 10 + 5) * page)
    }

    @Test func processesOnlyRequestReadsTaskCount() async {
        let reader = SystemThreadCountReader(loadInfoProvider: {
            SystemThreadCountReader.LoadInfo(threadCount: 3000, taskCount: 512)
        })
        let sampler = SystemMonitorSampler(
            now: { 0 },
            processReadHook: {
                [
                    1: ProcessSample(cpuNanos: 1_000, name: "a", startIdentity: 100),
                    2: ProcessSample(cpuNanos: 2_000, name: "b", startIdentity: 100),
                ]
            },
            threadCountReader: reader
        )
        // Request only .processes — no .fast / .cpu consumer.
        let partial = await sampler.sample(request(
            sources: [.processes],
            metrics: [.processes],
            periods: [.processes: 3]
        ))
        #expect(partial.taskCounts == .sampled(SystemTaskCounts(threads: 3000, tasks: 512)))
    }

    @Test func warmingUpReportsStateNotNil() async {
        let clock = SteadyClock(values: [1])
        let sampler = SystemMonitorSampler(
            now: clock.next,
            networkReadHook: {
                [NetworkInterfaceCounters(index: 1, name: "en0", received: 10, sent: 10)]
            }
        )
        let partial = await sampler.sample(request(
            sources: [.fast],
            metrics: [.network],
            periods: [.fast: 2]
        ))
        #expect(partial.network == .notSampled)
        #expect(partial.states[.network] == .warmingUp)
    }

    @Test func coreLoadsAttachTopologyKindsAndLoadAverage() async {
        let clock = SteadyClock(values: [0, 1, 2])
        let ticks = [
            (0..<4).map { _ in CPUTicks(user: 10, system: 0, nice: 0, idle: 90) },
            (0..<4).map { _ in CPUTicks(user: 20, system: 0, nice: 0, idle: 180) },
            (0..<4).map { _ in CPUTicks(user: 30, system: 0, nice: 0, idle: 270) },
        ]
        let index = Counter()
        let topologyCalls = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            coreLoadReadHook: {
                let i = min(index.value, ticks.count - 1)
                index.increment()
                return ticks[i]
            },
            topologyReadHook: { count in
                topologyCalls.increment()
                #expect(count == 4)
                return [
                    .efficiency, .efficiency,
                    .performance, .performance,
                ]
            },
            loadAverageReadHook: {
                CPULoadAverage(one: 1.5, five: 2.5, fifteen: 3.5)
            }
        )
        _ = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 1]))
        let second = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 1]))
        #expect(topologyCalls.value == 1)
        if case .sampled(let loads?) = second.cpuCores {
            #expect(loads.kinds == [
                .efficiency, .efficiency,
                .performance, .performance,
            ])
            #expect(loads.average(for: .efficiency) != nil)
        } else {
            Issue.record("expected sampled core loads with kinds")
        }
        if case .sampled(let average?) = second.cpuLoadAverage {
            #expect(average.one == 1.5)
            #expect(average.fifteen == 3.5)
        } else {
            Issue.record("expected load average")
        }

        await sampler.reset()
        _ = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 1]))
        #expect(topologyCalls.value == 2)
    }

    @Test func staleCoreBaselineClearsLoadsOnWarmup() async {
        // gap > 3×period → warmingUp must emit sampled(nil), not retain prior loads.
        let clock = SteadyClock(values: [0, 2, 10])
        let ticks = [
            (0..<2).map { _ in CPUTicks(user: 10, system: 0, nice: 0, idle: 90) },
            (0..<2).map { _ in CPUTicks(user: 20, system: 0, nice: 0, idle: 180) },
            (0..<2).map { _ in CPUTicks(user: 30, system: 0, nice: 0, idle: 270) },
        ]
        let index = Counter()
        let sampler = SystemMonitorSampler(
            now: clock.next,
            coreLoadReadHook: {
                let i = min(index.value, ticks.count - 1)
                index.increment()
                return ticks[i]
            },
            topologyReadHook: { _ in [.efficiency, .performance] }
        )
        _ = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 2]))
        let ready = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 2]))
        #expect(ready.states[.cpuCores] != .warmingUp)
        if case .sampled(let loads?) = ready.cpuCores {
            #expect(!loads.values.isEmpty)
        } else {
            Issue.record("expected ready core loads before gap")
        }

        let afterGap = await sampler.sample(request(metrics: [.cpuCores], periods: [.fast: 2]))
        #expect(afterGap.states[.cpuCores] == .warmingUp)
        #expect(afterGap.cpuCores == .sampled(nil))

        let previous = SystemMonitorSnapshot.empty.merging(ready)
        let merged = previous.merging(afterGap)
        #expect(merged.cpuCores == nil)
        #expect(merged.states[.cpuCores] == .warmingUp)
    }

    @Test func topologyResolveKindsEPAndAmbiguousSP() {
        let ep = SystemCPUCoreTopologyReader.resolveKinds(
            expectedCount: 10,
            machSlots: Array(0..<10),
            registry: (0..<6).map {
                .init(logicalCPUId: $0, clusterType: "E")
            } + (6..<10).map {
                .init(logicalCPUId: $0, clusterType: "P")
            },
            levels: [
                .init(index: 0, logicalCPU: 4, name: "Super", kind: .super),
                .init(index: 1, logicalCPU: 6, name: "Efficiency", kind: .efficiency),
            ],
            logicalCPUTotal: 10
        )
        // Sole non-E named level is Super → non-E slots become Super.
        #expect(ep.filter { $0 == .efficiency }.count == 6)
        #expect(ep.filter { $0 == .super }.count == 4)

        let ambiguous = SystemCPUCoreTopologyReader.resolveKinds(
            expectedCount: 10,
            machSlots: Array(0..<10),
            registry: (0..<6).map {
                .init(logicalCPUId: $0, clusterType: "E")
            } + (6..<10).map {
                .init(logicalCPUId: $0, clusterType: "P")
            },
            levels: [
                .init(index: 0, logicalCPU: 2, name: "Super", kind: .super),
                .init(index: 1, logicalCPU: 2, name: "Performance", kind: .performance),
                .init(index: 2, logicalCPU: 6, name: "Efficiency", kind: .efficiency),
            ],
            logicalCPUTotal: 10
        )
        #expect(ambiguous.filter { $0 == .efficiency }.count == 6)
        #expect(ambiguous.filter { $0 == .unknown }.count == 4)

        let mismatch = SystemCPUCoreTopologyReader.resolveKinds(
            expectedCount: 8,
            machSlots: Array(0..<8),
            registry: (0..<8).map { .init(logicalCPUId: $0, clusterType: "E") },
            levels: [
                .init(index: 0, logicalCPU: 4, name: "Performance", kind: .performance),
                .init(index: 1, logicalCPU: 4, name: "Efficiency", kind: .efficiency),
            ],
            logicalCPUTotal: 8
        )
        #expect(mismatch.allSatisfy { $0 == .unknown })
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return _value
    }
    func increment() {
        lock.lock(); defer { lock.unlock() }
        _value += 1
    }
    func set(_ value: Int) {
        lock.lock(); defer { lock.unlock() }
        _value = value
    }
}

private final class SteadyClock: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double]
    private var index = 0
    init(values: [Double]) { self.values = values }
    func next() -> Double {
        lock.lock(); defer { lock.unlock() }
        let value = values[min(index, values.count - 1)]
        index += 1
        return value
    }
}
