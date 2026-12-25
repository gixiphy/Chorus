import Foundation
import Testing
@testable import ChorusCore

@Suite("FanTakeover")
struct FanTakeoverTests {
    private let readyFan = FanTakeoverFan(minRPM: 2_000, maxRPM: 6_000, actualRPM: 2_500)

    private func sample(
        at now: TimeInterval,
        temp: Double? = 50,
        cpu: Double? = 0,
        gpu: Double? = 0,
        fans: [FanTakeoverFan]? = nil,
        thermal: FanThermalLevel = .nominal,
        woke: Bool = false,
        sleeping: Bool = false,
        modelSupported: Bool = true,
        fansSystemControlled: Bool = true,
        unconfirmedRecovery: Bool = false,
        temperatureAge: TimeInterval? = nil,
        cpuAge: TimeInterval? = nil
    ) -> FanTakeoverSample {
        FanTakeoverSample(
            now: now,
            hottestCelsius: temp,
            temperatureAge: temperatureAge,
            cpuPercent: cpu,
            cpuAge: cpuAge,
            gpuPercent: gpu,
            thermal: thermal,
            modelSupported: modelSupported,
            fansSystemControlled: fansSystemControlled,
            unconfirmedRecovery: unconfirmedRecovery,
            fans: fans ?? [readyFan],
            woke: woke,
            sleeping: sleeping
        )
    }

    private func level(_ decision: FanTakeoverDecision) -> Int? {
        if case .request(let level, _) = decision { return level }
        if case .hold(let level, _) = decision { return level }
        return nil
    }

    private func targets(_ decision: FanTakeoverDecision) -> [Double]? {
        if case .request(_, let targets) = decision { return targets }
        if case .hold(_, let targets) = decision { return targets }
        return nil
    }

