import AppKit
import ChorusCore
import Foundation
import Observation

/// Display state for automatic cooling. Only `cooling` may say Chorus is cooling.
enum FanTakeoverDisplay: Equatable, Sendable {
    case checking
    case noFans
    case unsupported
    case readFailed
    case off
    case needsPermission
    case monitoring
    case timing(FanTakeoverSignal, elapsed: Int, required: Int)
    case preparing
    case cooling(level: Int, reason: String, rpm: Int?)
    case otherProgram
    case systemAlreadyCooling
    case stopped(reason: String)
    case handingBack
    case handbackUnconfirmed
    case unconfirmed
    case thermalReturned
    case userReturned
}

/// Samples every 5 seconds, asks the helper for status, and sends at most one command per cycle.
@MainActor
@Observable
final class FanTakeoverController {
    private(set) var display: FanTakeoverDisplay = .checking {
        didSet { publish() }
    }
    private(set) var registration: FanHelperRegistration = .unknown
    private(set) var helperStatus: FanHelperStatus?
    private(set) var sampleCount = 0
    private(set) var sentLevels: [Int] = []

    let client: any FanHelperConnecting
    private let preferences: SystemMonitorPreferences
    private let reader: FanControlSensorReader
    private let sampler: any SystemLoadSampling
    private var planner = FanTakeoverPlanner()
    private var loop: Task<Void, Never>?
    private var recoveryLoop: Task<Void, Never>?
    private var enabledObserved: Bool
    private var waitingForHandbackConfirmation = false
    private var activity: NSObjectProtocol?
    private var fanCount = 0
    private var model: String?
    private var lastTemperature: Double?
    private var sleepTokens: [any NSObjectProtocol] = []
    private var sleeping = false
    private var woke = false
    private var cycleRunning = false

    init(
        preferences: SystemMonitorPreferences,
        client: any FanHelperConnecting = FanHelperClient(),
        reader: FanControlSensorReader = .shared,
        sampler: any SystemLoadSampling = SystemLoadSampler()
    ) {
        self.preferences = preferences
        self.client = client
        self.reader = reader
        self.sampler = sampler
        enabledObserved = preferences.fanTakeoverEnabled
        planner.useHelperReports()
    }

    var statusLine: String {
        FanTakeoverStatusText.line(for: display)
    }

    private func publish() {
        let line = statusLine
        if preferences.fanTakeoverStatusLine != line {
            preferences.fanTakeoverStatusLine = line
        }
        let show = showsHandBackButton
        if preferences.fanTakeoverShowsHandBack != show {
            preferences.fanTakeoverShowsHandBack = show
        }
        if preferences.fanTakeoverHandBackAction == nil {
            preferences.fanTakeoverHandBackAction = { [weak self] in self?.userHandBack() }
        }
    }

    var showsAllowButton: Bool {
        guard case .supported = preferences.fanTakeoverCapability else { return false }
        return !registration.isEnabled
    }

    var showsHandBackButton: Bool {
        if case .cooling = display { return true }
        return false
    }

    var showsRecheckButton: Bool {
        display == .unconfirmed
    }

    /// Launch. Checks registration and, if registered, status once. Does not register.
    func start() {
        observeSleep()
        Task { await refreshRegistrationAndStatus() }
        if preferences.fanTakeoverEnabled {
            Task { await beginMonitoringIfPossible() }
        }
        observeEnabled()
    }

    func settingsAppeared() {
        Task {
            await preferences.refreshFanTakeoverCapabilityIfNeeded()
            await refreshRegistrationAndStatus()
            updateDisplayWithoutSample()
        }
    }

    /// User action from「允許輔助程序…」. Registration does not turn the switch on.
    func allowHelper() {
        Task {
            registration = await client.register()
            if registration.isEnabled {
                helperStatus = await client.status()
            }
            updateDisplayWithoutSample()
            if preferences.fanTakeoverEnabled {
                await beginMonitoringIfPossible()
            }
        }
    }

    func userHandBack() {
        planner.noteUserHandBack()
        Task {
            await send(level: 0)
            waitingForHandbackConfirmation = true
            display = .userReturned
        }
    }

