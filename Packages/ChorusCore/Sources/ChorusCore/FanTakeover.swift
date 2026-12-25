import Foundation

/// Fan auto-takeover judgment. Decides only; it never touches SMC or a helper.
public struct FanTakeoverPlanner: Sendable {
    public private(set) var settings: FanTakeoverSettings
    private var hot = SignalTimer(release: .atOrBelow)
    private var cpu = SignalTimer(release: .below)
    private var gpu = SignalTimer(release: .below)
    private var phase = Phase.idle
    private var lastNow: TimeInterval?
    private var lastFreshTemperatureAt: TimeInterval?
    /// When true, stage and elapsed time follow the helper's report.
    private var followsHelper = false
    private var awaitingHelper = false
    private var helperStage1Elapsed: TimeInterval = 0
    private var userHandbackLatch = false
    private var pendingStage2 = false
    private var currentRequestTargets: [Double] = []
    public private(set) var lastDecision: FanTakeoverDecision = .idle

    public init(settings: FanTakeoverSettings = .standard) {
        self.settings = settings
    }

    public var hotEstablished: Bool { hot.established }
    public var cpuEstablished: Bool { cpu.established }
    public var gpuEstablished: Bool { gpu.established }
    public var level: Int { phase.level }

    /// Unestablished timers restart. An established signal keeps going and is judged with the new line.
    public mutating func updateSettings(_ settings: FanTakeoverSettings) {
        let old = self.settings.resolved
        self.settings = settings
        let new = self.settings.resolved
        if old.hotCelsius != new.hotCelsius || old.hotSeconds != new.hotSeconds {
            if !hot.established { hot.accumulateSince = nil }
            hot.releaseSince = nil
        }
        if old.loadPercent != new.loadPercent || old.loadSeconds != new.loadSeconds {
            if !cpu.established { cpu.accumulateSince = nil }
            if !gpu.established { gpu.accumulateSince = nil }
            cpu.releaseSince = nil
            gpu.releaseSince = nil
        }
    }

    /// Use the helper's reported stage instead of assuming a request succeeded.
    public mutating func useHelperReports() {
        followsHelper = true
    }

    /// Apply the status returned by the fan helper before judging the next sample.
    /// A rejected or released helper returns the planner to not controlling, so it cannot time a step-up by itself.
    public mutating func applyHelperStatus(
        level: Int,
        isHolder: Bool,
        stage1Elapsed: TimeInterval,
        phase helperPhase: FanHelperPhase,
        recovery: FanHelperRecoveryState
    ) {
        followsHelper = true
        helperStage1Elapsed = stage1Elapsed
        if recovery == .unconfirmed || recovery == .restoring || helperPhase == .handingBack || helperPhase == .blocked || helperPhase == .sleeping {
            awaitingHelper = false
            pendingStage2 = false
            phase = .idle
            return
        }
        if isHolder, level == 2, helperPhase == .stage2 {
            awaitingHelper = false
            pendingStage2 = false
            let targets = currentTargets.isEmpty ? currentRequestTargets : currentTargets
            self.phase = .stage2(targets: targets)
            return
        }
        if isHolder, level == 1, helperPhase == .stage1 {
            awaitingHelper = false
            if case .stage2 = self.phase, pendingStage2 {
                // Step-up was requested but the helper stayed at stage 1.
                pendingStage2 = false
            }
            if self.phase.level == 0 || self.phase.level == 2 {
                let targets = currentTargets.isEmpty ? currentRequestTargets : currentTargets
                self.phase = .stage1(since: 0, targets: targets)
            }
            return
        }
        if helperPhase == .takingOver || helperPhase == .steppingUp {
            awaitingHelper = true
            return
        }
        // Released, rejected, or held by someone else.
        if self.phase != .idle || awaitingHelper {
            self.phase = .idle
        }
        awaitingHelper = false
        pendingStage2 = false
    }

    /// User pressed hand back. Do not take over again until heat and load have both cleared once.
    public mutating func noteUserHandBack() {
        userHandbackLatch = true
        phase = .idle
        awaitingHelper = false
        pendingStage2 = false
    }

