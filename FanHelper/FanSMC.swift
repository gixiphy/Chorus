import ChorusCore
import Foundation
import IOKit

enum FanSMCWriteKind: Equatable {
    case mode
    case target
}

enum FanSMCWriteOutcome: Equatable {
    case accepted
    /// IOKit succeeded and SMC returned a nonzero result.
    case rejected(UInt8)
    /// IOKit call failed or returned no usable reply. The write may have reached the SMC.
    case ioFailure
    /// Type or size did not match, so nothing was sent.
    case incompatible
    case disallowedKey
}

struct FanSMCRead: Equatable {
    enum Status: Equatable {
        case value
        case missing
        case failed
    }

    var status: Status
    var value: Double?
    var dataType: String?
    var dataSize: UInt32?
}

/// Selection state for one helper process or one test double. Restarting the helper clears it.
final class FanKeySelectionState: @unchecked Sendable {
    private let lock = NSLock()
    private var keys = FanTakeoverKeys()

    func reset() {
        lock.lock()
        keys.reset()
        lock.unlock()
    }

    var temperatureKey: String? {
        lock.lock()
        defer { lock.unlock() }
        return keys.temperatureKey
    }

    var modeSuffix: String? {
        lock.lock()
        defer { lock.unlock() }
        return keys.modeSuffix
    }

    func modeKey(fan index: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return keys.modeKey(fan: index)
    }

    func selectTemperature(read: (String) -> FanKeyReadStatus) -> FanKeySelection {
        lock.lock()
        defer { lock.unlock() }
        return keys.selectTemperature(read: read)
    }

    func selectMode(read: (String) -> FanKeyReadStatus) -> FanKeySelection {
        lock.lock()
        defer { lock.unlock() }
        return keys.selectMode(read: read)
    }
}

protocol FanHardware: AnyObject {
    var keyState: FanKeySelectionState { get }
    func readKey(_ name: String) -> FanSMCRead
    func writeSelectedMode(fan: Int, suffix: String, value: UInt8) -> FanSMCWriteOutcome
    func writeSelectedTarget(fan: Int, rpm: Int, modeSuffix: String) -> FanSMCWriteOutcome

    func fanCount() -> Int?
    func readMode(_ fan: Int) -> FanSMCRead
    func readTarget(_ fan: Int) -> FanSMCRead
    func readActual(_ fan: Int) -> FanSMCRead
    func readMinimum(_ fan: Int) -> FanSMCRead
    func readMaximum(_ fan: Int) -> FanSMCRead
    func readTemperature() -> Double?
    func ftstPresent() -> Bool?
    func writeMode(_ fan: Int, _ value: UInt8) -> FanSMCWriteOutcome
    func writeTarget(_ fan: Int, _ rpm: Int) -> FanSMCWriteOutcome
}

/// Shared reads and writes. `FanSMC` and the test double both use this selection path.
extension FanHardware {
    private func readStatus(_ name: String) -> FanKeyReadStatus {
        let read = readKey(name)
        switch read.status {
        case .value:
            return read.value == nil ? .failed : .value
        case .missing:
            return .missing
        case .failed:
            return .failed
        }
    }

    func ensureTemperatureKey() -> FanKeySelection {
        keyState.selectTemperature { readStatus($0) }
    }

    func ensureModeKey() -> FanKeySelection {
        keyState.selectMode { readStatus($0) }
    }

    func fanCount() -> Int? {
        let read = readKey("FNum")
        guard read.status == .value, let value = read.value, value.isFinite else { return nil }
        let count = Int(value)
        return count >= 0 ? count : nil
    }

    func readMode(_ fan: Int) -> FanSMCRead {
        switch ensureModeKey() {
        case .selected:
            guard let key = keyState.modeKey(fan: fan) else {
                return FanSMCRead(status: .failed, value: nil)
            }
            return readKey(key)
        case .missing:
            return FanSMCRead(status: .missing, value: nil)
        case .readFailed:
            return FanSMCRead(status: .failed, value: nil)
        }
    }

    func readTarget(_ fan: Int) -> FanSMCRead { readKey("F\(fan)Tg") }
    func readActual(_ fan: Int) -> FanSMCRead { readKey("F\(fan)Ac") }
    func readMinimum(_ fan: Int) -> FanSMCRead { readKey("F\(fan)Mn") }
    func readMaximum(_ fan: Int) -> FanSMCRead { readKey("F\(fan)Mx") }

    func readTemperature() -> Double? {
        guard case .selected(let key) = ensureTemperatureKey() else { return nil }
        let read = readKey(key)
        guard read.status == .value, let value = read.value, value.isFinite, value >= 1, value <= 130 else {
            return nil
        }
        return value
    }

