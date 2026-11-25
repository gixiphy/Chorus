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

    /// Control-Option-Shift-D (Carbon keyCode 2).
    public static let defaultChord = KeyChord(
        keyCode: 2,
        modifiers: [.control, .option, .shift]
    )

    /// Keys that AppKit often tags with `.function` without the user holding fn/Globe.
    private static let autoFunctionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, // F1–F12
        105, 107, 113, // F13–F15 (common)
        106, 64, 79, 80, // F16–F19
        90, // F20
        123, 124, 125, 126, // arrows
        115, 119, 116, 121, // Home/End/PgUp/PgDn
        117, // Forward Delete
        114, // Help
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
        (KeyChord(keyCode: 99, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 118, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 96, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 97, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 98, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 100, modifiers: [.control]), "鍵盤導覽"),
        (KeyChord(keyCode: 20, modifiers: [.shift, .command]), "截圖"),
        (KeyChord(keyCode: 21, modifiers: [.shift, .command]), "截圖"),
        (KeyChord(keyCode: 23, modifiers: [.shift, .command]), "截圖"),
    ]

    public static func validate(
        _ chord: KeyChord,
        functionFlag: Bool = false,
        windowBindings: ShortcutBindings = ShortcutBindings(),
        dockShortcutModifiers: DockShortcutModifiers = .controlOption
    ) -> DockOverlayChordValidation {
        if functionFlag, !autoFunctionKeyCodes.contains(chord.keyCode) {
            return .fnUnsupported
        }

        let mods = chord.modifiers
        if mods.isEmpty, isPlainFunctionKeyOrEscape(chord.keyCode) {
            return .reservedForOverlay
        }

        if mods.intersection([.control, .option, .command]).isEmpty {
            return .needsModifier
        }

        // macOS 15+ RegisterEventHotKey rejects option-only and option+shift-only.
        if mods == [.option] || mods == [.option, .shift] {
            return .optionOnlyRestricted
        }

        if let match = reservedSystemChords.first(where: { $0.0 == chord }) {
            return .reservedBySystem(match.1)
        }

        if let command = windowBindings.command(for: chord) {
            return .conflictsWithChorus(command.rawValue)
        }

        if conflictsWithDockBackup(chord, modifiers: dockShortcutModifiers) {
            return .conflictsWithChorus("dock-keyboard-backup")
        }

        return .ok
    }

    public static func isDefaultAvoidingReservedSystemChords() -> Bool {
        !reservedSystemChords.contains { $0.0 == defaultChord }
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
