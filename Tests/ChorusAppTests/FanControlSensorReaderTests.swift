import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("FanControlSensorReader")
struct FanControlSensorReaderTests {
    @Test("Capability reads FNum, selects keys, checks Ftst, closes, and never writes")
    func capabilityIsReadOnly() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.supportedMachine(fans: 2)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac17,2" })
        let result = reader.readCapability()
        #expect(result.model == "Mac17,2")
        #expect(result.observation == .fanCount(2))
        #expect(fake.closeCount == 1)
        #expect(fake.commandsUsed().allSatisfy { $0 == 5 || $0 == 9 })
        #expect(!fake.commandsUsed().contains(6))
        #expect(!fake.commandsUsed().contains(8))
        #expect(fake.keysRequested().prefix(2) == ["FNum", "FNum"])
        #expect(fake.keysRequested().contains("TCMb"))
        #expect(fake.keysRequested().contains("F0md"))
        #expect(fake.keysRequested().contains("Ftst"))
        #expect(!fake.keysRequested().contains("TC0P"))
        #expect(!fake.keysRequested().contains("F0Md"))
    }

    @Test("Fan count 0 stops before temperature, mode, or Ftst reads")
    func zeroFansStopsImmediately() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.supportedMachine(fans: 0)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac99,9" })
        #expect(reader.readCapability().observation == .fanCount(0))
        #expect(Set(fake.keysRequested()) == ["FNum"])
    }

    @Test("A failed TCMb read does not request TC0P")
    func failedTemperatureDoesNotReadAlias() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.supportedMachine(fans: 1, temperatureResult: 1)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac99,9" })
        #expect(reader.readCapability().observation == .readFailed)
        #expect(fake.keysRequested().contains("TCMb"))
        #expect(!fake.keysRequested().contains("TC0P"))
    }

    @Test("A failed F0md read does not request F0Md")
    func failedModeDoesNotReadAlias() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.supportedMachine(fans: 1, modeResult: 1)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac99,9" })
        #expect(reader.readCapability().observation == .readFailed)
        #expect(fake.keysRequested().contains("F0md"))
        #expect(!fake.keysRequested().contains("F0Md"))
    }

    @Test("Ftst present is unsupported and still reports the fan count")
    func ftstPresentIsUnsupported() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.supportedMachine(fans: 2, ftst: true)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac99,9" })
        #expect(reader.readCapability().observation == .unsupported(fanCount: 2))
        #expect(!fake.commandsUsed().contains(6))
    }

    @Test("A rejected FNum is a missing key; a failed call is a read failure; both close")
    func capabilityFailures() {
        let missing = FakeFanSMC()
        missing.handler = { _ in Fixture.response(result: 132) }
        let missingReader = FanControlSensorReader(makeTransport: { missing }, modelIdentifier: { nil })
        #expect(missingReader.readCapability().observation == .keyMissing)

        for code: UInt8 in [1, 130, 134] {
            let rejected = FakeFanSMC()
            rejected.handler = { _ in Fixture.response(result: code) }
            let rejectedReader = FanControlSensorReader(makeTransport: { rejected }, modelIdentifier: { "Mac17,2" })
            #expect(rejectedReader.readCapability().observation == .readFailed)
            #expect(
                FanMachineCapability.interpret(
                    modelIdentifier: "Mac17,2",
                    observation: rejectedReader.readCapability().observation
                ) == .readFailed
            )
        }
        #expect(missing.closeCount == 1)

        let failed = FakeFanSMC()
        failed.handler = { _ in nil }
        let failedReader = FanControlSensorReader(makeTransport: { failed }, modelIdentifier: { "Mac17,2" })
        #expect(failedReader.readCapability().observation == .readFailed)
        #expect(failed.closeCount == 1)

        let closed = FanControlSensorReader(makeTransport: { throw SMCReadOnlyClient.OpenError.serviceMissing }, modelIdentifier: { nil })
        #expect(closed.readCapability().observation == .readFailed)
    }

    @Test("Snapshot and discovery stay on read commands and do not scan during a named read")
    func snapshotAndDiscoveryAreReadOnly() {
        let snapshot = FakeFanSMC()
        snapshot.handler = Fixture.namedFans
        let reader = FanControlSensorReader(makeTransport: { snapshot }, modelIdentifier: { "Mac17,2" })
        let reading = reader.readSnapshot(fanCount: 1)
        #expect(reading?.fans.first?.actualRPM == 2_000)
        #expect(reading?.fans.first?.minRPM == 1_200)
        #expect(reading?.fans.first?.maxRPM == 6_000)
        #expect(reading?.fans.first?.mode == 0)
        #expect(reading?.fans.first?.modeKey == "F0md")
        #expect(reading?.fans.first?.targetRPM == 2_500)
        #expect(reading?.fans.first?.targetKey == "F0Tg")
        #expect(reading?.temperatures.first?.celsius == 42)
        #expect(!snapshot.commandsUsed().contains(6))
        #expect(!snapshot.commandsUsed().contains(8))
        #expect(snapshot.closeCount == 1)

        let scan = FakeFanSMC()
        scan.handler = Fixture.tinyCatalog
        let discovery = FanControlSensorReader(makeTransport: { scan }, modelIdentifier: { "Mac17,2" }).discover(maxKeys: 16)
        #expect(discovery.failed == false)
        #expect(discovery.ftstPresent)
        #expect(discovery.modeKeyNames.contains("F0Md"))
        #expect(discovery.modeKeyNames.contains("F0md"))
        #expect(!discovery.modeKeyNames.contains("F0Tg"))
        #expect(discovery.targetKeyNames.contains("F0Tg"))
        #expect(discovery.temperatures.contains { $0.key == "TC0P" })
        #expect(scan.commandsUsed().allSatisfy { $0 == 5 || $0 == 8 || $0 == 9 })
        #expect(!scan.commandsUsed().contains(6))
        #expect(scan.closeCount == 1)
    }

    @Test("Only F0md is stored with its key and value, including 0; F0Md is ignored")
    func lowercaseModeIsStored() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.modeKeys(lowercase: 0, uppercase: 1, lowercaseResult: 0)
        let reading = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac17,2" })
            .readSnapshot(fanCount: 1)
        #expect(reading?.fans.first?.modeKey == "F0md")
        #expect(reading?.fans.first?.mode == 0)
        #expect(reading?.fans.first?.modeRead == .value)
        #expect(!fake.keysRequested().contains("F0Md"))
        #expect(!fake.keysRequested().contains("F0Mo"))
    }

    @Test("A failed F0md read cannot take over and does not fall back to an alias")
    func failedLowercaseModeDoesNotUseAlias() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.modeKeys(lowercase: 0, uppercase: 0, lowercaseResult: 1)
        let reading = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac17,2" })
            .readSnapshot(fanCount: 1)
        #expect(reading?.fans.first?.modeKey == nil)
        #expect(reading?.fans.first?.mode == nil)
        #expect(reading?.fans.first?.modeRead == .failed)
        #expect(!FanTakeoverPlanner.isSystemControlled(mode: reading?.fans.first?.mode))
        #expect(!fake.keysRequested().contains("F0Md"))
        #expect(!fake.keysRequested().contains("F0Mo"))

        let missing = FakeFanSMC()
        missing.handler = Fixture.modeKeys(lowercase: 0, uppercase: 0, lowercaseResult: 132)
        let missingReading = FanControlSensorReader(makeTransport: { missing }, modelIdentifier: { "Mac17,2" })
            .readSnapshot(fanCount: 1)
        #expect(missingReading?.fans.first?.modeRead == .value)
        #expect(missingReading?.fans.first?.modeKey == "F0Md")
        #expect(missingReading?.fans.first?.mode == 0)
        #expect(missing.keysRequested().contains("F0Md"))
    }

    @Test("Command 6 sent to the read-only connection is blocked")
    func writeCommandIsBlocked() throws {
        let client = try SMCReadOnlyClient()
        defer { client.close() }
        var packet = [UInt8](repeating: 0, count: 80)
        packet[42] = 6
        #expect(client.call(packet) == nil)
        var readInfo = SMCCodec.encodeReadKeyInfo(SMCKey("FNum"))
        #expect(readInfo[42] == 9)
        #expect(client.call(readInfo) != nil)
        readInfo[42] = 9
    }
}

