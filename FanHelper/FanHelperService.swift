import ChorusCore
import Foundation

protocol FanHelperClock: AnyObject {
    var now: Double { get }
}

protocol FanThermalReading: AnyObject {
    func thermalLevel() -> FanThermalLevel
}

struct FanHelperEnvironment {
    var model: String?
    var bootSession: String?
}

/// Fan helper state machine. Hardware, record, clock, and thermal pressure are injected.
final class FanHelperService: @unchecked Sendable {
    private let hardware: any FanHardware
    private let store: any FanRecoveryStoring
    private let clock: any FanHelperClock
    private let thermal: any FanThermalReading
    private let environment: FanHelperEnvironment
    private let makeTicket: () -> String
    #if DEBUG
    /// Reverse-control switch used only by the offline comparison test. Production keeps it false.
    var legacyDeleteAfterTwoReads = false
    #endif

    private(set) var phase: FanHelperPhase = .released
    private(set) var recovery: FanHelperRecoveryState = .none
    private(set) var ticket: String
    private var holder: UInt64?
    private var connections: Set<UInt64> = []
    private var leaseDeadline: Double?
    private var stage1Since: Double?
    private var lastError: FanHelperError?
    private var reason: String?
    private var lastTemperatureAt: Double?
    private var lastTemperature: Double?
    private var lastTemperatureReadAt: Double = -.infinity
    private var targets: [Int] = []
    private var hotCelsius = 85

    private var takeover: TakeoverProgress?
    private var release: ReleaseProgress?
    private var retryIndex = 0
    private var nextRetryAt: Double?
    private var blockedNextReadAt: Double?
    private var blockedGoodReads = 0
    private var sleeping = false
    private var terminatingAt: Double?
    private var idleSince: Double?
    private var anomalySince: [Int: Double] = [:]
    private var controlledSince: Double?
    private var cancelRequested = false
    var exitRequested: ((Int32) -> Void)?
    private var exited = false

    private var fanStates: [Int: FanReleaseKind] = [:]

    enum FanReleaseKind: Equatable {
        case untouched
        case rejected
        case confirmed
        case unconfirmed
    }

    private struct TakeoverProgress {
        enum Step: Equatable {
            case writeMode(Int)
            case waitMode(Int, deadline: Double)
            case writeTarget(Int)
            case verify(started: Double, stableSince: Double?)
            case stepUpWrite(Int)
            case stepUpVerify(started: Double, stableSince: Double?)
        }
        var step: Step
        var started: Double
        var steppingUp: Bool
        var connection: UInt64
    }

    private struct ReleaseProgress {
        struct Fan {
            var kind: FanReleaseKind
            var wroteZero = false
            var writeAccepted = false
            var writeAt: Double?
            var systemSince: Double?
            var observeSince: Double?
            var firstConfirmAt: Double?
            var done = false
            var failed = false
            var lastReadAt: Double = -.infinity
        }
        var fans: [Int: Fan]
        var started: Double
        var observation: Bool
        var nextCheck: Double
    }

    init(
        hardware: any FanHardware,
        store: any FanRecoveryStoring,
        clock: any FanHelperClock,
        thermal: any FanThermalReading,
        environment: FanHelperEnvironment,
        makeTicket: @escaping () -> String = { UUID().uuidString }
    ) {
        self.hardware = hardware
        self.store = store
        self.clock = clock
        self.thermal = thermal
        self.environment = environment
        self.makeTicket = makeTicket
        ticket = makeTicket()
    }

    // MARK: - Lifecycle

    func start() {
        renewTicket()
        switch store.load() {
        case .absent:
            phase = .released
            recovery = .none
        case .record(let record, _):
            let trusted = record.version == FanRecoveryRecord.currentVersion
                && record.model == environment.model
                && record.fanCount == hardware.fanCount()
                && record.bootSession?.isEmpty == false
                && environment.bootSession?.isEmpty == false
                && record.bootSession == environment.bootSession
            if trusted {
                beginSameBootRecovery(fanCount: record.fanCount)
            } else {
                enterUnconfirmed()
            }
        case .unreadable:
            enterUnconfirmed()
        }
    }