    @Test("85°C for 29.9s does not trigger; 30s does; 84.9°C never does")
    func hotSustain() {
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 85))
        _ = planner.ingest(sample(at: 29.9, temp: 85))
        #expect(!planner.hotEstablished)
        let hit = planner.ingest(sample(at: 30, temp: 85))
        #expect(planner.hotEstablished)
        #expect(level(hit) == 1)

        var cool = FanTakeoverPlanner()
        _ = cool.ingest(sample(at: 0, temp: 84.9))
        _ = cool.ingest(sample(at: 600, temp: 84.9))
        #expect(!cool.hotEstablished)
        #expect(cool.level == 0)
    }

    @Test("CPU or GPU needs its own 60s; halves do not add")
    func loadSustainDoesNotCombine() {
        var cpu = FanTakeoverPlanner()
        _ = cpu.ingest(sample(at: 0, temp: 50, cpu: 80))
        _ = cpu.ingest(sample(at: 59.9, temp: 50, cpu: 80))
        #expect(!cpu.cpuEstablished)
        let hit = cpu.ingest(sample(at: 60, temp: 50, cpu: 80))
        #expect(cpu.cpuEstablished)
        #expect(level(hit) == 1)

        var gpu = FanTakeoverPlanner()
        _ = gpu.ingest(sample(at: 0, temp: 50, gpu: 80))
        _ = gpu.ingest(sample(at: 59.9, temp: 50, gpu: 80))
        #expect(!gpu.gpuEstablished)
        #expect(level(gpu.ingest(sample(at: 60, temp: 50, gpu: 80))) == 1)

        var split = FanTakeoverPlanner()
        _ = split.ingest(sample(at: 0, temp: 50, cpu: 80, gpu: 0))
        _ = split.ingest(sample(at: 30, temp: 50, cpu: 0, gpu: 80))
        _ = split.ingest(sample(at: 60, temp: 50, cpu: 0, gpu: 80))
        #expect(!split.cpuEstablished)
        #expect(!split.gpuEstablished)
        #expect(split.level == 0)

        var mixed = FanTakeoverPlanner()
        _ = mixed.ingest(sample(at: 0, temp: 85, cpu: 0))
        _ = mixed.ingest(sample(at: 15, temp: 50, cpu: 80))
        _ = mixed.ingest(sample(at: 45, temp: 50, cpu: 80))
        #expect(!mixed.hotEstablished)
        #expect(!mixed.cpuEstablished)
    }

    @Test("Load at 80% and 50°C still takes over; a dip restarts the timer")
    func loadTakesOverWhileCoolAndDipRestarts() {
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 50, cpu: 80))
        let took = planner.ingest(sample(at: 60, temp: 50, cpu: 80))
        #expect(level(took) == 1)
        #expect(!planner.hotEstablished)

        var dipped = FanTakeoverPlanner()
        _ = dipped.ingest(sample(at: 0, temp: 85, cpu: 0))
        _ = dipped.ingest(sample(at: 20, temp: 80, cpu: 0))
        _ = dipped.ingest(sample(at: 25, temp: 85, cpu: 0))
        _ = dipped.ingest(sample(at: 45, temp: 85, cpu: 0))
        #expect(!dipped.hotEstablished)
        _ = dipped.ingest(sample(at: 55, temp: 85, cpu: 0))
        #expect(dipped.hotEstablished)
    }

    @Test("A dip into the release zone that returns stays taken over")
    func hysteresisKeepsControl() {
        var stay = takenOver()
        _ = stay.ingest(sample(at: 100, temp: 50, cpu: 80))
        _ = stay.ingest(sample(at: 105, temp: 50, cpu: 59))
        _ = stay.ingest(sample(at: 110, temp: 50, cpu: 70))
        let late = stay.ingest(sample(at: 710, temp: 50, cpu: 70))
        #expect(stay.cpuEstablished)
        #expect(level(late) == 1)

        var rebound = takenOver()
        _ = rebound.ingest(sample(at: 105, temp: 50, cpu: 59))
        let back = rebound.ingest(sample(at: 110, temp: 50, cpu: 90))
        #expect(rebound.cpuEstablished)
        #expect(back != .handBack(.conditionsCleared))
        #expect(rebound.level == 1)
    }

    @Test("59% for 60s releases; 60% clears the confirmation")
    func loadReleaseBoundaries() {
        var planner = takenOver()
        _ = planner.ingest(sample(at: 105, temp: 50, cpu: 59))
        _ = planner.ingest(sample(at: 160, temp: 50, cpu: 59))
        #expect(planner.cpuEstablished)
        let released = planner.ingest(sample(at: 165, temp: 50, cpu: 59))
        #expect(!planner.cpuEstablished)
        #expect(released == .handBack(.conditionsCleared))

        var cleared = takenOver()
        _ = cleared.ingest(sample(at: 105, temp: 50, cpu: 59))
        _ = cleared.ingest(sample(at: 160, temp: 50, cpu: 59))
        _ = cleared.ingest(sample(at: 165, temp: 50, cpu: 60))
        #expect(cleared.cpuEstablished)
        _ = cleared.ingest(sample(at: 170, temp: 50, cpu: 59))
        _ = cleared.ingest(sample(at: 229, temp: 50, cpu: 59))
        #expect(cleared.cpuEstablished)
        _ = cleared.ingest(sample(at: 230, temp: 50, cpu: 59))
        #expect(!cleared.cpuEstablished)
    }

    @Test("74°C then 80°C stays hot; 75°C releases and 75.1°C does not")
    func temperatureReleaseBoundaries() {
        var stay = hotTakenOver()
        _ = stay.ingest(sample(at: 40, temp: 74, cpu: 0))
        _ = stay.ingest(sample(at: 50, temp: 80, cpu: 0))
        _ = stay.ingest(sample(at: 650, temp: 80, cpu: 0))
        #expect(stay.hotEstablished)
        #expect(stay.level == 1)

        var releases = hotTakenOver()
        _ = releases.ingest(sample(at: 40, temp: 75, cpu: 0))
        let done = releases.ingest(sample(at: 100, temp: 75, cpu: 0))
        #expect(!releases.hotEstablished)
        #expect(done == .handBack(.conditionsCleared))

        var holds = hotTakenOver()
        _ = holds.ingest(sample(at: 40, temp: 75.1, cpu: 0))
        _ = holds.ingest(sample(at: 200, temp: 75.1, cpu: 0))
        #expect(holds.hotEstablished)
        #expect(holds.level == 1)
    }

    @Test("One signal releasing does not hand back while the other still holds")
    func bothMustRelease() {
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 85, cpu: 80))
        _ = planner.ingest(sample(at: 30, temp: 85, cpu: 80))
        #expect(planner.level == 1)
        _ = planner.ingest(sample(at: 60, temp: 85, cpu: 80))
        #expect(planner.cpuEstablished)
        _ = planner.ingest(sample(at: 70, temp: 85, cpu: 0))
        _ = planner.ingest(sample(at: 80, temp: 85, cpu: 0))
        #expect(planner.level == 1)
        _ = planner.ingest(sample(at: 130, temp: 85, cpu: 0))
        #expect(!planner.cpuEstablished)
        #expect(planner.hotEstablished)
        #expect(planner.level == 2)
        _ = planner.ingest(sample(at: 140, temp: 70, cpu: 0))
        let back = planner.ingest(sample(at: 200, temp: 70, cpu: 0))
        #expect(back == .handBack(.conditionsCleared))
        #expect(planner.level == 0)
    }

    @Test("A missing sample within 15s holds; a longer gap, NaN, range, age, rewind, and wake reset")
    func invalidSamples() {
        var gap = hotTakenOver()
        _ = gap.ingest(sample(at: 40, temp: nil, cpu: 0))
        #expect(gap.hotEstablished)
        _ = gap.ingest(sample(at: 46, temp: nil, cpu: 0))
        #expect(!gap.hotEstablished)

        var nan = FanTakeoverPlanner()
        _ = nan.ingest(sample(at: 0, temp: .nan, cpu: 0))
        _ = nan.ingest(sample(at: 30, temp: .nan, cpu: 0))
        #expect(!nan.hotEstablished)

        var range = FanTakeoverPlanner()
        _ = range.ingest(sample(at: 0, temp: 131, cpu: 0))
        _ = range.ingest(sample(at: 60, temp: 0.5, cpu: -1))
        #expect(!range.hotEstablished)
        #expect(!range.cpuEstablished)

        var old = FanTakeoverPlanner()
        _ = old.ingest(sample(at: 0, temp: 90, temperatureAge: 16))
        _ = old.ingest(sample(at: 30, temp: 90, temperatureAge: 16))
        #expect(!old.hotEstablished)

        var rewound = hotTakenOver()
        #expect(rewound.ingest(sample(at: 10, temp: 90, cpu: 0)) == .handBack(.conditionsCleared))
        #expect(!rewound.hotEstablished)
        #expect(rewound.level == 0)

        var woke = hotTakenOver()
        _ = woke.ingest(sample(at: 31, temp: 90, cpu: 0, woke: true))
        #expect(!woke.hotEstablished)
        #expect(woke.level == 0)
    }

    @Test("70°C and 95°C move the release line; 69°C and 96°C fall back to the standard set")
    func settingsBounds() {
        let low = FanTakeoverSettings(hotCelsius: 70, hotSeconds: 30, loadPercent: 80, loadSeconds: 60)
        let high = FanTakeoverSettings(hotCelsius: 95, hotSeconds: 30, loadPercent: 80, loadSeconds: 60)
        #expect(low.hotReleaseCelsius == 60)
        #expect(high.hotReleaseCelsius == 85)

        for invalid in [69.0, 96.0] {
            let settings = FanTakeoverSettings(
                hotCelsius: invalid, hotSeconds: 12, loadPercent: 90, loadSeconds: 20
            )
            #expect(settings.resolved == .standard)
            #expect(settings.hotReleaseCelsius == 75)
            #expect(settings.loadReleasePercent == 60)
        }

        var planner = FanTakeoverPlanner(settings: low)
        _ = planner.ingest(sample(at: 0, temp: 69.9, cpu: 0))
        _ = planner.ingest(sample(at: 30, temp: 69.9, cpu: 0))
        #expect(!planner.hotEstablished)
        _ = planner.ingest(sample(at: 31, temp: 70, cpu: 0))
        _ = planner.ingest(sample(at: 61, temp: 70, cpu: 0))
        #expect(planner.hotEstablished)

        var changed = FanTakeoverPlanner()
        _ = changed.ingest(sample(at: 0, temp: 85, cpu: 0))
        changed.updateSettings(FanTakeoverSettings(hotCelsius: 90, hotSeconds: 30, loadPercent: 80, loadSeconds: 60))
        _ = changed.ingest(sample(at: 30, temp: 85, cpu: 0))
        #expect(!changed.hotEstablished)
    }

    @Test("Stage 1 is 4400, stage 2 is 5400, and a faster 4800 is kept")
    func stageTargets() {
        #expect(FanTakeoverPlanner.stageTarget(min: 2_000, max: 6_000, fraction: 0.60, actual: 2_000) == 4_400)
        #expect(FanTakeoverPlanner.stageTarget(min: 2_000, max: 6_000, fraction: 0.85, actual: 2_000) == 5_400)
        #expect(FanTakeoverPlanner.stageTarget(min: 2_000, max: 6_000, fraction: 0.60, actual: 4_800) == 4_800)
        #expect(FanTakeoverPlanner.stageTarget(min: 2_000, max: 6_000, fraction: 1, actual: 5_900) == 5_400)

        let fast = FanTakeoverFan(minRPM: 2_000, maxRPM: 6_000, actualRPM: 4_800)
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 85, cpu: 0, fans: [fast]))
        let took = planner.ingest(sample(at: 30, temp: 85, cpu: 0, fans: [fast]))
        #expect(targets(took) == [4_800])
        let early = planner.ingest(sample(at: 89.9, temp: 85, cpu: 0, fans: [fast]))
        #expect(level(early) == 1)
        let stepped = planner.ingest(sample(at: 90, temp: 85, cpu: 0, fans: [fast]))
        #expect(level(stepped) == 2)
        #expect(targets(stepped) == [5_400])
    }

    @Test("Load-only stays at stage 1; nothing asks for more than 85%; a fan already above 85% blocks")
    func stageRulesAndHeadroom() {
        var loadOnly = FanTakeoverPlanner()
        _ = loadOnly.ingest(sample(at: 0, temp: 50, cpu: 80))
        _ = loadOnly.ingest(sample(at: 60, temp: 50, cpu: 80))
        let still = loadOnly.ingest(sample(at: 120, temp: 50, cpu: 80))
        #expect(level(still) == 1)
        #expect(targets(still) == [4_400])

        let tooFast = FanTakeoverFan(minRPM: 2_000, maxRPM: 6_000, actualRPM: 5_500)
        var blocked = FanTakeoverPlanner()
        _ = blocked.ingest(sample(at: 0, temp: 85, cpu: 0, fans: [tooFast]))
        let refused = blocked.ingest(sample(at: 30, temp: 85, cpu: 0, fans: [tooFast]))
        #expect(refused == .blocked(.systemAlreadyCooling))
        #expect(blocked.level == 0)

        let noHeadroom = FanTakeoverFan(minRPM: 2_000, maxRPM: 6_000, actualRPM: 5_200)
        var tight = FanTakeoverPlanner()
        _ = tight.ingest(sample(at: 0, temp: 85, cpu: 0, fans: [noHeadroom]))
        #expect(tight.ingest(sample(at: 30, temp: 85, cpu: 0, fans: [noHeadroom])) == .blocked(.systemAlreadyCooling))

        let alreadySixty = FanTakeoverFan(minRPM: 2_000, maxRPM: 6_000, actualRPM: 5_000)
        var loadBlocked = FanTakeoverPlanner()
        _ = loadBlocked.ingest(sample(at: 0, temp: 50, cpu: 80, fans: [alreadySixty]))
        #expect(
            loadBlocked.ingest(sample(at: 60, temp: 50, cpu: 80, fans: [alreadySixty]))
                == .blocked(.systemAlreadyCooling)
        )

        var hotStill = FanTakeoverPlanner()
        _ = hotStill.ingest(sample(at: 0, temp: 85, cpu: 0, fans: [alreadySixty]))
        let took = hotStill.ingest(sample(at: 30, temp: 85, cpu: 0, fans: [alreadySixty]))
        #expect(level(took) == 1)
        #expect(targets(took) == [5_000])
    }

    @Test("Serious thermal, stale temperature, and sleep hand back immediately")
    func immediateHandBack() {
        var thermal = hotTakenOver()
        #expect(thermal.ingest(sample(at: 40, temp: 90, thermal: .serious)) == .handBack(.thermalPressure))
        #expect(thermal.level == 0)
        #expect(thermal.ingest(sample(at: 41, temp: 90, thermal: .critical)) == .blocked(.thermalPressure))

        var lost = hotTakenOver()
        #expect(lost.ingest(sample(at: 46, temp: nil)) == .handBack(.temperatureLost))

        var asleep = hotTakenOver()
        #expect(asleep.ingest(sample(at: 40, temp: 90, sleeping: true)) == .handBack(.sleep))
        #expect(asleep.level == 0)
    }

    @Test("Capability: only fan count 0 and a missing key mean no fans")
    func capability() {
        #expect(
            FanMachineCapability.interpret(modelIdentifier: "Mac99,9", observation: .fanCount(2))
                == .supported(fanCount: 2)
        )
        #expect(FanMachineCapability.interpret(modelIdentifier: "Mac17,2", observation: .fanCount(0)) == .noFans)
        #expect(FanMachineCapability.interpret(modelIdentifier: nil, observation: .keyMissing) == .noFans)
        #expect(FanMachineCapability.interpret(modelIdentifier: "Mac17,2", observation: .readFailed) == .readFailed)
        #expect(FanMachineCapability.interpret(modelIdentifier: nil, observation: .fanCount(1)) == .readFailed)
        #expect(
            FanMachineCapability.interpret(modelIdentifier: "Mac99,9", observation: .unsupported(fanCount: 2))
                == .unsupported
        )
        #expect(FanTakeoverPlanner.isSystemControlled(mode: 0))
        #expect(FanTakeoverPlanner.isSystemControlled(mode: 3))
        #expect(!FanTakeoverPlanner.isSystemControlled(mode: 1))
        #expect(!FanTakeoverPlanner.isSystemControlled(mode: nil))
    }

    @Test("Key selection table covers temperature and mode, and a failed first read never reads the alias", arguments: [
        FanTakeoverKeyCatalog.temperatureKeys,
        FanTakeoverKeyCatalog.modeKeys,
    ])
    func keySelectionTable(candidates: [String]) {
        let first = candidates[0]
        let second = candidates[1]

        var reads: [String] = []
        let picked = selectFanKey(candidates: candidates) { name in
            reads.append(name)
            return name == first ? .value : .missing
        }
        #expect(picked == .selected(first))
        #expect(reads == [first])

        reads = []
        let alias = selectFanKey(candidates: candidates) { name in
            reads.append(name)
            return name == first ? .missing : .value
        }
        #expect(alias == .selected(second))
        #expect(reads == [first, second])

        reads = []
        let none = selectFanKey(candidates: candidates) { name in
            reads.append(name)
            return .missing
        }
        #expect(none == .missing)
        #expect(reads == [first, second])

        reads = []
        let aliasFailed = selectFanKey(candidates: candidates) { name in
            reads.append(name)
            return name == first ? .missing : .failed
        }
        #expect(aliasFailed == .readFailed)
        #expect(reads == [first, second])

        reads = []
        let firstFailed = selectFanKey(candidates: candidates) { name in
            reads.append(name)
            return .failed
        }
        #expect(firstFailed == .readFailed)
        #expect(reads == [first])
    }

    @Test("An out-of-range temperature still selects that key and does not switch later")
    func outOfRangeTemperatureKeepsKey() {
        var keys = FanTakeoverKeys()
        var reads: [String] = []
        let selected = keys.selectTemperature { name in
            reads.append(name)
            // 131°C is outside 1...130, but the key itself returned a value.
            return name == "TCMb" ? .value : .value
        }
        #expect(selected == .selected("TCMb"))
        #expect(keys.temperatureKey == "TCMb")
        #expect(reads == ["TCMb"])

        reads = []
        let again = keys.selectTemperature { name in
            reads.append(name)
            return .missing
        }
        #expect(again == .selected("TCMb"))
        #expect(keys.temperatureKey == "TCMb")
        #expect(reads.isEmpty)
    }

    @Test("After md is selected, a later failed or missing read does not switch to Md")
    func selectedModeDoesNotSwitch() {
        var keys = FanTakeoverKeys()
        #expect(keys.selectMode { $0 == "F0md" ? .value : .missing } == .selected("F0md"))
        #expect(keys.modeSuffix == "md")
        var reads: [String] = []
        #expect(keys.selectMode { name in
            reads.append(name)
            return .failed
        } == .selected("F0md"))
        #expect(reads.isEmpty)
        #expect(keys.selectMode { name in
            reads.append(name)
            return .missing
        } == .selected("F0md"))
        #expect(reads.isEmpty)
        #expect(keys.modeKey(fan: 1) == "F1md")
    }

    private func takenOver() -> FanTakeoverPlanner {
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 50, cpu: 80))
        _ = planner.ingest(sample(at: 60, temp: 50, cpu: 80))
        #expect(planner.level == 1)
        return planner
    }

    private func hotTakenOver() -> FanTakeoverPlanner {
        var planner = FanTakeoverPlanner()
        _ = planner.ingest(sample(at: 0, temp: 85, cpu: 0))
        _ = planner.ingest(sample(at: 30, temp: 85, cpu: 0))
        #expect(planner.level == 1)
        return planner
    }
}

