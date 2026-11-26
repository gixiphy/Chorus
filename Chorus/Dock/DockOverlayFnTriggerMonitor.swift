import AppKit
import ChorusCore
import CoreGraphics
import Foundation

/// Tap for Dock overlay triggers that need Accessibility (fn/Globe involved).
/// - fn + key: keyDown with exactly `.function`
/// - fn + control hold: flagsChanged when flags become exactly `.function + .control`
/// While the overlay is open, the same hold tap also swallows session keyDown/keyUp
/// for the labeled slots (so ⌃ need not be released first).
/// Lone fn / lone control / ⌃F-keys / fn media keys are never swallowed.
@MainActor
protocol DockOverlayFnTriggerInstalling: AnyObject {
    var isInstalled: Bool { get }
    var installCount: Int { get }
    var removeCount: Int { get }
    var sessionKeysActive: Bool { get }
    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool
    /// Hold chord: fire when modifier flags become exactly the requested set.
    func installHold(modifiers: KeyChord.Modifiers, onTrigger: @escaping () -> Void) -> Bool
    /// Overlay-open session: map physical keyCodes to slots while hold tap is active.
    func beginSessionKeys(
        _ slotsByKeyCode: [UInt16: Int],
        onSlot: @escaping (Int) -> Void,
        onEscape: @escaping () -> Void
    )
    func endSessionKeys()
    func remove()
}

@MainActor
final class CarbonDockOverlayFnTriggerInstaller: DockOverlayFnTriggerInstalling {
    private enum Mode {
        case keyDown(keyCode: UInt16)
        case hold(modifiers: KeyChord.Modifiers)
    }

    private(set) var isInstalled = false
    private(set) var installCount = 0
    private(set) var removeCount = 0
    /// Mirror of the mask actually passed to `CGEvent.tapCreate`.
    private(set) var lastEventsOfInterestForTesting: CGEventMask = 0
    /// Observes the exact `eventsOfInterest` argument handed to `CGEvent.tapCreate`.
    /// Tests must assert this probe — a separately mutated recording is not enough.
    static var tapCreateEventsOfInterestProbeForTesting: ((CGEventMask) -> Void)?
    /// Test seam that replaces `CGEvent.tapCreate`. The mask argument here is what
    /// the system API would receive — probes that fire earlier can still diverge.
    static var tapCreateHookForTesting: ((
        _ eventsOfInterest: CGEventMask,
        _ callback: CGEventTapCallBack,
        _ userInfo: UnsafeMutableRawPointer?
    ) -> CFMachPort?)?
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var onTrigger: (() -> Void)?
    private var mode: Mode = .keyDown(keyCode: 2)
    private var holdEngaged = false

    private var sessionSlots: [UInt16: Int]?
    private var onSessionSlot: ((Int) -> Void)?
    private var onSessionEscape: (() -> Void)?
    private var swallowedUntilKeyUp: Set<UInt16> = []

    var sessionKeysActive: Bool { sessionSlots != nil }
    /// Formal session map installed by `beginSessionKeys` (nil when inactive).
    var sessionSlotsForTesting: [UInt16: Int]? { sessionSlots }

    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool {
        install(
            mode: .keyDown(keyCode: keyCode),
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            onTrigger: onTrigger
        )
    }