    func ftstPresent() -> Bool? {
        switch readKey("Ftst").status {
        case .value: return true
        case .missing: return false
        case .failed: return nil
        }
    }

    func writeMode(_ fan: Int, _ value: UInt8) -> FanSMCWriteOutcome {
        // Recovery writes mode before any read. Select first; refuse only if still unselected.
        if keyState.modeSuffix == nil {
            _ = ensureModeKey()
        }
        guard let suffix = keyState.modeSuffix else { return .disallowedKey }
        return writeSelectedMode(fan: fan, suffix: suffix, value: value)
    }

    func writeTarget(_ fan: Int, _ rpm: Int) -> FanSMCWriteOutcome {
        if keyState.modeSuffix == nil {
            _ = ensureModeKey()
        }
        guard let suffix = keyState.modeSuffix else { return .disallowedKey }
        return writeSelectedTarget(fan: fan, rpm: rpm, modeSuffix: suffix)
    }
}

/// Packet construction for the fan helper. Write command 6 exists only here.
enum FanSMCPacket {
    static let writeCommand: UInt8 = 6

    static func keyName(fan: Int, kind: FanSMCWriteKind, modeSuffix: String) -> String? {
        guard (0...9).contains(fan) else { return nil }
        guard modeSuffix == "md" || modeSuffix == "Md" else { return nil }
        switch kind {
        case .mode: return "F\(fan)\(modeSuffix)"
        case .target: return "F\(fan)Tg"
        }
    }

    static func isAllowedWriteKey(_ name: String, modeSuffix: String) -> Bool {
        guard name.count == 4, name.hasPrefix("F") else { return false }
        let chars = Array(name)
        guard chars[1].isNumber, let fan = Int(String(chars[1])), (0...9).contains(fan) else { return false }
        return name == keyName(fan: fan, kind: .mode, modeSuffix: modeSuffix)
            || name == keyName(fan: fan, kind: .target, modeSuffix: modeSuffix)
    }

    static func encodeWrite(
        key: String,
        modeSuffix: String,
        dataSize: UInt32,
        dataType: String,
        payload: [UInt8]
    ) -> [UInt8]? {
        guard isAllowedWriteKey(key, modeSuffix: modeSuffix) else { return nil }
        guard payload.count == Int(dataSize), dataSize > 0, dataSize <= 32 else { return nil }
        var bytes = [UInt8](repeating: 0, count: SMCCodec.structSize)
        writeUInt32LE(fourCC(key), to: &bytes, at: 0)
        writeUInt32LE(dataSize, to: &bytes, at: 28)
        writeUInt32LE(fourCC(dataType), to: &bytes, at: 32)
        bytes[42] = writeCommand
        for (index, value) in payload.enumerated() {
            bytes[48 + index] = value
        }
        return bytes
    }

    static func modePayload(value: UInt8, dataType: String, dataSize: UInt32) -> [UInt8]? {
        guard dataType == "ui8 ", dataSize == 1, value == 0 || value == 1 else { return nil }
        return [value]
    }

    static func targetPayload(rpm: Int, dataType: String, dataSize: UInt32) -> [UInt8]? {
        guard rpm >= 0 else { return nil }
        switch (dataType, dataSize) {
        case ("flt ", 4):
            let bits = Float(rpm).bitPattern.littleEndian
            return [
                UInt8(bits & 0xFF),
                UInt8((bits >> 8) & 0xFF),
                UInt8((bits >> 16) & 0xFF),
                UInt8((bits >> 24) & 0xFF),
            ]
        case ("fpe2", 2):
            let scaled = rpm * 4
            guard scaled <= Int(UInt16.max) else { return nil }
            return [UInt8((scaled >> 8) & 0xFF), UInt8(scaled & 0xFF)]
        case ("ui16", 2):
            guard rpm <= Int(UInt16.max) else { return nil }
            return [UInt8((rpm >> 8) & 0xFF), UInt8(rpm & 0xFF)]
        default:
            return nil
        }
    }

