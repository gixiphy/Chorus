#if DEBUG
import AppKit
import ChorusCore
import Foundation

/// Debug-only read-only dry run. Records when the planner would take over, step up, or hand back.
/// Does not install a helper, does not use sudo, and does not write SMC.
/// Stage 2 delivers the entry and does not start it. Stage 3 is what runs it.
enum FanTakeoverDryRun {
    /// Suggested log location. The debug hook does not start unless a path is passed in.
    static let suggestedLogPath = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/DevBuild/Chorus_fan-auto-takeover/fan-takeover-dry-run.log")
        .path

    @discardableResult
    static func start(logURL: URL, duration: Duration = .seconds(600)) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            await run(logURL: logURL, duration: duration)
        }
    }

    private static func run(logURL: URL, duration: Duration) async {
        let commandLog = CommandLog()
        let reader = FanControlSensorReader(makeTransport: {
            RecordingReadOnlyTransport(base: try SMCReadOnlyClient(), log: commandLog)
        })
        let sampler = SystemLoadSampler()
        var loadConfig = SystemLoadConfiguration.default
        loadConfig.networkEnabled = false
        var planner = FanTakeoverPlanner()
        var lines: [String] = []
        lines.append("風扇自動接管只讀試跑。沒有寫入 SMC，沒有安裝輔助程序。")
        lines.append("支援清單=\(FanTakeoverSupport.models.sorted().joined(separator: ","))。判斷使用這份清單與機型表指定的模式鍵。")

        let (model, observation) = reader.readCapability()
        let capability = FanMachineCapability.interpret(
            modelIdentifier: model,
            supportedModels: FanTakeoverSupport.models,
            observation: observation
        )
        lines.append("機型=\(model ?? "讀不到") 能力=\(String(describing: capability)) 原始=\(String(describing: observation))")

        let fanCount: Int
        switch observation {
        case .fanCount(let count) where count > 0:
            fanCount = count
        default:
            lines.append("沒有可取樣的風扇，停止。沒有寫入。")
            write(lines, to: logURL)
            return
        }

        let discovery = reader.discover(maxKeys: 4_096)
        lines.append(
            "掃描=\(discovery.scanned)/\(discovery.keyCount.map(String.init) ?? "?") Ftst=\(discovery.ftstPresent) 模式鍵=\(discovery.modeKeyNames.joined(separator: ",")) 目標鍵=\(discovery.targetKeyNames.joined(separator: ","))"
        )
        if let profile = FanTakeoverSupport.profile(for: model) {
            lines.append("機型表 溫度鍵=\(profile.temperatureKey) 模式鍵結尾=\(profile.modeSuffix)")
        } else {
            lines.append("機型表沒有這台的溫度鍵與模式鍵。")
        }
        for temp in discovery.temperatures {
            lines.append("溫度鍵 \(temp.key)=\(temp.celsius)")
        }
        let chipKeys: [SMCKey]
        if let profile = FanTakeoverSupport.profile(for: model) {
            chipKeys = [SMCKey(profile.temperatureKey)]
        } else {
            chipKeys = []
            lines.append("機型表沒有指定溫度鍵，不把其他感測器當成溫度。")
        }
        let modelSupported = model.map { FanTakeoverSupport.models.contains($0) } ?? false
        write(lines, to: logURL)

        let sleep = SleepFlag()
        await sleep.start()
        defer { Task { await sleep.stop() } }

        let deadline = ContinuousClock.now.advanced(by: duration)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            let flags = sleep.take()
            let snapshot = reader.readSnapshot(fanCount: fanCount, temperatureKeys: chipKeys)
            let load = await sampler.sample(configuration: loadConfig)
            let thermal = FanThermalLevel(ProcessInfo.processInfo.thermalState)
            let fans = snapshot?.fans ?? []
            let systemControlled = !fans.isEmpty && fans.allSatisfy {
                $0.modeRead == .value && FanTakeoverPlanner.isSystemControlled(mode: $0.mode)
            }
            let temperature = FanTakeoverPlanner.modelTemperature(
                snapshot?.temperatures ?? [],
                modelIdentifier: model
            )
            let cpu = percent(load.cpu)
            let gpu = percent(load.gpu)
            let decision = planner.ingest(FanTakeoverSample(
                now: ProcessInfo.processInfo.systemUptime,
                hottestCelsius: temperature,
                cpuPercent: cpu,
                gpuPercent: gpu,
                thermal: thermal,
                modelSupported: modelSupported,
                fansSystemControlled: systemControlled,
                fans: fans.map {
                    FanTakeoverFan(minRPM: $0.minRPM, maxRPM: $0.maxRPM, actualRPM: $0.actualRPM)
                },
                woke: flags.woke,
                sleeping: flags.sleeping
            ))
            let fanText = fans.map { fan in
                let modeValue = fan.mode.map { String(Int($0.rounded())) } ?? "none"
                return "modeKey=\(fan.modeKey ?? "none") mode=\(modeValue) modeRead=\(fan.modeRead) target=\(format(fan.targetRPM)) actual=\(format(fan.actualRPM)) min=\(format(fan.minRPM)) max=\(format(fan.maxRPM))"
            }.joined(separator: "; ")
            append(
                "\(stamp()) \(describe(decision)) hot=\(planner.hotEstablished) cpu=\(planner.cpuEstablished) gpu=\(planner.gpuEstablished) temp=\(format(temperature)) cpuLoad=\(format(cpu)) gpuLoad=\(format(gpu)) thermal=\(thermal) level=\(planner.level) \(fanText) commands=\(commandLog.summary())",
                to: logURL
            )
            if flags.sleeping { continue }
            try? await Task.sleep(for: .seconds(5))
        }
        append("\(stamp()) 試跑結束。沒有寫入。", to: logURL)
    }

    private static func format(_ value: Double?) -> String {
        guard let value else { return "none" }
        return String(format: "%.2f", value)
    }

    private static func percent(_ reading: SystemLoadReading) -> Double? {
        if case .value(let value) = reading { return value }
        return nil
    }

    private static func describe(_ decision: FanTakeoverDecision) -> String {
        switch decision {
        case .idle: return "閒置"
        case .timing(let signal, let elapsed, let required):
            return "計時 \(signal) \(Int(elapsed))/\(Int(required))"
        case .blocked(let reason): return "不接管 \(reason)"
        case .preparing: return "正在準備加強散熱"
        case .request(let level, let targets): return "會請求 \(level) \(targets)"
        case .hold(let level, let targets): return "會續租 \(level) \(targets)"
        case .handBack(let reason): return "會交還 \(reason)"
        }
    }

    private static func stamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private static func write(_ lines: [String], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func append(_ line: String, to url: URL) {
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            write([line], to: url)
        }
    }
}

