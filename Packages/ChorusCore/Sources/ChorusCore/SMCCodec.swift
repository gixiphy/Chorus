import Foundation

/// FourCC key as AppleSMC native `UInt32` (numeric FourCC value).
public struct SMCKey: Sendable, Hashable, Equatable, Codable {
    public let rawValue: UInt32

    public init(_ fourCC: String) {
        precondition(fourCC.utf8.count == 4, "SMC keys are exactly 4 ASCII bytes")
        var value: UInt32 = 0
        for byte in fourCC.utf8 {
            value = (value << 8) | UInt32(byte)
        }
        rawValue = value
    }

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public var string: String {
        let bytes: [UInt8] = [
            UInt8((rawValue >> 24) & 0xFF),
            UInt8((rawValue >> 16) & 0xFF),
            UInt8((rawValue >> 8) & 0xFF),
            UInt8(rawValue & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}

/// Read-only AppleSMC commands. Write (6) is intentionally absent.
public enum SMCCommand: UInt8, CaseIterable, Sendable {
    case readBytes = 5
    case readIndex = 8
    case readKeyInfo = 9
}

public struct SMCKeyInfo: Sendable, Equatable {
    public var dataSize: UInt32
    public var dataType: SMCKey
    public var attributes: UInt8

    public init(dataSize: UInt32, dataType: SMCKey, attributes: UInt8 = 0) {
        self.dataSize = dataSize
        self.dataType = dataType
        self.attributes = attributes
    }
}

public struct SMCParamDecoded: Sendable, Equatable {
    public var key: SMCKey
    public var keyInfo: SMCKeyInfo
    public var result: UInt8
    public var status: UInt8
    public var data8: UInt8
    public var data32: UInt32
    public var bytes: [UInt8]

    public init(
        key: SMCKey,
        keyInfo: SMCKeyInfo,
        result: UInt8,
        status: UInt8,
        data8: UInt8,
        data32: UInt32,
        bytes: [UInt8]
    ) {
        self.key = key
        self.keyInfo = keyInfo
        self.result = result
        self.status = status
        self.data8 = data8
        self.data32 = data32
        self.bytes = bytes
    }
}

public enum SMCCodec {
    public static let structSize = 80

    public static func encodeReadKeyInfo(_ key: SMCKey) -> [UInt8] {
        encode(key: key, command: .readKeyInfo)
    }

    /// `readBytes` requires `dataSize` / `dataType` from a prior `readKeyInfo`.
    public static func encodeReadBytes(_ key: SMCKey, info: SMCKeyInfo) -> [UInt8] {
        var bytes = encode(key: key, command: .readBytes)
        writeUInt32LE(info.dataSize, to: &bytes, at: 28)
        writeUInt32LE(info.dataType.rawValue, to: &bytes, at: 32)
        bytes[36] = info.attributes
        return bytes
    }

    public static func encodeReadIndex(_ index: UInt32) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: structSize)
        // AppleSMC readIndex takes the index in data32 (offset 44), not key.
        writeUInt32LE(index, to: &bytes, at: 44)
        bytes[42] = SMCCommand.readIndex.rawValue
        return bytes
    }

    public static func decode(_ bytes: [UInt8]) -> SMCParamDecoded? {
        guard bytes.count == structSize else { return nil }
        let key = SMCKey(rawValue: readUInt32LE(bytes, at: 0))
        let dataSize = readUInt32LE(bytes, at: 28)
        let dataType = SMCKey(rawValue: readUInt32LE(bytes, at: 32))
        let attributes = bytes[36]
        let result = bytes[40]
        let status = bytes[41]
        let data8 = bytes[42]
        let data32 = readUInt32LE(bytes, at: 44)
        let payload = Array(bytes[48..<80])
        return SMCParamDecoded(
            key: key,
            keyInfo: SMCKeyInfo(dataSize: dataSize, dataType: dataType, attributes: attributes),
            result: result,
            status: status,
            data8: data8,
            data32: data32,
            bytes: payload
        )
    }

    /// Decode SMC register bytes for a known data type. Unknown → nil.
    public static func decodeValue(type: SMCKey, bytes: [UInt8], size: Int) -> Double? {
        guard size > 0, bytes.count >= size else { return nil }
        let slice = Array(bytes.prefix(size))
        switch type.string {
        case "flt ":
            guard slice.count >= 4 else { return nil }
            let bits = UInt32(littleEndian: UInt32(slice[0])
                | UInt32(slice[1]) << 8
                | UInt32(slice[2]) << 16
                | UInt32(slice[3]) << 24)
            return Double(Float(bitPattern: bits))
        case "sp78":
            // Register payload is big-endian; assemble from wire order directly.
            guard slice.count >= 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(slice[0]) << 8 | UInt16(slice[1]))
            return Double(raw) / 256.0
        case "fpe2":
            guard slice.count >= 2 else { return nil }
            let raw = UInt16(slice[0]) << 8 | UInt16(slice[1])
            return Double(raw) / 4.0
        case "ui8 ":
            return Double(slice[0])
        case "ui16":
            guard slice.count >= 2 else { return nil }
            let raw = UInt16(slice[0]) << 8 | UInt16(slice[1])
            return Double(raw)
        case "ui32":
            guard slice.count >= 4 else { return nil }
            let raw = UInt32(slice[0]) << 24
                | UInt32(slice[1]) << 16
                | UInt32(slice[2]) << 8
                | UInt32(slice[3])
            return Double(raw)
        default:
            return nil
        }
    }

    public static func isDecodableType(_ type: SMCKey) -> Bool {
        ["flt ", "sp78", "fpe2", "ui8 ", "ui16", "ui32"].contains(type.string)
    }

    private static func encode(key: SMCKey, command: SMCCommand) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: structSize)
        writeUInt32LE(key.rawValue, to: &bytes, at: 0)
        bytes[42] = command.rawValue
        return bytes
    }

    private static func writeUInt32LE(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        let le = value.littleEndian
        bytes[offset] = UInt8(le & 0xFF)
        bytes[offset + 1] = UInt8((le >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((le >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((le >> 24) & 0xFF)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(littleEndian: UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24)
    }
}
