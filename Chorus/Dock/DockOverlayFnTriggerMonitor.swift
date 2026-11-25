import AppKit
import ChorusCore
import CoreGraphics
import Foundation

/// Tap for Dock overlay triggers that need Accessibility (fn/Globe involved).
/// - fn + key: keyDown with exactly `.function`
/// - fn + control hold: flagsChanged when flags become exactly `.function + .control`
/// Lone fn / lone control / ⌃F-keys / fn media keys are never swallowed.
@MainActor
protocol DockOverlayFnTriggerInstalling: AnyObject {
    var isInstalled: Bool { get }
    var installCount: Int { get }
    var removeCount: Int { get }
    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool
    /// Hold chord: fire when modifier flags become exactly the requested set.
    func installHold(modifiers: KeyChord.Modifiers, onTrigger: @escaping () -> Void) -> Bool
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
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var onTrigger: (() -> Void)?
    private var mode: Mode = .keyDown(keyCode: 2)
    private var holdEngaged = false

    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool {
        install(
            mode: .keyDown(keyCode: keyCode),
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            onTrigger: onTrigger
        )
    }

    func installHold(modifiers: KeyChord.Modifiers, onTrigger: @escaping () -> Void) -> Bool {
        install(
            mode: .hold(modifiers: modifiers),
            eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
            onTrigger: onTrigger
        )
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
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventsOfInterest,
            callback: dockOverlayFnTriggerTapCallback,
            userInfo: selfPointer
        ) else {
            return false
        }
        tap = created
        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        isInstalled = true
        installCount += 1
        return true
    }

    func remove() {
        guard isInstalled || tap != nil else { return }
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
    }

    func configureHoldFilterForTesting(
        modifiers: KeyChord.Modifiers,
        onTrigger: @escaping () -> Void
    ) {
        self.mode = .hold(modifiers: modifiers)
        self.onTrigger = onTrigger
        self.holdEngaged = false
    }

    /// Build a CGEvent whose `type` field matches `type` (no keyDown/up stand-in for flagsChanged).
    static func makeCGEventForTesting(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags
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
        flags: CGEventFlags
    ) -> Bool {
        guard let event = Self.makeCGEventForTesting(type: type, keyCode: keyCode, flags: flags)
        else { return false }
        precondition(event.type == type, "synthetic event type must match")
        return processTapEvent(type: type, event: event)
    }

    /// Formal CGEventTap callback entry — same function the real tap uses.
    @discardableResult
    func processThroughFormalTapCallbackForTesting(
        type: CGEventType,
        keyCode: Int64,
        flags: CGEventFlags
    ) -> Bool {
        guard let event = Self.makeCGEventForTesting(type: type, keyCode: keyCode, flags: flags)
        else { return false }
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
        guard let nsEvent = NSEvent(cgEvent: event) else { return false }
        let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch mode {
        case .keyDown(let keyCode):
            // Lone fn is flagsChanged — never listen or swallow it here (mask is keyDown-only).
            guard type == .keyDown else { return false }
            // Exactly .function — Caps Lock or any Carbon modifier must pass through.
            guard flags == .function, nsEvent.keyCode == keyCode else { return false }
            onTrigger?()
            return true

        case .hold(let modifiers):
            // flagsChanged only. Swallow only when both modifiers are held so
            // system dictation / 🌐 actions lose; lone fn/control and keyDown
            // (⌃F2/F3, fn media) always pass through.
            guard type == .flagsChanged else { return false }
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