    func connectionOpened(_ id: UInt64) {
        connections.insert(id)
        idleSince = nil
    }

    func connectionClosed(_ id: UInt64) {
        connections.remove(id)
        if holder == id {
            if recovery == .unconfirmed {
                holder = nil
                renewTicket()
            } else {
                beginRelease(reason: .disconnected)
            }
        }
        if connections.isEmpty { idleSince = clock.now }
    }

    func willSleep() {
        renewTicket()
        sleeping = true
        if recovery == .unconfirmed {
            phase = .blocked
            return
        }
        if hasSomethingToRelease {
            beginRelease(reason: .sleeping)
        }
        phase = .sleeping
    }

    func didWake() {
        renewTicket()
        sleeping = false
        if recovery == .unconfirmed {
            phase = .blocked
        } else if release != nil {
            phase = .handingBack
        } else {
            phase = .released
        }
    }

    func terminate() {
        terminatingAt = clock.now
        if recovery == .unconfirmed {
            requestExit(hasRecord ? 1 : 0)
            return
        }
        if hasSomethingToRelease || release != nil {
            if release == nil { beginRelease(reason: .cancelled) }
        } else {
            requestExit(0)
        }
    }

    // MARK: - Commands

    func status(connection: UInt64) -> FanHelperStatus {
        makeStatus(connection: connection, error: nil)
    }

    func setCooling(level: Int, ticket requestedTicket: String, hotCelsius requestedHot: Int, connection: UInt64) -> (FanHelperStatus, String?) {
        checkLeaseExpiry()
        guard (0...2).contains(level) else {
            return reply(connection, .invalidLevel)
        }
        if level == 0 {
            return handleZero(connection: connection)
        }
        if !(70...95).contains(requestedHot) {
            return reply(connection, .invalidHotCelsius)
        }
        if recovery == .unconfirmed || phase == .blocked {
            return reply(connection, .unconfirmed)
        }
        if sleeping || phase == .sleeping {
            return reply(connection, .sleeping)
        }
        if release != nil || phase == .handingBack {
            return reply(connection, .releasing)
        }
        if requestedTicket != ticket {
            return reply(connection, .invalidTicket)
        }
        if let holder, holder != connection {
            return reply(connection, .notHolder)
        }
        if takeover != nil || phase == .takingOver || phase == .steppingUp {
            return reply(connection, .busy)
        }
        hotCelsius = requestedHot

        switch phase {
        case .released:
            if level == 2 { return reply(connection, .needsStage1) }
            if let holder, holder != connection { return reply(connection, .notHolder) }
            if let block = takeoverBlock() {
                return reply(connection, block)
            }
            startTakeover(connection: connection)
            if takeover == nil, let lastError, lastError == .recordWriteFailed || lastError == .limitsUnreadable {
                return reply(connection, lastError)
            }
            return (makeStatus(connection: connection, error: nil), nil)
        case .stage1:
            renewLease()
            if level == 2 {
                if let failure = stepUpBlock() {
                    return reply(connection, failure)
                }
                startStepUp(connection: connection)
            }
            return (makeStatus(connection: connection, error: nil), nil)
        case .stage2:
            renewLease()
            return (makeStatus(connection: connection, error: nil), nil)
        default:
            return reply(connection, .rejected)
        }
    }

    private func handleZero(connection: UInt64) -> (FanHelperStatus, String?) {
        if recovery == .unconfirmed {
            checkUnconfirmedRecord()
            return (makeStatus(connection: connection, error: nil), nil)
        }
        if let holder, holder != connection, phase == .stage1 || phase == .stage2 || takeover != nil {
            return reply(connection, .notHolder)
        }
        if release != nil {
            return (makeStatus(connection: connection, error: nil), nil)
        }
        if hasSomethingToRelease || phase == .stage1 || phase == .stage2 || takeover != nil {
            beginRelease(reason: nil)
        }
        return (makeStatus(connection: connection, error: nil), nil)
    }