    func recheck() {
        Task {
            await send(level: 0)
            updateDisplayWithoutSample()
        }
    }

    func applyStatusForTesting(_ status: FanHelperStatus?, decision: FanTakeoverDecision) {
        helperStatus = status
        updateDisplay(decision: decision, fans: [])
    }

    func capabilityChanged() {
        updateDisplayWithoutSample()
    }

    private func observeEnabled() {
        withObservationTracking {
            _ = preferences.fanTakeoverEnabled
            _ = preferences.fanHotCelsius
            _ = preferences.fanHotSeconds
            _ = preferences.fanLoadPercent
            _ = preferences.fanLoadSeconds
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.enabledChanged()
                self.observeEnabled()
            }
        }
    }

    private func enabledChanged() {
        planner.updateSettings(preferences.fanTakeoverSettings)
        let enabled = preferences.fanTakeoverEnabled
        if enabled != enabledObserved {
            enabledObserved = enabled
            if enabled {
                Task { await beginMonitoringIfPossible() }
            } else {
                stopSampling()
                Task {
                    if registration.isEnabled {
                        await send(level: 0)
                        waitingForHandbackConfirmation = helperStatus?.hasRecord == true || helperStatus?.phase == .handingBack
                        startConfirmationChecks()
                    }
                    updateDisplayWithoutSample()
                }
            }
        }
    }

    private func beginMonitoringIfPossible() async {
        await preferences.refreshFanTakeoverCapabilityIfNeeded()
        await refreshRegistrationAndStatus()
        guard preferences.fanTakeoverEnabled else { return }
        guard case .supported(let count) = preferences.fanTakeoverCapability else {
            updateDisplayWithoutSample()
            return
        }
        fanCount = count
        guard registration.isEnabled else {
            updateDisplayWithoutSample()
            return
        }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.cycle()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func stopSampling() {
        loop?.cancel()
        loop = nil
        endActivity()
    }

    func refreshRegistrationAndStatus() async {
        registration = await client.registrationStatus()
        if registration.isEnabled {
            if let status = await client.status() {
                helperStatus = status
            }
            if helperStatus?.hasRecord == true || helperStatus?.recovery == .unconfirmed || helperStatus?.recovery == .restoring {
                startRecoveryChecks()
            }
        }
        updateDisplayWithoutSample()
    }

    private func startRecoveryChecks() {
        guard recoveryLoop == nil else { return }
        recoveryLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled else { return }
                guard self.registration.isEnabled else { return }
                if let status = await self.client.status() {
                    self.helperStatus = status
                }
                self.updateDisplayWithoutSample()
                let pending = self.helperStatus?.hasRecord == true
                    || self.helperStatus?.recovery == .unconfirmed
                    || self.helperStatus?.recovery == .restoring
                if !pending {
                    self.recoveryLoop = nil
                    return
                }
            }
        }
    }

    private func startConfirmationChecks() {
        guard waitingForHandbackConfirmation else { return }
        Task { [weak self] in
            while let self, self.waitingForHandbackConfirmation, !Task.isCancelled {
                if let status = await self.client.status() {
                    self.helperStatus = status
                }
                let status = self.helperStatus
                let confirmed = status.map { !$0.hasRecord && $0.recovery == .none && $0.phase != .handingBack } ?? false
                if confirmed {
                    self.waitingForHandbackConfirmation = false
                    self.updateDisplayWithoutSample()
                    return
                }
                self.display = .handbackUnconfirmed
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// One cycle: status, sample, decision, at most one command.
    func cycle() async {
        guard !cycleRunning else { return }
        cycleRunning = true
        defer { cycleRunning = false }
        guard preferences.fanTakeoverEnabled, registration.isEnabled else { return }
        guard case .supported = preferences.fanTakeoverCapability else { return }

        let status = await client.status()
        if let status { helperStatus = status }
        planner.updateSettings(preferences.fanTakeoverSettings)
        if let status {
            planner.applyHelperStatus(
                level: status.level,
                isHolder: status.isHolder,
                stage1Elapsed: status.stage1Elapsed,
                phase: status.phase,
                recovery: status.recovery
            )
        }

        let count = fanCount
        let reader = self.reader
        let modelID = FanControlMachine.modelIdentifier()
        model = modelID
        let snapshot = await Task.detached(priority: .utility) {
            reader.readSnapshot(fanCount: count)
        }.value
        var loadConfig = SystemLoadConfiguration.default
        loadConfig.networkEnabled = false
        let load = await sampler.sample(configuration: loadConfig)
        sampleCount += 1

        let fans = snapshot?.fans ?? []
        // During our own confirmed takeover the mode is 1. That is not another program.
        let controlling = status.map { $0.isHolder && ($0.level == 1 || $0.level == 2) } ?? false
        let systemControlled = !fans.isEmpty && fans.allSatisfy {
            $0.modeRead == .value && (FanTakeoverPlanner.isSystemControlled(mode: $0.mode) || (controlling && Int(($0.mode ?? -1).rounded()) == 1))
        }
        let temperatureKey = reader.selectedTemperatureKey
        let temperature = snapshot?.temperatures.first { $0.key == temperatureKey && $0.celsius.isFinite }?.celsius
        lastTemperature = temperature
        let flags = (sleeping, woke)
        woke = false
        let decision = planner.ingest(FanTakeoverSample(
            now: ProcessInfo.processInfo.systemUptime,
            hottestCelsius: temperature,
            cpuPercent: percent(load.cpu),
            gpuPercent: percent(load.gpu),
            thermal: thermalLevel(),
            modelSupported: {
                if case .supported = preferences.fanTakeoverCapability { return true }
                return false
            }(),
            fansSystemControlled: systemControlled,
            unconfirmedRecovery: status?.recovery == .unconfirmed || status?.recovery == .restoring,
            fans: fans.map { FanTakeoverFan(minRPM: $0.minRPM, maxRPM: $0.maxRPM, actualRPM: $0.actualRPM) },
            woke: flags.1,
            sleeping: flags.0
        ))

        if let status, status.recovery == .unconfirmed {
            display = .unconfirmed
            endActivity()
            return
        }

        var command: Int?
        switch decision {
        case .request(let level, _):
            command = level
        case .hold(let level, _):
            command = level
        case .handBack:
            command = 0
        case .preparing:
            command = 1
        default:
            if controlling { command = status?.level }
        }
        if planner.waitingForConditionsToClear {
            command = controlling || status?.phase == .takingOver ? 0 : nil
        }
        if !preferences.fanTakeoverEnabled {
            command = command == nil ? nil : 0
        }
        if let command {
            await send(level: command)
        }
        updateDisplay(decision: decision, fans: fans)
        updateActivity()
    }

    private func send(level: Int) async {
        guard registration.isEnabled else { return }
        let ticket = helperStatus?.ticket ?? ""
        let hot = Int(preferences.fanTakeoverSettings.resolved.hotCelsius)
        let result = await client.setCooling(level: level, ticket: ticket, hotCelsius: hot)
        sentLevels.append(level)
        if let status = result.0 {
            helperStatus = status
            planner.applyHelperStatus(
                level: status.level,
                isHolder: status.isHolder,
                stage1Elapsed: status.stage1Elapsed,
                phase: status.phase,
                recovery: status.recovery
            )
        } else if level > 0 {
            planner.applyHelperStatus(level: 0, isHolder: false, stage1Elapsed: 0, phase: .released, recovery: .none)
        }
    }

    private func updateDisplay(decision: FanTakeoverDecision, fans: [FanControlFanSample]) {
        if let status = helperStatus {
            if status.recovery == .unconfirmed {
                display = .unconfirmed
                return
            }
            if status.recovery == .restoring || status.phase == .handingBack {
                display = .handbackUnconfirmed
                return
            }
            if status.isHolder, status.level == 1 || status.level == 2, status.phase == .stage1 || status.phase == .stage2 {
                let reason: String
                if planner.hotEstablished {
                    reason = lastTemperature.map { "因高溫 \(Int($0.rounded()))°C" } ?? "因高溫"
                } else if planner.cpuEstablished {
                    reason = "因 CPU 負載"
                } else if planner.gpuEstablished {
                    reason = "因 GPU 負載"
                } else {
                    reason = "條件仍成立"
                }
                let rpm = status.actualRPM.first.map { Int($0.rounded()) }
                display = .cooling(level: status.level, reason: reason, rpm: rpm)
                return
            }
            if status.hasRecord, status.phase == .released || status.phase == .blocked {
                display = .handbackUnconfirmed
                return
            }
            if status.error == FanHelperError.otherProgram.rawValue {
                display = .otherProgram
                return
            }
            if status.error == FanHelperError.unsupportedModel.rawValue
                || status.error == FanHelperError.ftstPresent.rawValue
            {
                display = .unsupported
                return
            }
            if let error = status.error, isFailure(error), status.level == 0, status.phase != .takingOver {
                display = .stopped(reason: error)
                return
            }
        }
        switch decision {
        case .timing(let signal, let elapsed, let required):
            display = .timing(signal, elapsed: Int(elapsed), required: Int(required))
        case .preparing, .request:
            display = .preparing
        case .blocked(.fansNotSystemControlled):
            display = .otherProgram
        case .blocked(.systemAlreadyCooling):
            display = .systemAlreadyCooling
        case .blocked(.userHandBack):
            display = .userReturned
        case .handBack(.thermalPressure):
            display = .thermalReturned
        case .handBack:
            display = .handingBack
        default:
            if !registration.isEnabled {
                display = .needsPermission
            } else {
                display = .monitoring
            }
        }
        _ = fans
    }

    private func updateDisplayWithoutSample() {
        if helperStatus?.recovery == .unconfirmed {
            display = .unconfirmed
            return
        }
        if helperStatus?.recovery == .restoring || helperStatus?.phase == .handingBack || waitingForHandbackConfirmation {
            if helperStatus?.hasRecord == true || waitingForHandbackConfirmation || helperStatus?.recovery == .restoring {
                display = .handbackUnconfirmed
                return
            }
        }
        // A leftover recovery record must not be described as macOS managing the fans.
        if helperStatus?.hasRecord == true,
           !(helperStatus?.isHolder == true && (helperStatus?.level == 1 || helperStatus?.level == 2)) {
            display = helperStatus?.phase == .takingOver || helperStatus?.phase == .steppingUp ? .preparing : .handbackUnconfirmed
            return
        }
        switch preferences.fanTakeoverCapability {
        case nil:
            display = .checking
            return
        case .noFans:
            display = .noFans
            return
        case .unsupported:
            display = .unsupported
            return
        case .readFailed:
            display = .readFailed
            return
        case .supported:
            break
        }
        if let status = helperStatus, status.isHolder, status.level == 1 || status.level == 2,
           status.phase == .stage1 || status.phase == .stage2, preferences.fanTakeoverEnabled {
            display = .cooling(level: status.level, reason: "條件仍成立", rpm: status.actualRPM.first.map { Int($0.rounded()) })
            return
        }
        if !preferences.fanTakeoverEnabled {
            display = .off
            return
        }
        display = registration.isEnabled ? .monitoring : .needsPermission
    }

    private func isFailure(_ error: String) -> Bool {
        [
            FanHelperError.protection,
            .temperatureLost,
            .modeRejected,
            .modeNotConfirmed,
            .targetRejected,
            .readbackMismatch,
            .takeoverTimeout,
            .handBackFailed,
            .recordWriteFailed,
        ].map(\.rawValue).contains(error)
    }

    private func updateActivity() {
        let cooling: Bool
        if case .cooling = display { cooling = true } else { cooling = false }
        if cooling, activity == nil {
            // Avoid App Nap while controlling. This does not prevent system sleep.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Chorus automatic cooling"
            )
        } else if !cooling {
            endActivity()
        }
    }

    private func endActivity() {
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func percent(_ reading: SystemLoadReading) -> Double? {
        if case .value(let value) = reading { return value }
        return nil
    }

    private func thermalLevel() -> FanThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .unknown
        }
    }

    private func observeSleep() {
        guard sleepTokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        sleepTokens = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sleeping = true }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.sleeping = false
                    self?.woke = true
                }
            },
        ]
    }
}