    static func fourCC(_ text: String) -> UInt32 {
        var value: UInt32 = 0
        for byte in text.utf8.prefix(4) {
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    private static func writeUInt32LE(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        let le = value.littleEndian
        bytes[offset] = UInt8(le & 0xFF)
        bytes[offset + 1] = UInt8((le >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((le >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((le >> 24) & 0xFF)
    }
}

/// Real SMC access for the fan helper. Reads reuse the app's read-only client.
final class FanSMC: FanHardware, @unchecked Sendable {
    let keyState = FanKeySelectionState()
    private let connection: io_connect_t
    private let lock = NSLock()
    var onCallDurationExceeded: (() -> Void)?

    init?() {
        let matching = IOServiceMatching("AppleSMC")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
        connection = conn
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    func readKey(_ name: String) -> FanSMCRead {
        readNumber(name)
    }

    func writeSelectedMode(fan: Int, suffix: String, value: UInt8) -> FanSMCWriteOutcome {
        guard let key = FanSMCPacket.keyName(fan: fan, kind: .mode, modeSuffix: suffix) else {
            return .disallowedKey
        }
        let info = readNumber(key)
        guard info.status == .value, let type = info.dataType, let size = info.dataSize else { return .incompatible }
        guard let payload = FanSMCPacket.modePayload(value: value, dataType: type, dataSize: size) else {
            return .incompatible
        }
        return write(key: key, modeSuffix: suffix, size: size, type: type, payload: payload)
    }

    func writeSelectedTarget(fan: Int, rpm: Int, modeSuffix: String) -> FanSMCWriteOutcome {
        guard let key = FanSMCPacket.keyName(fan: fan, kind: .target, modeSuffix: modeSuffix) else {
            return .disallowedKey
        }
        let info = readNumber(key)
        guard info.status == .value, let type = info.dataType, let size = info.dataSize else { return .incompatible }
        guard let payload = FanSMCPacket.targetPayload(rpm: rpm, dataType: type, dataSize: size) else {
            return .incompatible
        }
        return write(key: key, modeSuffix: modeSuffix, size: size, type: type, payload: payload)
    }

    private func write(key: String, modeSuffix: String, size: UInt32, type: String, payload: [UInt8]) -> FanSMCWriteOutcome {
        guard let packet = FanSMCPacket.encodeWrite(
            key: key,
            modeSuffix: modeSuffix,
            dataSize: size,
            dataType: type,
            payload: payload
        ) else { return .disallowedKey }
        lock.lock()
        defer { lock.unlock() }
        var input = packet
        var output = [UInt8](repeating: 0, count: SMCCodec.structSize)
        var outputSize = SMCCodec.structSize
        let started = MonotonicTime.seconds()
        let kr = input.withUnsafeMutableBytes { inBuf in
            output.withUnsafeMutableBytes { outBuf in
                IOConnectCallStructMethod(
                    connection,
                    2,
                    inBuf.baseAddress,
                    SMCCodec.structSize,
                    outBuf.baseAddress,
                    &outputSize
                )
            }
        }
        if MonotonicTime.seconds() - started > 10 {
            onCallDurationExceeded?()
        }
        guard kr == KERN_SUCCESS, outputSize == SMCCodec.structSize, let decoded = SMCCodec.decode(output) else {
            return .ioFailure
        }
        if decoded.result == 0 { return .accepted }
        return .rejected(decoded.result)
    }

    private func readNumber(_ name: String) -> FanSMCRead {
        guard name.utf8.count == 4 else { return FanSMCRead(status: .failed, value: nil) }
        let key = SMCKey(name)
        let transport: SMCReadOnlyClient
        do { transport = try SMCReadOnlyClient() } catch { return FanSMCRead(status: .failed, value: nil) }
        defer { transport.close() }
        var infoPacket = SMCCodec.encodeReadKeyInfo(key)
        let started = MonotonicTime.seconds()
        defer {
            if MonotonicTime.seconds() - started > 10 { onCallDurationExceeded?() }
        }
        guard let infoRaw = transport.call(infoPacket), let info = SMCCodec.decode(infoRaw) else {
            return FanSMCRead(status: .failed, value: nil)
        }
        if info.result != 0 {
            let status: FanSMCRead.Status = info.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
            return FanSMCRead(status: status, value: nil)
        }
        infoPacket = SMCCodec.encodeReadBytes(key, info: info.keyInfo)
        guard let raw = transport.call(infoPacket), let decoded = SMCCodec.decode(raw) else {
            return FanSMCRead(status: .failed, value: nil)
        }
        if decoded.result != 0 {
            let status: FanSMCRead.Status = decoded.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
            return FanSMCRead(status: status, value: nil)
        }
        let size = Int(info.keyInfo.dataSize)
        let type = info.keyInfo.dataType.string
        guard let value = SMCCodec.decodeValue(
            type: info.keyInfo.dataType,
            bytes: Array(decoded.bytes.prefix(size)),
            size: size
        ) else {
            return FanSMCRead(status: .failed, value: nil, dataType: type, dataSize: info.keyInfo.dataSize)
        }
        return FanSMCRead(status: .value, value: value, dataType: type, dataSize: info.keyInfo.dataSize)
    }
}
