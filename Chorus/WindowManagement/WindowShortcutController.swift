import AppKit
import Carbon.HIToolbox
import ChorusCore

/// 視窗指令的全域快捷鍵，走 Carbon `RegisterEventHotKey`，經由共用 `HotKeyCenter` 分派。
@MainActor
final class WindowShortcutController {
    static let signature: OSType = HotKeyCenter.windowSignature

    private var hotKeys: [WindowCommand: EventHotKeyRef] = [:]
    private var commandsByID: [UInt32: WindowCommand] = [:]
    private let center: HotKeyCenter
    private let onCommand: (WindowCommand) -> Void
    private var registeredWithCenter = false
    /// 這次按住已經觸發過的快捷鍵 id。放開、重新註冊或停止才清除。
    private var heldIDs: Set<UInt32> = []

    init(center: HotKeyCenter, onCommand: @escaping (WindowCommand) -> Void) {
        self.center = center
        self.onCommand = onCommand
    }

    var isActive: Bool { registeredWithCenter }

    /// 以 `bindings` 取代目前註冊的整組快捷鍵。回傳註冊失敗的指令。
    @discardableResult
    func register(_ bindings: ShortcutBindings) -> Set<WindowCommand> {
        unregisterHotKeys()
        heldIDs.removeAll()
        ensureCenterClient()

        var failed: Set<WindowCommand> = []
        for command in WindowCommand.allCases {
            guard let chord = bindings[command] else { continue }
            let id = UInt32(command.order + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(chord.keyCode),
                Self.carbonModifiers(chord.modifiers),
                EventHotKeyID(signature: Self.signature, id: id),
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeys[command] = ref
                commandsByID[id] = command
            } else {
                failed.insert(command)
                ChorusLog.window.notice(
                    "快捷鍵註冊失敗：\(command.rawValue) \(chord.displayString) status=\(status)"
                )
            }
        }
        return failed
    }

    func stop() {
        heldIDs.removeAll()
        unregisterHotKeys()
        if registeredWithCenter {
            center.unregisterClient(signature: Self.signature)
            registeredWithCenter = false
        }
    }

    private func unregisterHotKeys() {
        for ref in hotKeys.values { UnregisterEventHotKey(ref) }
        hotKeys.removeAll()
        commandsByID.removeAll()
    }

    private func ensureCenterClient() {
        guard !registeredWithCenter else { return }
        center.registerClient(signature: Self.signature) { [weak self] id in
            if id.eventKind == UInt32(kEventHotKeyReleased) {
                self?.heldIDs.remove(id.id)
                return
            }
            guard id.eventKind == UInt32(kEventHotKeyPressed) else { return }
            self?.fire(id: id.id)
        }
        registeredWithCenter = true
    }

    private func fire(id: UInt32) {
        guard let command = commandsByID[id] else { return }
        // 同一按住期間的重複按下無條件忽略，放開之前不再前進。
        guard heldIDs.insert(id).inserted else { return }
        onCommand(command)
    }

    private static func carbonModifiers(_ modifiers: KeyChord.Modifiers) -> UInt32 {
        var result = 0
        if modifiers.contains(.command) { result |= cmdKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.control) { result |= controlKey }
        return UInt32(result)
    }
}

extension KeyChord {
    /// 從錄製到的 keyDown 建立；鍵帽字元留作非 ANSI 鍵盤的顯示後備。
    init(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let label = event.charactersIgnoringModifiers?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        self.init(
            keyCode: event.keyCode,
            modifiers: modifiers,
            keyLabel: (label?.isEmpty ?? true) ? nil : label
        )
    }
}

extension ChorusLog {
    /// 視窗排列：快捷鍵註冊、指令結果。
    static let window = ChorusLog(category: "window")
}