    public var waitingForConditionsToClear: Bool { userHandbackLatch }

    private var currentTargets: [Double] {
        switch phase {
        case .idle: []
        case .stage1(_, let targets): targets
        case .stage2(let targets): targets
        }
    }

    public mutating func ingest(_ sample: FanTakeoverSample) -> FanTakeoverDecision {
        let decision = judge(sample)
        lastDecision = decision
        return decision
    }

    private mutating func judge(_ sample: FanTakeoverSample) -> FanTakeoverDecision {
        let resolved = settings.resolved
        let rewound = lastNow.map { sample.now < $0 } ?? false
        if rewound || sample.woke {
            hot.reset()
            cpu.reset()
            gpu.reset()
            lastFreshTemperatureAt = nil
        }

        if sample.sleeping {
            let wasControlling = phase != .idle
            phase = .idle
            hot.reset()
            cpu.reset()
            gpu.reset()
            lastNow = sample.now
            return wasControlling ? .handBack(.sleep) : .idle
        }

        let freshTemp = Self.fresh(
            sample.hottestCelsius,
            age: sample.temperatureAge,
            inRange: Self.temperatureInRange
        )
        if freshTemp != nil {
            lastFreshTemperatureAt = sample.now
        }
        let temperatureStale = lastFreshTemperatureAt.map { sample.now - $0 > Self.staleSeconds } ?? true

        hot.ingest(
            now: sample.now,
            value: freshTemp,
            trigger: resolved.hotCelsius,
            release: resolved.hotReleaseCelsius,
            sustain: resolved.hotSeconds
        )
        cpu.ingest(
            now: sample.now,
            value: Self.fresh(sample.cpuPercent, age: sample.cpuAge, inRange: Self.loadInRange),
            trigger: resolved.loadPercent,
            release: resolved.loadReleasePercent,
            sustain: resolved.loadSeconds
        )
        gpu.ingest(
            now: sample.now,
            value: Self.fresh(sample.gpuPercent, age: sample.gpuAge, inRange: Self.loadInRange),
            trigger: resolved.loadPercent,
            release: resolved.loadReleasePercent,
            sustain: resolved.loadSeconds
        )
        lastNow = sample.now

        let loadEstablished = cpu.established || gpu.established
        let triggered = hot.established || loadEstablished
        let thermalOK = sample.thermal == .nominal || sample.thermal == .fair

        if userHandbackLatch {
            if !hot.established && !cpu.established && !gpu.established && !sample.sleeping {
                userHandbackLatch = false
            } else if phase == .idle {
                return triggered ? .blocked(.userHandBack) : timingDecision(resolved)
            }
        }

        if followsHelper && awaitingHelper && phase == .idle {
            if !triggered {
                return timingDecision(resolved)
            }
            return .preparing
        }

        if phase != .idle {
            if !thermalOK {
                phase = .idle
                return .handBack(.thermalPressure)
            }
            if temperatureStale {
                phase = .idle
                return .handBack(.temperatureLost)
            }
            if !triggered {
                phase = .idle
                return .handBack(.conditionsCleared)
            }
            return stepOrHold(sample, resolved: resolved, freshTemp: freshTemp)
        }

        guard triggered else { return timingDecision(resolved) }

        if let block = blockReason(
            sample,
            resolved: resolved,
            freshTemp: freshTemp,
            temperatureStale: temperatureStale,
            thermalOK: thermalOK,
            loadOnly: !hot.established
        ) {
            return .blocked(block)
        }
        guard let targets = Self.targets(sample.fans, fraction: Self.stage1Fraction, keepFaster: true) else {
            return .blocked(.limitsUnreadable)
        }
        if followsHelper {
            // The stage starts only when the helper reports stage 1 after its read-back.
            awaitingHelper = true
            currentRequestTargets = targets
            return .request(level: 1, targets: targets)
        }
        phase = .stage1(since: sample.now, targets: targets)
        return .request(level: 1, targets: targets)
    }

