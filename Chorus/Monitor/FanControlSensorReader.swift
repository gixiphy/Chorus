import ChorusCore
import Darwin
import Foundation

/// Read-only fan capability and sampling. Separate from the display `SMCSensorSession`.
/// Opens a connection, reads, and closes. Never sends a write command.
final class FanControlSensorReader: @unchecked Sendable {
    /// Capability checks and the controller share this reader so a selected key stays selected.
    static let shared = FanControlSensorReader()

    private let makeTransport: @Sendable () throws -> any SMCTransport
    private let modelIdentifier: @Sendable () -> String?
    private let selectionLock = NSLock()
    private var keys = FanTakeoverKeys()

    init(
        makeTransport: @escaping @Sendable () throws -> any SMCTransport = { try SMCReadOnlyClient() },
        modelIdentifier: @escaping @Sendable () -> String? = { FanControlMachine.modelIdentifier() }
    ) {
        self.makeTransport = makeTransport
        self.modelIdentifier = modelIdentifier
    }

    var selectedTemperatureKey: String? {
        selectionLock.lock()
        defer { selectionLock.unlock() }
        return keys.temperatureKey
    }

    var selectedModeSuffix: String? {
        selectionLock.lock()
        defer { selectionLock.unlock() }
        return keys.modeSuffix
    }

    /// Reads fan count, both key selections, and `Ftst` on one connection. Never writes.
    /// A fan count of 0 or a missing `FNum` stops before any other key is read.
    func readCapability() -> (model: String?, observation: FanCapabilityObservation) {
        let model = modelIdentifier()
        let transport: any SMCTransport
        do {
            transport = try makeTransport()
        } catch {
            return (model, .readFailed)
        }
        defer { transport.close() }
        switch readFanCount(transport) {
        case .missing:
            return (model, .keyMissing)
        case .failed:
            return (model, .readFailed)
        case .value(let count) where count == 0:
            return (model, .fanCount(0))
        case .value(let count) where count < 0:
            return (model, .readFailed)
        case .value(let count):
            selectionLock.lock()
            defer { selectionLock.unlock() }
            var readFailed = false
            let temperature = keys.selectTemperature { name in
                let status = self.keyStatus(transport, name)
                if status == .failed { readFailed = true }
                return status
            }
            let mode = keys.selectMode { name in
                let status = self.keyStatus(transport, name)
                if status == .failed { readFailed = true }
                return status
            }
            let ftst = keyStatus(transport, "Ftst")
            if ftst == .failed { readFailed = true }
            if readFailed || temperature == .readFailed || mode == .readFailed {
                return (model, .readFailed)
            }
            if temperature == .missing || mode == .missing || ftst == .value {
                return (model, .unsupported(fanCount: count))
            }
            return (model, .fanCount(count))
        }
    }

    /// One read of the selected temperature and mode keys, then close.
    func readSnapshot(fanCount: Int) -> FanControlSnapshot? {
        guard fanCount > 0 else { return nil }
        let transport: any SMCTransport
        do { transport = try makeTransport() } catch { return nil }
        defer { transport.close() }
        selectionLock.lock()
        let temperatureSelection = keys.selectTemperature { keyStatus(transport, $0) }
        let modeSelection = keys.selectMode { keyStatus(transport, $0) }
        let temperatureKey = keys.temperatureKey
        let modeSuffix = keys.modeSuffix
        selectionLock.unlock()

        var temperatures: [SMCTemperature] = []
        if case .selected = temperatureSelection, let temperatureKey, let key = SMCKey(optional: temperatureKey),
           let value = readNumber(transport, key), SMCSensorPolicy.isTemperatureInRange(value)
        {
            temperatures.append(SMCTemperature(key: temperatureKey, celsius: value))
        }
        var fans: [FanControlFanSample] = []
        for index in 0..<max(0, fanCount) {
            let mode = readMode(transport, index: index, suffix: modeSuffix, selection: modeSelection)
            fans.append(FanControlFanSample(
                index: index,
                actualRPM: readFan(transport, index: index, suffix: "Ac"),
                minRPM: readFan(transport, index: index, suffix: "Mn"),
                maxRPM: readFan(transport, index: index, suffix: "Mx"),
                mode: mode.value,
                modeKey: mode.key,
                modeRead: mode.status,
                targetRPM: readFan(transport, index: index, suffix: "Tg"),
                targetKey: "F\(index)Tg"
            ))
        }
        return FanControlSnapshot(
            temperatures: temperatures,
            fans: fans,
            observedAt: ProcessInfo.processInfo.systemUptime,
            modelIdentifier: modelIdentifier()
        )
    }

