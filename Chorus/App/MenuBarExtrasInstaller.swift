import ChorusCore
import Foundation

/// Creates menu-bar status items in a fixed order for offline tests.
@MainActor
final class MenuBarExtrasInstaller {
    private let monitorHosting: StatusItemHosting
    private let clockHosting: StatusItemHosting
    private let windowArrangementHosting: StatusItemHosting
    private let dockHosting: StatusItemHosting
    private let menuBarTidyHosting: StatusItemHosting
    private let quotaHosting: StatusItemHosting
    private(set) var monitorController: SystemMonitorStatusItemController
    private(set) var clockController: MenuBarClockStatusItemController
    private(set) var windowArrangementController: WindowArrangementStatusItemController
    private(set) var dockController: DockStatusItemController
    private(set) var menuBarTidyController: MenuBarTidyStatusItemController
    private(set) var quotaController: QuotaStatusItemController
    private(set) var makeOrder: [String] = []

    /// Recording hosts used under the test runner — nil in production (real status bar).
    var recordingMonitorHosting: RecordingStatusHosting? {
        monitorHosting as? RecordingStatusHosting
    }
    var recordingClockHosting: RecordingStatusHosting? {
        clockHosting as? RecordingStatusHosting
    }
    var recordingWindowArrangementHosting: RecordingStatusHosting? {
        windowArrangementHosting as? RecordingStatusHosting
    }
    var recordingDockHosting: RecordingStatusHosting? {
        dockHosting as? RecordingStatusHosting
    }
    var recordingMenuBarTidyHosting: RecordingStatusHosting? {
        menuBarTidyHosting as? RecordingStatusHosting
    }
    var recordingQuotaHosting: RecordingStatusHosting? {
        quotaHosting as? RecordingStatusHosting
    }

    init(
        monitorHosting: StatusItemHosting? = nil,
        clockHosting: StatusItemHosting? = nil,
        windowArrangementHosting: StatusItemHosting? = nil,
        dockHosting: StatusItemHosting? = nil,
        menuBarTidyHosting: StatusItemHosting? = nil,
        quotaHosting: StatusItemHosting? = nil
    ) {
        let monitorHost = monitorHosting ?? RecordingStatusHosting(label: "monitor") { _ in }
        let clockHost = clockHosting ?? RecordingStatusHosting(label: "clock") { _ in }
        let windowHost = windowArrangementHosting
            ?? RecordingStatusHosting(label: "windowArrangement") { _ in }
        let dockHost = dockHosting ?? RecordingStatusHosting(label: "dock") { _ in }
        let tidyHost = menuBarTidyHosting ?? RecordingStatusHosting(label: "menuBarTidy") { _ in }
        let quotaHost = quotaHosting ?? RecordingStatusHosting(label: "quota") { _ in }
        self.monitorHosting = monitorHost
        self.clockHosting = clockHost
        self.windowArrangementHosting = windowHost
        self.dockHosting = dockHost
        self.menuBarTidyHosting = tidyHost
        self.quotaHosting = quotaHost
        self.monitorController = SystemMonitorStatusItemController(hosting: monitorHost)
        self.clockController = MenuBarClockStatusItemController(hosting: clockHost)
        self.windowArrangementController = WindowArrangementStatusItemController(hosting: windowHost)
        self.dockController = DockStatusItemController(hosting: dockHost)
        self.menuBarTidyController = MenuBarTidyStatusItemController(hosting: tidyHost)
        self.quotaController = QuotaStatusItemController(hosting: quotaHost)

        if let recording = monitorHost as? RecordingStatusHosting {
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
        if let recording = dockHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
        if let recording = tidyHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
        if let recording = quotaHost as? RecordingStatusHosting {
            recording.onMake = { [weak self] label in
                self?.makeOrder.append(label)
            }
        }
    }

    /// Production path: shared system status bar, monitor then clock then window then dock then tidy.
    convenience init(sharedSystemBar: Bool) {
        precondition(sharedSystemBar)
        let monitorHost = NSStatusBarHosting()
        let clockHost = MenuBarClockHosting()
        let windowHost = NSStatusBarHosting()
        let dockHost = NSStatusBarHosting()
        let tidyHost = NSStatusBarHosting()
        let quotaHost = NSStatusBarHosting()
        self.init(
            monitorHosting: monitorHost,
            clockHosting: clockHost,
            windowArrangementHosting: windowHost,
            dockHosting: dockHost,
            menuBarTidyHosting: tidyHost,
            quotaHosting: quotaHost
        )
    }

    func install(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?,
        onOpenSystemMonitorSettings: @escaping () -> Void = {},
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
        clockController.attach(
            preferences: clockPreferences,
            onOpenGeneralSettings: onOpenGeneralSettings
        )
        windowArrangementController.attach(
            appState: appState,
            settings: settings,
            onOpenSettings: onOpenWindowArrangementSettings
        )
        dockController.attach(coordinator: appState.dockCoordinator)
        menuBarTidyController.attach(
            appState: appState,
            settings: settings,
            controller: appState.menuBarTidy,
            isPrimaryInstance: appState.dockCoordinator.isPrimaryInstance
        )
        quotaController.attach(store: appState.quota, settings: settings)
    }

    /// Synchronous re-evaluation for settings bindings and tests.
    func reevaluateAll() {
        monitorController.preferencesChanged()
        clockController.preferencesChanged()
        windowArrangementController.preferencesChanged()
        dockController.preferencesChanged()
        menuBarTidyController.preferencesChanged()
        quotaController.preferencesChanged()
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
