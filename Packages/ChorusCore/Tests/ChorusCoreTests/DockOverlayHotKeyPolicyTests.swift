import Foundation
import Testing
@testable import ChorusCore

@Suite("DockOverlayHotKeyPolicy")
struct DockOverlayHotKeyPolicyTests {
    @Test("defaultIsFnControlHold")
    func defaultIsFnControlHold() {
        let chord = DockOverlayHotKeyPolicy.defaultChord
        #expect(chord.keyCode == KeyChord.modifiersOnlyKeyCode)
        #expect(chord.modifiers == [.function, .control])
        #expect(chord.displayString == "🌐⌃")
        #expect(chord.isFunctionControlHold)
        #expect(!chord.isFunctionOnly)
    }

    @Test("defaultAvoidsReservedSystemChords")
    func defaultAvoidsReservedSystemChords() {
        #expect(DockOverlayHotKeyPolicy.isDefaultAvoidingReservedSystemChords())
        #expect(DockOverlayHotKeyPolicy.validate(DockOverlayHotKeyPolicy.defaultChord) == .ok)
    }

    @Test("acceptsFnDAndRejectsReservedFnSystemKeys")
    func acceptsFnDAndRejectsReservedFnSystemKeys() {
        #expect(
            DockOverlayHotKeyPolicy.validate(
                KeyChord(keyCode: 2, modifiers: [.function])
            ) == .ok
        )
        let reservedE = KeyChord(keyCode: 14, modifiers: [.function])
        guard case .reservedBySystem(let name) = DockOverlayHotKeyPolicy.validate(reservedE) else {
            Issue.record("expected reservedBySystem for fn＋E")
            return
        }
        #expect(name == "表情符號")
    }

    @Test("rejectsFnMixedWithCarbonModifiersOnMainKey")
    func rejectsFnMixedWithCarbonModifiersOnMainKey() {
        let chord = KeyChord(keyCode: 2, modifiers: [.control, .option])
        #expect(DockOverlayHotKeyPolicy.validate(chord, functionFlag: true) == .fnUnsupported)
        #expect(
            DockOverlayHotKeyPolicy.validate(
                KeyChord(keyCode: 2, modifiers: [.function, .control])
            ) == .fnUnsupported
        )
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

        let controlF3 = KeyChord(keyCode: 99, modifiers: [.control])
        guard case .reservedBySystem(let dockFocus) = DockOverlayHotKeyPolicy.validate(controlF3)
        else {
            Issue.record("expected Control-F3 reserved as 將焦點移到 Dock")
            return
        }
        #expect(dockFocus == "將焦點移到 Dock")

        let controlOptionF3 = KeyChord(keyCode: 99, modifiers: [.control, .option])
        guard case .reservedBySystem(let name) = DockOverlayHotKeyPolicy.validate(controlOptionF3)
        else {
            Issue.record("expected ⌃⌥F3 reserved")
            return
        }
        #expect(name == "將焦點移到 Dock")
    }

    @Test("rejectsPlainOverlayKeysAndEscape")
    func rejectsPlainOverlayKeysAndEscape() {
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 12, modifiers: [])) // q
                == .reservedForOverlay
        )
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 18, modifiers: [])) // 1
                == .reservedForOverlay
        )
        #expect(
            DockOverlayHotKeyPolicy.validate(KeyChord(keyCode: 53, modifiers: []))
                == .reservedForOverlay
        )
    }

    @Test("rejectsChorusShortcutCollision")
    func rejectsChorusShortcutCollision() {
        let leftThird = KeyChord(keyCode: 2, modifiers: [.control, .option])
        let result = DockOverlayHotKeyPolicy.validate(leftThird)
        guard case .conflictsWithChorus = result else {
            Issue.record("expected conflictsWithChorus, got \(result)")
            return
        }
        // Keyboard backup removed in b147 — ⌃⌥F-keys no longer conflict as dock-backup.
        let formerBackup = KeyChord(keyCode: 122, modifiers: [.control, .option])
        #expect(DockOverlayHotKeyPolicy.validate(formerBackup) == .ok)
    }

    @Test("chordFromRecordingMapsFnKeyToFunctionOnly")
    func chordFromRecordingMapsFnKeyToFunctionOnly() {
        let chord = DockOverlayHotKeyPolicy.chordFromRecording(
            keyCode: 2,
            carbonModifiers: [],
            functionFlag: true,
            keyLabel: "D"
        )
        #expect(chord == KeyChord(keyCode: 2, modifiers: [.function], keyLabel: "D"))
        #expect(chord.isFunctionOnly)
    }

    @Test("triggerRequiresAccessibilityForFnPaths")
    func triggerRequiresAccessibilityForFnPaths() {
        #expect(DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
            DockOverlayHotKeyPolicy.defaultChord
        ))
        #expect(DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
            KeyChord(keyCode: 2, modifiers: [.function])
        ))
        #expect(!DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
            KeyChord(keyCode: 2, modifiers: [.control, .option, .shift])
        ))
    }
}
