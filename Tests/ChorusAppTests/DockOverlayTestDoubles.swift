import AppKit
import Carbon.HIToolbox
import ChorusCore
import Foundation
@testable import Chorus

@MainActor
final class RecordingDockHotKeyRegistrar {
    struct Call: Equatable {
        var keyCode: UInt32
        var modifiers: UInt32
        var signature: OSType
        var id: UInt32
    }

    var registerCalls: [Call] = []
    var unregisterCount = 0
    private(set) var registeredRefs: [OpaquePointer] = []
    private(set) var unregisteredRefs: [OpaquePointer] = []
    var failIDs: Set<UInt32> = []
    var failSignatures: Set<OSType> = []
    private var nextRefBit: UInt = 0x9000

    func make() -> DockHotKeyRegistering {
        DockHotKeyRegistering(
            register: { [self] keyCode, modifiers, id in
                registerCalls.append(
                    Call(
                        keyCode: keyCode,
                        modifiers: modifiers,
                        signature: id.signature,
                        id: id.id
                    )
                )
                if failIDs.contains(id.id) || failSignatures.contains(id.signature) {
                    return (OSStatus(paramErr), nil)
                }
                nextRefBit += 1
                let ref = OpaquePointer(bitPattern: nextRefBit)!
                registeredRefs.append(ref)
                return (noErr, ref)
            },
            unregister: { [self] ref in
                unregisterCount += 1
                unregisteredRefs.append(ref)
            }
        )
    }
}

@MainActor
final class FakeDockOverlayPresenter: DockOverlayPresenting {
    private(set) var shown: [DockOverlayLayout] = []
    private(set) var hideCount = 0
    private(set) var isVisible = false
    var dismissSeconds: Int = DockSettings.defaultDismissSeconds
    var onSelect: ((DockAppEntry) -> Void)?

    func show(_ layout: DockOverlayLayout) {
        shown.append(layout)
        isVisible = true
    }

    func hide() {
        hideCount += 1
        isVisible = false
    }
}

@MainActor
final class ManualOverlayClock: DockOverlayClock {
    private struct Waiter {
        var deadline: Duration
        var continuation: CheckedContinuation<Void, any Error>
    }

    private var elapsed: Duration = .zero
    private var waiters: [Waiter] = []
    private(set) var pendingSleepCount = 0
    private(set) var lastSleepDuration: Duration?

    var hasWaiters: Bool { !waiters.isEmpty }

    func sleep(for duration: Duration) async throws {
        lastSleepDuration = duration
        pendingSleepCount += 1
        let deadline = elapsed + duration
        if elapsed >= deadline { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            waiters.append(Waiter(deadline: deadline, continuation: cont))
        }
    }

    func advance(by duration: Duration) {
        elapsed += duration
        let ready = waiters.filter { elapsed >= $0.deadline }
        waiters.removeAll { elapsed >= $0.deadline }
        for waiter in ready {
            waiter.continuation.resume()
        }
    }
}

@MainActor
final class FakePermissionChecking: DockOverlayPermissionChecking {
    var isAccessibilityTrusted: Bool
    init(trusted: Bool = true) {
        isAccessibilityTrusted = trusted
    }
}

@MainActor
final class FakeFnTriggerInstalling: DockOverlayFnTriggerInstalling {
    private(set) var isInstalled = false
    private(set) var installCount = 0
    private(set) var removeCount = 0
    private(set) var lastKeyCode: UInt16?
    private(set) var lastHoldModifiers: KeyChord.Modifiers?
    private(set) var sessionKeysActive = false
    private var onTrigger: (() -> Void)?
    private var onSessionSlot: ((Int) -> Void)?
    private var onSessionEscape: (() -> Void)?
    var failInstall = false

    func install(keyCode: UInt16, onTrigger: @escaping () -> Void) -> Bool {
        if failInstall { return false }
        lastKeyCode = keyCode
        lastHoldModifiers = nil
        self.onTrigger = onTrigger
        isInstalled = true
        installCount += 1
        return true
    }

    func installHold(modifiers: KeyChord.Modifiers, onTrigger: @escaping () -> Void) -> Bool {
        if failInstall { return false }
        lastHoldModifiers = modifiers
        lastKeyCode = nil
        self.onTrigger = onTrigger
        isInstalled = true
        installCount += 1
        return true
    }

    func beginSessionKeys(
        _ slotsByKeyCode: [UInt16: Int],
        onSlot: @escaping (Int) -> Void,
        onEscape: @escaping () -> Void
    ) {
        sessionKeysActive = true
        onSessionSlot = onSlot
        onSessionEscape = onEscape
        _ = slotsByKeyCode
    }

    func endSessionKeys() {
        sessionKeysActive = false
        onSessionSlot = nil
        onSessionEscape = nil
    }

    func remove() {
        guard isInstalled else { return }
        onTrigger = nil
        endSessionKeys()
        isInstalled = false
        removeCount += 1
    }

    func emit() {
        onTrigger?()
    }
}

@MainActor
enum DockOverlayFixtures {
    static func entry(
        _ name: String,
        bundle: String? = nil,
        pinned: Bool = true,
        running: Bool = false,
        availability: DockAppAvailability = .available
    ) -> DockAppEntry {
        DockAppEntry(
            identity: DockAppIdentity(
                bundleIdentifier: bundle ?? "com.example.\(name)",
                appURL: URL(fileURLWithPath: "/Applications/\(name).app")
            ),
            displayName: name,
            isPinned: pinned,
            isRunning: running,
            availability: availability
        )
    }

    static func manyEntries(_ count: Int) -> [DockAppEntry] {
        (1...count).map { entry("A\($0)") }
    }

}
