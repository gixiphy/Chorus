import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayHotKeyPolicy")
struct DockOverlayHotKeyPolicyTests {
    @Test("defaultIsControlOptionShiftD")
    func defaultIsControlOptionShiftD() {
        let chord = DockOverlayHotKeyPolicy.defaultChord
        #expect(chord.keyCode == 2)
        #expect(chord.modifiers == [.control, .option, .shift])
        #expect(chord.displayString == "⌃⌥⇧D")
    }

    @Test("defaultAvoidsReservedSystemChords")
    func defaultAvoidsReservedSystemChords() {
        #expect(DockOverlayHotKeyPolicy.isDefaultAvoidingReservedSystemChords())
        #expect(DockOverlayHotKeyPolicy.validate(DockOverlayHotKeyPolicy.defaultChord) == .ok)
    }

    @Test("rejectsFnChord")
    func rejectsFnChord() {
        let chord = KeyChord(keyCode: 0, modifiers: [.control, .option]) // A
        #expect(DockOverlayHotKeyPolicy.validate(chord, functionFlag: true) == .fnUnsupported)
    }

    @Test("rejectsChordWithoutControlOptionCommand")
    func rejectsChordWithoutControlOptionCommand() {
        let chord = KeyChord(keyCode: 2, modifiers: [.shift])
        #expect(DockOverlayHotKeyPolicy.validate(chord) == .needsModifier)
    }

    @Test("rejectsOptionOnlyAndOptionShiftOnly")
    func rejectsOptionOnlyAndOptionShiftOnly() {
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 2, modifiers: [.option]))
                == .optionOnlyRestricted
        )
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 2, modifiers: [.option, .shift]))
                == .optionOnlyRestricted
        )
    }

    @Test("rejectsReservedSystemChords")
    func rejectsReservedSystemChords() {
        let dockToggle = KeyChord(keyCode: 2, modifiers: [.option, .command])
        let result = DockOverlayHotKeyPolicy.validate(dockToggle)
        guard case .reservedBySystem = result else {
            Issue.record("expected reservedBySystem, got \(result)")
            return
        }
    }

    @Test("rejectsPlainFunctionKeysAndEscape")
    func rejectsPlainFunctionKeysAndEscape() {
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 122, modifiers: []))
                == .reservedForOverlay
        )
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 53, modifiers: []))
                == .reservedForOverlay
        )
    }

    @Test("rejectsChorusShortcutCollision")
    func rejectsChorusShortcutCollision() {
        // Default left-third is ⌃⌥D (keyCode 2).
        let leftThird = KeyChord(keyCode: 2, modifiers: [.control, .option])
        let result = DockOverlayHotKeyPolicy.validate(leftThird)
        guard case .conflictsWithChorus = result else {
            Issue.record("expected conflictsWithChorus, got \(result)")
            return
        }

        let dockBackup = KeyChord(keyCode: 122, modifiers: [.control, .option])
        let dockResult = DockOverlayHotKeyPolicy.validate(dockBackup)
        guard case .conflictsWithChorus = dockResult else {
            Issue.record("expected dock backup conflict, got \(dockResult)")
            return
        }
    }
}
