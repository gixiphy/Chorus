import AppKit
import ChorusCore
import CoreGraphics
import Foundation

/// keyDown-only tap for fn/Globe + one key. Lone fn is flagsChanged and passes through.
@MainActor
protocol DockOverlayFnTriggerInstalling: AnyObject {
    var isInstalled: Bool { get }
    var installCount: Int { get }
    var removeCount: Int { get }
    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool
    func remove()
}

@MainActor
final class CarbonDockOverlayFnTriggerInstaller: DockOverlayFnTriggerInstalling {
    private(set) var isInstalled = false
    private(set) var installCount = 0
    private(set) var removeCount = 0
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var onTrigger: (() -> Void)?
    private var targetKeyCode: UInt16 = 2

    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool {
        remove()
        self.targetKeyCode = keyCode
        self.onTrigger = onTrigger
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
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
        if isInstalled {
            removeCount += 1
            isInstalled = false
        }
    }

    fileprivate func processTapEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown else { return false }
        guard let nsEvent = NSEvent(cgEvent: event) else { return false }
        let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasFunction = flags.contains(.function)
        let hasCarbon = !flags.intersection([.control, .option, .command, .shift]).isEmpty
        guard hasFunction, !hasCarbon, nsEvent.keyCode == targetKeyCode else { return false }
        onTrigger?()
        return true
    }
}

private func dockOverlayFnTriggerTapCallback(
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