@Suite("FanTakeover helper reports")
struct FanTakeoverHelperReportTests {
    private let fan = FanTakeoverFan(minRPM: 2_317, maxRPM: 6_550, actualRPM: 2_500)

    private func sample(at now: TimeInterval, temp: Double, cpu: Double = 0, gpu: Double = 0) -> FanTakeoverSample {
        FanTakeoverSample(
            now: now,
            hottestCelsius: temp,
            cpuPercent: cpu,
            gpuPercent: gpu,
            modelSupported: true,
            fansSystemControlled: true,
            fans: [fan]
        )
    }

    @Test("D.3 a rejected takeover returns to not controlling and does not time a step-up")
    func rejectedTakeover() {
        var planner = FanTakeoverPlanner()
        planner.useHelperReports()
        _ = planner.ingest(sample(at: 0, temp: 90))
        let request = planner.ingest(sample(at: 30, temp: 90))
        #expect(request == .request(level: 1, targets: [4_857]))
        #expect(planner.level == 0)

        planner.applyHelperStatus(level: 0, isHolder: false, stage1Elapsed: 0, phase: .released, recovery: .none)
        for time in stride(from: 35.0, through: 120.0, by: 5) {
            planner.applyHelperStatus(level: 0, isHolder: false, stage1Elapsed: 0, phase: .released, recovery: .none)
            let decision = planner.ingest(sample(at: time, temp: 90))
            #expect(planner.level == 0)
            if case .request(let level, _) = decision {
                #expect(level != 2)
            }
            if case .hold(let level, _) = decision {
                #expect(level != 2)
            }
        }
    }

