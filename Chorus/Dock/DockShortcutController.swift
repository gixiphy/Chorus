import Carbon.HIToolbox
import ChorusCore
import Foundation

struct DockHotKeyRegistrationResult: Equatable {
    var registeredIDs: [UInt32]
    var failedIDs: [UInt32: OSStatus]
    var rolledBack: Bool
    var restoredPrevious: Bool
    var disabled: Bool
}

struct DockHotKeySpec: Equatable {
    var id: UInt32
    var keyCode: UInt32
    var modifiers: UInt32
    var slot: DockSlot
}

@MainActor
struct DockHotKeyRegistering {
    var register: (_ keyCode: UInt32, _ modifiers: UInt32, _ id: EventHotKeyID) -> (OSStatus, EventHotKeyRef?)
    var unregister: (EventHotKeyRef) -> Void

    static let carbon = DockHotKeyRegistering(
        register: { keyCode, modifiers, id in
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                modifiers,
                id,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            return (status, status == noErr ? ref : nil)
        },
        unregister: { ref in
            UnregisterEventHotKey(ref)
        }
    )
}

@MainActor
final class DockShortcutController {
    static let signature: OSType = HotKeyCenter.dockSignature

    private let center: HotKeyCenter
    private let registrar: DockHotKeyRegistering
    private let onPressed: (DockSlot) -> Void
    private let onReleased: (() -> Void)?

    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var specsByID: [UInt32: DockHotKeySpec] = [:]
    private var pressedIDs = Set<UInt32>()
    private(set) var lastResult = DockHotKeyRegistrationResult(
        registeredIDs: [], failedIDs: [:], rolledBack: false, restoredPrevious: false, disabled: false
    )

    init(
        center: HotKeyCenter,
        registrar: DockHotKeyRegistering = .carbon,
        onPressed: @escaping (DockSlot) -> Void,
        onReleased: (() -> Void)? = nil
    ) {
        self.center = center
        self.registrar = registrar
        self.onPressed = onPressed
        self.onReleased = onReleased
        center.registerClient(signature: Self.signature) { [weak self] id in
            self?.handle(id)
        }
    }

    func apply(snapshot: DockSnapshot, settings: DockSettings, pageIndex: Int) {
        guard settings.shortcutsCanActivate else {
            // Already stopped — toggling unrelated Dock settings must not churn refs.
            if lastResult.disabled, hotKeys.isEmpty {
                return
            }
            stop()
            lastResult = DockHotKeyRegistrationResult(
                registeredIDs: [], failedIDs: [:], rolledBack: false, restoredPrevious: false, disabled: true
            )
            return
        }

        let (pages, active) = DockShortcutMapping.pages(from: snapshot, pendingPageIndex: pageIndex)
        guard pages.indices.contains(active) else {
            if hotKeys.isEmpty, !lastResult.disabled, lastResult.registeredIDs.isEmpty {
                return
            }
            unregisterAll()
            lastResult = DockHotKeyRegistrationResult(
                registeredIDs: [], failedIDs: [:], rolledBack: false, restoredPrevious: false, disabled: false
            )
            return
        }

        let page = pages[active]
        let modifiers = Self.carbonModifiers(settings.shortcutModifiers)
        var newSpecs: [DockHotKeySpec] = []
        for (index, entry) in page.entries.enumerated() {
            guard entry != nil else { continue }
            newSpecs.append(
                DockHotKeySpec(
                    id: UInt32(index + 1),
                    keyCode: Self.functionKeyCode(slotIndex: index),
                    modifiers: modifiers,
                    slot: DockShortcutMapping.slot(
                        snapshotVersion: snapshot.version,
                        pageIndex: active,
                        slotIndex: index
                    )
                )
            )
        }

        // Same chord set already live — e.g. only status-item visibility flipped.
        // Enabling/disabling shortcuts still goes through the paths above / below.
        let currentSpecs = specsByID.values.sorted { $0.id < $1.id }
        let desiredSpecs = newSpecs.sorted { $0.id < $1.id }
        if currentSpecs == desiredSpecs, !desiredSpecs.isEmpty, !lastResult.disabled {
            return
        }

        let previousSpecs = Array(specsByID.values)
        unregisterAll()

        let (registered, failed) = register(specs: newSpecs)
        if failed.isEmpty {
            lastResult = DockHotKeyRegistrationResult(
                registeredIDs: registered,
                failedIDs: [:],
                rolledBack: false,
                restoredPrevious: false,
                disabled: false
            )
            return
        }

        unregisterAll()
        let (restoredIDs, restoreFailed) = register(specs: previousSpecs)
        if restoreFailed.isEmpty, !previousSpecs.isEmpty {
            lastResult = DockHotKeyRegistrationResult(
                registeredIDs: restoredIDs,
                failedIDs: failed,
                rolledBack: true,
                restoredPrevious: true,
                disabled: false
            )
            return
        }

        unregisterAll()
        lastResult = DockHotKeyRegistrationResult(
            registeredIDs: [],
            failedIDs: failed,
            rolledBack: true,
            restoredPrevious: false,
            disabled: true
        )
    }

    func stop() {
        unregisterAll()
        pressedIDs.removeAll()
    }

    private func register(specs: [DockHotKeySpec]) -> (registered: [UInt32], failed: [UInt32: OSStatus]) {
        var registered: [UInt32] = []
        var failed: [UInt32: OSStatus] = [:]
        for spec in specs {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: spec.id)
            let (status, ref) = registrar.register(spec.keyCode, spec.modifiers, hotKeyID)
            if status == noErr, let ref {
                hotKeys[spec.id] = ref
                specsByID[spec.id] = spec
                registered.append(spec.id)
            } else {
                failed[spec.id] = status
            }
        }
        return (registered, failed)
    }

    private func handle(_ id: HotKeyCenterID) {
        if id.eventKind == UInt32(kEventHotKeyPressed) {
            guard !pressedIDs.contains(id.id) else { return }
            pressedIDs.insert(id.id)
            if let slot = specsByID[id.id]?.slot {
                onPressed(slot)
            }
        } else if id.eventKind == UInt32(kEventHotKeyReleased) {
            pressedIDs.remove(id.id)
            onReleased?()
        }
    }

    private func unregisterAll() {
        for ref in hotKeys.values {
            registrar.unregister(ref)
        }
        hotKeys.removeAll()
        specsByID.removeAll()
    }

    static func carbonModifiers(_ modifiers: DockShortcutModifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.control { result |= UInt32(controlKey) }
        if modifiers.option { result |= UInt32(optionKey) }
        if modifiers.command { result |= UInt32(cmdKey) }
        if modifiers.shift { result |= UInt32(shiftKey) }
        return result
    }

    /// F1–F12 virtual key codes (Carbon).
    static func functionKeyCode(slotIndex: Int) -> UInt32 {
        let codes: [UInt32] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        ]
        return codes[min(max(slotIndex, 0), codes.count - 1)]
    }
}
