import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ChorusCore
import Foundation
import Observation

enum DockOverlayState: Equatable {
    case closed
    case open(layout: DockOverlayLayout, openedAt: ContinuousClock.Instant, token: UInt64)
}

enum DockOverlayCloseReason: Equatable {
    case escape, timeout, selected, clicked, retrigger, disabled, shutdown, sessionResigned
}

enum DockOverlayTriggerStatus: Equatable {
    case disabled
    case registered(KeyChord)
    case failed(KeyChord, OSStatus)
    case notPrimaryInstance
}

@MainActor
protocol DockOverlayClock {
    func sleep(for duration: Duration) async throws
}

@MainActor
struct ContinuousDockOverlayClock: DockOverlayClock {
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

@MainActor
protocol DockOverlayPermissionChecking {
    var isAccessibilityTrusted: Bool { get }
}

@MainActor
struct SystemDockOverlayPermissionChecking: DockOverlayPermissionChecking {
    /// Same override-aware path as settings `@State` — tests must not bypass via raw AX.
    var isAccessibilityTrusted: Bool {
        DockOverlaySettingsTesting.resolvedAccessibilityTrusted()
    }
}

@MainActor
@Observable
final class DockOverlayController {
    static let triggerSignature: OSType = HotKeyCenter.dockOverlayTriggerSignature
    static let triggerID: UInt32 = 1
    static let accessibilityMissingStatus: OSStatus = OSStatus(paramErr)

    private(set) var state: DockOverlayState = .closed
    private(set) var triggerStatus: DockOverlayTriggerStatus = .disabled
    private(set) var missingPermissions: Set<DockOverlayPermission> = []
    private(set) var sessionPartialFailures: [UInt32] = []
    private(set) var tapCreationFailed = false

    @ObservationIgnored private let center: HotKeyCenter
    @ObservationIgnored private let registrar: DockHotKeyRegistering
    @ObservationIgnored private let presenter: DockOverlayPresenting
    @ObservationIgnored private let clock: DockOverlayClock
    @ObservationIgnored private let permissions: DockOverlayPermissionChecking
    @ObservationIgnored private let session: DockOverlayKeySession
    @ObservationIgnored private let fnTrigger: DockOverlayFnTriggerInstalling
    @ObservationIgnored private var entriesProvider: () -> (entries: [DockAppEntry], version: UInt64)
    @ObservationIgnored private var perform: (DockAppEntry) async -> DockActionResult
    @ObservationIgnored private var notice: (String) -> Void
    @ObservationIgnored private var resultLabel: (DockActionResult) -> String

    @ObservationIgnored private var triggerRef: EventHotKeyRef?
    @ObservationIgnored private var registeredChord: KeyChord?
    @ObservationIgnored private var settings = DockSettings.default
    @ObservationIgnored private var isPrimaryInstance = true
    @ObservationIgnored private var triggerSuspended = false
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var sessionToken: UInt64 = 0
    @ObservationIgnored private var clientRegistered = false
    @ObservationIgnored private var resignObservers: [NSObjectProtocol] = []

    init(
        center: HotKeyCenter,
        registrar: DockHotKeyRegistering = .carbon,
        presenter: DockOverlayPresenting,
        clock: DockOverlayClock = ContinuousDockOverlayClock(),
        permissions: DockOverlayPermissionChecking = SystemDockOverlayPermissionChecking(),
        tapInstaller: DockOverlayEventTapInstalling,
        fnTriggerInstaller: DockOverlayFnTriggerInstalling = CarbonDockOverlayFnTriggerInstaller(),
        entriesProvider: @escaping () -> (entries: [DockAppEntry], version: UInt64),
        perform: @escaping (DockAppEntry) async -> DockActionResult,
        notice: @escaping (String) -> Void,
        resultLabel: @escaping (DockActionResult) -> String = { _ in "" }
    ) {
        self.center = center
        self.registrar = registrar
        self.presenter = presenter
        self.clock = clock
        self.permissions = permissions
        self.fnTrigger = fnTriggerInstaller
        self.entriesProvider = entriesProvider
        self.perform = perform
        self.notice = notice
        self.resultLabel = resultLabel

        let owner = OwnerBox()
        self.session = DockOverlayKeySession(
            center: center,
            registrar: registrar,
            tapInstaller: tapInstaller,
            onFunctionKey: { number in owner.controller?.handleFunctionKey(number) },
            onEscape: { owner.controller?.close(reason: .escape) },
            onMediaKey: { number in owner.controller?.handleFunctionKey(number) }
        )
        owner.controller = self

        if let panel = presenter as? DockOverlayPanelPresenter {
            panel.onSelect = { [weak self] entry in self?.selectEntry(entry) }
        }

        ensureTriggerClient()
        installResignObservers()
    }

