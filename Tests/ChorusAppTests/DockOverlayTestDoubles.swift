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
final class FakeEventTapInstalling: DockOverlayEventTapInstalling {
    private(set) var installCount = 0
    private(set) var removeCount = 0
    private(set) var isInstalled = false
    private var onMediaKey: ((Int32) -> Void)?
    var failInstall = false

    func install(onMediaKey: @escaping (Int32) -> Void) -> Bool {
        if failInstall { return false }
        self.onMediaKey = onMediaKey
        isInstalled = true
        installCount += 1
        return true
    }

    func remove() {
        guard isInstalled else { return }
        onMediaKey = nil
        isInstalled = false
        removeCount += 1
    }

    func emit(nxKeyType: Int32) {
        onMediaKey?(nxKeyType)
    }
}


@MainActor
final class FakeFnTriggerInstalling: DockOverlayFnTriggerInstalling {
    private(set) var isInstalled = false
    private(set) var installCount = 0
    private(set) var removeCount = 0
    private(set) var lastKeyCode: UInt16?
    private(set) var lastHoldModifiers: KeyChord.Modifiers?
    private var onTrigger: (() -> Void)?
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

    func remove() {
        guard isInstalled else { return }
        onTrigger = nil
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

    /// Carbon F1–F12 key codes — hardcoded for tests; do not read product constants.
    static let functionKeyCodesF1ThroughF12: [UInt32] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
    ]
}