    func installHold(modifiers: KeyChord.Modifiers, onTrigger: @escaping () -> Void) -> Bool {
        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue)
                | (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
        )
        return install(
            mode: .hold(modifiers: modifiers),
            eventsOfInterest: mask,
            onTrigger: onTrigger
        )
    }

    func beginSessionKeys(
        _ slotsByKeyCode: [UInt16: Int],
        onSlot: @escaping (Int) -> Void,
        onEscape: @escaping () -> Void
    ) {
        sessionSlots = slotsByKeyCode
        onSessionSlot = onSlot
        onSessionEscape = onEscape
    }

    func endSessionKeys() {
        sessionSlots = nil
        onSessionSlot = nil
        onSessionEscape = nil
        // Keep swallowedUntilKeyUp so autorepeat/keyUp after select stay swallowed.
    }

    private func install(
        mode: Mode,
        eventsOfInterest: CGEventMask,
        onTrigger: @escaping () -> Void
    ) -> Bool {
        remove()
        self.mode = mode
        self.onTrigger = onTrigger
        self.holdEngaged = false
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        // Record the mask at the tapCreate call boundary so a pre-call probe
        // cannot claim keyDown while the system subscription only got flagsChanged.
        guard let created = Self.createTap(
            eventsOfInterest: eventsOfInterest,
            userInfo: selfPointer
        ) else {
            return false
        }
        lastEventsOfInterestForTesting = eventsOfInterest
        tap = created
        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        isInstalled = true
        installCount += 1
        return true
    }

    /// Single call site for `CGEvent.tapCreate` / the test hook. The probe fires
    /// with the same `eventsOfInterest` value that reaches the creator.
    private static func createTap(
        eventsOfInterest: CGEventMask,
        userInfo: UnsafeMutableRawPointer?
    ) -> CFMachPort? {
        tapCreateEventsOfInterestProbeForTesting?(eventsOfInterest)
        if let hook = tapCreateHookForTesting {
            return hook(eventsOfInterest, dockOverlayFnTriggerTapCallback, userInfo)
        }
        return CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventsOfInterest,
            callback: dockOverlayFnTriggerTapCallback,
            userInfo: userInfo
        )
    }

    func remove() {
        guard isInstalled || tap != nil else {
            sessionSlots = nil
            onSessionSlot = nil
            onSessionEscape = nil
            swallowedUntilKeyUp = []
            return
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        onTrigger = nil
        holdEngaged = false
        sessionSlots = nil
        onSessionSlot = nil
        onSessionEscape = nil
        swallowedUntilKeyUp = []
        if isInstalled {
            removeCount += 1
            isInstalled = false
        }
    }

    /// Configure filter state without creating a real CGEvent tap (AX may be absent in tests).
    func configureFilterForTesting(keyCode: UInt16, onTrigger: @escaping () -> Void) {
        self.mode = .keyDown(keyCode: keyCode)
        self.onTrigger = onTrigger
        self.holdEngaged = false
        lastEventsOfInterestForTesting = CGEventMask(1 << CGEventType.keyDown.rawValue)
    }

    func configureHoldFilterForTesting(
        modifiers: KeyChord.Modifiers,
        onTrigger: @escaping () -> Void
    ) {
        self.mode = .hold(modifiers: modifiers)
        self.onTrigger = onTrigger
        self.holdEngaged = false
        lastEventsOfInterestForTesting = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue)
                | (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
        )
    }

    /// Build a CGEvent whose `type` field matches `type` (no keyDown/up stand-in for flagsChanged).
    static func makeCGEventForTesting(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags,
        autorepeat: Bool = false
    ) -> CGEvent? {
        switch type {
        case .flagsChanged:
            guard let event = CGEvent(source: nil) else { return nil }
            event.type = .flagsChanged
            event.flags = flags
            event.setIntegerValueField(.keyboardEventKeycode, value: keyCode)
            return event
        case .keyDown, .keyUp:
            guard let event = CGEvent(
                keyboardEventSource: nil,
                virtualKey: CGKeyCode(keyCode),
                keyDown: type == .keyDown
            ) else { return nil }
            event.flags = flags
            if autorepeat {
                event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            }
            return event
        default:
            return nil
        }
    }

    /// Test seam: feed a correctly-typed CGEvent into the same path as the tap callback.
    @discardableResult
    func processEventForTesting(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags,
        autorepeat: Bool = false
    ) -> Bool {
        guard let event = Self.makeCGEventForTesting(
            type: type,
            keyCode: keyCode,
            flags: flags,
            autorepeat: autorepeat
        ) else { return false }
        precondition(event.type == type, "synthetic event type must match")
        return processTapEvent(type: type, event: event)
    }

    /// Formal CGEventTap callback entry — same function the real tap uses.
    @discardableResult
    func processThroughFormalTapCallbackForTesting(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags,
        autorepeat: Bool = false
    ) -> Bool {
        guard let event = Self.makeCGEventForTesting(
            type: type,
            keyCode: keyCode,
            flags: flags,
            autorepeat: autorepeat
        ) else { return false }
        precondition(event.type == type, "synthetic event type must match")
        let proxy = unsafeBitCast(Int(0), to: CGEventTapProxy.self)
        let result = dockOverlayFnTriggerTapCallback(
            proxy: proxy,
            type: type,
            event: event,
            userInfo: userInfoPointerForTesting
        )
        return result == nil
    }

    fileprivate func processTapEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }

        switch mode {
        case .keyDown(let keyCode):
            guard let nsEvent = NSEvent(cgEvent: event) else { return false }
            let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard type == .keyDown else { return false }
            guard flags == .function, nsEvent.keyCode == keyCode else { return false }
            onTrigger?()
            return true

        case .hold(let modifiers):
            return processHoldEvent(type: type, event: event, modifiers: modifiers)
        }
    }

    private func processHoldEvent(
        type: CGEventType,
        event: CGEvent,
        modifiers: KeyChord.Modifiers
    ) -> Bool {
        switch type {
        case .flagsChanged:
            guard let nsEvent = NSEvent(cgEvent: event) else { return false }
            let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let want = Self.nsFlags(from: modifiers)
            if flags == want {
                if !holdEngaged {
                    holdEngaged = true
                    onTrigger?()
                }
                return true
            }
            holdEngaged = false
            return false

        case .keyDown:
            // Fast path: no session and nothing to swallow — never build NSEvent.
            if sessionSlots == nil, swallowedUntilKeyUp.isEmpty {
                return false
            }
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if swallowedUntilKeyUp.contains(keyCode) {
                return true
            }
            guard sessionSlots != nil else { return false }

            guard let nsEvent = NSEvent(cgEvent: event) else { return false }
            let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let disallowed: NSEvent.ModifierFlags = [.command, .option, .shift]
            if !flags.intersection(disallowed).isEmpty {
                return false
            }
            let allowed: NSEvent.ModifierFlags = [.function, .control, .capsLock]
            if !flags.subtracting(allowed).isEmpty {
                return false
            }

            if keyCode == 53 { // Escape
                swallowedUntilKeyUp.insert(keyCode)
                onSessionEscape?()
                return true
            }
            if let slot = sessionSlots?[keyCode] {
                swallowedUntilKeyUp.insert(keyCode)
                onSessionSlot?(slot)
                return true
            }
            return false

        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if swallowedUntilKeyUp.contains(keyCode) {
                swallowedUntilKeyUp.remove(keyCode)
                return true
            }
            return false

        default:
            return false
        }
    }

    private static func nsFlags(from modifiers: KeyChord.Modifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.function) { flags.insert(.function) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }
}

/// Internal so tests can feed a real flagsChanged CGEvent through the same callback.
func dockOverlayFnTriggerTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let installer = Unmanaged<CarbonDockOverlayFnTriggerInstaller>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    nonisolated(unsafe) let unsafeEvent = event
    let swallowed = MainActor.assumeIsolated {
        installer.processTapEvent(type: type, event: unsafeEvent)
    }
    _ = proxy
    return swallowed ? nil : Unmanaged.passUnretained(event)
}

extension CarbonDockOverlayFnTriggerInstaller {
    /// Re-enable the tap if the system disabled it without a callback.
    @discardableResult
    func reenableIfDisabled() -> Bool {
        guard let tap, isInstalled else { return false }
        if CGEvent.tapIsEnabled(tap: tap) { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Opaque pointer for feeding synthetic events through `dockOverlayFnTriggerTapCallback`.
    var userInfoPointerForTesting: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }
}