    func updateDependencies(
        entriesProvider: (() -> (entries: [DockAppEntry], version: UInt64))? = nil,
        perform: ((DockAppEntry) async -> DockActionResult)? = nil,
        notice: ((String) -> Void)? = nil
    ) {
        if let entriesProvider { self.entriesProvider = entriesProvider }
        if let perform { self.perform = perform }
        if let notice { self.notice = notice }
    }

    func apply(settings: DockSettings, isPrimaryInstance: Bool) {
        self.settings = settings
        self.isPrimaryInstance = isPrimaryInstance
        guard isPrimaryInstance else {
            close(reason: .disabled)
            unregisterTrigger()
            triggerStatus = .notPrimaryInstance
            return
        }
        guard settings.overlayEnabled, !triggerSuspended else {
            close(reason: .disabled)
            unregisterTrigger()
            triggerStatus = .disabled
            return
        }
        registerTrigger(settings.overlayHotKey)
    }

    func suspendTrigger() {
        triggerSuspended = true
        close(reason: .disabled)
        unregisterTrigger()
        triggerStatus = .disabled
    }

    func resumeTrigger() {
        triggerSuspended = false
        apply(settings: settings, isPrimaryInstance: isPrimaryInstance)
    }

    func previewOverlay() { handleTrigger() }
    var sessionIsActive: Bool { session.isActive }

    func shutdown() {
        close(reason: .shutdown)
        unregisterTrigger()
        removeResignObservers()
        if clientRegistered {
            center.unregisterClient(signature: Self.triggerSignature)
            clientRegistered = false
        }
        session.end()
        triggerStatus = .disabled
    }

    func close(reason: DockOverlayCloseReason) {
        timeoutTask?.cancel()
        timeoutTask = nil
        session.end()
        sessionPartialFailures = []
        presenter.hide()
        state = .closed
        _ = reason
    }

    func selectEntry(_ entry: DockAppEntry) {
        guard case .open(_, _, let token) = state else { return }
        activate(entry: entry, reason: .clicked, expectedToken: token)
    }

    private final class OwnerBox { weak var controller: DockOverlayController? }

    private func ensureTriggerClient() {
        guard !clientRegistered else { return }
        center.registerClient(signature: Self.triggerSignature) { [weak self] id in
            guard id.eventKind == UInt32(kEventHotKeyPressed), id.id == Self.triggerID else { return }
            self?.handleTrigger()
        }
        clientRegistered = true
    }

    private func handleTrigger() {
        if case .open = state {
            close(reason: .retrigger)
            return
        }
        // Do not pass tapCreationFailed into the open gate — a prior tap install
        // failure must still allow the next trigger to retry session.begin.
        // Settings UI continues to read `tapCreationFailed` for guidance.
        let decision = DockOverlayPermissionPolicy.decide(
            route: settings.overlayKeyRoute,
            accessibilityTrusted: permissions.isAccessibilityTrusted,
            tapCreationFailed: false,
            triggerRequiresAccessibility: DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
                settings.overlayHotKey
            )
        )
        missingPermissions = decision.missing
        guard decision.canOpen else {
            if decision.missing.contains(.inputMonitoring) {
                notice("需要輸入監控權限（見 Dock 設定）")
            } else {
                notice("需要輔助使用權限（見 Dock 設定）")
            }
            return
        }
        let provided = entriesProvider()
        let layout = DockOverlayLayout(entries: provided.entries, snapshotVersion: provided.version)
        guard !layout.labeled.isEmpty || !layout.overflow.isEmpty else {
            notice("Dock 上沒有 App")
            return
        }
        open(layout: layout)
    }

