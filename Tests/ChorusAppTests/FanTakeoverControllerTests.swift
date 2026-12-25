import ChorusCore
import Foundation
import Testing
@testable import Chorus

final class FakeFanHelperConnection: FanHelperConnecting, @unchecked Sendable {
    private let lock = NSLock()
    var registration: FanHelperRegistration = .notRegistered
    var statusValue: FanHelperStatus?
    var commandReply: ((Int) -> (FanHelperStatus?, String?))?
    private(set) var commands: [Int] = []
    private(set) var connections = 0
    private(set) var registrations = 0
    private(set) var statusQueries = 0

    var connectionCount: Int { lock.withLock { connections } }
    var registrationCount: Int { lock.withLock { registrations } }

    func registrationStatus() async -> FanHelperRegistration {
        lock.withLock { registration }
    }

    func register() async -> FanHelperRegistration {
        lock.withLock {
            registrations += 1
            registration = .enabled
            return registration
        }
    }

    func status() async -> FanHelperStatus? {
        lock.withLock {
            statusQueries += 1
            connections += 1
            return statusValue
        }
    }

    func setCooling(level: Int, ticket: String, hotCelsius: Int) async -> (FanHelperStatus?, String?) {
        lock.withLock {
            commands.append(level)
            connections += 1
            if let commandReply { return commandReply(level) }
            return (statusValue, nil)
        }
    }

    func disconnect() {}

    func snapshotCommands() -> [Int] { lock.withLock { commands } }
    func snapshotQueries() -> Int { lock.withLock { statusQueries } }
}

@MainActor
@Suite("FanTakeoverController", .serialized)
struct FanTakeoverControllerTests {
    private func preferences(enabled: Bool, capability: FanMachineCapability? = .supported(fanCount: 1)) -> SystemMonitorPreferences {
        let suite = "fan-takeover-controller-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = SystemMonitorPreferences(defaults: defaults)
        preferences.fanTakeoverEnabled = enabled
        preferences.fanTakeoverCapability = capability
        return preferences
    }

    private func status(
        level: Int = 0,
        holder: Bool = false,
        phase: FanHelperPhase = .released,
        recovery: FanHelperRecoveryState = .none,
        error: String? = nil,
        record: Bool = false,
        elapsed: Double = 0
    ) -> FanHelperStatus {
        FanHelperStatus(
            level: level,
            isHolder: holder,
            stage1Elapsed: elapsed,
            ticket: "ticket",
            error: error,
            recovery: recovery,
            phase: phase,
            actualRPM: [4_850],
            hasRecord: record,
            holderExists: holder
        )
    }

    @Test("D.1 fresh install samples, connects, and registers zero times; turning on still does not register")
    func freshInstall() async {
        let prefs = preferences(enabled: false)
        let client = FakeFanHelperConnection()
        let controller = FanTakeoverController(preferences: prefs, client: client)
        controller.start()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(controller.sampleCount == 0)
        #expect(client.connectionCount == 0)
        #expect(client.registrationCount == 0)
        prefs.fanTakeoverEnabled = true
        try? await Task.sleep(for: .milliseconds(300))
        #expect(client.registrationCount == 0)
        #expect(controller.sentLevels.filter { $0 > 0 }.isEmpty)
    }

    @Test("D.2 only a holder at stage 1 or 2 shows that Chorus is cooling")
    func statusText() {
        let all: [FanTakeoverDisplay] = [
            .checking, .noFans, .unsupported, .readFailed, .off, .needsPermission, .monitoring,
            .timing(.hot, elapsed: 20, required: 30), .timing(.cpu, elapsed: 10, required: 60),
            .preparing, .otherProgram, .systemAlreadyCooling, .stopped(reason: "protection"),
            .handingBack, .handbackUnconfirmed, .unconfirmed, .thermalReturned, .userReturned,
        ]
        for item in all {
            #expect(!FanTakeoverStatusText.line(for: item).contains(FanTakeoverStatusText.coolingPrefix), "\(item)")
        }
        let cooling = FanTakeoverStatusText.line(for: .cooling(level: 1, reason: "因高溫 88°C", rpm: 4_857))
        #expect(cooling.hasPrefix(FanTakeoverStatusText.coolingPrefix))

        for holder in [false, true] {
            for level in [0, 1, 2] {
                for phase in [FanHelperPhase.released, .takingOver, .stage1, .stage2, .handingBack, .blocked] {
                    let prefs = preferences(enabled: true)
                    let client = FakeFanHelperConnection()
                    client.registration = .enabled
                    let controller = FanTakeoverController(preferences: prefs, client: client)
                    let reported = status(level: level, holder: holder, phase: phase)
                    let allowed = holder && (level == 1 || level == 2) && (phase == .stage1 || phase == .stage2)
                    controller.applyStatusForTesting(reported, decision: .preparing)
                    let text = controller.statusLine
                    #expect(text.contains(FanTakeoverStatusText.coolingPrefix) == allowed, "holder=\(holder) level=\(level) phase=\(phase): \(text)")
                }
            }
        }
        let prefs = preferences(enabled: true)
        let client = FakeFanHelperConnection()
        client.registration = .notRegistered
        let controller = FanTakeoverController(preferences: prefs, client: client)
        controller.applyStatusForTesting(nil, decision: .request(level: 1, targets: [4_857]))
        #expect(!controller.statusLine.contains(FanTakeoverStatusText.coolingPrefix))
    }