    /// Read-only index scan. Used by the debug dry-run to learn key names. Does not write.
    func discover(maxKeys: Int) -> FanControlDiscovery {
        let transport: any SMCTransport
        do { transport = try makeTransport() } catch {
            return FanControlDiscovery(keyCount: nil, scanned: 0, temperatures: [], fanKeyNames: [], modeKeyNames: [], ftstPresent: false, failed: true)
        }
        defer { transport.close() }
        guard let count = keyCount(transport) else {
            return FanControlDiscovery(keyCount: nil, scanned: 0, temperatures: [], fanKeyNames: [], modeKeyNames: [], ftstPresent: false, failed: true)
        }
        var temperatures: [SMCTemperature] = []
        var fanKeyNames: [String] = []
        var modeKeyNames: [String] = []
        var targetKeyNames: [String] = []
        var ftstPresent = false
        let limit = min(max(0, maxKeys), Int(count))
        for index in 0..<limit {
            guard let key = keyAt(transport, UInt32(index)) else { continue }
            if key.string == "Ftst" {
                ftstPresent = true
                continue
            }
            switch SMCSensorPolicy.classify(key) {
            case .temperature:
                if let value = readNumber(transport, key), SMCSensorPolicy.isTemperatureInRange(value) {
                    temperatures.append(SMCTemperature(key: key.string, celsius: value))
                }
            case .fanActual, .fanMin, .fanMax:
                fanKeyNames.append(key.string)
            case .fanCount, .ignored:
                if Self.fanSuffix(key) == "Tg" {
                    targetKeyNames.append(key.string)
                } else if let suffix = Self.fanSuffix(key), ["Md", "Mo", "md"].contains(suffix) {
                    modeKeyNames.append(key.string)
                }
            }
        }
        return FanControlDiscovery(
            keyCount: count,
            scanned: limit,
            temperatures: temperatures,
            fanKeyNames: fanKeyNames,
            modeKeyNames: modeKeyNames,
            targetKeyNames: targetKeyNames,
            ftstPresent: ftstPresent,
            failed: false
        )
    }

    /// Reads only the mode key already selected. A later failure does not switch to the alias.
    private func readMode(
        _ transport: any SMCTransport,
        index: Int,
        suffix: String?,
        selection: FanKeySelection
    ) -> (key: String?, value: Double?, status: FanModeReadStatus) {
        guard let suffix else {
            switch selection {
            case .readFailed: return (nil, nil, .failed)
            case .missing, .selected: return (nil, nil, .missing)
            }
        }
        let name = FanTakeoverKeyCatalog.modeKey(fan: index, suffix: suffix)
        guard let key = SMCKey(optional: name) else { return (name, nil, .failed) }
        switch readKey(transport, key) {
        case .value(let value):
            return (name, value, .value)
        case .missing:
            return (name, nil, .missing)
        case .failed:
            return (name, nil, .failed)
        }
    }

    private enum CountRead {
        case value(Int)
        case missing
        case failed
    }

    private func readFanCount(_ transport: any SMCTransport) -> CountRead {
        guard let info = call(transport, SMCCodec.encodeReadKeyInfo(SMCKey("FNum"))) else { return .failed }
        if info.result != 0 {
            return info.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
        }
        guard let bytes = call(transport, SMCCodec.encodeReadBytes(SMCKey("FNum"), info: info.keyInfo)) else {
            return .failed
        }
        if bytes.result != 0 {
            return bytes.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
        }
        guard let value = SMCCodec.decodeValue(
            type: info.keyInfo.dataType,
            bytes: Array(bytes.bytes.prefix(Int(info.keyInfo.dataSize))),
            size: Int(info.keyInfo.dataSize)
        ) else { return .failed }
        return .value(Int(value.rounded()))
    }

    /// A successful decode is `.value` even when the temperature is outside 1...130.
    private func keyStatus(_ transport: any SMCTransport, _ name: String) -> FanKeyReadStatus {
        guard let key = SMCKey(optional: name) else { return .failed }
        switch readKey(transport, key) {
        case .value: return .value
        case .missing: return .missing
        case .failed: return .failed
        }
    }

