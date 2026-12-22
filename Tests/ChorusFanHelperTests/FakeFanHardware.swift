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
final class FakeFanSMC: FanHardware {
    struct Pending {
        var fan: Int
        var value: Int
        var at: Double
    }

    let clock: FakeClock
    var fanCountValue = 1
    var modes: [Int]
    var targetsRPM: [Double]
    var actual: [Double]
    var minimum: [Double]
    var maximum: [Double]
    var temperature: Double? = 90
    var ftst = false
    var delayModel: FakeDelayModel = .cancel
    var modeDelay: Double = 0
    var pending: [Pending] = []
    var writes: [FakeWrite] = []
    var modeWriteOutcome: [Int: FanSMCWriteOutcome] = [:]
    var zeroWriteOutcome: FanSMCWriteOutcome?
    var targetWriteOutcome: FanSMCWriteOutcome?
    var modeReadFails = false
    var modeType = "ui8 "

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

    func fanCount() -> Int? { fanCountValue }

    private func read(_ values: [Double], _ fan: Int, type: String) -> FanSMCRead {
        applyPending()
        guard values.indices.contains(fan) else { return FanSMCRead(status: .missing, value: nil) }
        return FanSMCRead(status: .value, value: values[fan], dataType: type, dataSize: type == "ui8 " ? 1 : 4)
    }

    func readMode(_ fan: Int) -> FanSMCRead {
        if modeReadFails {
            applyPending()
            return FanSMCRead(status: .failed, value: nil)
        }
        return read(modes.map(Double.init), fan, type: "ui8 ")
    }

    func readTarget(_ fan: Int) -> FanSMCRead { read(targetsRPM, fan, type: "flt ") }
    func readActual(_ fan: Int) -> FanSMCRead { read(actual, fan, type: "flt ") }
    func readMinimum(_ fan: Int) -> FanSMCRead { read(minimum, fan, type: "flt ") }
    func readMaximum(_ fan: Int) -> FanSMCRead { read(maximum, fan, type: "flt ") }
    func readTemperature() -> Double? { temperature }
    func ftstPresent() -> Bool? { ftst }

    func writeMode(_ fan: Int, _ value: UInt8) -> FanSMCWriteOutcome {
        applyPending()
        let key = "F\(fan)md"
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

    func writeTarget(_ fan: Int, _ rpm: Int) -> FanSMCWriteOutcome {
        writes.append(FakeWrite(time: clock.now, key: "F\(fan)Tg", value: Double(rpm)))
        if let targetWriteOutcome { return targetWriteOutcome }
        if targetsRPM.indices.contains(fan) {
            targetsRPM[fan] = Double(rpm)
            actual[fan] = Double(rpm)
        }
        return .accepted
    }

    var modeWrites: [FakeWrite] { writes.filter { $0.key.hasSuffix("md") } }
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
    var tickets = 0

    init(fans: Int = 1) {
        smc = FakeFanSMC(clock: clock, fans: fans)
    }

    func makeService() -> FanHelperService {
        var counter = 0
        let service = FanHelperService(
            hardware: smc,
            store: store,
            clock: clock,
            thermal: thermal,
            environment: FanHelperEnvironment(model: "Mac17,2", bootSession: boot, supportedModels: ["Mac17,2"]),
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