    private func open(layout: DockOverlayLayout) {
        sessionToken &+= 1
        let token = sessionToken
        let tapInstalled = session.begin(route: settings.overlayKeyRoute)
        sessionPartialFailures = session.sessionFailedFunctionKeys
        if settings.overlayKeyRoute == .carbonPlusMediaKeyTap, !tapInstalled {
            tapCreationFailed = true
            let decision = DockOverlayPermissionPolicy.decide(
                route: settings.overlayKeyRoute,
                accessibilityTrusted: permissions.isAccessibilityTrusted,
                tapCreationFailed: true,
                triggerRequiresAccessibility: DockOverlayHotKeyPolicy.triggerRequiresAccessibility(
                    settings.overlayHotKey
                )
            )
            missingPermissions = decision.missing
            session.end()
            sessionPartialFailures = []
            notice("需要輸入監控權限（見 Dock 設定）")
            return
        }
        tapCreationFailed = false
        presenter.show(layout)
        state = .open(layout: layout, openedAt: ContinuousClock.now, token: token)
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            guard let self else { return }
            do { try await clock.sleep(for: DockOverlayHotKeyPolicy.timeout) } catch { return }
            guard !Task.isCancelled else { return }
            guard case .open(_, _, let openToken) = self.state, openToken == token else { return }
            self.close(reason: .timeout)
        }
    }

    private func handleFunctionKey(_ number: Int) {
        guard case .open(let layout, _, let token) = state else { return }
        guard let entry = layout.entry(functionKeyNumber: number) else { return }
        activate(entry: entry, reason: .selected, expectedToken: token)
    }

    private func activate(
        entry: DockAppEntry,
        reason: DockOverlayCloseReason,
        expectedToken: UInt64
    ) {
        guard case .open(_, _, let token) = state, token == expectedToken else { return }
        close(reason: reason)
        let launchToken = expectedToken
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.sessionToken == launchToken else { return }
            let result = await perform(entry)
            if result != .activated && result != .launched {
                let label = resultLabel(result)
                notice(label.isEmpty ? "無法開啟" : label)
            }
        }
    }

    private func registerTrigger(_ chord: KeyChord) {
        if registeredChord == chord, triggerRef != nil || fnTrigger.isInstalled,
           case .registered(let current) = triggerStatus, current == chord {
            return
        }
        unregisterTrigger()
        if chord.isFunctionControlHold {
            registerFunctionControlHoldTrigger(chord)
            return
        }
        if chord.isFunctionOnly {
            registerFunctionTrigger(chord)
            return
        }
        let modifiers = carbonModifiers(chord.modifiers)
        let hotKeyID = EventHotKeyID(signature: Self.triggerSignature, id: Self.triggerID)
        let (status, ref) = registrar.register(UInt32(chord.keyCode), modifiers, hotKeyID)
        if status == noErr, let ref {
            triggerRef = ref
            registeredChord = chord
            triggerStatus = .registered(chord)
        } else {
            triggerRef = nil
            registeredChord = nil
            triggerStatus = .failed(chord, status)
        }
    }

    private func registerFunctionTrigger(_ chord: KeyChord) {
        guard permissions.isAccessibilityTrusted else {
            missingPermissions = [.accessibility]
            triggerStatus = .failed(chord, Self.accessibilityMissingStatus)
            registeredChord = nil
            return
        }
        let installed = fnTrigger.install(keyCode: chord.keyCode) { [weak self] in
            self?.handleTrigger()
        }
        finishFunctionInstall(installed: installed, chord: chord)
    }

    private func registerFunctionControlHoldTrigger(_ chord: KeyChord) {
        guard permissions.isAccessibilityTrusted else {
            missingPermissions = [.accessibility]
            triggerStatus = .failed(chord, Self.accessibilityMissingStatus)
            registeredChord = nil
            return
        }
        let installed = fnTrigger.installHold(modifiers: chord.modifiers) { [weak self] in
            self?.handleTrigger()
        }
        finishFunctionInstall(installed: installed, chord: chord)
    }

    private func finishFunctionInstall(installed: Bool, chord: KeyChord) {
        if installed {
            registeredChord = chord
            missingPermissions = []
            triggerStatus = .registered(chord)
        } else {
            registeredChord = nil
            missingPermissions = [.accessibility]
            triggerStatus = .failed(chord, Self.accessibilityMissingStatus)
        }
    }

    private func unregisterTrigger() {
        if let triggerRef { registrar.unregister(triggerRef) }
        triggerRef = nil
        if fnTrigger.isInstalled { fnTrigger.remove() }
        registeredChord = nil
    }

    private func carbonModifiers(_ modifiers: KeyChord.Modifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    private func installResignObservers() {
        let center = NSWorkspace.shared.notificationCenter
        resignObservers = [
            center.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.close(reason: .sessionResigned) }
            },
            center.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.close(reason: .sessionResigned) }
            },
        ]
    }

    private func removeResignObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in resignObservers { center.removeObserver(observer) }
        resignObservers = []
    }
}