    private func readKey(_ transport: any SMCTransport, _ key: SMCKey) -> FanKeyRead {
        guard let info = call(transport, SMCCodec.encodeReadKeyInfo(key)) else { return .failed }
        if info.result != 0 {
            return info.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
        }
        guard let bytes = call(transport, SMCCodec.encodeReadBytes(key, info: info.keyInfo)) else { return .failed }
        if bytes.result != 0 {
            return bytes.result == FanTakeoverSupport.missingKeyResult ? .missing : .failed
        }
        let size = Int(info.keyInfo.dataSize)
        guard let value = SMCCodec.decodeValue(
            type: info.keyInfo.dataType,
            bytes: Array(bytes.bytes.prefix(size)),
            size: size
        ) else { return .failed }
        return .value(value)
    }

    private func readFan(_ transport: any SMCTransport, index: Int, suffix: String) -> Double? {
        guard let key = SMCKey(optional: fanKey(index, suffix)) else { return nil }
        return readNumber(transport, key)
    }

    private func fanKey(_ index: Int, _ suffix: String) -> String {
        "F\(index)\(suffix)"
    }

    private func readNumber(_ transport: any SMCTransport, _ key: SMCKey, info: SMCParamDecoded? = nil) -> Double? {
        let resolved = info ?? call(transport, SMCCodec.encodeReadKeyInfo(key))
        guard let resolved, resolved.result == 0,
              let bytes = call(transport, SMCCodec.encodeReadBytes(key, info: resolved.keyInfo)),
              bytes.result == 0
        else { return nil }
        let size = Int(resolved.keyInfo.dataSize)
        return SMCCodec.decodeValue(type: resolved.keyInfo.dataType, bytes: Array(bytes.bytes.prefix(size)), size: size)
    }

    private func keyCount(_ transport: any SMCTransport) -> UInt32? {
        guard let info = call(transport, SMCCodec.encodeReadKeyInfo(SMCKey("#KEY"))),
              info.result == 0,
              let bytes = call(transport, SMCCodec.encodeReadBytes(SMCKey("#KEY"), info: info.keyInfo)),
              bytes.result == 0,
              let value = SMCCodec.decodeValue(type: SMCKey("ui32"), bytes: Array(bytes.bytes.prefix(4)), size: 4)
        else { return nil }
        return UInt32(value)
    }

    private func keyAt(_ transport: any SMCTransport, _ index: UInt32) -> SMCKey? {
        guard let decoded = call(transport, SMCCodec.encodeReadIndex(index)), decoded.result == 0 else { return nil }
        return decoded.key
    }

    private func call(_ transport: any SMCTransport, _ input: [UInt8]) -> SMCParamDecoded? {
        guard let raw = transport.call(input) else { return nil }
        return SMCCodec.decode(raw)
    }

    private static func fanSuffix(_ key: SMCKey) -> String? {
        let name = key.string
        guard name.count == 4, name.first == "F", let digit = name.dropFirst().first, digit.isNumber else { return nil }
        return String(name.dropFirst(2))
    }
}

enum FanKeyRead: Sendable, Equatable {
    case value(Double)
    case missing
    case failed
}

enum FanModeReadStatus: Sendable, Equatable {
    case value
    case missing
    case failed
    /// The model table does not name a mode key for this Mac.
    case unspecified
}

struct FanControlSnapshot: Sendable, Equatable {
    var temperatures: [SMCTemperature]
    var fans: [FanControlFanSample]
    var observedAt: TimeInterval
    var modelIdentifier: String? = nil
}

struct FanControlFanSample: Sendable, Equatable {
    var index: Int
    var actualRPM: Double?
    var minRPM: Double?
    var maxRPM: Double?
    var mode: Double?
    var modeKey: String?
    var modeRead: FanModeReadStatus = .unspecified
    var targetRPM: Double? = nil
    var targetKey: String? = nil
}

struct FanControlDiscovery: Sendable, Equatable {
    var keyCount: UInt32?
    var scanned: Int
    var temperatures: [SMCTemperature]
    var fanKeyNames: [String]
    var modeKeyNames: [String]
    var targetKeyNames: [String] = []
    var ftstPresent: Bool
    var failed: Bool
}

enum FanControlMachine {
    static func modelIdentifier() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = Data(count: size)
        let status = bytes.withUnsafeMutableBytes { buffer in
            sysctlbyname("hw.model", buffer.baseAddress, &size, nil, 0)
        }
        guard status == 0 else { return nil }
        let string = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return string.isEmpty ? nil : string
    }
}

private extension SMCKey {
    init?(optional fourCC: String) {
        guard fourCC.utf8.count == 4 else { return nil }
        self.init(fourCC)
    }
}
