import ChorusCore
import Foundation
import Testing
@testable import Chorus

private final class FakeSMCTransport: SMCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [[UInt8]] = []
    private(set) var closeCount = 0
    var handler: (@Sendable ([UInt8]) -> [UInt8]?)?

    func call(_ input: [UInt8]) -> [UInt8]? {
        lock.lock()
        calls.append(input)
        let handler = self.handler
        lock.unlock()
        return handler?(input)
    }

    func close() {
        lock.lock()
        closeCount += 1
        lock.unlock()
    }

    func commandsUsed() -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        return calls.compactMap { $0.count > 42 ? $0[42] : nil }
    }
}

private enum Fixture {
    static func response(
        key: SMCKey = SMCKey("    "),
        dataSize: UInt32 = 0,
        dataType: SMCKey = SMCKey("    "),
        result: UInt8 = 0,
        data8: UInt8 = 0,
        data32: UInt32 = 0,
        payload: [UInt8] = []
    ) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 80)
        writeUInt32LE(key.rawValue, to: &bytes, at: 0)
        writeUInt32LE(dataSize, to: &bytes, at: 28)
        writeUInt32LE(dataType.rawValue, to: &bytes, at: 32)
        bytes[40] = result
        bytes[42] = data8
        writeUInt32LE(data32, to: &bytes, at: 44)
        for (index, value) in payload.prefix(32).enumerated() {
            bytes[48 + index] = value
        }
        return bytes
    }

    static func writeUInt32LE(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        let le = value.littleEndian
        bytes[offset] = UInt8(le & 0xFF)
        bytes[offset + 1] = UInt8((le >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((le >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((le >> 24) & 0xFF)
    }

    /// Index → key table for a tiny SMC with TC0P + F0Ac + #KEY.
    static func standardHandler(fanCountZero: Bool = false) -> @Sendable ([UInt8]) -> [UInt8]? {
        let keys: [SMCKey] = fanCountZero
            ? [SMCKey("TC0P"), SMCKey("FNum")]
            : [SMCKey("TC0P"), SMCKey("F0Ac")]
        return { input in
            guard input.count == 80 else { return nil }
            let command = input[42]
            let key = SMCKey(rawValue: UInt32(littleEndian:
                UInt32(input[0]) | UInt32(input[1]) << 8 | UInt32(input[2]) << 16 | UInt32(input[3]) << 24
            ))
            switch command {
            case SMCCommand.readKeyInfo.rawValue:
                if key.string == "#KEY" {
                    return response(dataSize: 4, dataType: SMCKey("ui32"), result: 0)
                }
                if key.string == "TC0P" {
                    return response(dataSize: 2, dataType: SMCKey("sp78"), result: 0)
                }
                if key.string == "F0Ac" || key.string == "FNum" {
                    return response(dataSize: 2, dataType: SMCKey("fpe2"), result: 0)
                }
                return response(result: 1)
            case SMCCommand.readBytes.rawValue:
                if key.string == "#KEY" {
                    let count = UInt32(keys.count)
                    return response(
                        dataSize: 4,
                        dataType: SMCKey("ui32"),
                        result: 0,
                        payload: [
                            UInt8((count >> 24) & 0xFF),
                            UInt8((count >> 16) & 0xFF),
                            UInt8((count >> 8) & 0xFF),
                            UInt8(count & 0xFF)
                        ]
                    )
                }
                if key.string == "TC0P" {
                    return response(
                        dataSize: 2,
                        dataType: SMCKey("sp78"),
                        result: 0,
                        payload: [0x2A, 0x80]
                    )
                }
                if key.string == "F0Ac" {
                    return response(
                        dataSize: 2,
                        dataType: SMCKey("fpe2"),
                        result: 0,
                        payload: [0x1F, 0x40]
                    )
                }
                if key.string == "FNum" {
                    return response(
                        dataSize: 1,
                        dataType: SMCKey("ui8 "),
                        result: 0,
                        payload: [0]
                    )
                }
                return response(result: 1)
            case SMCCommand.readIndex.rawValue:
                let index = Int(UInt32(littleEndian:
                    UInt32(input[44]) | UInt32(input[45]) << 8 | UInt32(input[46]) << 16 | UInt32(input[47]) << 24
                ))
                guard keys.indices.contains(index) else { return response(result: 1) }
                return response(key: keys[index], result: 0)
            default:
                return nil
            }
        }
    }
}

@Suite("SMCSensorSession")
struct SMCSensorSessionTests {
    @Test func commandsAreReadOnly() async {
        let fake = FakeSMCTransport()
        fake.handler = Fixture.standardHandler()
        let session = SMCSensorSession(makeTransport: { fake })
        _ = await session.sample(budget: 10)
        _ = await session.sample(budget: 10)
        let commands = Set(fake.commandsUsed())
        #expect(commands.isSubset(of: [5, 8, 9]))
        #expect(!commands.contains(6))
    }

    @Test func transportNilBecomesUnavailableAndStopsCalling() async {
        let fake = FakeSMCTransport()
        fake.handler = { _ in nil }
        let session = SMCSensorSession(makeTransport: { fake })
        let first = await session.sample()
        #expect(first == nil)
        let state = await session.state
        #expect(state == .unavailable(.openFailed))
        let callsAfterFail = fake.calls.count
        _ = await session.sample()
        #expect(fake.calls.count == callsAfterFail)
    }

    @Test func fixtureDiscoversTemperatureAndFan() async {
        let fake = FakeSMCTransport()
        fake.handler = Fixture.standardHandler()
        let session = SMCSensorSession(makeTransport: { fake })
        var reading: SMCReading?
        for _ in 0..<5 {
            reading = await session.sample(budget: 10)
            let state = await session.state
            if state == .ready { break }
        }
        let state = await session.state
        #expect(state == .ready)
        #expect(reading?.temperatures.contains(where: { $0.key == "TC0P" && abs($0.celsius - 42.5) < 0.01 }) == true)
        #expect(reading?.fans.contains(where: { $0.index == 0 && $0.rpm == 2000 }) == true)
    }

    @Test func fanCountZeroYieldsEmptyFans() async {
        let fake = FakeSMCTransport()
        fake.handler = Fixture.standardHandler(fanCountZero: true)
        let session = SMCSensorSession(makeTransport: { fake })
        var reading: SMCReading?
        for _ in 0..<5 {
            reading = await session.sample(budget: 10)
            let state = await session.state
            if state == .ready { break }
        }
        let state = await session.state
        #expect(state == .ready)
        #expect(reading?.fans.isEmpty == true)
        #expect(reading?.temperatures.isEmpty == false)
    }

    @Test func stopClosesTransportAndResets() async {
        let fake = FakeSMCTransport()
        fake.handler = Fixture.standardHandler()
        let session = SMCSensorSession(makeTransport: { fake })
        for _ in 0..<3 { _ = await session.sample(budget: 10) }
        await session.stop()
        #expect(fake.closeCount == 1)
        let stopped = await session.state
        #expect(stopped == .off)
        let closed = await session.transportClosedCount
        #expect(closed == 1)
        // Next sample re-opens / rediscovers.
        _ = await session.sample(budget: 10)
        let restarted = await session.state
        #expect(restarted == .discovering || restarted == .ready)
    }

    @Test func liveAppleSMCSmoke() async throws {
        let session = SMCSensorSession()
        var lastState: SMCSensorState = .off
        var openSucceeded = false

        // Probe open + #KEY independently for the byte-order guard.
        do {
            let client = try SMCReadOnlyClient()
            openSucceeded = true
            let info = client.readKeyInfo(SMCKey("#KEY"))
            let result = info?.result
            let type = info?.keyInfo.dataType.string
            #expect(result == 0)
            #expect(type == "ui32")
            client.close()
        } catch {
            openSucceeded = false
        }

        // Probe keyCount first so the tick budget can cover Macs with >2000 keys
        // (plan assumed ~1500 → 20 ticks × 100/tick; this host reported 2906).
        var keyCount: UInt32?
        if openSucceeded, let client = try? SMCReadOnlyClient() {
            keyCount = client.keyCount()
            client.close()
        }
        let discoverTicksNeeded = Int(((keyCount ?? 0) + 99) / 100) + 2
        let maxTicks = max(20, discoverTicksNeeded)

        for _ in 0..<maxTicks {
            _ = await session.sample(budget: 10)
            lastState = await session.state
            switch lastState {
            case .ready, .unavailable:
                break
            default:
                continue
            }
            break
        }

        print("SMC live smoke state=\(lastState) openSucceeded=\(openSucceeded) keyCount=\(String(describing: keyCount)) maxTicks=\(maxTicks)")
        switch lastState {
        case .ready, .unavailable:
            break
        default:
            Issue.record("Unexpected SMC smoke state \(lastState) keyCount=\(String(describing: keyCount)) maxTicks=\(maxTicks)")
        }
        if openSucceeded {
            #expect(lastState != .unavailable(.openFailed))
        }
    }
}
