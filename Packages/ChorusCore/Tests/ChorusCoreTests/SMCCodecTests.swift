import Foundation
import Testing
@testable import ChorusCore

@Suite("SMCCodec")
struct SMCCodecTests {
    @Test func keyFourCCRoundTrip() {
        let key = SMCKey("TC0P")
        #expect(key.rawValue == 0x54433050)
        #expect(SMCKey(rawValue: 0x54433050).string == "TC0P")
    }

    @Test func commandsAreReadOnly() {
        #expect(SMCCommand.allCases.map(\.rawValue) == [5, 8, 9])
        #expect(!SMCCommand.allCases.map(\.rawValue).contains(6))
    }

    @Test func encodeReadKeyInfoTC0PIsLittleEndian() {
        let bytes = SMCCodec.encodeReadKeyInfo(SMCKey("TC0P"))
        #expect(bytes.count == 80)
        #expect(Array(bytes[0..<4]) == [0x50, 0x30, 0x43, 0x54])
        #expect(Array(bytes[0..<4]) != [0x54, 0x43, 0x30, 0x50])
        #expect(bytes[42] == 9)
        for index in 0..<80 where index != 42 && !(0..<4).contains(index) {
            #expect(bytes[index] == 0)
        }
    }

    @Test func encodeReadKeyInfoHashKEY() {
        let bytes = SMCCodec.encodeReadKeyInfo(SMCKey("#KEY"))
        #expect(Array(bytes[0..<4]) == [0x59, 0x45, 0x4B, 0x23])
        #expect(bytes[42] == 9)
    }

    @Test func encodeReadIndexPutsIndexInData32() {
        let bytes = SMCCodec.encodeReadIndex(42)
        #expect(bytes.count == 80)
        #expect(bytes[42] == 8)
        #expect(Array(bytes[0..<4]) == [0, 0, 0, 0])
        #expect(Array(bytes[44..<48]) == [42, 0, 0, 0])
    }

    @Test func decodeFixtureKeyInfo() {
        var bytes = [UInt8](repeating: 0, count: 80)
        bytes[28] = 0x02
        bytes[32] = 0x38
        bytes[33] = 0x37
        bytes[34] = 0x70
        bytes[35] = 0x73
        bytes[44] = 0x10
        let decoded = SMCCodec.decode(bytes)
        #expect(decoded?.keyInfo.dataSize == 2)
        #expect(decoded?.keyInfo.dataType == SMCKey("sp78"))
        #expect(decoded?.data32 == 16)
    }

    @Test func nativeStructCrossCheckLittleEndian() {
        // 20 × UInt32 = 80 bytes; first word is `key` in host order (little-endian on arm64).
        struct NativeSMCParam {
            var w0: UInt32 = 0
            var w1: UInt32 = 0
            var w2: UInt32 = 0
            var w3: UInt32 = 0
            var w4: UInt32 = 0
            var w5: UInt32 = 0
            var w6: UInt32 = 0
            var w7: UInt32 = 0
            var w8: UInt32 = 0
            var w9: UInt32 = 0
            var w10: UInt32 = 0
            var w11: UInt32 = 0
            var w12: UInt32 = 0
            var w13: UInt32 = 0
            var w14: UInt32 = 0
            var w15: UInt32 = 0
            var w16: UInt32 = 0
            var w17: UInt32 = 0
            var w18: UInt32 = 0
            var w19: UInt32 = 0
        }
        #expect(MemoryLayout<NativeSMCParam>.size == 80)
        var native = NativeSMCParam()
        native.w0 = SMCKey("TC0P").rawValue
        let nativeBytes = withUnsafeBytes(of: &native) { Array($0) }
        let codecBytes = SMCCodec.encodeReadKeyInfo(SMCKey("TC0P"))
        #expect(Array(nativeBytes[0..<4]) == Array(codecBytes[0..<4]))
    }

    @Test func decodeTypedPayloads() {
        #expect(SMCCodec.decodeValue(type: SMCKey("flt "), bytes: [0x00, 0x00, 0x28, 0x42], size: 4) == 42.0)
        #expect(SMCCodec.decodeValue(type: SMCKey("sp78"), bytes: [0x2A, 0x80], size: 2) == 42.5)
        #expect(SMCCodec.decodeValue(type: SMCKey("fpe2"), bytes: [0x1F, 0x40], size: 2) == 2000)
        #expect(SMCCodec.decodeValue(type: SMCKey("zzzz"), bytes: [0x01], size: 1) == nil)
        #expect(SMCCodec.decodeValue(type: SMCKey("sp78"), bytes: [0x2A], size: 2) == nil)
    }
}
