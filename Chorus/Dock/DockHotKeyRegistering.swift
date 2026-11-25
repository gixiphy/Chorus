import Carbon.HIToolbox
import Foundation

struct DockHotKeyRegistrationResult: Equatable {
    var registeredIDs: [UInt32]
    var failedIDs: [UInt32: OSStatus]
    var rolledBack: Bool
    var restoredPrevious: Bool
    var disabled: Bool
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