    // MARK: - Time

    func tick() {
        let now = clock.now
        checkLeaseExpiry()
        if recovery == .unconfirmed {
            if let next = blockedNextReadAt, now >= next {
                checkUnconfirmedRecord()
            }
            checkTermination(now)
            checkIdleExit(now)
            return
        }
        if takeover != nil {
            advanceTakeover(now)
        }
        if phase == .stage1 || phase == .stage2 {
            monitorControl(now)
        }
        if release != nil {
            if let retry = nextRetryAt {
                if now >= retry {
                    nextRetryAt = nil
                    restartReleaseAttempt()
                }
            } else {
                advanceRelease(now)
            }
        }
        checkTermination(now)
        checkIdleExit(now)
    }

    // MARK: - Takeover

    private func takeoverBlock() -> FanHelperError? {
        // The model identifier does not decide support. It still has to be readable for the recovery record.
        guard environment.model != nil else { return .unsupportedModel }
        guard let count = hardware.fanCount(), count > 0 else { return .limitsUnreadable }
        guard let ftst = hardware.ftstPresent() else { return .limitsUnreadable }
        if ftst { return .ftstPresent }
        switch hardware.ensureTemperatureKey() {
        case .selected:
            break
        case .missing:
            return .unsupportedModel
        case .readFailed:
            return .temperatureUnreadable
        }
        switch hardware.ensureModeKey() {
        case .selected:
            break
        case .missing:
            return .unsupportedModel
        case .readFailed:
            return .fansNotSystemControlled
        }
        let level = thermal.thermalLevel()
        guard level == .nominal || level == .fair else { return .thermalPressure }
        guard let temperature = hardware.readTemperature() else { return .temperatureUnreadable }
        lastTemperature = temperature
        lastTemperatureAt = clock.now
        guard store.load() == .absent else { return .unconfirmed }
        var fans: [FanTakeoverFan] = []
        for index in 0..<count {
            let mode = hardware.readMode(index)
            guard mode.status == .value, FanTakeoverPlanner.isSystemControlled(mode: mode.value) else {
                if mode.status == .value, let value = mode.value, Int(value.rounded()) == 1 {
                    return .otherProgram
                }
                return .fansNotSystemControlled
            }
            guard let min = hardware.readMinimum(index).value,
                  let max = hardware.readMaximum(index).value,
                  let actual = hardware.readActual(index).value,
                  min.isFinite, max.isFinite, actual.isFinite, max > min
            else { return .limitsUnreadable }
            fans.append(FanTakeoverFan(minRPM: min, maxRPM: max, actualRPM: actual))
        }
        let capFansFast = fans.contains { fan in
            guard let min = fan.minRPM, let max = fan.maxRPM, let actual = fan.actualRPM else { return true }
            return actual > min + (max - min) * 0.85
        }
        if capFansFast { return .limitsUnreadable }
        return nil
    }

    private func startTakeover(connection: UInt64) {
        guard let count = hardware.fanCount(), count > 0, let model = environment.model else {
            lastError = .limitsUnreadable
            return
        }
        let record = FanRecoveryRecord(
            version: FanRecoveryRecord.currentVersion,
            bootSession: environment.bootSession,
            model: model,
            fanCount: count
        )
        guard store.save(record) else {
            if store.load() != .absent, !store.delete() {
                enterUnconfirmed()
            }
            lastError = .recordWriteFailed
            return
        }
        var computed: [Int] = []
        for index in 0..<count {
            guard let min = hardware.readMinimum(index).value,
                  let max = hardware.readMaximum(index).value,
                  let target = FanTakeoverPlanner.stageTarget(
                    min: min, max: max, fraction: 0.60, actual: hardware.readActual(index).value
                  )
            else {
                beginRelease(reason: .limitsUnreadable)
                return
            }
            computed.append(Int(target.rounded()))
            fanStates[index] = .untouched
        }
        targets = computed
        holder = connection
        cancelRequested = false
        phase = .takingOver
        takeover = TakeoverProgress(step: .writeMode(0), started: clock.now, steppingUp: false, connection: connection)
        advanceTakeover(clock.now)
    }

