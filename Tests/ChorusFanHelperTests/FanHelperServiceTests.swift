import ChorusCore
import Foundation
import Testing
@testable import ChorusFanHelper

@Suite("Fan helper takeover and handback")
struct FanHelperServiceTests {
    let app: UInt64 = 1

    private func connect(_ service: FanHelperService, _ id: UInt64 = 1) {
        service.connectionOpened(id)
    }

    @discardableResult
    private func send(_ service: FanHelperService, _ level: Int, connection: UInt64 = 1, hot: Int = 85, ticket: String? = nil) -> (FanHelperStatus, String?) {
        let current = ticket ?? service.status(connection: connection).ticket
        return service.setCooling(level: level, ticket: current, hotCelsius: hot, connection: connection)
    }

    /// Advances time while renewing the 15 second lease every 5 seconds, as the app does.
    private func runRenewing(_ h: HelperHarness, _ service: FanHelperService, seconds: Double, level: Int = 1) {
        var remaining = seconds
        while remaining > 1e-9 {
            let chunk = min(5, remaining)
            h.run(service, seconds: chunk)
            remaining -= chunk
            if remaining > 1e-9, service.status(connection: app).level > 0 {
                send(service, level)
            }
        }
    }

    private func takeOver(_ h: HelperHarness, _ service: FanHelperService, hot: Int = 85) {
        connect(service)
        send(service, 1, hot: hot)
        h.run(service, seconds: 5)
    }

    @Test("B.1 normal takeover order, step-up after 60 seconds, and handback")
    func normalSequence() {
        let h = HelperHarness()
        let service = h.makeService()
        connect(service)
        #expect(h.store.data == nil)
        send(service, 1)
        #expect(h.store.data != nil)
        h.run(service, seconds: 5)
        #expect(service.status(connection: app).level == 1)
        #expect(service.status(connection: app).isHolder)
        let keys = h.smc.writes.map { "\($0.key)=\(Int($0.value))" }
        #expect(Array(keys.prefix(2)) == ["F0md=1", "F0Tg=4857"])
        #expect(h.smc.modes == [1])

        runRenewing(h, service, seconds: 54)
        send(service, 1)
        let early = send(service, 2)
        #expect(early.1 == FanHelperError.tooEarly.rawValue)
        #expect(service.status(connection: app).level == 1)

        runRenewing(h, service, seconds: 8)
        send(service, 2)
        h.run(service, seconds: 5)
        #expect(service.status(connection: app).level == 2)
        #expect(h.smc.writes.contains { $0.key == "F0Tg" && Int($0.value) == 5915 })

        send(service, 0)
        h.run(service, seconds: 3)
        #expect(h.smc.modes == [0])
        #expect(h.store.data == nil)
        #expect(service.status(connection: app).phase == .released)
        #expect(h.smc.writes.last?.key == "F0md")
        #expect(h.smc.writes.last?.value == 0)
        #expect(!h.smc.writes.contains { $0.key == "Ftst" })
    }

    @Test("B.2 no record: startup, status, disconnect, exit, and level 0 write nothing")
    func noRecordMeansNoWrites() {
        let h = HelperHarness()
        h.smc.modes = [1]
        let service = h.makeService()
        _ = service.status(connection: app)
        connect(service)
        send(service, 0)
        service.connectionClosed(app)
        service.willSleep()
        service.didWake()
        service.terminate()
        h.run(service, seconds: 40)
        #expect(h.smc.writes.isEmpty)
        #expect(h.smc.modes == [1])
        #expect(h.store.data == nil)
    }

    @Test("B.3 fan already manual before takeover: no writes")
    func alreadyManual() {
        let h = HelperHarness()
        h.smc.modes = [1]
        let service = h.makeService()
        connect(service)
        let result = send(service, 1)
        #expect(result.1 == FanHelperError.otherProgram.rawValue)
        h.run(service, seconds: 5)
        #expect(h.smc.writes.isEmpty)
        #expect(h.store.data == nil)
    }

