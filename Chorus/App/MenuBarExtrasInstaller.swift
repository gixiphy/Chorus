import ChorusCore
import Foundation

/// Creates menu-bar status items in a fixed order for offline tests.
@MainActor
final class MenuBarExtrasInstaller {
    private let monitorHosting: StatusItemHosting
    private let touchBarHosting: StatusItemHosting
    private(set) var monitorController: SystemMonitorStatusItemController
    private(set) var touchBarController: TouchBarStatusItemController
    private(set) var makeOrder: [String] = []

    /// Recording hosts used under the test runner — nil in production (real status bar).
    var recordingMonitorHosting: RecordingStatusHosting? {
        monitorHosting as? RecordingStatusHosting
    }
    var recordingTouchBarHosting: RecordingStatusHosting? {
        touchBarHosting as? RecordingStatusHosting
    }

    init(
        monitorHosting: StatusItemHosting? = nil,
        touchBarHosting: StatusItemHosting? = nil
    ) {
        let monitorHost = monitorHosting ?? RecordingStatusHosting(label: "monitor") { _ in }
        let touchBarHost = touchBarHosting ?? RecordingStatusHosting(label: "touchBar") { _ in }
        self.monitorHosting = monitorHost
        self.touchBarHosting = touchBarHost
        self.monitorController = SystemMonitorStatusItemController(hosting: monitorHost)
        self.touchBarController = TouchBarStatusItemController(hosting: touchBarHost)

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
    }

    /// Production path: shared system status bar, monitor then Touch Bar.
    convenience init(sharedSystemBar: Bool) {
        precondition(sharedSystemBar)
        let monitorHost = NSStatusBarHosting()
        let touchBarHost = NSStatusBarHosting()
        self.init(monitorHosting: monitorHost, touchBarHosting: touchBarHost)
    }

    func install(
        store: SystemMonitorStore,
        preferences: SystemMonitorPreferences,
        peerProvider: (() -> [(peerID: String, deviceName: String, summary: SystemSummary, ageSeconds: Double)])?,
        dockCoordinator: DockCoordinator,
        isPrimaryInstance: Bool,
        onOpenDockSettings: @escaping () -> Void,
        onRediscover: @escaping () -> Void
    ) {
        monitorController.attach(store: store, preferences: preferences, peerProvider: peerProvider)
        touchBarController.attach(
            coordinator: dockCoordinator,
            isPrimaryInstance: isPrimaryInstance,
            onOpenSettings: onOpenDockSettings,
            onRediscover: onRediscover
        )
    }

    /// Synchronous re-evaluation for settings bindings and tests.
    func reevaluateAll() {
        monitorController.preferencesChanged()
        touchBarController.preferencesChanged()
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
