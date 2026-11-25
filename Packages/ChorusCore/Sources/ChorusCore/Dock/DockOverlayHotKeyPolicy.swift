import Foundation

public enum DockOverlayChordValidation: Equatable, Sendable {
    case ok
    case fnUnsupported
    case needsModifier
    case optionOnlyRestricted
    case reservedForOverlay
    case reservedBySystem(String)
    case conflictsWithChorus(String)
}

public enum DockOverlayHotKeyPolicy {
    public static let timeout: Duration = .seconds(8)

    /// Hold 🌐 fn + ⌃ control together (no third main key). Fi 2026-11-25.
    /// Replaces b145 default 🌐D.
    public static let defaultChord = KeyChord(
        keyCode: KeyChord.modifiersOnlyKeyCode,
        modifiers: [.function, .control]
    )

    public static let functionTriggerFallbacks: [UInt16] = [2, 38, 40] // D, J, K

    private static let autoFunctionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113,
        106, 64, 79, 80,
        90,
        123, 124, 125, 126,
        115, 119, 116, 121,
        117,
        114,
    ]

    public static let reservedFunctionTriggerKeys: [(UInt16, String)] = [
        (0, "Dock 焦點"),
        (8, "控制中心"),
        (14, "表情符號"),
        (3, "全螢幕"),
        (45, "通知"),
        (12, "快速備忘錄"),
        (123, "方向鍵"), (124, "方向鍵"), (125, "方向鍵"), (126, "方向鍵"),
        (51, "Delete"),
        (117, "Delete"),
        (122, "F1–F12"), (120, "F1–F12"), (99, "F1–F12"), (118, "F1–F12"),
        (96, "F1–F12"), (97, "F1–F12"), (98, "F1–F12"), (100, "F1–F12"),
        (101, "F1–F12"), (109, "F1–F12"), (103, "F1–F12"), (111, "F1–F12"),
    ]

    public static let reservedSystemChords: [(KeyChord, String)] = [
        (KeyChord(keyCode: 2, modifiers: [.option, .command]), "隱藏／顯示 Dock"),
        (KeyChord(keyCode: 2, modifiers: [.control, .command]), "字典查詢"),
        (KeyChord(keyCode: 49, modifiers: [.command]), "Spotlight"),
        (KeyChord(keyCode: 49, modifiers: [.option, .command]), "Spotlight 視窗"),
        (KeyChord(keyCode: 49, modifiers: [.control]), "選擇上一個輸入方式"),
        (KeyChord(keyCode: 49, modifiers: [.control, .option]), "選擇下一個輸入方式"),
        (KeyChord(keyCode: 48, modifiers: [.command]), "App 切換"),
        (KeyChord(keyCode: 126, modifiers: [.control]), "Mission Control"),
        (KeyChord(keyCode: 125, modifiers: [.control]), "App 視窗"),
        (KeyChord(keyCode: 123, modifiers: [.control]), "切換空間"),
        (KeyChord(keyCode: 124, modifiers: [.control]), "切換空間"),
        (KeyChord(keyCode: 122, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 120, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 99, modifiers: [.control]), "將焦點移到 Dock"),
        (KeyChord(keyCode: 118, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 96, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 97, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 98, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 100, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 99, modifiers: [.control, .option]), "將焦點移到 Dock"),
        (KeyChord(keyCode: 20, modifiers: [.shift, .command]), "截圖"),
        (KeyChord(keyCode: 21, modifiers: [.shift, .command]), "截圖"),
        (KeyChord(keyCode: 23, modifiers: [.shift, .command]), "截圖"),
    ]

    public static func chordFromRecording(
        keyCode: UInt16,
        carbonModifiers: KeyChord.Modifiers,
        functionFlag: Bool,
        keyLabel: String? = nil
    ) -> KeyChord {
        let carbon = carbonModifiers.intersection([.control, .option, .command, .shift])
        if functionFlag, carbon.isEmpty, !autoFunctionKeyCodes.contains(keyCode) {
            return KeyChord(keyCode: keyCode, modifiers: [.function], keyLabel: keyLabel)
        }
        return KeyChord(keyCode: keyCode, modifiers: carbon, keyLabel: keyLabel)
    }

    public static func validate(
        _ chord: KeyChord,
        functionFlag: Bool = false,
        windowBindings: ShortcutBindings = ShortcutBindings(),
        dockShortcutModifiers: DockShortcutModifiers = .controlOption
    ) -> DockOverlayChordValidation {
        let effective: KeyChord
        if functionFlag, chord.modifiers.intersection([.control, .option, .command, .shift]).isEmpty,
           !chord.modifiers.contains(.function),
           !autoFunctionKeyCodes.contains(chord.keyCode)
        {
            effective = KeyChord(keyCode: chord.keyCode, modifiers: [.function], keyLabel: chord.keyLabel)
        } else {
            effective = chord
        }

        // Hold 🌐+⌃ (no third key) — b146 default. Does not swallow ⌃F2/F3 or fn media.
        if effective.isFunctionControlHold {
            return .ok
        }

        if effective.isFunctionOnly {
            if let match = reservedFunctionTriggerKeys.first(where: { $0.0 == effective.keyCode }) {
                return .reservedBySystem(match.1)
            }
            return .ok
        }

        if effective.modifiers.contains(.function)
            || (functionFlag && !autoFunctionKeyCodes.contains(effective.keyCode)
                && !effective.modifiers.intersection([.control, .option, .command, .shift]).isEmpty)
        {
            return .fnUnsupported
        }

        let mods = effective.modifiers
        if mods.isEmpty, isPlainFunctionKeyOrEscape(effective.keyCode) {
            return .reservedForOverlay
        }

        if mods.intersection([.control, .option, .command]).isEmpty {
            return .needsModifier
        }

        if mods == [.option] || mods == [.option, .shift] {
            return .optionOnlyRestricted
        }

        if let match = reservedSystemChords.first(where: { $0.0 == effective }) {
            return .reservedBySystem(match.1)
        }

        if let command = windowBindings.command(for: effective) {
            return .conflictsWithChorus(command.rawValue)
        }

        if conflictsWithDockBackup(effective, modifiers: dockShortcutModifiers) {
            return .conflictsWithChorus("dock-keyboard-backup")
        }

        return .ok
    }

    public static func isDefaultAvoidingReservedSystemChords() -> Bool {
        validate(defaultChord) == .ok
    }

    public static func triggerRequiresAccessibility(_ chord: KeyChord) -> Bool {
        chord.isFunctionOnly || chord.isFunctionControlHold
    }

    private static func isPlainFunctionKeyOrEscape(_ keyCode: UInt16) -> Bool {
        let fKeys: Set<UInt16> = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 53,
        ]
        return fKeys.contains(keyCode)
    }

    private static func conflictsWithDockBackup(
        _ chord: KeyChord,
        modifiers: DockShortcutModifiers
    ) -> Bool {
        guard modifiers.isValidPair else { return false }
        var expected: KeyChord.Modifiers = []
        if modifiers.control { expected.insert(.control) }
        if modifiers.option { expected.insert(.option) }
        if modifiers.command { expected.insert(.command) }
        if modifiers.shift { expected.insert(.shift) }
        guard chord.modifiers == expected else { return false }
        let fKeys: Set<UInt16> = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        ]
        return fKeys.contains(chord.keyCode)
    }
}
