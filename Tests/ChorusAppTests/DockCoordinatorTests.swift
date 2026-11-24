import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("DockCoordinator")
@MainActor
struct DockCoordinatorTests {
    @Test("disabledUntilSettingsAndProbeAllow")
    func disabledUntilSettingsAndProbeAllow() {
        let coordinator = DockCoordinator()
        #expect(coordinator.touchBarPhase == .disabled)
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        // ABI unverified → still disabled even when toggle on.
        #expect(coordinator.touchBarPhase == .disabled)
        #expect(TouchBarPrivateBridge.abiVerified == false)
    }

    @Test("manualPauseAndResume")
    func manualPauseAndResume() {
        let coordinator = DockCoordinator()
        coordinator.pauseTouchBarManually()
        #expect(coordinator.touchBarPhase == .paused)
        #expect(coordinator.manuallyPaused)
        coordinator.resumeTouchBarManually()
        #expect(!coordinator.manuallyPaused)
    }

    @Test("conflictPausesWithoutAutoResume")
    func conflictPausesWithoutAutoResume() {
        let coordinator = DockCoordinator()
        var settings = DockSettings.default
        settings.touchBarEnabled = true
        coordinator.applySettings(settings)
        coordinator.noteConflictDetected(true)
        #expect(coordinator.touchBarPhase == .paused)
        coordinator.noteConflictDetected(false)
        // Still disabled because ABI gate / presentationAllowed false.
        #expect(coordinator.touchBarPhase == .disabled)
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
    }

    @Test("pendingPageCommitsOnRelease")
    func pendingPageCommitsOnRelease() {
        let coordinator = DockCoordinator()
        coordinator.setShortcutPage(2)
        #expect(coordinator.pendingShortcutPageIndex == 2)
        coordinator.commitPendingPage()
        #expect(coordinator.shortcutPageIndex == 2)
        #expect(coordinator.pendingShortcutPageIndex == nil)
    }
}
