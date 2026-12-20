import ChorusCore
import Darwin
import Foundation

/// Read-only fan capability and sampling. Separate from the display `SMCSensorSession`.
/// Opens a connection, reads, and closes. Never sends a write command.
final class FanControlSensorReader: @unchecked Sendable {
    private let makeTransport: @Sendable () throws -> any SMCTransport
    private let modelIdentifier: @Sendable () -> String?

    init(
        makeTransport: @escaping @Sendable () throws -> any SMCTransport = { try SMCReadOnlyClient() },
        modelIdentifier: @escaping @Sendable () -> String? = { FanControlMachine.modelIdentifier() }
    ) {
        self.makeTransport = makeTransport
        self.modelIdentifier = modelIdentifier
    }

    /// Model plus fan count only. Does not read temperatures and does not keep the connection.
    func readCapability() -> (model: String?, observation: FanCapabilityObservation) {
        let model = modelIdentifier()
        let transport: any SMCTransport
        do {
            transport = try makeTransport()
        } catch {
            return (model, .readFailed)
        }
        defer { transport.close() }
        guard let info = call(transport, SMCCodec.encodeReadKeyInfo(SMCKey("FNum"))) else {
            return (model, .readFailed)
        }
        if info.result != 0 {
            return (model, .keyMissing)
        }
        guard let bytes = call(transport, SMCCodec.encodeReadBytes(SMCKey("FNum"), info: info.keyInfo)),
              bytes.result == 0,
              let value = SMCCodec.decodeValue(
                type: info.keyInfo.dataType,
                bytes: Array(bytes.bytes.prefix(Int(info.keyInfo.dataSize))),
                size: Int(info.keyInfo.dataSize)
              )
        else { return (model, .readFailed) }
        return (model, .fanCount(Int(value.rounded())))
    }

    /// One read of known keys, then close. Pass keys found by `discover`.
    func readSnapshot(fanCount: Int, temperatureKeys: [SMCKey]) -> FanControlSnapshot? {
        guard fanCount > 0 || !temperatureKeys.isEmpty else { return nil }
        let transport: any SMCTransport
        do { transport = try makeTransport() } catch { return nil }
        defer { transport.close() }
        let temperatures = temperatureKeys.compactMap { key -> SMCTemperature? in
            guard let value = readNumber(transport, key), SMCSensorPolicy.isTemperatureInRange(value) else { return nil }
            return SMCTemperature(key: key.string, celsius: value)
        }
        var fans: [FanControlFanSample] = []
        for index in 0..<max(0, fanCount) {
            let mode = readMode(transport, index: index)
            fans.append(FanControlFanSample(
                index: index,
                actualRPM: readFan(transport, index: index, suffix: "Ac"),
                minRPM: readFan(transport, index: index, suffix: "Mn"),
                maxRPM: readFan(transport, index: index, suffix: "Mx"),
                mode: mode.value,
                modeKey: mode.key
            ))
        }
        return FanControlSnapshot(temperatures: temperatures, fans: fans, observedAt: ProcessInfo.processInfo.systemUptime)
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
                if Self.isModeOrTarget(key) {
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
            ftstPresent: ftstPresent,
            failed: false
        )
    }

    private func readMode(_ transport: any SMCTransport, index: Int) -> (key: String?, value: Double?) {
        for suffix in ["Md", "Mo"] {
            let name = fanKey(index, suffix)
            guard let key = SMCKey(optional: name) else { continue }
            if let info = call(transport, SMCCodec.encodeReadKeyInfo(key)), info.result == 0,
               let value = readNumber(transport, key, info: info) {
                return (name, value)
            }
        }
        return (nil, nil)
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

    private static func isModeOrTarget(_ key: SMCKey) -> Bool {
        let name = key.string
        guard name.count == 4, name.first == "F", let digit = name.dropFirst().first, digit.isNumber else { return false }
        return ["Md", "Mo", "Tg"].contains(String(name.dropFirst(2)))
    }
}

struct FanControlSnapshot: Sendable, Equatable {
    var temperatures: [SMCTemperature]
    var fans: [FanControlFanSample]
    var observedAt: TimeInterval
}

struct FanControlFanSample: Sendable, Equatable {
    var index: Int
    var actualRPM: Double?
    var minRPM: Double?
    var maxRPM: Double?
    var mode: Double?
    var modeKey: String?
}

struct FanControlDiscovery: Sendable, Equatable {
    var keyCount: UInt32?
    var scanned: Int
    var temperatures: [SMCTemperature]
    var fanKeyNames: [String]
    var modeKeyNames: [String]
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