    private func startStepUp(connection: UInt64) {
        guard let count = hardware.fanCount() else { return }
        var computed: [Int] = []
        for index in 0..<count {
            guard let min = hardware.readMinimum(index).value,
                  let max = hardware.readMaximum(index).value,
                  let target = FanTakeoverPlanner.stageTarget(min: min, max: max, fraction: 0.85, actual: nil)
            else {
                beginRelease(reason: .limitsUnreadable)
                return
            }
            computed.append(Int(target.rounded()))
        }
        targets = computed
        phase = .steppingUp
        takeover = TakeoverProgress(step: .stepUpWrite(0), started: clock.now, steppingUp: true, connection: connection)
        advanceTakeover(clock.now)
    }

    private func stepUpBlock() -> FanHelperError? {
        guard let since = stage1Since, clock.now - since >= FanHelperConstants.stageSeconds else { return .tooEarly }
        guard let temperature = hardware.readTemperature(), temperature >= Double(hotCelsius) else { return .notHot }
        let level = thermal.thermalLevel()
        guard level == .nominal || level == .fair else { return .thermalPressure }
        return nil
    }

    private func advanceTakeover(_ now: Double) {
        guard var progress = takeover else { return }
        if cancelRequested {
            takeover = nil
            beginRelease(reason: .cancelled)
            return
        }
        if now - progress.started > 10 {
            takeover = nil
            beginRelease(reason: .takeoverTimeout)
            return
        }
        let count = hardware.fanCount() ?? 0
        switch progress.step {
        case .writeMode(let index):
            if index >= count {
                progress.step = .verify(started: now, stableSince: nil)
                takeover = progress
                return
            }
            let outcome = hardware.writeMode(index, 1)
            switch outcome {
            case .accepted:
                fanStates[index] = .unconfirmed
                progress.step = .waitMode(index, deadline: now + 1)
            case .rejected:
                fanStates[index] = .rejected
                takeover = nil
                lastError = .modeRejected
                beginRelease(reason: .modeRejected)
                return
            case .ioFailure:
                fanStates[index] = .unconfirmed
                takeover = nil
                beginRelease(reason: .modeNotConfirmed)
                return
            case .incompatible, .disallowedKey:
                fanStates[index] = .untouched
                takeover = nil
                beginRelease(reason: .modeRejected)
                return
            }
        case .waitMode(let index, let deadline):
            let mode = hardware.readMode(index)
            if mode.status == .value, let value = mode.value, Int(value.rounded()) == 1 {
                fanStates[index] = .confirmed
                progress.step = .writeTarget(index)
            } else if now >= deadline {
                takeover = nil
                beginRelease(reason: .modeNotConfirmed)
                return
            }
        case .writeTarget(let index):
            if cancelRequested { break }
            let outcome = hardware.writeTarget(index, targets[index])
            guard outcome == .accepted else {
                takeover = nil
                beginRelease(reason: .targetRejected)
                return
            }
            progress.step = .writeMode(index + 1)
        case .verify(let started, let stableSince):
            if batchMatches(count: count) {
                let since = stableSince ?? now
                if now - since >= 3 {
                    takeover = nil
                    phase = .stage1
                    stage1Since = now
                    controlledSince = now
                    leaseDeadline = now + FanHelperConstants.leaseSeconds
                    lastError = nil
                    return
                }
                progress.step = .verify(started: started, stableSince: since)
            } else if now - started > 3 && stableSince == nil {
                takeover = nil
                beginRelease(reason: .readbackMismatch)
                return
            } else if stableSince != nil {
                takeover = nil
                beginRelease(reason: .readbackMismatch)
                return
            }
        case .stepUpWrite(let index):
            if index >= count {
                progress.step = .stepUpVerify(started: now, stableSince: nil)
                takeover = progress
                return
            }
            let outcome = hardware.writeTarget(index, targets[index])
            guard outcome == .accepted else {
                takeover = nil
                beginRelease(reason: .targetRejected)
                return
            }
            progress.step = .stepUpWrite(index + 1)
        case .stepUpVerify(let started, let stableSince):
            if batchMatches(count: count) {
                let since = stableSince ?? now
                if now - since >= 3 {
                    takeover = nil
                    phase = .stage2
                    leaseDeadline = now + FanHelperConstants.leaseSeconds
                    return
                }
                progress.step = .stepUpVerify(started: started, stableSince: since)
            } else if (now - started > 3 && stableSince == nil) || stableSince != nil {
                takeover = nil
                beginRelease(reason: .readbackMismatch)
                return
            }
        }
        takeover = progress
    }

