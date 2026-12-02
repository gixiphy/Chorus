import ChorusCore
import Foundation
import ServiceManagement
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

    /// 2026-12-02 實測的錯誤（Fi 截圖原文）：
    /// `Error Domain=SMAppServiceErrorDomain Code=1 "Operation not permitted"`。
    static let observedRegisterError = NSError(
        domain: SMAppServiceErrorDomain, code: 1,
        userInfo: [NSLocalizedFailureReasonErrorKey: "Operation not permitted"]
    )

    @Test("b158 SMAppServiceErrorDomain Code=1 (EPERM) becomes awaiting approval")
    func observedEPERMBecomesAwaitingApproval() {
        #expect(LidSleepSettingsPresentation.isAwaitingApproval(Self.observedRegisterError))
        // 只對應實際出現的那一個：其他 domain／code 仍走原本的錯誤顯示。
        #expect(!LidSleepSettingsPresentation.isAwaitingApproval(NSError(domain: NSPOSIXErrorDomain, code: 1)))
        #expect(!LidSleepSettingsPresentation.isAwaitingApproval(NSError(domain: SMAppServiceErrorDomain, code: 2)))
        #expect(!LidSleepSettingsPresentation.isAwaitingApproval(PowerHelperClientError.timedOut))

        // 擋下後 SM 狀態是 notRegistered（smd「Found status: 0」）；畫面顯示等待允許，不是安裝。
        let shown = LidSleepSettingsPresentation.displayedAvailability(.notRegistered, awaitingApproval: true)
        #expect(shown == .requiresApproval)
        let row = LidSleepSettingsPresentation.helper(availability: shown, build: nil)
        #expect(row.action == .allow)
        #expect(row.text == String(localized: "輔助程序等待允許"))
        #expect(!row.text.contains("SMAppServiceErrorDomain"))
        #expect(LidSleepSettingsPresentation.displayedAvailability(.notRegistered, awaitingApproval: false) == .notRegistered)
    }

    @Test("b158 awaiting-approval row shows while the feature switch is off")
    func awaitingApprovalRowShowsWhileSwitchOff() {
        let shown = LidSleepSettingsPresentation.displayedAvailability(.notRegistered, awaitingApproval: true)
        #expect(LidSleepSettingsPresentation.showsHelperStatusRow(featureEnabled: false, availability: shown))
        #expect(LidSleepSettingsPresentation.showsHelperStatusRow(featureEnabled: false, availability: .requiresApproval))
        #expect(LidSleepSettingsPresentation.showsApprovalExplanation(awaitingApproval: true, availability: .notRegistered))
        #expect(!LidSleepSettingsPresentation.showsApprovalExplanation(awaitingApproval: false, availability: .notRegistered))
        #expect(!LidSleepSettingsPresentation.showsApprovalExplanation(awaitingApproval: true, availability: .ready))
        // 沒在等待時，開關關著仍不顯示 install／repair（b152 行為不變）。
        #expect(!LidSleepSettingsPresentation.showsHelperStatusRow(featureEnabled: false, availability: .notRegistered))
    }

    @Test("b158 approval wait steps")
    func approvalWaitSteps() {
        #expect(LidSleepSettingsPresentation.approvalWaitStep(availability: .notRegistered) == .retryRegister)
        #expect(LidSleepSettingsPresentation.approvalWaitStep(availability: .requiresApproval) == .keepWaiting)
        #expect(LidSleepSettingsPresentation.approvalWaitStep(availability: .connecting) == .enableFeature)
        #expect(LidSleepSettingsPresentation.approvalWaitStep(availability: .ready) == .enableFeature)
        #expect(LidSleepSettingsPresentation.approvalWaitStep(availability: .notFound) == .stopWaiting)
    }

    // MARK: - 確認移除的三種狀態（removalGate）

    typealias Gate = LidSleepSettingsPresentation.RemovalGate

    /// ad2f5ec 的 `LidSleepSettingsSection.removalAvailable`，逐字照抄，作為等價基準。
    private static func legacyRemovalAvailable(
        availability: LidHelperAvailability, status: PowerHelperStatus?, visibleLeftover: LeftoverSleepDisabled?
    ) -> Bool {
        if let status {
            return visibleLeftover != .foreign && visibleLeftover != .unknownOwner
                && LidSleepSettingsPresentation.canRemove(
                    holderCount: status.holderCount, callerIsHolder: status.callerIsHolder,
                    recoveryBlocked: status.recoveryBlocked || status.pendingRestore || status.persistRetryNeeded,
                    sleepDisabled: status.sleepDisabled
                )
        }
        return visibleLeftover != .foreign && visibleLeftover != .unknownOwner
            && LidSleepSettingsPresentation.canRemoveUnreachable(availability: availability)
    }

    private static func gate(
        _ availability: LidHelperAvailability, status: PowerHelperStatus? = nil,
        leftover: LeftoverSleepDisabled? = nil, probe: LidRemovalProbe = .unknown
    ) -> Gate {
        LidSleepSettingsPresentation.removalGate(
            availability: availability, helperStatus: status,
            visibleLeftover: LidMenuStatusFormatter.visibleLeftover(leftover, helperStatus: status),
            approvalProbe: probe
        )
    }

    @Test("等待允許且 SleepDisabled=0 可移除")
    func removalGateApprovalWithSleepOffAllowsRemoval() {
        let result = Self.gate(.requiresApproval, probe: .value(false))
        #expect(result == .allowed(.approvalSleepOff))
        #expect(result.isAllowed)
    }

    @Test("等待允許：probe 未讀、讀取中、讀不到、為 1 都不可按", arguments: [
        (LidRemovalProbe.unknown, Gate.checking(.probing)),
        (.reading, .checking(.probing)),
        (.value(nil), .blocked(.sleepDisabledUnknown)),
        (.value(true), .blocked(.foreignSleepDisabled)),
    ])
    func removalGateApprovalProbeStates(probe: LidRemovalProbe, expected: Gate) {
        let result = Self.gate(.requiresApproval, probe: probe)
        #expect(result == expected)
        #expect(!result.isAllowed)
    }

    @Test("等待允許：有任何殘留時即使 SleepDisabled=0 也不可按", arguments: [
        (LeftoverSleepDisabled.ownResidual, Gate.blocked(.ownResidualPending)),
        (.foreign, .blocked(.foreignSleepDisabled)),
        (.otherUserHolding, .blocked(.otherHolders(nil))),
        (.unknownOwner, .blocked(.foreignSleepDisabled)),
        (.recoveryBlocked, .blocked(.recoveryBlocked)),
    ])
    func removalGateApprovalWithLeftoverStaysBlocked(leftover: LeftoverSleepDisabled, expected: Gate) {
        let result = Self.gate(.requiresApproval, leftover: leftover, probe: .value(false))
        #expect(result == expected)
        #expect(!result.isAllowed)
    }

    @Test("正在連線（或 ready 但尚無 status）顯示正在確認，不可按")
    func removalGateConnectingShowsChecking() {
        #expect(Self.gate(.connecting) == .checking(.connecting))
        #expect(Self.gate(.ready) == .checking(.connecting))
        #expect(Self.gate(.connecting, probe: .value(false)) == .checking(.connecting))
        #expect(!Self.gate(.connecting).isAllowed)
    }

    @Test("有 status 時各種阻擋對應原因", arguments: [
        ("otherHolders", Gate.blocked(.otherHolders(1))),
        ("pendingRestore", .blocked(.pendingRestore)),
        ("persistRetryNeeded", .blocked(.pendingRestore)),
        ("recoveryBlocked", .blocked(.recoveryBlocked)),
        ("sleepUnknown", .blocked(.sleepDisabledUnknown)),
        ("foreign", .blocked(.foreignSleepDisabled)),
        ("ownHolder", .allowed(.verifiedStatus)),
        ("none", .allowed(.verifiedStatus)),
    ])
    func removalGateStatusBlockReasons(kind: String, expected: Gate) {
        #expect(Self.gate(.ready, status: Self.status(kind)) == expected)
    }

    @Test("除了等待允許且 SleepDisabled=0，removalGate 與 ad2f5ec 的判斷完全相同")
    func removalGateMatchesLegacyDecisionExceptApprovalSleepOff() {
        let availabilities: [LidHelperAvailability] = [
            .notRegistered, .requiresApproval, .notFound, .connecting, .ready,
            .versionMismatch(helper: "1", app: "2"), .error("timedOut"),
        ]
        let statuses: [PowerHelperStatus?] = [nil] + Self.statusKinds.map { Self.status($0) }
        let leftovers: [LeftoverSleepDisabled?] = [nil, .ownResidual, .foreign, .otherUserHolding, .unknownOwner, .recoveryBlocked]
        let probes: [LidRemovalProbe] = [.unknown, .reading, .value(nil), .value(true), .value(false)]
        var newlyAllowed = 0
        for availability in availabilities {
            for status in statuses {
                for leftover in leftovers {
                    for probe in probes {
                        let visible = LidMenuStatusFormatter.visibleLeftover(leftover, helperStatus: status)
                        let legacy = Self.legacyRemovalAvailable(
                            availability: availability, status: status, visibleLeftover: visible
                        )
                        let result = LidSleepSettingsPresentation.removalGate(
                            availability: availability, helperStatus: status,
                            visibleLeftover: visible, approvalProbe: probe
                        )
                        let isException = status == nil && availability == .requiresApproval
                            && visible == nil && probe == .value(false)
                        if isException {
                            #expect(!legacy)
                            #expect(result == .allowed(.approvalSleepOff))
                            newlyAllowed += 1
                        } else {
                            #expect(
                                result.isAllowed == legacy,
                                "availability=\(availability) status=\(String(describing: status)) leftover=\(String(describing: leftover)) probe=\(probe)"
                            )
                        }
                    }
                }
            }
        }
        #expect(newlyAllowed == 1)
    }

    @Test("每一種阻擋都有原因與下一步，還原指令與重新檢查照規劃", arguments: [
        (Gate.blocked(.recoveryBlocked), true, false),
        (.blocked(.pendingRestore), true, false),
        (.blocked(.foreignSleepDisabled), true, false),
        (.blocked(.sleepDisabledUnknown), false, true),
        (.blocked(.otherHolders(2)), false, false),
        (.blocked(.otherHolders(nil)), false, false),
        (.blocked(.helperIncompatible), false, true),
        (.blocked(.ownResidualPending), false, false),
    ])
    func removalCopyGivesReasonAndNextStep(gate: Gate, showsRestore: Bool, showsRecheck: Bool) throws {
        let copy = try #require(LidSleepSettingsPresentation.removalCopy(gate))
        #expect(!copy.reason.isEmpty)
        #expect(copy.nextStep?.isEmpty == false)
        #expect(copy.showsRestoreCommand == showsRestore)
        #expect(copy.showsRecheck == showsRecheck)
    }

    @Test("正在確認提供重新檢查；等待允許可移除時有說明；一般可移除沒有額外句子")
    func removalCopyForCheckingAndAllowed() throws {
        let connecting = try #require(LidSleepSettingsPresentation.removalCopy(.checking(.connecting)))
        #expect(connecting.showsRecheck)
        #expect(!connecting.showsRestoreCommand)
        let probing = try #require(LidSleepSettingsPresentation.removalCopy(.checking(.probing)))
        #expect(probing.showsRecheck)
        let approval = try #require(LidSleepSettingsPresentation.removalCopy(.allowed(.approvalSleepOff)))
        #expect(!approval.reason.isEmpty)
        #expect(!approval.showsRecheck && !approval.showsRestoreCommand)
        #expect(LidSleepSettingsPresentation.removalCopy(.allowed(.verifiedStatus)) == nil)
        #expect(LidSleepSettingsPresentation.removalCopy(.allowed(.unreachable)) == nil)
    }

    private static let statusKinds = [
        "none", "ownHolder", "otherHolders", "pendingRestore", "persistRetryNeeded",
        "recoveryBlocked", "sleepUnknown", "foreign",
    ]

    private static func status(_ kind: String) -> PowerHelperStatus {
        switch kind {
        case "ownHolder":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: true, setByHelper: true, holderCount: 1, callerIsHolder: true)
        case "otherHolders":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: true, setByHelper: true, holderCount: 1)
        case "pendingRestore":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: false, pendingRestore: true)
        case "persistRetryNeeded":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: false, persistRetryNeeded: true)
        case "recoveryBlocked":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: false, recoveryBlocked: true)
        case "sleepUnknown":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: nil)
        case "foreign":
            PowerHelperStatus(helperBuild: "163", sleepDisabled: true, setByHelper: false)
        default:
            PowerHelperStatus(helperBuild: "163", sleepDisabled: false)
        }
    }
}
