import ChorusCore
import Foundation
import Testing
@testable import ChorusFanHelper

@Suite("Fan helper recovery")
struct FanHelperRecoveryTests {
    private func record(boot: String? = "boot-A", version: Int = 1, model: String = "Mac17,2", fans: Int = 1) -> FanRecoveryRecord {
        FanRecoveryRecord(version: version, bootSession: boot, model: model, fanCount: fans)
    }

    /// Crash after manual mode was accepted while readback was still 0, then rebuild with the same boot.
    private func delayedCrash(
        delay: Double,
        restartAfterEffect: Bool,
        model: FakeDelayModel,
        fans: Int,
        legacy: Bool
    ) -> (endedManual: Bool, firstWriteWasZero: Bool, recordDuringObservation: Bool, rejectedDuringObservation: Bool) {
        let h = HelperHarness(fans: fans)
        h.smc.delayModel = model
        h.smc.modeDelay = delay
        let service = h.makeService()
        service.connectionOpened(1)
        _ = service.setCooling(level: 1, ticket: service.status(connection: 1).ticket, hotCelsius: 85, connection: 1)
        if restartAfterEffect {
            h.clock.advance(delay + 0.05)
        } else {
            h.clock.advance(min(0.1, delay / 2))
        }
        h.smc.applyPending()
        let writesBefore = h.smc.writes.count

        let rebuilt = h.makeService()
        rebuilt.legacyDeleteAfterTwoReads = legacy
        let first = h.smc.writes.dropFirst(writesBefore).first
        let firstZero = first?.key == "F0md" && first?.value == 0
        h.clock.advance(1, service: rebuilt)
        let recordDuring = h.store.data != nil
        let rejected = rebuilt.setCooling(level: 1, ticket: rebuilt.status(connection: 1).ticket, hotCelsius: 85, connection: 1).1 != nil
            && rebuilt.setCooling(level: 2, ticket: rebuilt.status(connection: 1).ticket, hotCelsius: 85, connection: 1).1 != nil
        h.run(rebuilt, seconds: 12)
        h.clock.advance(10, service: rebuilt)
        h.smc.applyPending()
        let manual = h.smc.modes.contains { $0 == 1 }
        return (manual, firstZero, recordDuring, rejected)
    }

