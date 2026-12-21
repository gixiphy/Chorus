import ChorusCore
import Foundation
import IOKit

protocol SMCTransport: Sendable {
    func call(_ input: [UInt8]) -> [UInt8]?
    func close()
}

/// Read-only AppleSMC user client. Only commands 5 / 8 / 9.
final class SMCReadOnlyClient: SMCTransport, @unchecked Sendable {
    private let connection: io_connect_t
    private let ownsConnection: Bool
    private let lock = NSLock()
    private var closed = false

    enum OpenError: Error {
        case serviceMissing
        case openFailed(kern_return_t)
    }

    /// Opens AppleSMC. Throws on failure so callers can map to `.unavailable(.openFailed)`.
    init() throws {
        let matching = IOServiceMatching("AppleSMC")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { throw OpenError.serviceMissing }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS else { throw OpenError.openFailed(kr) }
        connection = conn
        ownsConnection = true
    }

    deinit {
        close()
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        if ownsConnection, connection != 0 {
            IOServiceClose(connection)
        }
    }

    func call(_ input: [UInt8]) -> [UInt8]? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, input.count == SMCCodec.structSize else { return nil }
        let command = input[42]
        guard command == SMCCommand.readBytes.rawValue
            || command == SMCCommand.readIndex.rawValue
            || command == SMCCommand.readKeyInfo.rawValue
        else { return nil }
        var inputStruct = input
        var output = [UInt8](repeating: 0, count: SMCCodec.structSize)
        var outputSize = SMCCodec.structSize
        let kr = inputStruct.withUnsafeMutableBytes { inBuf in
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
        guard kr == KERN_SUCCESS, outputSize == SMCCodec.structSize else { return nil }
        return output
    }

    func readKeyInfo(_ key: SMCKey) -> SMCParamDecoded? {
        guard let raw = call(SMCCodec.encodeReadKeyInfo(key)) else { return nil }
        return SMCCodec.decode(raw)
    }

    func readBytes(_ key: SMCKey) -> SMCParamDecoded? {
        guard let info = readKeyInfo(key), info.result == 0 else { return nil }
        guard let raw = call(SMCCodec.encodeReadBytes(key, info: info.keyInfo)) else { return nil }
        return SMCCodec.decode(raw)
    }

    func keyCount() -> UInt32? {
        guard let info = readKeyInfo(SMCKey("#KEY")),
              info.result == 0,
              info.keyInfo.dataType.string == "ui32"
        else { return nil }
        guard let raw = call(SMCCodec.encodeReadBytes(SMCKey("#KEY"), info: info.keyInfo)),
              let bytes = SMCCodec.decode(raw),
              bytes.result == 0,
              let value = SMCCodec.decodeValue(
                  type: SMCKey("ui32"),
                  bytes: Array(bytes.bytes.prefix(4)),
                  size: 4
              )
        else { return nil }
        return UInt32(value)
    }

    func key(at index: UInt32) -> SMCKey? {
        guard let raw = call(SMCCodec.encodeReadIndex(index)),
              let decoded = SMCCodec.decode(raw),
              decoded.result == 0
        else { return nil }
        return decoded.key
    }
}
