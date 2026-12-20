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
        let reader = FanControlSensorReader()
        let sampler = SystemLoadSampler()
        var loadConfig = SystemLoadConfiguration.default
        loadConfig.networkEnabled = false
        var planner = FanTakeoverPlanner()
        var lines: [String] = []
        lines.append("風扇自動接管只讀試跑。沒有寫入 SMC，沒有安裝輔助程序。")
        lines.append("產品支援清單是空的。下面的判斷假設這台在清單內，只為記下原本會在何時接管、升段、交還。")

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
            "掃描=\(discovery.scanned)/\(discovery.keyCount.map(String.init) ?? "?") Ftst=\(discovery.ftstPresent) 模式鍵=\(discovery.modeKeyNames.joined(separator: ","))"
        )
        for temp in discovery.temperatures {
            lines.append("溫度鍵 \(temp.key)=\(temp.celsius)")
        }
        let chipKeys = discovery.temperatures
            .filter { $0.key.hasPrefix("TC") || $0.key.hasPrefix("TG") }
            .map { SMCKey($0.key) }
        if chipKeys.isEmpty {
            lines.append("沒有 TC／TG 溫度鍵。不把其他感測器當成晶片溫度。")
        }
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
                FanTakeoverPlanner.isSystemControlled(mode: $0.mode)
            }
            let decision = planner.ingest(FanTakeoverSample(
                now: ProcessInfo.processInfo.systemUptime,
                hottestCelsius: FanTakeoverPlanner.chipHottest(snapshot?.temperatures ?? []),
                cpuPercent: percent(load.cpu),
                gpuPercent: percent(load.gpu),
                thermal: thermal,
                modelSupported: true,
                fansSystemControlled: systemControlled,
                fans: fans.map {
                    FanTakeoverFan(minRPM: $0.minRPM, maxRPM: $0.maxRPM, actualRPM: $0.actualRPM)
                },
                woke: flags.woke,
                sleeping: flags.sleeping
            ))
            append("\(stamp()) \(describe(decision)) hot=\(planner.hotEstablished) cpu=\(planner.cpuEstablished) gpu=\(planner.gpuEstablished)", to: logURL)
            if flags.sleeping { continue }
            try? await Task.sleep(for: .seconds(5))
        }
        append("\(stamp()) 試跑結束。沒有寫入。", to: logURL)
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