    /// RPM target. Never above 85% of the reported range. A faster current speed is kept only up to that cap.
    public static func stageTarget(
        min minimum: Double, max maximum: Double, fraction: Double, actual: Double?
    ) -> Double? {
        guard minimum.isFinite, maximum.isFinite, maximum > minimum, fraction.isFinite, fraction > 0 else { return nil }
        let cap = rpm(min: minimum, max: maximum, fraction: stage2Fraction)
        let base = rpm(min: minimum, max: maximum, fraction: Swift.min(fraction, stage2Fraction))
        let limited = Swift.min(maximum, Swift.max(minimum, base))
        let hardCap = Swift.min(maximum, Swift.max(minimum, cap))
        guard let actual, actual.isFinite, actual > limited else { return limited }
        return Swift.min(actual.rounded(), hardCap)
    }

    /// System control reads back 0 or 3. Anything else, including a missing mode, is not system control.
    public static func isSystemControlled(mode: Double?) -> Bool {
        guard let mode, mode.isFinite else { return false }
        let code = Int(mode.rounded())
        return code == 0 || code == 3
    }

    // MARK: - Private

    static let staleSeconds: TimeInterval = 15
    static let releaseConfirmSeconds: TimeInterval = 60
    static let stageStepSeconds: TimeInterval = 60
    static let stage1Fraction = 0.60
    static let stage2Fraction = 0.85
    static let headroomRPM = 300.0

    private enum Phase: Sendable, Equatable {
        case idle
        case stage1(since: TimeInterval, targets: [Double])
        case stage2(targets: [Double])

        var level: Int {
            switch self {
            case .idle: 0
            case .stage1: 1
            case .stage2: 2
            }
        }
    }

    private mutating func stepOrHold(
        _ sample: FanTakeoverSample, resolved: FanTakeoverSettings, freshTemp: Double?
    ) -> FanTakeoverDecision {
        switch phase {
        case .idle:
            return .idle
        case .stage1(let since, let targets):
            let stillHot = freshTemp.map { $0 >= resolved.hotCelsius } ?? false
            let elapsed = followsHelper ? helperStage1Elapsed : sample.now - since
            guard elapsed >= Self.stageStepSeconds, stillHot else {
                return .hold(level: 1, targets: targets)
            }
            let next = Self.targets(sample.fans, fraction: Self.stage2Fraction, keepFaster: false) ?? targets
            if followsHelper {
                pendingStage2 = true
                return .request(level: 2, targets: next)
            }
            phase = .stage2(targets: next)
            return .request(level: 2, targets: next)
        case .stage2(let targets):
            return .hold(level: 2, targets: targets)
        }
    }

    private func timingDecision(_ resolved: FanTakeoverSettings) -> FanTakeoverDecision {
        let rows: [(FanTakeoverSignal, TimeInterval?, TimeInterval)] = [
            (.hot, hot.accumulateSince, resolved.hotSeconds),
            (.cpu, cpu.accumulateSince, resolved.loadSeconds),
            (.gpu, gpu.accumulateSince, resolved.loadSeconds),
        ]
        guard let best = rows.compactMap({ signal, since, required -> (FanTakeoverSignal, TimeInterval, TimeInterval)? in
            guard let since, let now = lastNow else { return nil }
            return (signal, now - since, required)
        }).max(by: { $0.1 / $0.2 < $1.1 / $1.2 }) else {
            return .idle
        }
        return .timing(best.0, elapsed: best.1, required: best.2)
    }

    private func blockReason(
        _ sample: FanTakeoverSample,
        resolved: FanTakeoverSettings,
        freshTemp: Double?,
        temperatureStale: Bool,
        thermalOK: Bool,
        loadOnly: Bool
    ) -> FanTakeoverBlock? {
        if freshTemp == nil || temperatureStale { return .temperatureUnreadable }
        if !thermalOK { return .thermalPressure }
        if !sample.modelSupported { return .unsupportedModel }
        if sample.unconfirmedRecovery { return .unconfirmedRecovery }
        if !sample.fansSystemControlled { return .fansNotSystemControlled }
        if sample.fans.isEmpty || !sample.fans.allSatisfy(Self.limitsReadable) { return .limitsUnreadable }
        if Self.alreadyFastEnough(sample.fans, loadOnly: loadOnly) { return .systemAlreadyCooling }
        return nil
    }

