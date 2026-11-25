import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayMediaKeyMap")
struct DockOverlayMediaKeyMapTests {
    @Test("brightnessMediaAndVolumeKeysMapToSlots")
    func brightnessMediaAndVolumeKeysMapToSlots() {
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 3) == 1)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 2) == 2)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 18) == 7)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 16) == 8)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 17) == 9)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 7) == 10)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 1) == 11)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 0) == 12)
    }

    @Test("unmappedKeysReturnNil")
    func unmappedKeysReturnNil() {
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 4) == nil)
        #expect(DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: 99) == nil)
    }
}