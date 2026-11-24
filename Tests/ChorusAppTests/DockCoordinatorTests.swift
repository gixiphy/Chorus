import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockCoordinator")
@MainActor
struct DockCoordinatorTests {
    private func m5Probe(route: TouchBarABIRoute? = nil) -> TouchBarProbeReport {
        TouchBarCapability.probe(
            environment: FakeCoordinatorEnvironment(model: "Mac17,2", service: .notObserved),
            runtime: FakeCoordinatorRuntime(),
            route: route
        )
    }

    @Test("disabledUntilSettingsAndProbeAllow")
    func disabledUntilSettingsAndProbeAllow() {
        let coordinator = DockCoordinator()
        #expect(coordinator.touchBarPhase == .disabled)
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        // No injected route → still disabled even when toggle on.
        #expect(coordinator.touchBarPhase == .disabled)
        #expect(TouchBarPrivateBridge.abiVerified == false)
        #expect(coordinator.blockReasons.contains(.touchBarDisabled) == false)
        #expect(coordinator.blockReasons.contains(.abiUnverified))
    }

    @Test("manualPauseAndResume")
    func manualPauseAndResume() {
        let coordinator = DockCoordinator()
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        coordinator.pauseTouchBarManually()
        #expect(coordinator.touchBarPhase == .paused)
        #expect(coordinator.manuallyPaused)
        #expect(coordinator.blockReasons.contains(.manuallyPaused))
        coordinator.resumeTouchBarManually()
        #expect(!coordinator.manuallyPaused)
        #expect(!coordinator.blockReasons.contains(.manuallyPaused))
    }

    @Test("pauseRequiresTouchBarEnabled")
    func pauseRequiresTouchBarEnabled() {
        let coordinator = DockCoordinator()
        coordinator.pauseTouchBarManually()
        #expect(!coordinator.manuallyPaused)
        #expect(coordinator.touchBarPhase == .disabled)
    }

    @Test("conflictPausesWithoutAutoResume")
    func conflictPausesWithoutAutoResume() {
        let coordinator = DockCoordinator()
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        coordinator.noteConflictDetected(true)
        #expect(coordinator.touchBarPhase == .paused)
        #expect(coordinator.blockReasons.contains(.conflictDetected))
        coordinator.noteConflictDetected(false)
        // Still disabled because route / presentationAllowed false.
        #expect(coordinator.touchBarPhase == .disabled)
        #expect(!coordinator.blockReasons.contains(.conflictDetected))
    }

    @Test("nonPrimaryDisablesBothEntries")
    func nonPrimaryDisablesBothEntries() {
        let coordinator = DockCoordinator()
        coordinator.isPrimaryInstance = false
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        settings.shortcutsEnabled = true
        coordinator.applySettings(settings)
        #expect(coordinator.touchBarPhase == .disabled)
        #expect(coordinator.blockReasons.contains(.notPrimaryInstance))
    }

    @Test("blockReasonTouchBarDisabled")
    func blockReasonTouchBarDisabled() {
        let coordinator = DockCoordinator()
        coordinator.reconcile(probe: m5Probe())
        #expect(coordinator.blockReasons.contains(.touchBarDisabled))
    }

    @Test("blockReasonsFromM5ProbeIncludeHardwareAndABI")
    func blockReasonsFromM5ProbeIncludeHardwareAndABI() {
        let coordinator = DockCoordinator()
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        coordinator.reconcile(probe: m5Probe())
        #expect(coordinator.blockReasons.contains(.hardwareUnknown))
        #expect(coordinator.blockReasons.contains(.abiUnverified))
    }

    @Test("pendingPageCommitsOnRelease")
    func pendingPageCommitsOnRelease() {
        // Empty catalog → page count 0; setShortcutPage clamps to 0.
        let coordinator = DockCoordinator()
        coordinator.setShortcutPage(2)
        #expect(coordinator.pendingShortcutPageIndex == 0)
        coordinator.commitPendingPage()
        #expect(coordinator.shortcutPageIndex == 0)
        #expect(coordinator.pendingShortcutPageIndex == nil)
    }
}

private struct FakeCoordinatorEnvironment: TouchBarEnvironmentReading {
    var model: String?
    var service: TouchBarService

    func modelIdentifier() -> String? { model }
    func serviceObservation() -> TouchBarService { service }
}

@MainActor
private final class FakeCoordinatorRuntime: TouchBarRuntimeInspecting {
    func frameworkState() -> TouchBarProbeState { .present }
    func inspectSymbols() -> [TouchBarSymbolObservation] {
        [
            .init(
                name: "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:",
                required: true,
                state: .present,
                typeEncoding: "v@:@@"
            ),
            .init(
                name: "dismissSystemModalTouchBar:",
                required: true,
                state: .present,
                typeEncoding: "v@:@"
            ),
        ]
    }
    func shutdown() {}
}