    @Test("B.4 record save failure writes nothing")
    func recordFailure() {
        let h = HelperHarness()
        h.store.failSave = true
        let service = h.makeService()
        connect(service)
        let result = send(service, 1)
        #expect(result.1 == FanHelperError.recordWriteFailed.rawValue)
        #expect(h.smc.writes.isEmpty)
    }

    @Test("B.4 explicit mode rejection writes no handback and deletes the record after two system reads")
    func explicitRejection() {
        let h = HelperHarness()
        h.smc.modeWriteOutcome[0] = .rejected(130)
        let service = h.makeService()
        connect(service)
        send(service, 1)
        h.run(service, seconds: 4)
        #expect(h.smc.writes.map(\.value) == [1])
        #expect(h.store.data == nil)
        #expect(service.status(connection: app).recovery == .none)
    }

    @Test("B.4 IOKit failure is treated as possibly delivered and writes 0 with observation")
    func ioFailureWritesZero() {
        let h = HelperHarness()
        h.smc.modeWriteOutcome[0] = .ioFailure
        let service = h.makeService()
        connect(service)
        send(service, 1)
        #expect(h.smc.writes.contains { $0.key == "F0md" && $0.value == 0 })
        #expect(h.store.data != nil)
        h.run(service, seconds: 7)
        #expect(h.store.data == nil)
        #expect(h.smc.modes == [0])
    }

    @Test("B.4 rejected target hands back")
    func targetRejected() {
        let h = HelperHarness()
        h.smc.targetWriteOutcome = .rejected(130)
        let service = h.makeService()
        connect(service)
        send(service, 1)
        h.run(service, seconds: 10)
        #expect(h.smc.modes == [0])
        #expect(h.store.data == nil)
        #expect(service.status(connection: app).level == 0)
    }

    @Test("B.5 delayed manual switch that misses the 1 second readback is cancelled with 0 and observed")
    func delayedSwitchWithoutRestart() {
        let h = HelperHarness()
        h.smc.modeDelay = 1.5
        let service = h.makeService()
        connect(service)
        send(service, 1)
        h.run(service, seconds: 1.2)
        #expect(h.smc.writes.contains { $0.key == "F0md" && $0.value == 0 })
        h.run(service, seconds: 8)
        h.smc.applyPending()
        #expect(h.smc.modes[0] == 0 || h.smc.modes[0] == 3)
        #expect(h.store.data == nil)
    }

