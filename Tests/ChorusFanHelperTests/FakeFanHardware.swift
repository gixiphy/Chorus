import ChorusCore
import Foundation
@testable import ChorusFanHelper

final class FakeClock: FanHelperClock {
    var now: Double = 1_000
    func advance(_ seconds: Double, service: FanHelperService? = nil, step: Double = 0.1) {
        let end = now + seconds
        while now < end - 1e-9 {
            now = min(end, now + step)
            service?.tick()
        }
    }
}

final class FakeThermal: FanThermalReading {
    var level: FanThermalLevel = .nominal
    func thermalLevel() -> FanThermalLevel { level }
}

enum FakeDelayModel {
    case cancel
    case residual
}

struct FakeWrite: Equatable {
    var time: Double
    var key: String
    var value: Double
}

/// Fake SMC shared by rebuilt services. Pending mode changes survive service recreation.
/// Key selection does not: `HelperHarness.makeService` clears it, matching a helper restart.
final class FakeFanSMC: FanHardware {
    struct Pending {
        var fan: Int
        var value: Int
        var at: Double
    }

    let clock: FakeClock
    let keyState = FanKeySelectionState()
    var fanCountValue = 1
    var modes: [Int]
    var targetsRPM: [Double]
    var actual: [Double]
    var minimum: [Double]
    var maximum: [Double]
    var temperature: Double? = 90
    /// Keys that exist. Defaults match a machine with `TCMb` and `F<n>md`.
    var temperatureKeys: Set<String> = ["TCMb"]
    var modeSuffix = "md"
    var ftst = false
    var ftstReadFails = false
    var temperatureReadFails = false
    var fanCountReadFails = false
    var delayModel: FakeDelayModel = .cancel
    var modeDelay: Double = 0
    var pending: [Pending] = []
    var writes: [FakeWrite] = []
    var modeWriteOutcome: [Int: FanSMCWriteOutcome] = [:]
    var zeroWriteOutcome: FanSMCWriteOutcome?
    var targetWriteOutcome: FanSMCWriteOutcome?
    var modeReadFails = false
    var modeReadFailsFor: Set<Int> = []
    var modeType = "ui8 "
    private(set) var keysRead: [String] = []

    init(clock: FakeClock, fans: Int = 1) {
        self.clock = clock
        fanCountValue = fans
        modes = Array(repeating: 0, count: fans)
        targetsRPM = Array(repeating: 2_500, count: fans)
        actual = Array(repeating: 2_500, count: fans)
        minimum = Array(repeating: 2_317, count: fans)
        maximum = Array(repeating: 6_550, count: fans)
    }

    func applyPending() {
        let due = pending.filter { $0.at <= clock.now }.sorted { $0.at < $1.at }
        pending.removeAll { $0.at <= clock.now }
        for item in due where modes.indices.contains(item.fan) {
            modes[item.fan] = item.value
        }
    }

    func readKey(_ name: String) -> FanSMCRead {
        keysRead.append(name)
        applyPending()
        if name == "FNum" {
            if fanCountReadFails { return FanSMCRead(status: .failed, value: nil) }
            return FanSMCRead(status: .value, value: Double(fanCountValue), dataType: "ui8 ", dataSize: 1)
        }
        if name == "Ftst" {
            if ftstReadFails { return FanSMCRead(status: .failed, value: nil) }
            if ftst { return FanSMCRead(status: .value, value: 1, dataType: "ui8 ", dataSize: 1) }
            return FanSMCRead(status: .missing, value: nil)
        }
        if name == "TCMb" || name == "TC0P" {
            guard temperatureKeys.contains(name) else { return FanSMCRead(status: .missing, value: nil) }
            if temperatureReadFails { return FanSMCRead(status: .failed, value: nil) }
            guard let temperature else { return FanSMCRead(status: .failed, value: nil) }
            return FanSMCRead(status: .value, value: temperature, dataType: "sp78", dataSize: 2)
        }
        if name.count == 4, name.first == "F", let fan = Int(String(name.dropFirst().prefix(1))) {
            let suffix = String(name.dropFirst(2))
            if suffix == "md" || suffix == "Md" {
                guard suffix == modeSuffix, modes.indices.contains(fan) else {
                    return FanSMCRead(status: .missing, value: nil)
                }
                if modeReadFails || modeReadFailsFor.contains(fan) {
                    return FanSMCRead(status: .failed, value: nil)
                }
                return FanSMCRead(status: .value, value: Double(modes[fan]), dataType: "ui8 ", dataSize: 1)
            }
            if suffix == "Tg" { return number(targetsRPM, fan, type: "flt ") }
            if suffix == "Ac" { return number(actual, fan, type: "flt ") }
            if suffix == "Mn" { return number(minimum, fan, type: "flt ") }
            if suffix == "Mx" { return number(maximum, fan, type: "flt ") }
        }
        return FanSMCRead(status: .missing, value: nil)
    }

