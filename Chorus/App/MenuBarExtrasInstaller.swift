import ChorusCore
import Foundation

/// Creates menu-bar status items in a fixed order for offline tests.
@MainActor
final class MenuBarExtrasInstaller {
    private let monitorHosting: StatusItemHosting
    private let touchBarHosting: StatusItemHosting
    private let clockHosting: StatusItemHosting
    private let windowArrangementHosting: StatusItemHosting
    private(set) var monitorController: SystemMonitorStatusItemController
    private(set) var touchBarController: TouchBarStatusItemController
    private(set) var clockController: MenuBarClockStatusItemController
    private(set) var windowArrangementController: WindowArrangementStatusItemController
    private(set) var makeOrder: [String] = []

    /// Recording hosts used under the test runner — nil in production (real status bar).
    var recordingMonitorHosting: RecordingStatusHosting? {
        monitorHosting as? RecordingStatusHosting
    }
    var recordingTouchBarHosting: RecordingStatusHosting? {
        touchBarHosting as? RecordingStatusHosting
    }
    var recordingClockHosting: RecordingStatusHosting? {
        clockHosting as? RecordingStatusHosting
    }
    var recordingWindowArrangementHosting: RecordingStatusHosting? {
        windowArrangementHosting as? RecordingStatusHosting
    }

    init(
        monitorHosting: StatusItemHosting? = nil,
        touchBarHosting: StatusItemHosting? = nil,
        clockHosting: StatusItemHosting? = nil,
        windowArrangementHosting: StatusItemHosting? = nil
    ) {
        let monitorHost = monitorHosting ?? RecordingStatusHosting(label: "monitor") { _ in }
        let touchBarHost = touchBarHosting ?? RecordingStatusHosting(label: "touchBar") { _ in }
        let clockHost = clockHosting ?? RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = windowArrangementHosting
            ?? RecordingStatusHosting(label: "windowArrangement") { _ in }
        self.monitorHosting = monitorHost
        self.touchBarHosting = touchBarHost
        self.clockHosting = clockHost
        self.windowArrangementHosting = windowHost
        self.monitorController = SystemMonitorStatusItemController(hosting: monitorHost)
        self.touchBarController = TouchBarStatusItemController(hosting: touchBarHost)
        self.clockController = MenuBarClockStatusItemController(hosting: clockHost)
        self.windowArrangementController = WindowArrangementStatusItemController(hosting: windowHost)

        if let recording = monitorHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
        if let recording = touchBarHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
        if let recording = clockHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
        if let recording = windowHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
    }

    /// Production path: shared system status bar, monitor then Touch Bar then clock then window.
    convenience init(sharedSystemBar: Bool) {
        precondition(sharedSystemBar)
        let monitorHost = NSStatusBarHosting()
        let touchBarHost = NSStatusBarHosting()
        let clockHost = MenuBarClockHosting()
        let windowHost = NSStatusBarHosting()
        self.init(
            monitorHosting: monitorHost,
            touchBarHosting: touchBarHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost
        )
    }

    func install(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?,
        dockCoordinator: DockCoordinator,
        isPrimaryInstance: Bool,
        onOpenDockSettings: @escaping () -> Void,
        onOpenSystemMonitorSettings: @escaping () -> Void = {},
        onRediscover: @escaping () -> Void,
        clockPreferences: MenuBarClockPreferences,
        onOpenGeneralSettings: @escaping () -> Void = {},
        appState: AppState,
        settings: SettingsStore,
        onOpenWindowArrangementSettings: @escaping () -> Void = {}
    ) {
        monitorController.attach(
            store: store,
            preferences: preferences,
            peerProvider: peerProvider,
            onOpenSettings: onOpenSystemMonitorSettings
        )
        touchBarController.attach(
            coordinator: dockCoordinator,
            isPrimaryInstance: isPrimaryInstance,
            onOpenSettings: onOpenDockSettings,
            onRediscover: onRediscover
        )
        clockController.attach(
            preferences: clockPreferences,
            onOpenGeneralSettings: onOpenGeneralSettings
        )
        windowArrangementController.attach(
            appState: appState,
            settings: settings,
            onOpenSettings: onOpenWindowArrangementSettings
        )
    }

    /// Synchronous re-evaluation for settings bindings and tests.
    func reevaluateAll() {
        monitorController.preferencesChanged()
        touchBarController.preferencesChanged()
        clockController.preferencesChanged()
        windowArrangementController.preferencesChanged()
    }
}

@MainActor
final class RecordingStatusHosting: StatusItemHosting {
    let label: String
    var onMake: ((String) -> Void)?
    private(set) var created = 0
    private(set) var removed = 0
    private(set) var handles: [FakeMenuStatusHandle] = []

    init(label: String, onMake: @escaping (String) -> Void) {
        self.label = label
        self.onMake = onMake
    }

    func make() -> StatusItemHandle {
        created += 1
        onMake?(label)
        let handle = FakeMenuStatusHandle()
        handles.append(handle)
        return handle
    }

    func remove(_ handle: StatusItemHandle) {
        removed += 1
        handles.removeAll { $0 === handle }
    }
}
