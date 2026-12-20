import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("FanControlSensorReader")
struct FanControlSensorReaderTests {
    @Test("Capability reads only FNum, closes, and never writes")
    func capabilityIsReadOnly() {
        let fake = FakeFanSMC()
        fake.handler = Fixture.fnum(2)
        let reader = FanControlSensorReader(makeTransport: { fake }, modelIdentifier: { "Mac17,2" })
        let result = reader.readCapability()
        #expect(result.model == "Mac17,2")
        #expect(result.observation == .fanCount(2))
        #expect(fake.closeCount == 1)
        #expect(fake.commandsUsed().allSatisfy { $0 == 5 || $0 == 9 })
        #expect(!fake.commandsUsed().contains(6))
        #expect(!fake.commandsUsed().contains(8))
        #expect(fake.keysRequested() == ["FNum", "FNum"])
    }

    @Test("A rejected FNum is a missing key; a failed call is a read failure; both close")
    func capabilityFailures() {
        let missing = FakeFanSMC()
        missing.handler = { _ in Fixture.response(result: 1) }
        let missingReader = FanControlSensorReader(makeTransport: { missing }, modelIdentifier: { nil })
        #expect(missingReader.readCapability().observation == .keyMissing)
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
        let reading = reader.readSnapshot(fanCount: 1, temperatureKeys: [SMCKey("TC0P")])
        #expect(reading?.fans.first?.actualRPM == 2_000)
        #expect(reading?.fans.first?.minRPM == 1_200)
        #expect(reading?.fans.first?.maxRPM == 6_000)
        #expect(reading?.fans.first?.mode == 0)
        #expect(reading?.fans.first?.modeKey == "F0Md")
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
        #expect(discovery.temperatures.contains { $0.key == "TC0P" })
        #expect(scan.commandsUsed().allSatisfy { $0 == 5 || $0 == 8 || $0 == 9 })
        #expect(!scan.commandsUsed().contains(6))
        #expect(scan.closeCount == 1)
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
            case "TC0P": return response(dataSize: 2, dataType: SMCKey("sp78"))
            case "F0Md": return response(dataSize: 1, dataType: SMCKey("ui8 "))
            case "F0Ac", "F0Mn", "F0Mx": return response(dataSize: 2, dataType: SMCKey("fpe2"))
            default: return response(result: 1)
            }
        case 5:
            switch name {
            case "TC0P": return response(dataSize: 2, dataType: SMCKey("sp78"), payload: [42, 0])
            case "F0Md": return response(dataSize: 1, dataType: SMCKey("ui8 "), payload: [0])
            case "F0Ac": return response(dataSize: 2, dataType: SMCKey("fpe2"), payload: [0x1F, 0x40])
            case "F0Mn": return response(dataSize: 2, dataType: SMCKey("fpe2"), payload: [0x12, 0xC0])
            case "F0Mx": return response(dataSize: 2, dataType: SMCKey("fpe2"), payload: [0x5D, 0xC0])
            default: return response(result: 1)
            }
        default:
            return nil
        }
    }

    static let tinyCatalog: @Sendable ([UInt8]) -> [UInt8]? = { input in
        guard input.count == 80 else { return nil }
        let keys = [SMCKey("TC0P"), SMCKey("F0Md"), SMCKey("Ftst")]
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