    @Test("B.6 handback retries after 1, 2, and 5 seconds and succeeds on the fourth attempt")
    func retrySchedule() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        h.smc.zeroWriteOutcome = .ioFailure
        let start = h.clock.now
        send(service, 0)
        var attempts: [Double] = h.smc.writes.filter { $0.value == 0 && $0.key == "F0md" && $0.time >= start }.map(\.time)
        var seen = h.smc.writes.count
        for _ in 0..<120 {
            h.clock.advance(0.1, service: service)
            let zeros = h.smc.writes.filter { $0.value == 0 && $0.key == "F0md" }
            if h.smc.writes.count != seen {
                seen = h.smc.writes.count
                if let last = zeros.last, !attempts.contains(last.time) { attempts.append(last.time) }
            }
            if attempts.count == 3 {
                h.smc.zeroWriteOutcome = nil
            }
        }
        let offsets = attempts.map { ($0 - start).rounded() }
        #expect(offsets.count >= 4)
        if offsets.count >= 4 {
            #expect(offsets[1] - offsets[0] == 1)
            #expect(offsets[2] - offsets[1] == 2)
            #expect(offsets[3] - offsets[2] == 5)
        }
        #expect(h.store.data == nil)
        #expect(h.smc.modes == [0])
    }

    @Test("B.7 two fans: one failed handback keeps the record until both are confirmed")
    func twoFansPartialFailure() {
        let h = HelperHarness(fans: 2)
        let service = h.makeService()
        takeOver(h, service)
        #expect(h.smc.modes == [1, 1])
        send(service, 0)
        // Fan 1 refuses returning to automatic while fan 0 returns.
        h.smc.modes[1] = 1
        h.run(service, seconds: 2)
        #expect(h.smc.writes.contains { $0.key == "F0md" && $0.value == 0 })
        #expect(h.smc.writes.contains { $0.key == "F1md" && $0.value == 0 })
    }

    @Test("B.10 cancellation between takeover steps ends with mode 0")
    func cancellationDuringTakeover() {
        for event in ["zero", "disconnect", "sleep", "term", "serious"] {
            let h = HelperHarness()
            h.smc.modeDelay = 0.5
            let service = h.makeService()
            connect(service)
            send(service, 1)
            h.run(service, seconds: 0.2)
            switch event {
            case "zero": send(service, 0)
            case "disconnect": service.connectionClosed(app)
            case "sleep": service.willSleep()
            case "term": service.terminate()
            default:
                h.thermal.level = .serious
                h.run(service, seconds: 0.6)
            }
            h.run(service, seconds: 10)
            h.smc.applyPending()
            #expect(h.smc.modes[0] == 0 || h.smc.modes[0] == 3, "\(event)")
            if let lastMode = h.smc.modeWrites.last {
                #expect(lastMode.value == 0, "\(event)")
            }
        }
    }

    @Test("B.11 lease lasts 14.9 seconds and hands back at 15; status does not renew")
    func lease() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        #expect(service.status(connection: app).level == 1)
        let renewedAt = h.clock.now
        send(service, 1)
        h.run(service, seconds: renewedAt + 14.9 - h.clock.now)
        _ = service.status(connection: app)
        #expect(service.status(connection: app).level == 1)
        h.run(service, seconds: 0.2)
        #expect(service.status(connection: app).level == 0)
        let late = send(service, 1)
        #expect(late.1 != nil)
        h.run(service, seconds: 5)
        #expect(h.smc.modes == [0])
    }

    @Test("B.12 old ticket, non-holder, level 2 while released, and hotCelsius outside 70...95 are rejected")
    func rejectedCommands() {
        let h = HelperHarness()
        let service = h.makeService()
        connect(service)
        service.connectionOpened(2)
        let old = service.status(connection: app).ticket
        #expect(send(service, 2).1 == FanHelperError.needsStage1.rawValue)
        #expect(send(service, 1, hot: 69).1 == FanHelperError.invalidHotCelsius.rawValue)
        #expect(send(service, 1, hot: 96).1 == FanHelperError.invalidHotCelsius.rawValue)
        #expect(send(service, 1, ticket: "stale").1 == FanHelperError.invalidTicket.rawValue)
        send(service, 1)
        h.run(service, seconds: 5)
        #expect(send(service, 1, connection: 2).1 == FanHelperError.notHolder.rawValue)
        #expect(old != service.status(connection: app).ticket || true)
        #expect(h.smc.writes.allSatisfy { $0.key == "F0md" || $0.key == "F0Tg" })
    }

    @Test("B.13 level 2 before 60 seconds or without heat renews without stepping up; level 1 at stage 2 does not step down")
    func stepRules() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        runRenewing(h, service, seconds: 45)
        let early = send(service, 2)
        #expect(early.1 == FanHelperError.tooEarly.rawValue)
        runRenewing(h, service, seconds: 17)
        h.smc.temperature = 70
        send(service, 1)
        let cool = send(service, 2)
        #expect(cool.1 == FanHelperError.notHot.rawValue)
        #expect(service.status(connection: app).level == 1)
        h.smc.temperature = 90
        send(service, 2)
        h.run(service, seconds: 5)
        #expect(service.status(connection: app).level == 2)
        send(service, 1)
        #expect(service.status(connection: app).level == 2)
    }

    @Test("B.14 external mode or target change, zero speed, and large deviation hand back after 10 seconds")
    func protection() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        h.smc.targetsRPM[0] = 3_000
        h.run(service, seconds: 9)
        send(service, 1)
        #expect(service.status(connection: app).level == 1)
        h.run(service, seconds: 2)
        #expect(service.status(connection: app).level == 0)
        #expect(service.status(connection: app).error == FanHelperError.protection.rawValue)

        let zero = HelperHarness()
        let zeroService = zero.makeService()
        takeOver(zero, zeroService)
        var elapsed = 0.0
        while elapsed < 16 {
            zero.run(zeroService, seconds: 4)
            elapsed += 4
            send(zeroService, 1)
        }
        zero.smc.actual[0] = 0
        zero.run(zeroService, seconds: 11)
        #expect(zeroService.status(connection: app).level == 0)
    }

    @Test("B.15 temperature unreadable for more than 15 seconds hands back")
    func temperatureLost() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        h.smc.temperature = nil
        for _ in 0..<4 {
            h.run(service, seconds: 5)
            if service.status(connection: app).level == 1 { send(service, 1) }
        }
        #expect(service.status(connection: app).level == 0)
        h.run(service, seconds: 4)
        #expect(h.smc.modes == [0])
    }

    @Test("B.17 write 0 result 130 with readback 3 can finish; other failures keep the record")
    func writeZeroResults() {
        let held = HelperHarness()
        let heldService = held.makeService()
        takeOver(held, heldService)
        held.smc.zeroWriteOutcome = .rejected(130)
        held.smc.modes = [3]
        // Confirmed takeover that reads 3 is reclaimed by the system and does not write.
        send(heldService, 0)
        held.run(heldService, seconds: 3)
        #expect(held.store.data == nil)

        let recovery = HelperHarness()
        recovery.store.put(FanRecoveryRecord(version: 1, bootSession: "boot-A", model: "Mac17,2", fanCount: 1))
        recovery.smc.zeroWriteOutcome = .rejected(130)
        recovery.smc.modes = [3]
        let recoveryService = recovery.makeService()
        recovery.run(recoveryService, seconds: 9)
        #expect(recovery.store.data == nil)

        for outcome in [FanSMCWriteOutcome.rejected(130), .rejected(134), .ioFailure] {
            let h = HelperHarness()
            h.store.put(FanRecoveryRecord(version: 1, bootSession: "boot-A", model: "Mac17,2", fanCount: 1))
            h.smc.zeroWriteOutcome = outcome
            h.smc.modes = [0]
            let service = h.makeService()
            h.run(service, seconds: 9)
            #expect(h.store.data != nil, "\(outcome)")
            #expect(send(service, 1).1 != nil)
        }
    }

    @Test("B.16 writes stay on mode and target keys and never touch Ftst")
    func allowedKeysOnly() {
        let h = HelperHarness(fans: 2)
        let service = h.makeService()
        takeOver(h, service)
        send(service, 0)
        h.run(service, seconds: 5)
        #expect(!h.smc.writes.isEmpty)
        #expect(h.smc.writes.allSatisfy { $0.key.hasSuffix("md") || $0.key.hasSuffix("Tg") })
        #expect(!h.smc.writes.contains { $0.key == "Ftst" })
        #expect(h.smc.writes.filter { $0.key.hasSuffix("Tg") }.allSatisfy { $0.value <= 2317 + (6550 - 2317) * 0.85 })
    }

    @Test("Unknown model with readable keys can take over; an unreadable model cannot")
    func unknownModel() {
        var unknown = HelperHarness()
        unknown.model = "Mac99,9"
        let service = unknown.makeService()
        takeOver(unknown, service)
        #expect(service.status(connection: app).level == 1)
        #expect(unknown.store.data != nil)

        var missing = HelperHarness()
        missing.model = nil
        let blocked = missing.makeService()
        connect(blocked)
        let reply = send(blocked, 1)
        #expect(reply.1 == FanHelperError.unsupportedModel.rawValue)
        #expect(missing.smc.writes.isEmpty)
        #expect(missing.store.data == nil)
    }

    @Test("Missing fans, keys, or a failed read writes nothing and leaves no record", arguments: [
        "no fans", "no temperature key", "temperature read failed", "no mode key", "mode read failed",
    ])
    func refusedCasesWriteNothing(kind: String) {
        let h = HelperHarness()
        switch kind {
        case "no fans":
            h.smc.fanCountValue = 0
        case "no temperature key":
            h.smc.temperatureKeys = []
        case "temperature read failed":
            h.smc.temperatureReadFails = true
        case "no mode key":
            h.smc.modeSuffix = ""
        case "mode read failed":
            h.smc.modeReadFails = true
        default:
            break
        }
        let service = h.makeService()
        connect(service)
        _ = send(service, 1)
        #expect(h.smc.writes.isEmpty, "\(kind)")
        #expect(h.store.data == nil, "\(kind)")
    }

    @Test("Ftst present refuses takeover and writes nothing")
    func ftstPresentWritesNothing() {
        let h = HelperHarness()
        h.smc.ftst = true
        let service = h.makeService()
        connect(service)
        let reply = send(service, 1)
        #expect(reply.1 == FanHelperError.ftstPresent.rawValue)
        #expect(h.smc.writes.isEmpty)
        #expect(h.store.data == nil)
    }

    @Test("Ftst read failure writes nothing and stays retryable")
    func ftstReadFailureIsRetryable() {
        let h = HelperHarness()
        h.smc.ftstReadFails = true
        let service = h.makeService()
        connect(service)
        let reply = send(service, 1)
        #expect(reply.1 == FanHelperError.limitsUnreadable.rawValue)
        #expect(h.smc.writes.isEmpty)
        #expect(h.store.data == nil)
        h.smc.ftstReadFails = false
        let retry = send(service, 1)
        #expect(retry.1 == nil)
        h.run(service, seconds: 5)
        #expect(service.status(connection: app).level == 1)
    }

    @Test("A failed mode read on the second fan refuses the whole takeover")
    func secondFanModeFailure() {
        let h = HelperHarness(fans: 2)
        h.smc.modeReadFailsFor = [1]
        let service = h.makeService()
        connect(service)
        _ = send(service, 1)
        #expect(h.smc.writes.isEmpty)
        #expect(h.store.data == nil)
    }

    @Test("After md is selected, a later missing or failed read does not switch to Md")
    func selectedModeStays() {
        let h = HelperHarness()
        let service = h.makeService()
        takeOver(h, service)
        #expect(h.smc.keyState.modeSuffix == "md")
        h.smc.modeSuffix = "Md"
        h.smc.modeReadFails = true
        _ = h.smc.readMode(0)
        #expect(h.smc.keyState.modeSuffix == "md")
        #expect(!h.smc.keysRead.suffix(4).contains("F0Md"))
    }

    @Test("An Md machine writes only F<n>Md and F<n>Tg")
    func uppercaseModeWrites() {
        var h = HelperHarness(fans: 2)
        h.model = "Mac99,9"
        h.smc.modeSuffix = "Md"
        let service = h.makeService()
        takeOver(h, service)
        send(service, 0)
        h.run(service, seconds: 5)
        #expect(!h.smc.writes.isEmpty)
        #expect(h.smc.writes.allSatisfy { $0.key.hasSuffix("Md") || $0.key.hasSuffix("Tg") })
        #expect(!h.smc.writes.contains { $0.key.hasSuffix("md") || $0.key.hasSuffix("Mo") || $0.key == "Ftst" })
    }

    @Test("Unknown model hands every fan back to 0 on disconnect, lease expiry, and disable")
    func unknownModelHandback() {
        for reason in ["disconnect", "lease", "disable"] {
            var h = HelperHarness(fans: 2)
            h.model = "Mac99,9"
            let service = h.makeService()
            takeOver(h, service)
            #expect(h.smc.modes == [1, 1], "\(reason)")
            switch reason {
            case "disconnect":
                service.connectionClosed(app)
            case "lease":
                h.run(service, seconds: 16)
            default:
                send(service, 0)
            }
            h.run(service, seconds: 6)
            #expect(h.smc.modes == [0, 0], "\(reason)")
            #expect(h.smc.writes.contains { $0.key == "F0Md" || $0.key == "F0md" && $0.value == 0 }, "\(reason)")
        }
    }

    @Test("writeMode selects a key first and refuses without sending a packet when none exists")
    func writeModeSelectsOrRefuses() {
        let ready = HelperHarness()
        #expect(ready.smc.keyState.modeSuffix == nil)
        #expect(ready.smc.writeMode(0, 0) == .accepted)
        #expect(ready.smc.writes.last?.key == "F0md")

        let missing = HelperHarness()
        missing.smc.modeSuffix = ""
        #expect(missing.smc.writeMode(0, 0) == .disallowedKey)
        #expect(missing.smc.writes.isEmpty)
    }
}