    private static func targets(_ fans: [FanTakeoverFan], fraction: Double, keepFaster: Bool) -> [Double]? {
        var targets: [Double] = []
        for fan in fans {
            guard let min = fan.minRPM, let max = fan.maxRPM,
                  let target = stageTarget(
                    min: min, max: max, fraction: fraction, actual: keepFaster ? fan.actualRPM : nil
                  )
            else { return nil }
            targets.append(target)
        }
        return targets.isEmpty ? nil : targets
    }

    private static func limitsReadable(_ fan: FanTakeoverFan) -> Bool {
        guard let min = fan.minRPM, let max = fan.maxRPM, let actual = fan.actualRPM else { return false }
        return min.isFinite && max.isFinite && actual.isFinite && max > min
    }

    private static func alreadyFastEnough(_ fans: [FanTakeoverFan], loadOnly: Bool) -> Bool {
        var headroom = false
        var belowStage1 = false
        for fan in fans {
            guard let min = fan.minRPM, let max = fan.maxRPM, let actual = fan.actualRPM, max > min else {
                return true
            }
            let cap = min + (max - min) * stage2Fraction
            if actual > cap { return true }
            if actual <= cap - headroomRPM { headroom = true }
            if actual < min + (max - min) * stage1Fraction { belowStage1 = true }
        }
        if !headroom { return true }
        if loadOnly && !belowStage1 { return true }
        return false
    }

    private static func fresh(
        _ value: Double?, age: TimeInterval?, inRange: (Double) -> Bool
    ) -> Double? {
        guard let value, value.isFinite, inRange(value) else { return nil }
        if let age, age > staleSeconds { return nil }
        return value
    }

    private static func temperatureInRange(_ celsius: Double) -> Bool {
        celsius >= 1 && celsius <= 130
    }

    private static func loadInRange(_ percent: Double) -> Bool {
        percent >= 0 && percent <= 100
    }

    private static func rpm(min: Double, max: Double, fraction: Double) -> Double {
        (min + (max - min) * fraction).rounded()
    }
}

public struct FanTakeoverSettings: Sendable, Equatable {
    public var hotCelsius: Double
    public var hotSeconds: Double
    public var loadPercent: Double
    public var loadSeconds: Double

    public static let standard = FanTakeoverSettings(
        hotCelsius: 85, hotSeconds: 30, loadPercent: 80, loadSeconds: 60
    )

    public init(hotCelsius: Double, hotSeconds: Double, loadPercent: Double, loadSeconds: Double) {
        self.hotCelsius = hotCelsius
        self.hotSeconds = hotSeconds
        self.loadPercent = loadPercent
        self.loadSeconds = loadSeconds
    }

    /// 69°C and 96°C are invalid and fall back to the whole standard set. Other fields clamp into range.
    public var resolved: FanTakeoverSettings {
        guard hotCelsius.isFinite, (70...95).contains(hotCelsius) else { return .standard }
        return FanTakeoverSettings(
            hotCelsius: hotCelsius,
            hotSeconds: clamped(hotSeconds, 10...120, fallback: 30),
            loadPercent: clamped(loadPercent, 50...95, fallback: 80),
            loadSeconds: clamped(loadSeconds, 10...120, fallback: 60)
        )
    }

    public var hotReleaseCelsius: Double { resolved.hotCelsius - 10 }
    public var loadReleasePercent: Double { resolved.loadPercent - 20 }

