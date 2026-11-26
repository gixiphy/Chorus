import Carbon.HIToolbox
import Foundation

struct HotKeyCenterID: Hashable, Sendable {
    var signature: OSType
    var id: UInt32
    var eventKind: UInt32

    init(signature: OSType, id: UInt32, eventKind: UInt32 = UInt32(kEventHotKeyPressed)) {
        self.signature = signature
        self.id = id
        self.eventKind = eventKind
    }
}

@MainActor
final class HotKeyCenter {
    static let windowSignature: OSType = 0x4348_574D // 'CHWM'
    static let dockSignature: OSType = 0x4348_444B // 'CHDK'
    static let dockOverlayTriggerSignature: OSType = 0x4348_4454 // 'CHDT'
    static let dockOverlaySessionSignature: OSType = 0x4348_4453 // 'CHDS'

    typealias Handler = (HotKeyCenterID) -> Void

    private var handlers: [OSType: Handler] = [:]
    /// Carbon retains this across isolation; cleared in `deinit` / `removeHandler`.
    nonisolated(unsafe) private var eventHandler: EventHandlerRef?
    private var installStatus: OSStatus = noErr

    var lastInstallStatus: OSStatus { installStatus }
    var isInstalled: Bool { eventHandler != nil }

    deinit {
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    func registerClient(signature: OSType, handler: @escaping Handler) {
        handlers[signature] = handler
        installIfNeeded()
    }

    func unregisterClient(signature: OSType) {
        handlers.removeValue(forKey: signature)
        if handlers.isEmpty {
            removeHandler()
        }
    }

    func stop() {
        handlers.removeAll()
        removeHandler()
    }

    private func installIfNeeded() {
        guard eventHandler == nil else { return }
        let pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let released = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyReleased)
        )
        var specs = [pressed, released]
        // Carbon may deliver on the main thread without Swift MainActor isolation.
        // Never MainActor.assumeIsolated here — that SIGTRAPs under Swift Testing.
        installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let kind = GetEventKind(event)
                let centerID = HotKeyCenterID(
                    signature: hotKeyID.signature,
                    id: hotKeyID.id,
                    eventKind: kind
                )
                let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    _ = center.dispatch(centerID)
                }
                return noErr
            },
            2,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        if installStatus != noErr {
            eventHandler = nil
        }
    }

    /// Internal for tests and the Carbon callback.
    @discardableResult
    func dispatch(_ id: HotKeyCenterID) -> OSStatus {
        guard let handler = handlers[id.signature] else {
            return OSStatus(eventNotHandledErr)
        }
        handler(id)
        return noErr
    }

    private func removeHandler() {
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        eventHandler = nil
    }
}
