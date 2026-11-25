import AppKit
import Carbon.HIToolbox
import ChorusCore
import CoreGraphics
import Foundation

@MainActor
protocol DockOverlayEventTapInstalling: AnyObject {
    var installCount: Int { get }
    var removeCount: Int { get }
    var isInstalled: Bool { get }
    /// Installs a session tap. Returns false if creation failed.
    func install(onMediaKey: @escaping (Int32) -> Void) -> Bool
    func remove()
}

@MainActor
final class CarbonDockOverlayEventTapInstaller: DockOverlayEventTapInstalling {
    private(set) var installCount = 0
    private(set) var removeCount = 0
    private(set) var isInstalled = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var onMediaKey: ((Int32) -> Void)?

    private static let systemDefinedEventType: UInt32 = 14
    private static let nxSysDefinedSubtype: Int16 = 8

    func install(onMediaKey: @escaping (Int32) -> Void) -> Bool {
        remove()
        self.onMediaKey = onMediaKey
        let mask =
            CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << Self.systemDefinedEventType)
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: dockOverlayMediaTapCallback,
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
        onMediaKey = nil
        if isInstalled {
            removeCount += 1
            isInstalled = false
        }
    }

    /// Returns true when the event should be swallowed.
    fileprivate func processTapEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }
        guard type.rawValue == Self.systemDefinedEventType else { return false }
        guard let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == Self.nxSysDefinedSubtype
        else {
            return false
        }
        let data1 = nsEvent.data1
        let keyType = Int32((data1 & 0xFFFF_0000) >> 16)
        let keyFlags = data1 & 0x0000_FFFF
        let isDown = ((keyFlags & 0xA00) == 0xA00)
        guard isDown,
              DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: keyType) != nil
        else {
            return false
        }
        onMediaKey?(keyType)
        return true
    }
}

private func dockOverlayMediaTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let installer = Unmanaged<CarbonDockOverlayEventTapInstaller>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    // CGEvent is not Sendable; the tap is on the main run loop so this stays on-main.
    nonisolated(unsafe) let unsafeEvent = event
    let swallowed = MainActor.assumeIsolated {
        installer.processTapEvent(type: type, event: unsafeEvent)
    }
    _ = proxy
    return swallowed ? nil : Unmanaged.passUnretained(event)
}

@MainActor
final class DockOverlayKeySession {
    static let signature: OSType = HotKeyCenter.dockOverlaySessionSignature
    static let escapeID: UInt32 = 13
    static let escapeKeyCode: UInt32 = 53

    private let center: HotKeyCenter
    private let registrar: DockHotKeyRegistering
    private let tapInstaller: DockOverlayEventTapInstalling
    private let onFunctionKey: (Int) -> Void
    private let onEscape: () -> Void
    private let onMediaKey: (Int) -> Void

    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var registeredIDs: [UInt32] = []
    private(set) var failedIDs: [UInt32: OSStatus] = [:]
    private(set) var isActive = false
    private var clientRegistered = false

    init(
        center: HotKeyCenter,
        registrar: DockHotKeyRegistering = .carbon,
        tapInstaller: DockOverlayEventTapInstalling,
        onFunctionKey: @escaping (Int) -> Void,
        onEscape: @escaping () -> Void,
        onMediaKey: @escaping (Int) -> Void
    ) {
        self.center = center
        self.registrar = registrar
        self.tapInstaller = tapInstaller
        self.onFunctionKey = onFunctionKey
        self.onEscape = onEscape
        self.onMediaKey = onMediaKey
    }

    /// Digits start at id 14 (escape uses 13).
    static let digitIDBase: UInt32 = 14

    /// Begins the session. Returns `false` only when the media-key route was requested
    /// and tap installation failed; carbon-only route always returns `true`.
    /// - Parameter digitCount: How many of the 1–9,0 digit hotkeys to register (0…10).
    @discardableResult
    func begin(route: DockOverlayKeyRoute, digitCount: Int = 0) -> Bool {
        end()
        ensureClient()
        failedIDs = [:]
        registeredIDs = []
        for slot in 0..<12 {
            let id = UInt32(slot + 1)
            let keyCode = DockOverlayKeyCodes.functionKeyCode(slotIndex: slot)
            register(id: id, keyCode: keyCode, modifiers: 0)
        }
        let digits = min(max(digitCount, 0), DockOverlayKeyCodes.digitKeyCodes.count)
        for slot in 0..<digits {
            let id = Self.digitIDBase + UInt32(slot)
            let keyCode = DockOverlayKeyCodes.digitKeyCode(slotIndex: slot)
            register(id: id, keyCode: keyCode, modifiers: 0)
        }
        register(id: Self.escapeID, keyCode: Self.escapeKeyCode, modifiers: 0)

        var tapOK = true
        if route == .carbonPlusMediaKeyTap {
            tapOK = tapInstaller.install { [weak self] nxKeyType in
                guard let number = DockOverlayMediaKeyMap.functionKeyNumber(forNXKeyType: nxKeyType)
                else { return }
                self?.onMediaKey(number)
            }
        }
        isActive = true
        return tapOK
    }

    func end() {
        for ref in hotKeys.values {
            registrar.unregister(ref)
        }
        hotKeys.removeAll()
        registeredIDs.removeAll()
        failedIDs.removeAll()
        if tapInstaller.isInstalled {
            tapInstaller.remove()
        }
        isActive = false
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
        if (1...12).contains(Int(id.id)) {
            onFunctionKey(Int(id.id))
            return
        }
        let digitSlot = Int(id.id) - Int(Self.digitIDBase)
        guard digitSlot >= 0, digitSlot < DockOverlayLayout.digitSequence.count else { return }
        // Encode digit as negative so the controller can distinguish from F-keys.
        onFunctionKey(-(digitSlot + 1))
    }
}
