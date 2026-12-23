import Foundation
import Testing
@testable import ChorusCore

@Suite("視窗動作參數")
struct WindowActionCodingTests {
    @Test("13 種排列與 auto 都能往返")
    func arrangeRoundTrip() throws {
        var layouts: [WindowActionCoding.ArrangeLayout] = [.auto]
        layouts += WindowArrangement.allCases.map { .arrangement($0) }
        #expect(WindowArrangement.allCases.count == 13)
        for layout in layouts {
            let value = WindowActionCoding.ArrangeWindows(
                layout: layout,
                display: .uuid("ABC-123"),
                primary: .bundleID("com.apple.Safari")
            )
            let encoded = WindowActionCoding.encode(value)
            #expect(try WindowActionCoding.parseArrange(encoded) == value)
        }
        let builtin = WindowActionCoding.ArrangeWindows(layout: .auto, display: .builtin, primary: .meeting)
        #expect(try WindowActionCoding.parseArrange(WindowActionCoding.encode(builtin)) == builtin)
    }

    @Test("未知鍵、重複鍵、空值都回 badValue")
    func arrangeRejects() {
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange("leftRight,foo=1") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange("leftRight,display=A,display=B") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange("leftRight,display=") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange("") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange("notALayout") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseArrange(nil) }
    }

    @Test("hideApps 兩種寫法")
    func hideParsing() throws {
        #expect(try WindowActionCoding.parseHide("others") == .others(keep: []))
        #expect(try WindowActionCoding.parseHide("others,keep=a+b") == .others(keep: ["a", "b"]))
        #expect(try WindowActionCoding.parseHide("com.apple.Safari+com.apple.finder")
            == .listed(["com.apple.Safari", "com.apple.finder"]))
        #expect(throws: ControlError.self) { try WindowActionCoding.parseHide("") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseHide("others,keep=") }
        #expect(throws: ControlError.self) { try WindowActionCoding.parseHide("a+") }
    }

    @Test("restoreWindows 省略等於 group")
    func restoreParsing() throws {
        #expect(try WindowActionCoding.parseRestore(nil) == .group)
        #expect(try WindowActionCoding.parseRestore("") == .group)
        #expect(try WindowActionCoding.parseRestore("last") == .last)
        #expect(try WindowActionCoding.parseRestore("group") == .group)
        #expect(throws: ControlError.self) { try WindowActionCoding.parseRestore("all") }
    }
}