private final class FakeFanSMC: SMCTransport, @unchecked Sendable {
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

    func keysRequested() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls.map { input in
            guard input.count >= 4 else { return "" }
            return SMCKey(rawValue: UInt32(littleEndian:
                UInt32(input[0]) | UInt32(input[1]) << 8 | UInt32(input[2]) << 16 | UInt32(input[3]) << 24
            )).string
        }
    }
}

private enum Fixture {
    static func response(
        key: SMCKey = SMCKey("    "),
        dataSize: UInt32 = 0,
        dataType: SMCKey = SMCKey("    "),
        result: UInt8 = 0,
        payload: [UInt8] = []
    ) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 80)
        writeUInt32LE(key.rawValue, to: &bytes, at: 0)
        writeUInt32LE(dataSize, to: &bytes, at: 28)
        writeUInt32LE(dataType.rawValue, to: &bytes, at: 32)
        bytes[40] = result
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

    static func key(of input: [UInt8]) -> String {
        SMCKey(rawValue: UInt32(littleEndian:
            UInt32(input[0]) | UInt32(input[1]) << 8 | UInt32(input[2]) << 16 | UInt32(input[3]) << 24
        )).string
    }

    /// Answers FNum, TCMb, F0md, and Ftst. Unknown keys return 132.
    static func supportedMachine(
        fans: UInt8,
        temperatureResult: UInt8 = 0,
        modeResult: UInt8 = 0,
        ftst: Bool = false
    ) -> @Sendable ([UInt8]) -> [UInt8]? {
        { input in
            guard input.count == 80 else { return nil }
            let name = key(of: input)
            switch input[42] {
            case 9:
                switch name {
                case "FNum": return response(dataSize: 1, dataType: SMCKey("ui8 "))
                case "TCMb": return response(dataSize: 2, dataType: SMCKey("sp78"), result: temperatureResult)
                case "F0md": return response(dataSize: 1, dataType: SMCKey("ui8 "), result: modeResult)
                case "Ftst": return ftst ? response(dataSize: 1, dataType: SMCKey("ui8 ")) : response(result: 132)
                default: return response(result: 132)
                }
            case 5:
                switch name {
                case "FNum": return response(dataSize: 1, dataType: SMCKey("ui8 "), payload: [fans])
                case "TCMb":
                    return response(dataSize: 2, dataType: SMCKey("sp78"), result: temperatureResult, payload: [40, 0])
                case "F0md":
                    return response(dataSize: 1, dataType: SMCKey("ui8 "), result: modeResult, payload: [0])
                case "Ftst":
                    return ftst
                        ? response(dataSize: 1, dataType: SMCKey("ui8 "), payload: [1])
                        : response(result: 132)
                default:
                    return response(result: 132)
                }
            default:
                return nil
            }
        }
    }

    static func fnum(_ count: UInt8) -> @Sendable ([UInt8]) -> [UInt8]? {
        { input in
            guard input.count == 80 else { return nil }
            switch input[42] {
            case 9: return response(dataSize: 1, dataType: SMCKey("ui8 "), result: 0)
            case 5: return response(dataSize: 1, dataType: SMCKey("ui8 "), result: 0, payload: [count])
            default: return nil
            }
        }
    }

    static let namedFans: @Sendable ([UInt8]) -> [UInt8]? = { input in
        guard input.count == 80 else { return nil }
        let name = key(of: input)
        switch input[42] {
        case 9:
            switch name {
            case "TCMb", "TC0P": return response(dataSize: 2, dataType: SMCKey("sp78"))
            case "F0md": return response(dataSize: 1, dataType: SMCKey("ui8 "))
            case "F0Ac", "F0Mn", "F0Mx", "F0Tg": return response(dataSize: 4, dataType: SMCKey("flt "))
            default: return response(result: 132)
            }
        case 5:
            switch name {
            case "TCMb", "TC0P": return response(dataSize: 2, dataType: SMCKey("sp78"), payload: [42, 0])
            case "F0md": return response(dataSize: 1, dataType: SMCKey("ui8 "), payload: [0])
            case "F0Ac": return response(dataSize: 4, dataType: SMCKey("flt "), payload: floatBytes(2_000))
            case "F0Mn": return response(dataSize: 4, dataType: SMCKey("flt "), payload: floatBytes(1_200))
            case "F0Mx": return response(dataSize: 4, dataType: SMCKey("flt "), payload: floatBytes(6_000))
            case "F0Tg": return response(dataSize: 4, dataType: SMCKey("flt "), payload: floatBytes(2_500))
            default: return response(result: 132)
            }
        default:
            return nil
        }
    }

    static let tinyCatalog: @Sendable ([UInt8]) -> [UInt8]? = { input in
        guard input.count == 80 else { return nil }
        let keys = [SMCKey("TC0P"), SMCKey("F0Md"), SMCKey("F0md"), SMCKey("F0Tg"), SMCKey("Ftst")]
        switch input[42] {
        case 9:
            let name = key(of: input)
            if name == "#KEY" { return response(dataSize: 4, dataType: SMCKey("ui32")) }
            if name == "TC0P" { return response(dataSize: 2, dataType: SMCKey("sp78")) }
            return response(result: 1)
        case 5:
            let name = key(of: input)
            if name == "#KEY" {
                return response(dataSize: 4, dataType: SMCKey("ui32"), payload: [0, 0, 0, UInt8(keys.count)])
            }
            if name == "TC0P" { return response(dataSize: 2, dataType: SMCKey("sp78"), payload: [40, 0]) }
            return response(result: 1)
        case 8:
            let index = Int(UInt32(littleEndian:
                UInt32(input[44]) | UInt32(input[45]) << 8 | UInt32(input[46]) << 16 | UInt32(input[47]) << 24
            ))
            guard keys.indices.contains(index) else { return response(result: 1) }
            return response(key: keys[index])
        default:
            return nil
        }
    }

    static func floatBytes(_ value: Float) -> [UInt8] {
        let bits = value.bitPattern.littleEndian
        return [
            UInt8(bits & 0xFF),
            UInt8((bits >> 8) & 0xFF),
            UInt8((bits >> 16) & 0xFF),
            UInt8((bits >> 24) & 0xFF),
        ]
    }

    static func modeKeys(
        lowercase: UInt8,
        uppercase: UInt8,
        lowercaseResult: UInt8
    ) -> @Sendable ([UInt8]) -> [UInt8]? {
        { input in
            guard input.count == 80 else { return nil }
            let name = key(of: input)
            let known = ["F0md", "F0Md", "F0Mo", "F0Ac", "F0Mn", "F0Mx", "F0Tg"]
            switch input[42] {
            case 9:
                if name == "TCMb" { return response(dataSize: 2, dataType: SMCKey("sp78")) }
                if name == "F0md" {
                    return response(dataSize: 1, dataType: SMCKey("ui8 "), result: lowercaseResult)
                }
                if known.contains(name) {
                    if name == "F0Md" || name == "F0Mo" {
                        return response(dataSize: 1, dataType: SMCKey("ui8 "))
                    }
                    return response(dataSize: 4, dataType: SMCKey("flt "))
                }
                return response(result: 132)
            case 5:
                if name == "TCMb" {
                    return response(dataSize: 2, dataType: SMCKey("sp78"), payload: [40, 0])
                }
                if name == "F0md" {
                    return response(dataSize: 1, dataType: SMCKey("ui8 "), result: lowercaseResult, payload: [lowercase])
                }
                if name == "F0Md" || name == "F0Mo" {
                    return response(dataSize: 1, dataType: SMCKey("ui8 "), payload: [uppercase])
                }
                if known.contains(name) {
                    return response(dataSize: 4, dataType: SMCKey("flt "), payload: floatBytes(2_500))
                }
                return response(result: 132)
            default:
                return nil
            }
        }
    }
}