    private func batchMatches(count: Int) -> Bool {
        guard count > 0, targets.count >= count else { return false }
        for index in 0..<count {
            let mode = hardware.readMode(index)
            guard mode.status == .value, let value = mode.value, Int(value.rounded()) == 1 else { return false }
            let target = hardware.readTarget(index)
            guard target.status == .value, let actual = target.value, Int(actual.rounded()) == targets[index] else { return false }
        }
        return true
    }

    // MARK: - Monitoring

    private func monitorControl(_ now: Double) {
        let level = thermal.thermalLevel()
        if level != .nominal && level != .fair {
            beginRelease(reason: .thermalPressure)
            return
        }
        if now - lastTemperatureReadAt >= 5 {
            lastTemperatureReadAt = now
            if let value = hardware.readTemperature() {
                lastTemperature = value
                lastTemperatureAt = now
            }
        }
        if let lastTemperatureAt, now - lastTemperatureAt > 15 {
            beginRelease(reason: .temperatureLost)
            return
        }
        if lastTemperatureAt == nil {
            beginRelease(reason: .temperatureLost)
            return
        }
        guard let count = hardware.fanCount() else {
            beginRelease(reason: .protection)
            return
        }
        for index in 0..<count {
            var bad = false
            let mode = hardware.readMode(index)
            if mode.status != .value || Int((mode.value ?? -1).rounded()) != 1 { bad = true }
            let target = hardware.readTarget(index)
            if target.status != .value || Int((target.value ?? -1).rounded()) != targets[safe: index] { bad = true }
            if let controlledSince, now - controlledSince >= 15 {
                let actual = hardware.readActual(index)
                if actual.status != .value || (actual.value ?? 0) <= 0 {
                    bad = true
                } else if let rpm = actual.value, targets.indices.contains(index) {
                    let goal = Double(targets[index])
                    let allowed = max(300, goal * 0.25)
                    if abs(rpm - goal) > allowed { bad = true }
                }
            }
            if bad {
                let since = anomalySince[index] ?? now
                anomalySince[index] = since
                if now - since >= 10 {
                    beginRelease(reason: .protection)
                    return
                }
            } else {
                anomalySince[index] = nil
            }
        }
    }

    private func checkLeaseExpiry() {
        guard phase == .stage1 || phase == .stage2, let deadline = leaseDeadline else { return }
        if clock.now - (deadline - FanHelperConstants.leaseSeconds) >= FanHelperConstants.leaseSeconds {
            beginRelease(reason: .lease)
        }
    }

    private func renewLease() {
        leaseDeadline = clock.now + FanHelperConstants.leaseSeconds
    }

    // MARK: - Release

    private var hasSomethingToRelease: Bool {
        if takeover != nil { return true }
        if phase == .stage1 || phase == .stage2 || phase == .takingOver || phase == .steppingUp { return true }
        if fanStates.values.contains(where: { $0 != .untouched }) { return true }
        return store.load() != .absent && recovery != .unconfirmed
    }

