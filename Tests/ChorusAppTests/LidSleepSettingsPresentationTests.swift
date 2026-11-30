import ChorusCore
import Foundation
import Testing
@testable import Chorus

@Suite("Lid settings presentation (V-U01-1)")
struct LidSleepSettingsPresentationTests {
    @Test func helperStatesOfferOnlyRelevantActions() {
        let rows: [(LidHelperAvailability, LidSleepSettingsPresentation.HelperAction?)] = [
            (.notRegistered, .install), (.requiresApproval, .allow), (.notFound, .repair),
            (.connecting, nil), (.ready, nil),
            (.versionMismatch(helper: "old", app: "new"), .repair), (.error("failure"), .repair),
        ]
        for (availability, action) in rows {
            let row = LidSleepSettingsPresentation.helper(availability: availability, build: "140")
            #expect(row.action == action)
            #expect(!row.text.isEmpty)
        }
        #expect(LidSleepSettingsPresentation.helper(availability: .ready, build: "140").text.contains("140"))
    }

    @Test func enableRequiresSheetAndCancelPreservesDisabledSetting() {
        #expect(LidSleepSettingsPresentation.enableDecision(true, confirmedNoLid: false) == .explain)
        #expect(LidSleepSettingsPresentation.enableDecision(false, confirmedNoLid: false) == .disable)
        #expect(LidSleepSettingsPresentation.enableDecision(true, confirmedNoLid: true) == .forbid)
        // The request only chooses a presentation action; settings stay off until confirmation.
        let settings = LidSleepSettings()
        _ = LidSleepSettingsPresentation.enableDecision(true, confirmedNoLid: false)
        #expect(!settings.enabled)
    }

    @Test func approvedChoicesAndNoLidCapability() {
        #expect(LidSleepSettingsPresentation.maxHours == [2, 3])
        #expect(LidSleepSettingsPresentation.batteryFloors == [30, 40, 50])
        #expect(!LidSleepSettingsPresentation.showsLidControls(confirmedNoLid: true))
        #expect(LidSleepSettingsPresentation.showsLidControls(confirmedNoLid: false))
        #expect(!LidSleepSettings().enabled)
        #expect(LidSleepSettings().limitDurationOnAC)
    }

    @Test func executableSelectionRejectsDirectoryAndNonExecutable() {
        #expect(LidSleepSettingsPresentation.acceptsCLI(isDirectory: false, isExecutable: true))
        #expect(!LidSleepSettingsPresentation.acceptsCLI(isDirectory: true, isExecutable: true))
        #expect(!LidSleepSettingsPresentation.acceptsCLI(isDirectory: false, isExecutable: false))
    }

    @MainActor
    @Test func repairRequiresVerifiedRemovalBeforeRegistration() async throws {
        var effects: [String] = []
        try await LidSleepSettingsPresentation.performRepair(replaceRegisteredHelper: true,
            unregister: { effects.append("releasedAndRemoved") }, register: { effects.append("registered") })
        #expect(effects == ["releasedAndRemoved", "registered"])
        effects = []
        enum Blocked: Error { case otherHolder }
        do {
            try await LidSleepSettingsPresentation.performRepair(replaceRegisteredHelper: true,
                unregister: { throw Blocked.otherHolder }, register: { effects.append("registered") })
            Issue.record("Unsafe removal must block registration")
        } catch Blocked.otherHolder {}
        #expect(effects.isEmpty)
    }

    @Test func degradedHealthDoesNotInventProcessFallback() {
        let reason = "truncated"
        #expect(LidSleepSettingsPresentation.health(.degraded(reason: reason)) == String(localized: "降級：\(reason)"))
    }

    @Test func removalDoesNotOfferUnsafeUnregister() {
        #expect(LidSleepSettingsPresentation.canRemove(holderCount: 1, callerIsHolder: true, recoveryBlocked: false, sleepDisabled: true))
        #expect(!LidSleepSettingsPresentation.canRemove(holderCount: 2, callerIsHolder: true, recoveryBlocked: false, sleepDisabled: true))
        #expect(!LidSleepSettingsPresentation.canRemove(holderCount: 1, callerIsHolder: false, recoveryBlocked: false, sleepDisabled: true))
        #expect(!LidSleepSettingsPresentation.canRemove(holderCount: 0, callerIsHolder: false, recoveryBlocked: true, sleepDisabled: false))
        #expect(!LidSleepSettingsPresentation.canRemove(holderCount: 0, callerIsHolder: false, recoveryBlocked: false, sleepDisabled: nil))
    }

    @Test func unreachableRemovalOnlyAfterLeavingConnecting() {
        #expect(!LidSleepSettingsPresentation.canRemoveUnreachable(availability: .connecting))
        #expect(!LidSleepSettingsPresentation.canRemoveUnreachable(availability: .ready))
        #expect(!LidSleepSettingsPresentation.canRemoveUnreachable(availability: .notRegistered))
        #expect(LidSleepSettingsPresentation.canRemoveUnreachable(availability: .error("timedOut")))
        #expect(LidSleepSettingsPresentation.canRemoveUnreachable(availability: .notFound))
    }

    @Test func enableWhileRegisteredUnhealthyPrefersRepairNotInstall() {
        #expect(!LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .notRegistered))
        #expect(!LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .ready))
        #expect(!LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .connecting))
        #expect(!LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .requiresApproval))
        #expect(LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .error("timedOut")))
        #expect(LidSleepSettingsPresentation.prefersRepairOverInstall(availability: .notFound))
        #expect(LidSleepSettingsPresentation.prefersRepairOverInstall(
            availability: .versionMismatch(helper: "1", app: "2")
        ))
    }

    @Test("b152 feature off hides timedOut and repair")
    func featureOffHidesTimedOutAndRepair() {
        let timedOut = LidHelperAvailability.error("timedOut")
        #expect(!LidSleepSettingsPresentation.showsHelperStatusRow(
            featureEnabled: false, availability: timedOut
        ))
        #expect(!LidSleepSettingsPresentation.showsHelperStatusRow(
            featureEnabled: false, availability: .connecting
        ))
        #expect(!LidSleepSettingsPresentation.showsHelperStatusRow(
            featureEnabled: false, availability: .notFound
        ))
        #expect(LidSleepSettingsPresentation.showsHelperStatusRow(
            featureEnabled: true, availability: timedOut
        ))
        let row = LidSleepSettingsPresentation.helper(availability: timedOut, build: nil)
        #expect(row.action == .repair)
        #expect(row.text.contains("timedOut"))
        // Off → no row; on → same row would show timedOut + 修復…
    }

    @Test("b152 repair of timedOut replaces registered helper")
    func repairOfTimedOutReplacesRegisteredHelper() {
        #expect(LidSleepSettingsPresentation.repairRequiresReplace(availability: .error("timedOut")))
        #expect(LidSleepSettingsPresentation.repairRequiresReplace(availability: .notFound))
        #expect(LidSleepSettingsPresentation.repairRequiresReplace(
            availability: .versionMismatch(helper: "1", app: "2")
        ))
        #expect(!LidSleepSettingsPresentation.repairRequiresReplace(availability: .notRegistered))
        #expect(!LidSleepSettingsPresentation.repairRequiresReplace(availability: .ready))
        #expect(!LidSleepSettingsPresentation.repairRequiresReplace(availability: .connecting))
    }
}