@MainActor
@Suite("Fan takeover settings")
struct FanTakeoverSettingsUITests {
    @Test("Fresh install stays off and never claims Chorus is cooling")
    func defaultsStayOff() {
        let suite = "fan-takeover-ui-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(!prefs.fanTakeoverEnabled)
        #expect(prefs.fanHotCelsius == 85)
        #expect(prefs.fanHotSeconds == 30)
        #expect(prefs.fanLoadPercent == 80)
        #expect(prefs.fanLoadSeconds == 60)
        #expect(defaults.object(forKey: "chorus.monitor.fanTakeover.enabled") == nil)

        let cases: [(Bool, FanMachineCapability?, Bool)] = [
            (false, nil, true),
            (false, nil, false),
            (true, nil, false),
            (true, .supported(fanCount: 1), false),
            (false, .supported(fanCount: 1), false),
            (false, .noFans, false),
            (false, .unsupported, false),
            (false, .readFailed, false),
            (true, .unsupported, false),
        ]
        for item in cases {
            let text = FanTakeoverStatusText.line(enabled: item.0, capability: item.1, checking: item.2)
            #expect(!text.contains("正在加強散熱"))
            #expect(!text.contains("Chorus 正在加強散熱"))
        }
        #expect(FanTakeoverStatusText.line(enabled: true, capability: .supported(fanCount: 1), checking: false) == FanTakeoverStatusText.notCooling)
        #expect(FanTakeoverStatusText.line(enabled: false, capability: .noFans, checking: false) == "這台 Mac 沒有風扇")
        #expect(FanTakeoverStatusText.line(enabled: false, capability: .readFailed, checking: false) == "暫時讀不到風扇資訊 · 重試")
        #expect(FanTakeoverStatusText.line(enabled: false, capability: .unsupported, checking: false) == "尚未支援這台 Mac")
        #expect(FanTakeoverStatusText.line(enabled: false, capability: nil, checking: true) == "正在檢查這台 Mac")
        #expect(FanTakeoverStatusText.canTurnOn(.supported(fanCount: 1)))
        #expect(!FanTakeoverStatusText.canTurnOn(.unsupported))
        #expect(!FanTakeoverStatusText.canTurnOn(.noFans))
        #expect(!FanTakeoverStatusText.canTurnOn(.readFailed))
        #expect(!FanTakeoverStatusText.canTurnOn(nil))
        #expect(FanTakeoverStatusText.panelLine(enabled: false, capability: nil) == "風扇由 macOS 管理")
        #expect(FanTakeoverStatusText.showsFields(.supported(fanCount: 1)))
        #expect(!FanTakeoverStatusText.showsFields(.unsupported))
        #expect(!FanTakeoverStatusText.showsFields(.noFans))
        #expect(!FanTakeoverStatusText.showsFields(.readFailed))
        #expect(!FanTakeoverStatusText.showsFields(nil))
    }

    @Test("Stored 69°C falls back to the standard set")
    func invalidHotFallsBack() {
        let suite = "fan-takeover-ui-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(69, forKey: "chorus.monitor.fanTakeover.hotCelsius")
        let prefs = SystemMonitorPreferences(defaults: defaults)
        #expect(prefs.fanHotCelsius == 85)
        #expect(prefs.fanHotSeconds == 30)
        #expect(prefs.fanLoadPercent == 80)
        #expect(prefs.fanLoadSeconds == 60)
    }
}