    private func number(_ values: [Double], _ fan: Int, type: String) -> FanSMCRead {
        guard values.indices.contains(fan) else { return FanSMCRead(status: .missing, value: nil) }
        return FanSMCRead(status: .value, value: values[fan], dataType: type, dataSize: 4)
    }

    func writeSelectedMode(fan: Int, suffix: String, value: UInt8) -> FanSMCWriteOutcome {
        // A write with no selected suffix is refused by the shared `writeMode`. This path records the selected key only.
        guard suffix == "md" || suffix == "Md", suffix == modeSuffix else { return .disallowedKey }
        applyPending()
        let key = "F\(fan)\(suffix)"
        writes.append(FakeWrite(time: clock.now, key: key, value: Double(value)))
        if value == 0, let zeroWriteOutcome { return zeroWriteOutcome }
        if value == 1, let outcome = modeWriteOutcome[fan] { return outcome }
        if modeDelay > 0 {
            if value == 0 {
                switch delayModel {
                case .cancel:
                    pending.removeAll { $0.fan == fan }
                    modes[fan] = 0
                case .residual:
                    modes[fan] = 0
                }
            } else {
                pending.append(Pending(fan: fan, value: Int(value), at: clock.now + modeDelay))
            }
        } else {
            if value == 0, delayModel == .cancel {
                pending.removeAll { $0.fan == fan }
            }
            modes[fan] = Int(value)
        }
        return .accepted
    }

    func writeSelectedTarget(fan: Int, rpm: Int, modeSuffix: String) -> FanSMCWriteOutcome {
        guard modeSuffix == "md" || modeSuffix == "Md" else { return .disallowedKey }
        writes.append(FakeWrite(time: clock.now, key: "F\(fan)Tg", value: Double(rpm)))
        if let targetWriteOutcome { return targetWriteOutcome }
        if targetsRPM.indices.contains(fan) {
            targetsRPM[fan] = Double(rpm)
            actual[fan] = Double(rpm)
        }
        return .accepted
    }

    var modeWrites: [FakeWrite] { writes.filter { $0.key.hasSuffix("md") || $0.key.hasSuffix("Md") } }
}

final class MemoryRecoveryStore: FanRecoveryStoring {
    var data: Data?
    var failSave = false
    var failDelete = false
    var leaveTemporaryOnFailure = false

    func load() -> FanRecoveryLoad {
        guard let data else { return .absent }
        guard let record = try? JSONDecoder().decode(FanRecoveryRecord.self, from: data) else {
            return .unreadable(bytes: data)
        }
        return .record(record, bytes: data)
    }

    func save(_ record: FanRecoveryRecord) -> Bool {
        if failSave {
            if leaveTemporaryOnFailure { data = Data("partial".utf8) }
            return false
        }
        data = try? JSONEncoder().encode(record)
        return data != nil
    }

    func delete() -> Bool {
        if failDelete { return false }
        data = nil
        return true
    }

    func rawBytes() -> Data? { data }

    func put(_ record: FanRecoveryRecord) {
        data = try? JSONEncoder().encode(record)
    }
}

struct HelperHarness {
    let clock = FakeClock()
    let thermal = FakeThermal()
    let smc: FakeFanSMC
    let store = MemoryRecoveryStore()
    var boot: String? = "boot-A"
    var model: String? = "Mac17,2"
    var tickets = 0

    init(fans: Int = 1) {
        smc = FakeFanSMC(clock: clock, fans: fans)
    }

    func makeService() -> FanHelperService {
        // A restarted helper has not selected keys yet. The fake SMC object itself survives.
        smc.keyState.reset()
        var counter = 0
        let service = FanHelperService(
            hardware: smc,
            store: store,
            clock: clock,
            thermal: thermal,
            environment: FanHelperEnvironment(model: model, bootSession: boot),
            makeTicket: {
                counter += 1
                return "ticket-\(counter)-\(UUID().uuidString)"
            }
        )
        service.start()
        return service
    }

    func run(_ service: FanHelperService, seconds: Double, step: Double = 0.1) {
        clock.advance(seconds, service: service, step: step)
    }
}