    @Test("D.5 turning the feature off sends 0 and checks until handback is confirmed")
    func disableSendsZero() async {
        let prefs = preferences(enabled: true)
        let client = FakeFanHelperConnection()
        client.registration = .enabled
        client.statusValue = status(level: 1, holder: true, phase: .stage1, record: true)
        let controller = FanTakeoverController(preferences: prefs, client: client)
        controller.start()
        try? await Task.sleep(for: .milliseconds(200))
        // The reply to 0 still reports an unfinished handback, so the app must keep checking status.
        client.commandReply = { _ in
            (self.status(phase: .handingBack, recovery: .restoring, record: true), nil)
        }
        client.statusValue = status(phase: .handingBack, recovery: .restoring, record: true)
        let queriesBeforeDisable = client.snapshotQueries()
        prefs.fanTakeoverEnabled = false
        try? await Task.sleep(for: .milliseconds(400))
        #expect(client.snapshotCommands().contains(0))
        if let zero = client.snapshotCommands().firstIndex(of: 0) {
            #expect(!client.snapshotCommands()[zero...].contains(where: { $0 == 1 || $0 == 2 }))
        }
        #expect(client.snapshotQueries() > queriesBeforeDisable)
        #expect(controller.statusLine == "尚未確認風扇已交還 macOS · 正在重試")

        client.commandReply = nil
        client.statusValue = status(phase: .released, record: false)
        let queriesWhilePending = client.snapshotQueries()
        try? await Task.sleep(for: .seconds(6))
        #expect(client.snapshotQueries() > queriesWhilePending)
        #expect(controller.statusLine == "風扇由 macOS 管理")
        #expect(!prefs.fanTakeoverEnabled)
    }

    @Test("D.6 Mac17,2 can turn on the switch and shows the four fields")
    func mac172() {
        let capability = FanMachineCapability.interpret(
            modelIdentifier: "Mac17,2",
            observation: .fanCount(1)
        )
        #expect(capability == .supported(fanCount: 1))
        #expect(FanTakeoverStatusText.canTurnOn(capability))
        #expect(FanTakeoverStatusText.showsFields(capability))
        let unknown = FanMachineCapability.interpret(
            modelIdentifier: "Mac99,9",
            observation: .fanCount(1)
        )
        #expect(unknown == .supported(fanCount: 1))
        #expect(FanTakeoverStatusText.canTurnOn(unknown))
    }

    @Test("D.7 allowing the helper while off registers once, leaves the switch off, and sends no level 1 or 2")
    func allowWhileOff() async {
        let prefs = preferences(enabled: false)
        let client = FakeFanHelperConnection()
        client.statusValue = status()
        let controller = FanTakeoverController(preferences: prefs, client: client)
        controller.allowHelper()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(client.registrationCount == 1)
        #expect(!prefs.fanTakeoverEnabled)
        #expect(client.snapshotQueries() >= 1)
        #expect(client.snapshotCommands().filter { $0 == 1 || $0 == 2 }.isEmpty)
        #expect(controller.sampleCount == 0)
    }

    @Test("D.8 unconfirmed recovery while off shows the unconfirmed text, and recheck only sends 0")
    func unconfirmedWhileOff() async {
        let prefs = preferences(enabled: false)
        let client = FakeFanHelperConnection()
        client.registration = .enabled
        client.statusValue = status(phase: .blocked, recovery: .unconfirmed, record: true)
        let controller = FanTakeoverController(preferences: prefs, client: client)
        await controller.refreshRegistrationAndStatus()
        #expect(controller.statusLine.contains("上次的風扇設定尚未確認還原"))
        #expect(!controller.statusLine.contains("風扇由 macOS 管理"))
        controller.recheck()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(client.snapshotCommands() == [0])

        client.statusValue = status(phase: .released, recovery: .none, record: false)
        await controller.refreshRegistrationAndStatus()
        #expect(controller.statusLine == "風扇由 macOS 管理")
    }
}