    private func clamped(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

public struct FanTakeoverSample: Sendable, Equatable {
    public var now: TimeInterval
    public var hottestCelsius: Double?
    public var temperatureAge: TimeInterval?
    public var cpuPercent: Double?
    public var cpuAge: TimeInterval?
    public var gpuPercent: Double?
    public var gpuAge: TimeInterval?
    public var thermal: FanThermalLevel
    public var modelSupported: Bool
    public var fansSystemControlled: Bool
    public var unconfirmedRecovery: Bool
    public var fans: [FanTakeoverFan]
    public var woke: Bool
    public var sleeping: Bool

    public init(
        now: TimeInterval,
        hottestCelsius: Double? = nil,
        temperatureAge: TimeInterval? = nil,
        cpuPercent: Double? = nil,
        cpuAge: TimeInterval? = nil,
        gpuPercent: Double? = nil,
        gpuAge: TimeInterval? = nil,
        thermal: FanThermalLevel = .nominal,
        modelSupported: Bool = false,
        fansSystemControlled: Bool = false,
        unconfirmedRecovery: Bool = false,
        fans: [FanTakeoverFan] = [],
        woke: Bool = false,
        sleeping: Bool = false
    ) {
        self.now = now
        self.hottestCelsius = hottestCelsius
        self.temperatureAge = temperatureAge
        self.cpuPercent = cpuPercent
        self.cpuAge = cpuAge
        self.gpuPercent = gpuPercent
        self.gpuAge = gpuAge
        self.thermal = thermal
        self.modelSupported = modelSupported
        self.fansSystemControlled = fansSystemControlled
        self.unconfirmedRecovery = unconfirmedRecovery
        self.fans = fans
        self.woke = woke
        self.sleeping = sleeping
    }
}

public struct FanTakeoverFan: Sendable, Equatable {
    public var minRPM: Double?
    public var maxRPM: Double?
    public var actualRPM: Double?

    public init(minRPM: Double?, maxRPM: Double?, actualRPM: Double?) {
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.actualRPM = actualRPM
    }
}

public enum FanThermalLevel: Sendable, Equatable {
    case nominal, fair, serious, critical, unknown
}

public enum FanTakeoverSignal: String, Sendable, Equatable {
    case hot, cpu, gpu
}

public enum FanTakeoverBlock: Sendable, Equatable {
    case systemAlreadyCooling
    case temperatureUnreadable
    case thermalPressure
    case unsupportedModel
    case fansNotSystemControlled
    case unconfirmedRecovery
    case limitsUnreadable
    /// The user handed control back, and heat and load have not both cleared yet.
    case userHandBack
}

public enum FanTakeoverHandBack: Sendable, Equatable {
    case conditionsCleared
    case thermalPressure
    case temperatureLost
    case sleep
}

public enum FanTakeoverDecision: Sendable, Equatable {
    case idle
    case timing(FanTakeoverSignal, elapsed: TimeInterval, required: TimeInterval)
    case blocked(FanTakeoverBlock)
    /// A takeover was requested and the helper has not confirmed it.
    case preparing
    case request(level: Int, targets: [Double])
    case hold(level: Int, targets: [Double])
    case handBack(FanTakeoverHandBack)
}

/// Outcome of reading one SMC key while selecting a temperature or mode key.
public enum FanKeyReadStatus: Sendable, Equatable {
    case value
    case missing
    case failed
}

public enum FanKeySelection: Sendable, Equatable {
    case selected(String)
    case missing
    case readFailed
}

/// Candidate keys. Temperature tries `TCMb` then `TC0P`. Mode tries `F0md` then `F0Md`.
public enum FanTakeoverKeyCatalog {
    public static let temperatureKeys = ["TCMb", "TC0P"]
    public static let modeKeys = ["F0md", "F0Md"]

    public static func modeSuffix(for key: String) -> String? {
        switch key {
        case "F0md": "md"
        case "F0Md": "Md"
        default: nil
        }
    }

    public static func modeKey(fan index: Int, suffix: String) -> String {
        "F\(index)\(suffix)"
    }
}

/// Shared key selection. A value selects that key. A missing key continues. A failed read stops and does not try the alias.
public func selectFanKey(
    candidates: [String],
    read: (String) -> FanKeyReadStatus
) -> FanKeySelection {
    for candidate in candidates {
        switch read(candidate) {
        case .value:
            return .selected(candidate)
        case .missing:
            continue
        case .failed:
            return .readFailed
        }
    }
    return .missing
}

/// Remembers the selected temperature key and mode suffix for one process.
/// A selected key is never replaced. An unselected key is tried again on the next need.
public struct FanTakeoverKeys: Sendable, Equatable {
    public private(set) var temperatureKey: String?
    public private(set) var modeSuffix: String?

    public init() {}

    public mutating func reset() {
        temperatureKey = nil
        modeSuffix = nil
    }

    @discardableResult
    public mutating func selectTemperature(read: (String) -> FanKeyReadStatus) -> FanKeySelection {
        if let temperatureKey { return .selected(temperatureKey) }
        let result = selectFanKey(candidates: FanTakeoverKeyCatalog.temperatureKeys, read: read)
        if case .selected(let key) = result {
            temperatureKey = key
        }
        return result
    }

    @discardableResult
    public mutating func selectMode(read: (String) -> FanKeyReadStatus) -> FanKeySelection {
        if let modeSuffix {
            let key = modeSuffix == "Md" ? "F0Md" : "F0md"
            return .selected(key)
        }
        let result = selectFanKey(candidates: FanTakeoverKeyCatalog.modeKeys, read: read)
        if case .selected(let key) = result {
            modeSuffix = FanTakeoverKeyCatalog.modeSuffix(for: key)
        }
        return result
    }

    public func modeKey(fan index: Int) -> String? {
        guard let modeSuffix else { return nil }
        return FanTakeoverKeyCatalog.modeKey(fan: index, suffix: modeSuffix)
    }
}

/// SMC result 132 is the only result that means the key does not exist.
public enum FanTakeoverSupport {
    public static let missingKeyResult: UInt8 = 132
}

public enum FanCapabilityObservation: Sendable, Equatable {
    case fanCount(Int)
    /// Fans exist, but a required key is missing or `Ftst` is present. The count is kept for a read-only scan.
    case unsupported(fanCount: Int)
    case keyMissing
    case readFailed
}

public enum FanMachineCapability: Sendable, Equatable {
    case supported(fanCount: Int)
    case noFans
    case unsupported
    case readFailed

    /// Fan count 0 and a missing key are the only "no fans" answers. A failed read is never "no fans".
    /// The model identifier only has to be readable. It does not decide support.
    public static func interpret(
        modelIdentifier: String?,
        observation: FanCapabilityObservation
    ) -> FanMachineCapability {
        switch observation {
        case .readFailed:
            return .readFailed
        case .keyMissing:
            return .noFans
        case .unsupported:
            return .unsupported
        case .fanCount(let count) where count == 0:
            return .noFans
        case .fanCount(let count) where count > 0:
            guard modelIdentifier != nil else { return .readFailed }
            return .supported(fanCount: count)
        case .fanCount:
            return .readFailed
        }
    }
}

private struct SignalTimer: Sendable {
    enum Release: Sendable {
        case atOrBelow
        case below
    }

    var established = false
    var accumulateSince: TimeInterval?
    var releaseSince: TimeInterval?
    var lastValidAt: TimeInterval?
    let release: Release

    mutating func reset() {
        established = false
        accumulateSince = nil
        releaseSince = nil
        lastValidAt = nil
    }

    mutating func ingest(
        now: TimeInterval, value: Double?, trigger: Double, release releaseLine: Double, sustain: TimeInterval
    ) {
        guard let value else {
            if established, let lastValidAt, now - lastValidAt <= FanTakeoverPlanner.staleSeconds {
                return
            }
            reset()
            return
        }
        lastValidAt = now
        if !established {
            if value >= trigger {
                let since = accumulateSince ?? now
                accumulateSince = since
                if now - since >= sustain {
                    established = true
                    accumulateSince = nil
                    releaseSince = nil
                }
            } else {
                accumulateSince = nil
            }
            return
        }
        if inReleaseZone(value, line: releaseLine) {
            let since = releaseSince ?? now
            releaseSince = since
            if now - since >= FanTakeoverPlanner.releaseConfirmSeconds {
                reset()
            }
        } else {
            releaseSince = nil
        }
    }

    private func inReleaseZone(_ value: Double, line: Double) -> Bool {
        switch release {
        case .atOrBelow: value <= line
        case .below: value < line
        }
    }
}