final class CommandLog: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [UInt8: Int] = [:]
    private var rejected = 0

    func record(_ command: UInt8, accepted: Bool) {
        lock.lock()
        counts[command, default: 0] += 1
        if !accepted { rejected += 1 }
        lock.unlock()
    }

    func summary() -> String {
        lock.lock()
        defer { lock.unlock() }
        let used = counts.keys.sorted().map { "\($0):\(counts[$0] ?? 0)" }.joined(separator: ",")
        return "\(used)|rejected:\(rejected)"
    }
}

final class RecordingReadOnlyTransport: SMCTransport, @unchecked Sendable {
    private let base: SMCReadOnlyClient
    private let log: CommandLog

    init(base: SMCReadOnlyClient, log: CommandLog) {
        self.base = base
        self.log = log
    }

    func call(_ input: [UInt8]) -> [UInt8]? {
        let command = input.count > 42 ? input[42] : 255
        let allowed = command == 5 || command == 8 || command == 9
        log.record(command, accepted: allowed)
        guard allowed else { return nil }
        return base.call(input)
    }

    func close() {
        base.close()
    }
}

private extension FanThermalLevel {
    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .unknown
        }
    }
}

private final class SleepFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var sleeping = false
    private var woke = false
    // Observer tokens stay here so the sample loop does not have to send them across actors.
    nonisolated(unsafe) private var tokens: [any NSObjectProtocol] = []

    func markSleep() {
        lock.lock()
        sleeping = true
        lock.unlock()
    }

    func markWake() {
        lock.lock()
        sleeping = false
        woke = true
        lock.unlock()
    }

    func take() -> (sleeping: Bool, woke: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let value = (sleeping, woke)
        woke = false
        return value
    }

    @MainActor
    func start() {
        let center = NSWorkspace.shared.notificationCenter
        tokens = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.markSleep()
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.markWake()
            },
        ]
    }

    @MainActor
    func stop() {
        for token in tokens {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        tokens.removeAll()
    }
}
#endif