    private var hasRecord: Bool { store.load() != .absent }

    private func beginRelease(reason: FanHelperError?) {
        if recovery == .unconfirmed { return }
        renewTicket()
        holder = nil
        leaseDeadline = nil
        takeover = nil
        cancelRequested = true
        stage1Since = nil
        controlledSince = nil
        if let reason { lastError = reason; self.reason = reason.rawValue }
        let count = max(hardware.fanCount() ?? 0, fanStates.keys.map { $0 + 1 }.max() ?? 0)
        var fans: [Int: ReleaseProgress.Fan] = [:]
        for index in 0..<count {
            fans[index] = ReleaseProgress.Fan(kind: fanStates[index] ?? .untouched)
        }
        if release == nil {
            release = ReleaseProgress(fans: fans, started: clock.now, observation: false, nextCheck: clock.now)
            retryIndex = 0
        }
        if !sleeping { phase = .handingBack }
        recovery = store.load() == .absent ? .none : .restoring
        nextRetryAt = nil
        advanceRelease(clock.now)
    }

    private func beginSameBootRecovery(fanCount: Int) {
        renewTicket()
        holder = nil
        recovery = .restoring
        phase = .handingBack
        var fans: [Int: ReleaseProgress.Fan] = [:]
        let count = max(fanCount, hardware.fanCount() ?? 0)
        for index in 0..<count {
            fanStates[index] = .unconfirmed
            fans[index] = ReleaseProgress.Fan(kind: .unconfirmed)
        }
        release = ReleaseProgress(fans: fans, started: clock.now, observation: true, nextCheck: clock.now)
        advanceRelease(clock.now)
    }

    private func restartReleaseAttempt() {
        guard var progress = release else { return }
        for index in progress.fans.keys {
            if progress.fans[index]?.done == false {
                progress.fans[index]?.failed = false
                progress.fans[index]?.wroteZero = false
                progress.fans[index]?.writeAccepted = false
                progress.fans[index]?.writeAt = nil
                progress.fans[index]?.observeSince = nil
                progress.fans[index]?.firstConfirmAt = nil
                progress.fans[index]?.systemSince = nil
            }
        }
        release = progress
        advanceRelease(clock.now)
    }

    private func advanceRelease(_ now: Double) {
        guard var progress = release else { return }
        for index in progress.fans.keys.sorted() {
            guard var fan = progress.fans[index], !fan.done, !fan.failed else { continue }
            stepReleaseFan(index, &fan, now: now)
            progress.fans[index] = fan
        }
        release = progress
        let all = progress.fans.values
        if all.allSatisfy(\.done) {
            finishRelease()
            return
        }
        if all.contains(where: \.failed) && all.allSatisfy({ $0.done || $0.failed }) {
            scheduleRetry(now)
        }
    }

    private func stepReleaseFan(_ index: Int, _ fan: inout ReleaseProgress.Fan, now: Double) {
        #if DEBUG
        if legacyDeleteAfterTwoReads {
            let mode = readModeCode(index)
            if let mode, mode == 0 || mode == 3 {
                if let first = fan.firstConfirmAt {
                    if now - first >= 1 { fan.done = true }
                } else {
                    fan.firstConfirmAt = now
                }
            } else {
                fan.firstConfirmAt = nil
            }
            return
        }
        #endif
        switch fan.kind {
        case .untouched:
            fan.done = true
        case .rejected:
            confirmTwice(index, &fan, now: now, interval: 1)
        case .confirmed:
            let mode = readModeCode(index)
            if let mode, (mode == 0 || mode == 3), !fan.wroteZero {
                confirmTwice(index, &fan, now: now, interval: 1)
                return
            }
            if !fan.wroteZero {
                if mode == 1 {
                    performWriteZero(index, &fan, now: now)
                } else {
                    fan.failed = true
                }
                return
            }
            guard fan.writeAccepted else {
                fan.failed = true
                return
            }
            if let mode, mode == 0 || mode == 3 {
                confirmTwice(index, &fan, now: now, interval: 1)
            } else if let writeAt = fan.writeAt, now - writeAt > 3 {
                fan.failed = true
            }
        case .unconfirmed:
            observeUnconfirmed(index, &fan, now: now)
        }
    }