    @Test("B.8 delayed mode switch plus same-boot restart writes 0 first and ends in system control")
    func delayedRestartMatrix() {
        var failures: [String] = []
        for delay in [0.2, 0.9, 3.0] {
            for after in [false, true] {
                for model in [FakeDelayModel.cancel, .residual] {
                    for fans in [1, 2] {
                        let result = delayedCrash(delay: delay, restartAfterEffect: after, model: model, fans: fans, legacy: false)
                        let label = "delay=\(delay) after=\(after) model=\(model) fans=\(fans)"
                        if !result.firstWriteWasZero { failures.append("\(label): first write was not mode 0") }
                        if result.endedManual { failures.append("\(label): fan stayed manual") }
                        if !result.recordDuringObservation { failures.append("\(label): record removed during observation") }
                        if !result.rejectedDuringObservation { failures.append("\(label): takeover accepted during observation") }
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test("B.8 reverse control: deleting after two reads of 0 leaves a delayed switch manual")
    func reverseControlFails() {
        var legacyLeftManual = 0
        for delay in [0.2, 0.9, 3.0] {
            let result = delayedCrash(delay: delay, restartAfterEffect: false, model: .residual, fans: 1, legacy: true)
            if result.endedManual { legacyLeftManual += 1 }
        }
        #expect(legacyLeftManual > 0)
    }

    @Test("B.8 residual switch during observation writes 0 again and restarts the 5 second observation")
    func residualRestartsObservation() {
        let h = HelperHarness()
        h.smc.delayModel = .residual
        h.smc.modeDelay = 3
        let service = h.makeService()
        service.connectionOpened(1)
        _ = service.setCooling(level: 1, ticket: service.status(connection: 1).ticket, hotCelsius: 85, connection: 1)
        h.clock.advance(0.2)
        let rebuilt = h.makeService()
        let zerosAtStart = h.smc.writes.filter { $0.value == 0 }.count
        h.run(rebuilt, seconds: 4)
        let zerosLater = h.smc.writes.filter { $0.value == 0 }.count
        #expect(zerosLater > zerosAtStart)
        #expect(h.store.data != nil)
        h.run(rebuilt, seconds: 6)
        h.smc.applyPending()
        #expect(h.smc.modes == [0])
        #expect(h.store.data == nil)
    }

    @Test("B.8 crash again during observation and rebuild gives the same result")
    func crashDuringObservation() {
        let h = HelperHarness()
        h.smc.delayModel = .residual
        h.smc.modeDelay = 2
        h.store.put(record())
        let first = h.makeService()
        h.run(first, seconds: 1)
        let second = h.makeService()
        h.run(second, seconds: 12)
        h.smc.applyPending()
        #expect(h.smc.modes == [0])
        #expect(h.store.data == nil)
    }

    @Test("B.8 crashes at other points in the same boot end with system control and no record")
    func otherCrashPoints() {
        for point in ["saved", "stage1", "step", "stage2", "zero"] {
            let h = HelperHarness()
            let service = h.makeService()
            service.connectionOpened(1)
            _ = service.setCooling(level: 1, ticket: service.status(connection: 1).ticket, hotCelsius: 85, connection: 1)
            switch point {
            case "saved":
                break
            case "stage1":
                h.run(service, seconds: 5)
            case "step", "stage2":
                h.run(service, seconds: 5)
                h.run(service, seconds: 61)
                _ = service.setCooling(level: 2, ticket: service.status(connection: 1).ticket, hotCelsius: 85, connection: 1)
                if point == "stage2" { h.run(service, seconds: 5) }
            default:
                h.run(service, seconds: 5)
                _ = service.setCooling(level: 0, ticket: "", hotCelsius: 85, connection: 1)
            }
            let rebuilt = h.makeService()
            h.run(rebuilt, seconds: 12)
            #expect(h.smc.modes.allSatisfy { $0 == 0 || $0 == 3 }, "\(point)")
            #expect(h.store.data == nil, "\(point)")
        }
    }

    @Test("B.9 different boot and untrusted records stay read-only and unchanged until two system reads")
    func crossBoot() {
        let variants: [(String, Data)] = [
            ("different boot", try! JSONEncoder().encode(record(boot: "boot-old"))),
            ("record without boot", try! JSONEncoder().encode(record(boot: nil))),
            ("corrupt", Data("{broken".utf8)),
            ("unknown version", try! JSONEncoder().encode(record(version: 9))),
            ("model mismatch", try! JSONEncoder().encode(record(model: "Mac99,9"))),
            ("fan count mismatch", try! JSONEncoder().encode(record(fans: 2))),
        ]
        for (name, bytes) in variants {
            for mode in [1, 0] {
                let h = HelperHarness()
                h.store.data = bytes
                h.smc.modes = [mode]
                let service = h.makeService()
                if mode == 1 {
                    #expect(service.status(connection: 1).recovery == .unconfirmed, "\(name)")
                    #expect(h.store.data == bytes, "\(name)")
                    _ = service.setCooling(level: 1, ticket: service.status(connection: 1).ticket, hotCelsius: 85, connection: 1)
                    _ = service.setCooling(level: 0, ticket: "", hotCelsius: 85, connection: 1)
                    service.connectionOpened(1)
                    service.connectionClosed(1)
                    service.willSleep()
                    service.didWake()
                    service.terminate()
                    h.run(service, seconds: 600)
                    let again = h.makeService()
                    h.run(again, seconds: 5)
                    #expect(h.smc.writes.isEmpty, "\(name)")
                    #expect(h.store.data == bytes, "\(name)")
                    #expect(again.status(connection: 1).recovery == .unconfirmed, "\(name)")
                } else {
                    h.run(service, seconds: 2)
                    #expect(h.smc.writes.isEmpty, "\(name)")
                    #expect(h.store.data == nil, "\(name)")
                    #expect(service.status(connection: 1).recovery == .none, "\(name)")
                }
            }
        }

        var missingSystemBoot = HelperHarness()
        missingSystemBoot.boot = nil
        missingSystemBoot.store.put(record())
        missingSystemBoot.smc.modes = [1]
        let svc = missingSystemBoot.makeService()
        #expect(svc.status(connection: 1).recovery == .unconfirmed)
        #expect(missingSystemBoot.smc.writes.isEmpty)
    }

    @Test("B.9 one system read followed by manual keeps the record; read failure keeps it")
    func oneRoundIsNotEnough() {
        let h = HelperHarness(fans: 2)
        let bytes = try! JSONEncoder().encode(record(boot: "old", fans: 2))
        h.store.data = bytes
        h.smc.modes = [0, 1]
        let service = h.makeService()
        h.run(service, seconds: 3)
        #expect(h.store.data == bytes)
        h.smc.modes = [0, 0]
        // First periodic read at 60 seconds sees one round of system control.
        h.run(service, seconds: 57.5)
        #expect(h.store.data == bytes)
        h.smc.modes = [0, 1]
        h.run(service, seconds: 1.2)
        #expect(h.store.data == bytes)
        h.smc.modeReadFails = true
        h.smc.modes = [0, 0]
        h.run(service, seconds: 120)
        #expect(h.store.data == bytes)
        #expect(h.smc.writes.isEmpty)
    }

    @Test("B.9 failed deletion keeps the blocked state until a later deletion succeeds")
    func deleteFailure() {
        let h = HelperHarness()
        h.store.put(record(boot: "old"))
        h.store.failDelete = true
        h.smc.modes = [0]
        let service = h.makeService()
        h.run(service, seconds: 3)
        #expect(service.status(connection: 1).recovery == .unconfirmed)
        #expect(h.store.data != nil)
        h.store.failDelete = false
        h.run(service, seconds: 62)
        #expect(h.store.data == nil)
        #expect(service.status(connection: 1).recovery == .none)
        #expect(h.smc.writes.isEmpty)
    }

    @Test("Restart with no mode key writes nothing and keeps the recovery record until the key returns")
    func restartWithoutModeKeyKeepsRecord() {
        let h = HelperHarness()
        h.store.put(record())
        h.smc.modes = [1]
        h.smc.modeSuffix = ""
        let service = h.makeService()
        #expect(h.smc.keyState.modeSuffix == nil)
        h.run(service, seconds: 2)
        #expect(h.smc.writes.isEmpty)
        #expect(h.store.data != nil)
        #expect(h.smc.modes == [1])

        h.smc.modeSuffix = "md"
        h.run(service, seconds: 70)
        #expect(h.smc.modes == [0])
        #expect(h.store.data == nil)
    }
}

@Suite("Fan helper write packets")
struct FanSMCPacketTests {
    @Test("C mode and target packets match all 80 bytes")
    func packets() {
        let mode = FanSMCPacket.encodeWrite(key: "F0md", modeSuffix: "md", dataSize: 1, dataType: "ui8 ", payload: [1])!
        var expectedMode = [UInt8](repeating: 0, count: 80)
        let modeKey = Array("F0md".utf8)
        expectedMode[0] = modeKey[3]
        expectedMode[1] = modeKey[2]
        expectedMode[2] = modeKey[1]
        expectedMode[3] = modeKey[0]
        expectedMode[28] = 1
        let type = Array("ui8 ".utf8)
        expectedMode[32] = type[3]
        expectedMode[33] = type[2]
        expectedMode[34] = type[1]
        expectedMode[35] = type[0]
        expectedMode[42] = 6
        expectedMode[48] = 1
        #expect(mode == expectedMode)

        let payload = FanSMCPacket.targetPayload(rpm: 4857, dataType: "flt ", dataSize: 4)!
        let target = FanSMCPacket.encodeWrite(key: "F0Tg", modeSuffix: "md", dataSize: 4, dataType: "flt ", payload: payload)!
        var expectedTarget = [UInt8](repeating: 0, count: 80)
        let targetKey = Array("F0Tg".utf8)
        expectedTarget[0] = targetKey[3]
        expectedTarget[1] = targetKey[2]
        expectedTarget[2] = targetKey[1]
        expectedTarget[3] = targetKey[0]
        expectedTarget[28] = 4
        let flt = Array("flt ".utf8)
        expectedTarget[32] = flt[3]
        expectedTarget[33] = flt[2]
        expectedTarget[34] = flt[1]
        expectedTarget[35] = flt[0]
        expectedTarget[42] = 6
        let bits = Float(4857).bitPattern.littleEndian
        expectedTarget[48] = UInt8(bits & 0xFF)
        expectedTarget[49] = UInt8((bits >> 8) & 0xFF)
        expectedTarget[50] = UInt8((bits >> 16) & 0xFF)
        expectedTarget[51] = UInt8((bits >> 24) & 0xFF)
        #expect(target == expectedTarget)
        #expect(Float(bitPattern: bits) == 4857)
    }

    @Test("C Ftst and unrelated keys cannot be encoded; type or size mismatch produces no payload")
    func restrictions() {
        #expect(FanSMCPacket.encodeWrite(key: "Ftst", modeSuffix: "md", dataSize: 1, dataType: "ui8 ", payload: [1]) == nil)
        #expect(FanSMCPacket.encodeWrite(key: "F0Md", modeSuffix: "md", dataSize: 1, dataType: "ui8 ", payload: [1]) == nil)
        #expect(FanSMCPacket.encodeWrite(key: "F0Mo", modeSuffix: "Mo", dataSize: 1, dataType: "ui8 ", payload: [1]) == nil)
        #expect(FanSMCPacket.encodeWrite(key: "F0Md", modeSuffix: "Md", dataSize: 1, dataType: "ui8 ", payload: [1]) != nil)
        #expect(!FanSMCPacket.isAllowedWriteKey("Ftst", modeSuffix: "md"))
        #expect(!FanSMCPacket.isAllowedWriteKey("F0Mo", modeSuffix: "Md"))
        #expect(FanSMCPacket.modePayload(value: 1, dataType: "flt ", dataSize: 4) == nil)
        #expect(FanSMCPacket.modePayload(value: 1, dataType: "ui8 ", dataSize: 2) == nil)
        #expect(FanSMCPacket.targetPayload(rpm: 4857, dataType: "ui8 ", dataSize: 1) == nil)
        #expect(FanSMCPacket.modePayload(value: 2, dataType: "ui8 ", dataSize: 1) == nil)
    }

    @Test("The read-only SMC client keeps its read commands")
    func requirements() {
        // Release/Debug fan helper constants are checked in ChorusCore FanHelperXPCTests.
        #expect(SMCCommand.allCases.map(\.rawValue).sorted() == [5, 8, 9])
    }
}