    @Test("D.3 stage 2 waits for the helper's stage-1 elapsed time")
    func stageUsesHelperElapsed() {
        var planner = FanTakeoverPlanner()
        planner.useHelperReports()
        _ = planner.ingest(sample(at: 0, temp: 90))
        _ = planner.ingest(sample(at: 30, temp: 90))
        planner.applyHelperStatus(level: 1, isHolder: true, stage1Elapsed: 10, phase: .stage1, recovery: .none)
        let early = planner.ingest(sample(at: 100, temp: 90))
        if case .request(let level, _) = early { #expect(level == 1) }
        #expect(planner.level == 1)

        planner.applyHelperStatus(level: 1, isHolder: true, stage1Elapsed: 60, phase: .stage1, recovery: .none)
        let step = planner.ingest(sample(at: 105, temp: 90))
        #expect(step == .request(level: 2, targets: [5_915]))
        #expect(planner.level == 1)
        planner.applyHelperStatus(level: 2, isHolder: true, stage1Elapsed: 65, phase: .stage2, recovery: .none)
        #expect(planner.level == 2)
    }

    @Test("D.4 after the user hands back, takeover waits until heat and load have both cleared once")
    func userHandBack() {
        var planner = FanTakeoverPlanner()
        planner.useHelperReports()
        _ = planner.ingest(sample(at: 0, temp: 90, cpu: 90))
        _ = planner.ingest(sample(at: 60, temp: 90, cpu: 90))
        planner.applyHelperStatus(level: 1, isHolder: true, stage1Elapsed: 5, phase: .stage1, recovery: .none)
        planner.noteUserHandBack()
        planner.applyHelperStatus(level: 0, isHolder: false, stage1Elapsed: 0, phase: .released, recovery: .none)

        for time in stride(from: 65.0, through: 150.0, by: 5) {
            let decision = planner.ingest(sample(at: time, temp: 90, cpu: 90))
            if case .request = decision {
                Issue.record("requested takeover again at \(time) while conditions still held")
            }
        }
        #expect(planner.waitingForConditionsToClear)

        // Heat clears, load stays high: not both cleared.
        for time in stride(from: 155.0, through: 230.0, by: 5) {
            _ = planner.ingest(sample(at: time, temp: 60, cpu: 90))
        }
        #expect(planner.waitingForConditionsToClear)

        for time in stride(from: 235.0, through: 310.0, by: 5) {
            let decision = planner.ingest(sample(at: time, temp: 60, cpu: 10))
            if case .request = decision { Issue.record("requested while cool") }
        }
        #expect(!planner.waitingForConditionsToClear)

        _ = planner.ingest(sample(at: 315, temp: 90, cpu: 10))
        var requested = false
        for time in stride(from: 320.0, through: 350.0, by: 5) {
            if case .request(let level, _) = planner.ingest(sample(at: time, temp: 90, cpu: 10)), level == 1 {
                requested = true
            }
        }
        #expect(requested)
    }
}