    private func performWriteZero(_ index: Int, _ fan: inout ReleaseProgress.Fan, now: Double) {
        let outcome = hardware.writeMode(index, 0)
        fan.wroteZero = true
        fan.writeAt = now
        switch outcome {
        case .accepted:
            fan.writeAccepted = true
        case .rejected(let code) where code == 130:
            if readModeCode(index) == 3 {
                fan.writeAccepted = true
            } else {
                fan.writeAccepted = false
                fan.failed = true
            }
        default:
            fan.writeAccepted = false
            fan.failed = true
        }
    }

    private func observeUnconfirmed(_ index: Int, _ fan: inout ReleaseProgress.Fan, now: Double) {
        if !fan.wroteZero {
            performWriteZero(index, &fan, now: now)
            if fan.failed { return }
        }
        guard fan.writeAccepted else {
            fan.failed = true
            return
        }
        if now - fan.lastReadAt < 0.1 && fan.lastReadAt > -.infinity { return }
        fan.lastReadAt = now
        guard let mode = readModeCode(index) else {
            fan.observeSince = nil
            if let writeAt = fan.writeAt, now - writeAt > 3, fan.observeSince == nil {
                // Read failure cannot pass. Keep retrying through the retry schedule if it persists.
                if now - writeAt > 8 { fan.failed = true }
            }
            return
        }
        if fan.observeSince == nil {
            if mode == 0 || mode == 3 {
                fan.observeSince = now
            } else if mode == 1 {
                if let writeAt = fan.writeAt, now - writeAt <= 3 {
                    return
                }
                fan.failed = true
            } else {
                fan.failed = true
            }
            return
        }
        if mode == 1 {
            // Delayed manual switch took effect during observation. Write 0 again and restart.
            fan.wroteZero = false
            fan.writeAccepted = false
            fan.observeSince = nil
            fan.writeAt = nil
            performWriteZero(index, &fan, now: now)
            return
        }
        if mode == 0 || mode == 3 {
            if let since = fan.observeSince, now - since >= FanHelperConstants.observationSeconds {
                fan.done = true
            }
        } else {
            fan.observeSince = nil
        }
    }

    private func confirmTwice(_ index: Int, _ fan: inout ReleaseProgress.Fan, now: Double, interval: Double) {
        guard let mode = readModeCode(index), mode == 0 || mode == 3 else {
            fan.firstConfirmAt = nil
            if fan.wroteZero, let writeAt = fan.writeAt, now - writeAt <= 3 { return }
            fan.failed = true
            return
        }
        if let first = fan.firstConfirmAt {
            if now - first >= interval { fan.done = true }
        } else {
            fan.firstConfirmAt = now
        }
    }

    private func readModeCode(_ index: Int) -> Int? {
        let read = hardware.readMode(index)
        guard read.status == .value, let value = read.value, value.isFinite else { return nil }
        return Int(value.rounded())
    }

    private func finishRelease() {
        let count = hardware.fanCount() ?? release?.fans.count ?? 0
        for index in 0..<count {
            guard let mode = readModeCode(index), mode == 0 || mode == 3 else {
                if var progress = release {
                    for key in progress.fans.keys {
                        progress.fans[key]?.done = false
                        progress.fans[key]?.failed = true
                    }
                    release = progress
                }
                scheduleRetry(clock.now)
                return
            }
        }
        if store.load() != .absent, !store.delete() {
            lastError = .handBackFailed
            scheduleRetry(clock.now)
            return
        }
        release = nil
        fanStates.removeAll()
        anomalySince.removeAll()
        retryIndex = 0
        nextRetryAt = nil
        recovery = .none
        cancelRequested = false
        targets = []
        phase = sleeping ? .sleeping : .released
        if terminatingAt != nil {
            requestExit(0)
        }
    }

