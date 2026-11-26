import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation

@MainActor
final class DockOverlayKeySession {
    static let signature: OSType = HotKeyCenter.dockOverlaySessionSignature
    /// Esc uses a high id so slot hotkeys can occupy 1…36.
    static let escapeID: UInt32 = 100
    static let escapeKeyCode: UInt32 = 53

    private let center: HotKeyCenter
    private let registrar: DockHotKeyRegistering
    private let onKey: (Int) -> Void
    private let onEscape: () -> Void

    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var registeredIDs: [UInt32] = []
    private(set) var failedIDs: [UInt32: OSStatus] = [:]
    private(set) var isActive = false
    private var clientRegistered = false

    init(
        center: HotKeyCenter,
        registrar: DockHotKeyRegistering = .carbon,
        onKey: @escaping (Int) -> Void,
        onEscape: @escaping () -> Void
    ) {
        self.center = center
        self.registrar = registrar
        self.onKey = onKey
        self.onEscape = onEscape
    }

    /// Begins the session and registers the first `keyCount` QWERTY-position keys (0…36).
    @discardableResult
    func begin(keyCount: Int) -> Bool {
        end()
        ensureClient()
        failedIDs = [:]
        registeredIDs = []
        let count = min(max(keyCount, 0), DockOverlayKeyboardOrder.keys.count)
        for slot in 0..<count {
            let key = DockOverlayKeyboardOrder.keys[slot]
            register(id: UInt32(slot + 1), keyCode: key.keyCode, modifiers: 0)
        }
        register(id: Self.escapeID, keyCode: Self.escapeKeyCode, modifiers: 0)
        isActive = true
        return true
    }

    func end() {
        for ref in hotKeys.values {
            registrar.unregister(ref)
        }
        hotKeys.removeAll()
        registeredIDs.removeAll()
        failedIDs.removeAll()
        isActive = false
        if clientRegistered {
            center.unregisterClient(signature: Self.signature)
            clientRegistered = false
        }
    }

    var sessionFailedFunctionKeys: [UInt32] {
        failedIDs.keys.filter { $0 != Self.escapeID }.sorted()
    }

    private func ensureClient() {
        guard !clientRegistered else { return }
        center.registerClient(signature: Self.signature) { [weak self] id in
            self?.handle(id)
        }
        clientRegistered = true
    }

    private func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let (status, ref) = registrar.register(keyCode, modifiers, hotKeyID)
        if status == noErr, let ref {
            hotKeys[id] = ref
            registeredIDs.append(id)
        } else {
            failedIDs[id] = status
        }
    }

    private func handle(_ id: HotKeyCenterID) {
        guard isActive, id.eventKind == UInt32(kEventHotKeyPressed) else { return }
        if id.id == Self.escapeID {
            onEscape()
            return
        }
        let slot = Int(id.id) - 1
        guard (0..<DockOverlayKeyboardOrder.keys.count).contains(slot) else { return }
        onKey(slot)
    }
}