    private func scheduleRetry(_ now: Double) {
        let delays: [Double] = [1, 2, 5, 60]
        let delay = retryIndex < delays.count ? delays[retryIndex] : 60
        retryIndex += 1
        nextRetryAt = now + delay
        lastError = .handBackFailed
        recovery = .restoring
    }

    // MARK: - Unconfirmed record across boots

    private func enterUnconfirmed() {
        recovery = .unconfirmed
        phase = .blocked
        holder = nil
        takeover = nil
        release = nil
        blockedGoodReads = 0
        blockedNextReadAt = clock.now
        checkUnconfirmedRecord()
    }

    private func checkUnconfirmedRecord() {
        blockedNextReadAt = clock.now + 60
        guard let count = hardware.fanCount(), count > 0 else {
            blockedGoodReads = 0
            return
        }
        var allSystem = true
        for index in 0..<count {
            guard let mode = readModeCode(index), mode == 0 || mode == 3 else {
                allSystem = false
                break
            }
        }
        if !allSystem {
            blockedGoodReads = 0
            return
        }
        if blockedGoodReads == 0 {
            blockedGoodReads = 1
            blockedNextReadAt = clock.now + 1
            return
        }
        if store.delete() {
            recovery = .none
            phase = sleeping ? .sleeping : .released
            blockedGoodReads = 0
            blockedNextReadAt = nil
        } else {
            recovery = .unconfirmed
            phase = .blocked
            blockedGoodReads = 0
        }
    }

    // MARK: - Exit

    private func checkTermination(_ now: Double) {
        guard let started = terminatingAt, !exited else { return }
        if recovery == .unconfirmed {
            requestExit(1)
        } else if release == nil && !hasRecord && phase != .handingBack {
            requestExit(0)
        } else if now - started >= 15 {
            requestExit(1)
        }
    }

    private func checkIdleExit(_ now: Double) {
        guard terminatingAt == nil, !exited else { return }
        guard connections.isEmpty, release == nil, takeover == nil, phase == .released, recovery == .none, !hasRecord else {
            if !connections.isEmpty || hasRecord { idleSince = nil }
            return
        }
        let since = idleSince ?? now
        idleSince = since
        if now - since >= 30 { requestExit(0) }
    }

    private func requestExit(_ code: Int32) {
        guard !exited else { return }
        exited = true
        exitRequested?(code)
    }

    private func renewTicket() {
        ticket = makeTicket()
    }

    // MARK: - Status

    private func reply(_ connection: UInt64, _ error: FanHelperError) -> (FanHelperStatus, String?) {
        (makeStatus(connection: connection, error: error), error.rawValue)
    }

    private func makeStatus(connection: UInt64, error: FanHelperError?) -> FanHelperStatus {
        let level: Int
        switch phase {
        case .stage1: level = 1
        case .stage2: level = 2
        default: level = 0
        }
        var elapsed = 0.0
        if let stage1Since, phase == .stage1 || phase == .stage2 || phase == .steppingUp {
            elapsed = max(0, clock.now - stage1Since)
        }
        var rpm: [Double] = []
        if let count = hardware.fanCount() {
            for index in 0..<count {
                if let value = hardware.readActual(index).value { rpm.append(value) }
            }
        }
        return FanHelperStatus(
            level: level,
            isHolder: holder == connection && holder != nil,
            stage1Elapsed: elapsed,
            ticket: ticket,
            error: (error ?? lastError)?.rawValue,
            recovery: recovery,
            phase: phase,
            actualRPM: rpm,
            reason: reason,
            hasRecord: hasRecord,
            holderExists: holder != nil
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
