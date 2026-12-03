import AppKit
import ChorusCore
import ServiceManagement
import SwiftUI

/// Pure presentation decisions; no helper, filesystem, or clock side effects (V-U01-1).
enum LidSleepSettingsPresentation {
    enum HelperAction: Equatable { case install, allow, repair }
    enum EnableDecision: Equatable { case explain, disable, forbid }
    struct HelperRow {
        let text: String
        let symbol: String
        let action: HelperAction?
    }

    static var batteryFloors: [Int] { LidSleepSettings.allowedBatteryFloors }
    // Fi §D overrides the older 4h choice; Core remains owned by C02.
    static var maxHours: [Double] { LidSleepSettings.allowedMaxHours.filter { $0 <= 3 } }
    static func showsLidControls(confirmedNoLid: Bool) -> Bool { !confirmedNoLid }
    static func enableDecision(_ enabled: Bool, confirmedNoLid: Bool) -> EnableDecision {
        if !enabled { return .disable }
        return confirmedNoLid ? .forbid : .explain
    }
    static func acceptsCLI(isDirectory: Bool, isExecutable: Bool) -> Bool {
        !isDirectory && isExecutable
    }
    static func canRemove(holderCount: Int, callerIsHolder: Bool, recoveryBlocked: Bool, sleepDisabled: Bool?) -> Bool {
        !recoveryBlocked && sleepDisabled != nil && holderCount <= (callerIsHolder ? 1 : 0)
    }
    /// Unreachable helper (no XPC status): allow remove only for error/notFound — never while still connecting.
    static func canRemoveUnreachable(availability: LidHelperAvailability) -> Bool {
        switch availability {
        case .error, .notFound: return true
        default: return false
        }
    }

    // MARK: 確認移除的三種狀態（PLAN §2／§3.1）

    typealias RemovalProbe = LidRemovalProbe

    enum RemovalBlockReason: Equatable, Sendable {
        case recoveryBlocked, pendingRestore, foreignSleepDisabled, sleepDisabledUnknown
        /// nil：只有 leftover 證據，人數未知。
        case otherHolders(Int?)
        case helperIncompatible, ownResidualPending
    }
    enum RemovalCheckingReason: Equatable, Sendable { case connecting, probing }
    enum RemovalAllowedReason: Equatable, Sendable { case verifiedStatus, unreachable, approvalSleepOff }

    enum RemovalGate: Equatable, Sendable {
        case allowed(RemovalAllowedReason)
        case checking(RemovalCheckingReason)
        case blocked(RemovalBlockReason)
        var isAllowed: Bool {
            if case .allowed = self { return true }
            return false
        }
    }

    struct RemovalCopy: Equatable {
        let reason: String
        let nextStep: String?
        let showsRestoreCommand: Bool
        let showsRecheck: Bool
    }

    /// 「確認移除」可不可按。只比 ad2f5ec 多放行一種情況：等待允許、沒有 status、
    /// 沒有任何殘留，而且這一輪 probe 讀到 SleepDisabled=0。其他情況與舊判斷等價。
    static func removalGate(
        availability: LidHelperAvailability,
        helperStatus: PowerHelperStatus?,
        visibleLeftover: LeftoverSleepDisabled?,
        approvalProbe: RemovalProbe
    ) -> RemovalGate {
        let foreignLeftover = visibleLeftover == .foreign || visibleLeftover == .unknownOwner
        if let status = helperStatus {
            if status.recoveryBlocked { return .blocked(.recoveryBlocked) }
            if status.pendingRestore || status.persistRetryNeeded { return .blocked(.pendingRestore) }
            if foreignLeftover { return .blocked(.foreignSleepDisabled) }
            if status.sleepDisabled == nil { return .blocked(.sleepDisabledUnknown) }
            let allowance = status.callerIsHolder ? 1 : 0
            if status.holderCount > allowance { return .blocked(.otherHolders(status.holderCount - allowance)) }
            // 舊規則仍是唯一依據。
            return canRemove(
                holderCount: status.holderCount, callerIsHolder: status.callerIsHolder,
                recoveryBlocked: status.recoveryBlocked || status.pendingRestore || status.persistRetryNeeded,
                sleepDisabled: status.sleepDisabled
            ) ? .allowed(.verifiedStatus) : .blocked(.sleepDisabledUnknown)
        }
        if foreignLeftover { return .blocked(.foreignSleepDisabled) }
        switch availability {
        case .error, .notFound:
            return canRemoveUnreachable(availability: availability)
                ? .allowed(.unreachable) : .checking(.connecting)
        case .connecting, .ready, .notRegistered:
            return .checking(.connecting)
        case .versionMismatch:
            return .blocked(.helperIncompatible)
        case .requiresApproval:
            switch visibleLeftover {
            case .recoveryBlocked: return .blocked(.recoveryBlocked)
            case .otherUserHolding: return .blocked(.otherHolders(nil))
            case .ownResidual: return .blocked(.ownResidualPending)
            case .foreign, .unknownOwner: return .blocked(.foreignSleepDisabled)
            case nil: break
            }
            switch approvalProbe {
            case .unknown, .reading: return .checking(.probing)
            case .value(nil): return .blocked(.sleepDisabledUnknown)
            case .value(true): return .blocked(.foreignSleepDisabled)
            case .value(false): return .allowed(.approvalSleepOff)
            }
        }
    }

    static func removalCopy(_ gate: RemovalGate) -> RemovalCopy? {
        func copy(_ reason: String, _ next: String? = nil, restore: Bool = false, recheck: Bool = false) -> RemovalCopy {
            RemovalCopy(reason: reason, nextStep: next, showsRestoreCommand: restore, showsRecheck: recheck)
        }
        switch gate {
        case .allowed(.approvalSleepOff):
            return copy(String(localized: "輔助程序沒有在執行，也沒有持有睡眠設定（系統 SleepDisabled＝0）。按「確認移除」時會再讀一次，仍是 0 才移除。"))
        case .allowed:
            return nil
        case .checking(.connecting):
            return copy(String(localized: "正在向輔助程序確認睡眠設定狀態，通常幾秒內完成。"), recheck: true)
        case .checking(.probing):
            return copy(String(localized: "正在讀取系統睡眠設定，通常幾秒內完成。"), recheck: true)
        case let .blocked(reason):
            switch reason {
            case let .otherHolders(count):
                let text = count.map { String(localized: "另有 \($0) 個 Chorus 連線（例如其他使用者帳號）正在讓 Mac 保持不睡。") }
                    ?? String(localized: "另有其他 Chorus 連線（例如其他使用者帳號）正在讓 Mac 保持不睡。")
                return copy(text, String(localized: "下一步：到那個帳號關閉「Agent 工作時，闔上螢幕也不睡」，解除後這裡會自動變成可按。"))
            case .pendingRestore:
                return copy(
                    String(localized: "輔助程序還有一筆睡眠設定在等待還原，正在自動重試。"),
                    String(localized: "下一步：等還原完成，這裡會自動變成可按；一直沒有完成時，按「顯示還原指令」手動還原。"),
                    restore: true
                )
            case .recoveryBlocked:
                return copy(
                    String(localized: "睡眠設定還原沒有成功，輔助程序已停止自動處理；為避免 Mac 一直不睡，現在不能移除。"),
                    String(localized: "下一步：按「顯示還原指令」在終端機手動還原，再回來移除。"),
                    restore: true
                )
            case .sleepDisabledUnknown:
                return copy(
                    String(localized: "輔助程序讀不到系統目前的睡眠設定，無法確認移除是否安全。"),
                    String(localized: "下一步：按「重新檢查」；一直讀不到時請匯出診斷資料。"),
                    recheck: true
                )
            case .foreignSleepDisabled:
                return copy(
                    String(localized: "系統目前不會睡眠（SleepDisabled＝1），但不是 Chorus 設定的，Chorus 不會覆寫。"),
                    String(localized: "下一步：關掉設定它的工具，或按「顯示還原指令」在終端機手動還原，再回來移除。"),
                    restore: true
                )
            case .helperIncompatible:
                return copy(
                    String(localized: "輔助程序版本與 App 不相容，無法確認睡眠設定。"),
                    String(localized: "下一步：按「重新檢查」；仍不相容時，打開上方開關並按「修復…」。"),
                    recheck: true
                )
            case .ownResidualPending:
                return copy(
                    String(localized: "Chorus 先前的睡眠設定尚未還原。"),
                    String(localized: "下一步：按下方「還原 Chorus 的睡眠設定」，完成後再移除。")
                )
            }
        }
    }

    /// Toggle-ON while broken (error/notFound/mismatch) must repair, not ask to install again.
    /// `.connecting` / `.requiresApproval` keep the normal enable/explain flow (M1).
    static func prefersRepairOverInstall(availability: LidHelperAvailability) -> Bool {
        switch availability {
        case .error, .notFound, .versionMismatch: return true
        default: return false
        }
    }
    /// Feature off: never show timedOut／connecting／install／repair — those belong to enable/repair.
    /// Advanced options (remove) stay available separately when SM still looks registered.
    /// 例外：「等待允許」在開關關著時也要顯示，否則使用者看不到下一步（b158）。
    static func showsHelperStatusRow(featureEnabled: Bool, availability: LidHelperAvailability) -> Bool {
        featureEnabled || availability == .requiresApproval
    }

    /// `SMAppService.daemon.register()` 被 BTM 擋下時的錯誤（2026-12-02 實測）：
    /// `Error Domain=SMAppServiceErrorDomain Code=1 "Operation not permitted"`。
    /// Code 1 是 POSIX `EPERM`，不是 `kSMError*`（SM 列舉從 2 開始）。只對應這一個錯誤。
    static func isAwaitingApproval(_ error: any Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SMAppServiceErrorDomain && nsError.code == Int(EPERM)
    }

    /// 註冊被擋下後，SM 狀態仍是 `.notRegistered`；等待期間把它顯示成「等待允許」。
    static func displayedAvailability(
        _ availability: LidHelperAvailability, awaitingApproval: Bool
    ) -> LidHelperAvailability {
        guard awaitingApproval, availability == .notRegistered else { return availability }
        return .requiresApproval
    }

    static func showsApprovalExplanation(awaitingApproval: Bool, availability: LidHelperAvailability) -> Bool {
        awaitingApproval && displayedAvailability(availability, awaitingApproval: true) == .requiresApproval
    }

    enum ApprovalWaitStep: Equatable { case retryRegister, keepWaiting, enableFeature, stopWaiting }

    /// 等待允許時每次輪詢要做的事。允許後 register 成功、SM 變 enabled（connecting／ready）就打開功能。
    static func approvalWaitStep(availability: LidHelperAvailability) -> ApprovalWaitStep {
        switch availability {
        case .notRegistered: .retryRegister
        case .requiresApproval: .keepWaiting
        case .connecting, .ready: .enableFeature
        case .notFound, .versionMismatch, .error: .stopWaiting
        }
    }
    /// Stale SM registration (spawn failed / timedOut) and missing/mismatched binaries need
    /// unregister-then-register; plain register() leaves the broken registration in place.
    static func repairRequiresReplace(availability: LidHelperAvailability) -> Bool {
        switch availability {
        case .error, .notFound, .versionMismatch: return true
        default: return false
        }
    }
    @MainActor
    static func performRepair(
        replaceRegisteredHelper: Bool,
        unregister: () async throws -> Void, register: () async throws -> Void
    ) async throws {
        if replaceRegisteredHelper { try await unregister() }
        try await register()
    }
    static func helper(availability: LidHelperAvailability, build: String?) -> HelperRow {
        switch availability {
        case .notRegistered:
            HelperRow(text: String(localized: "輔助程序尚未安裝"), symbol: "circle", action: .install)
        case .requiresApproval:
            HelperRow(text: String(localized: "輔助程序等待允許"), symbol: "exclamationmark.triangle", action: .allow)
        case .ready:
            HelperRow(text: String(localized: "輔助程序已啟用（build \(build ?? "—")）"), symbol: "checkmark.circle.fill", action: nil)
        case .connecting:
            HelperRow(text: String(localized: "正在連線至輔助程序…"), symbol: "arrow.triangle.2.circlepath", action: nil)
        case .notFound:
            HelperRow(text: String(localized: "找不到輔助程序，請修復"), symbol: "exclamationmark.triangle", action: .repair)
        case .versionMismatch:
            HelperRow(text: String(localized: "輔助程序版本不相容，請修復"), symbol: "exclamationmark.triangle", action: .repair)
        case let .error(message):
            HelperRow(text: String(localized: "輔助程序錯誤：\(message)"), symbol: "exclamationmark.triangle", action: .repair)
        }
    }
    static func health(_ value: KeepAwakeSourceHealth) -> String {
        switch value {
        case .ok: String(localized: "正常")
        case let .degraded(reason): String(localized: "降級：\(reason)")
        case let .unavailable(reason): String(localized: "來源無法使用：\(reason)")
        }
    }
}

struct LidSleepSettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var explanation: Explanation?
    @State private var confirmingRemoval = false
    @State private var operationInProgress = false
    @State private var operationError: String?
    @State private var serviceAvailability: LidHelperAvailability = .notRegistered
    @State private var cliError: String?
    @State private var showingAutomation = false
    @State private var showingRestoreCommand = false
    @State private var recheckingRemoval = false
    @State private var activeLeaseCount = 0
    /// Toggle-ON armed the sheet; after a successful helper op, turn the feature on (M1).
    @State private var enableAfterHelperOp = false

    private enum Explanation: String, Identifiable {
        case enable, repair
        var id: String { rawValue }
    }
    private var guardController: LidSleepGuardController { appState.keepAwake.lidGuard }
    private var visibleLeftover: LeftoverSleepDisabled? {
        LidMenuStatusFormatter.visibleLeftover(guardController.leftover, helperStatus: guardController.helperStatus)
    }
    private var availability: LidHelperAvailability {
        if case let .unavailable(value) = guardController.phase { return value }
        if serviceAvailability == .connecting, let status = guardController.helperStatus {
            return PowerHelperHandshakeResult.evaluate(
                status: status,
                appBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
            ).availability
        }
        return serviceAvailability
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if LidSleepSettingsPresentation.showsLidControls(confirmedNoLid: guardController.isConfirmedNoLid) {
                lidControls
            }
            sourceControls
            currentStatus
            if let leftover = visibleLeftover {
                leftoverControls(leftover)
            }
            if let operationError {
                Text(operationError).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .disabled(operationInProgress)
        .sheet(item: $explanation) { intent in explanationSheet(intent) }
        .sheet(isPresented: $showingAutomation) { automationSheet }
        .task {
            // PERF-1: one settingsOpened refresh; render controller cache (no SM/.status on MainActor).
            await guardController.refreshHelperAvailabilityAsync()
            serviceAvailability = guardController.helperAvailability
            while !Task.isCancelled {
                activeLeaseCount = appState.keepAwake.sourceHub.leases.snapshot().active.count
                if guardController.awaitingHelperApproval, !operationInProgress {
                    do { try await guardController.resumeAwaitingHelperApproval() } catch {
                        operationError = String(localized: "輔助程序操作失敗：\(String(describing: error))")
                    }
                }
                serviceAvailability = guardController.helperAvailability
                // 等待允許時確認移除區打開著：每 5 秒唯讀重讀一次系統 SleepDisabled。
                if confirmingRemoval, availability == .requiresApproval, !operationInProgress, !recheckingRemoval {
                    await guardController.recheckRemovalReadiness()
                    serviceAvailability = guardController.helperAvailability
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    private var lidControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("闔上螢幕時").font(.headline)
            Toggle("Agent 工作時，闔上螢幕也不睡（需安裝輔助程序）", isOn: Binding(
                get: { guardController.settings.enabled },
                set: { value in
                    switch LidSleepSettingsPresentation.enableDecision(value, confirmedNoLid: guardController.isConfirmedNoLid) {
                    case .explain:
                        // Feature stays off until the sheet confirms — never auto-install.
                        // Broken helpers (.error/.notFound/mismatch) repair; connecting/approval enable.
                        enableAfterHelperOp = true
                        explanation = LidSleepSettingsPresentation.prefersRepairOverInstall(availability: availability)
                            ? .repair : .enable
                    case .disable: guardController.settings.enabled = false
                    case .forbid: break
                    }
                }
            ))
            Text("只在『有 agent 工作或高負載時』模式、由 agent 來源觸發時生效。輔助程序會以管理員權限修改系統睡眠設定；Chorus 或輔助程序當掉時可能需要手動還原，請參閱 README。")
                .font(.caption).foregroundStyle(.secondary)
            helperControls
            Picker("用電池時最低電量", selection: settingsBinding(\.batteryFloorPercent)) {
                ForEach(LidSleepSettingsPresentation.batteryFloors, id: \.self) { floor in
                    Text("\(floor)%").tag(floor)
                }
            }
            Picker("闔蓋最長時間", selection: settingsBinding(\.maxLidClosedSeconds)) {
                ForEach(LidSleepSettingsPresentation.maxHours, id: \.self) { hours in
                    Text("\(Int(hours)) 小時").tag(hours * 3600)
                }
            }
            Text("接上電源時也套用時間上限；最長 3 小時。溫度達「嚴重」即解除。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("闔蓋防睡通知", isOn: settingsBinding(\.notificationsEnabled))
        }
    }

    private var helperControls: some View {
        let awaiting = guardController.awaitingHelperApproval
        let shown = LidSleepSettingsPresentation.displayedAvailability(availability, awaitingApproval: awaiting)
        let row = LidSleepSettingsPresentation.helper(availability: shown, build: guardController.helperStatus?.helperBuild)
        let featureEnabled = guardController.settings.enabled
        return VStack(alignment: .leading, spacing: 6) {
            if LidSleepSettingsPresentation.showsHelperStatusRow(
                featureEnabled: featureEnabled,
                availability: shown
            ) {
                HStack(alignment: .firstTextBaseline) {
                    Label(row.text, systemImage: row.symbol).font(.caption)
                        .foregroundStyle(shown == .requiresApproval ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    Spacer()
                    switch row.action {
                    case .install: Button("安裝輔助程序…") { enableAfterHelperOp = false; explanation = .enable }
                    case .allow: Button("打開「登入項目與延伸功能」") { guardController.openHelperApprovalSettings() }
                    case .repair: Button("修復…") { enableAfterHelperOp = false; explanation = .repair }
                    case nil: EmptyView()
                    }
                }
                if LidSleepSettingsPresentation.showsApprovalExplanation(awaitingApproval: awaiting, availability: availability) {
                    Text("macOS 擋下了輔助程序的註冊。按右邊的按鈕會打開「系統設定 › 一般 › 登入項目與延伸功能」，在「允許在背景執行」找到 Chorus 並打開開關；回到這裡後狀態會自動更新。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if availability != .notRegistered {
                DisclosureGroup("輔助程序進階選項") {
                    Button("移除輔助程序…") {
                        confirmingRemoval = true
                        recheckRemoval()
                    }
                    if confirmingRemoval {
                        Text("移除前會先解除 Chorus 的持有；其他使用者仍在持有或還原失敗時會停止移除。")
                            .font(.caption)
                        removalConfirmation
                    }
                }
            }
        }
        .controlSize(.small)
    }

    private var sourceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("額外的工作來源").font(.headline)
            Toggle("Orca：讀取 worktree 狀態（orca worktree ps）", isOn: sourceBinding(\.keepAwakeOrcaEnabled))
            Toggle("等待權限（permission）也算工作中", isOn: sourceBinding(\.keepAwakeOrcaCountsPermission))
                .disabled(!appState.settings.keepAwakeOrcaEnabled)
            HStack {
                Text("CLI：\(appState.settings.keepAwakeOrcaCLIPath ?? String(localized: "自動尋找 orca"))")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("變更…", action: chooseCLI)
                if appState.settings.keepAwakeOrcaCLIPath != nil {
                    Button("自動尋找") {
                        appState.settings.keepAwakeOrcaCLIPath = nil
                        configureSources()
                        cliError = nil
                    }
                }
            }.font(.caption)
            if let report = appState.keepAwake.sourceHub.reports.first(where: { $0.kind == .orca }) {
                Text(LidSleepSettingsPresentation.health(report.health)).font(.caption).foregroundStyle(.secondary)
            }
            if let cliError { Text(cliError).font(.caption).foregroundStyle(.red) }
            Toggle("Codex／Claude 桌面 App", isOn: sourceBinding(\.keepAwakeDesktopAgentsEnabled))
            Text("Claude 桌面 App 的簽章尚未確認，目前只使用既有 log 與行程偵測。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Grok Bot App 開著時保持清醒", isOn: sourceBinding(\.keepAwakeGrokBotEnabled))
            Text("Grok Bot 的運算在雲端，Mac 端看不出它有沒有在工作；勾選後只要 App 開著就不睡，直到時限或電量底線。")
                .font(.caption).foregroundStyle(.secondary)
            Text("心跳租約（chorus keepawake hold）：\(activeLeaseCount) 個有效")
                .font(.caption)
            if !appState.settings.automationServerEnabled {
                HStack {
                    Text("心跳租約需開啟「自動化介面」。").font(.caption)
                    Button("前往自動化介面") { showingAutomation = true }.controlSize(.small)
                }
            }
        }
    }

    private var removalGate: LidSleepSettingsPresentation.RemovalGate {
        LidSleepSettingsPresentation.removalGate(
            availability: availability,
            helperStatus: guardController.helperStatus,
            visibleLeftover: visibleLeftover,
            approvalProbe: guardController.approvalRemovalProbe
        )
    }

    /// 確認移除區：可按、正在確認、被擋三種狀態（PLAN §3.4）。
    @ViewBuilder
    private var removalConfirmation: some View {
        let gate = removalGate
        let copy = LidSleepSettingsPresentation.removalCopy(gate)
        switch gate {
        case .allowed:
            if let copy {
                Label(copy.reason, systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .checking:
            if let copy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(copy.reason).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    recheckRemovalButton
                }
            }
        case .blocked:
            if let copy {
                VStack(alignment: .leading, spacing: 2) {
                    Label(copy.reason, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if let next = copy.nextStep {
                        Text(next).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 18)
                    }
                }
            }
        }
        HStack {
            Button("取消") { confirmingRemoval = false }
            Button("確認移除", role: .destructive) { removeHelper() }
                .disabled(!gate.isAllowed || operationInProgress)
            if case .blocked = gate, copy?.showsRecheck == true {
                recheckRemovalButton
            }
            if case .blocked = gate, copy?.showsRestoreCommand == true {
                Button("顯示還原指令") { showingRestoreCommand.toggle() }
            }
        }
        if case .blocked = gate, copy?.showsRestoreCommand == true, showingRestoreCommand {
            restoreCommandDetails
        }
    }

    private var recheckRemovalButton: some View {
        Button("重新檢查") { recheckRemoval() }
            .disabled(recheckingRemoval || operationInProgress)
    }

    private func recheckRemoval() {
        guard !recheckingRemoval, !operationInProgress else { return }
        recheckingRemoval = true
        Task { @MainActor in
            defer { recheckingRemoval = false }
            await guardController.recheckRemovalReadiness()
            serviceAvailability = guardController.helperAvailability
        }
    }

    @ViewBuilder
    private var restoreCommandDetails: some View {
        Text("請先確認沒有其他工具正在防睡眠，再於終端機手動執行：")
            .font(.caption)
        Text(verbatim: "sudo pmset -a disablesleep 0").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        Text("輔助程序無法保障外部設定的睡眠；Chorus 不會自動覆寫。")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var currentStatus: some View {
        if visibleLeftover == nil, let row = LidMenuStatusFormatter.format(
            phase: guardController.phase, enabled: guardController.settings.enabled,
            agentModeActive: appState.keepAwake.mode == .whileAgentsWorking,
            confirmedHolding: guardController.isActuallyHoldingSleepDisabled && guardController.helperStatus?.setByHelper == true,
            leftover: nil, sources: guardController.contributingSources,
            nowUptime: LidMonotonicTime.seconds() ?? ProcessInfo.processInfo.systemUptime,
            wallNow: Date(), maxDurationSeconds: guardController.settings.maxLidClosedSeconds,
            releaseAt: appState.keepAwake.sourceHub.busy.releaseAt
        ) {
            Label(String(localized: "目前：\(row.text)"), systemImage: row.symbol)
                .font(.caption).help(row.help)
        }
    }

    @ViewBuilder
    private func leftoverControls(_ leftover: LeftoverSleepDisabled) -> some View {
        Divider()
        if leftover == .recoveryBlocked {
            Text("睡眠設定還原尚未確認，請處理").font(.caption)
        } else {
            Text("系統目前不會睡眠（SleepDisabled=1）").font(.caption)
        }
        switch leftover {
        case .ownResidual:
            Button("還原 Chorus 的睡眠設定") { guardController.restoreLeftover() }.controlSize(.small)
        case .otherUserHolding:
            Text("其他 Chorus 連線仍在持有，請先在該連線解除；這裡不會覆寫。")
                .font(.caption).foregroundStyle(.secondary)
        case .foreign, .unknownOwner, .recoveryBlocked:
            Button("顯示還原指令") { showingRestoreCommand.toggle() }.controlSize(.small)
            if showingRestoreCommand {
                restoreCommandDetails
            }
        }
    }

    private func explanationSheet(_ intent: Explanation) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("闔蓋防睡需要系統輔助程序").font(.headline)
            Text("輔助程序會以管理員權限修改系統睡眠設定。闔蓋後請勿把 Mac 放進包包，以免過熱。用電池時至少保留 30% 電量，溫度達「嚴重」即解除；接電也最多保持 3 小時。")
            Text("Chorus 或輔助程序當掉時可能留下防睡眠設定，需依 README 手動還原。")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { explanation = nil }
                Button(intent == .repair ? String(localized: "修復輔助程序") : String(localized: "安裝並開啟")) {
                    explanation = nil
                    installHelper(intent: intent)
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 480)
    }

    private var automationSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("自動化介面").font(.headline)
            Toggle("開啟自動化介面", isOn: Binding(
                get: { appState.settings.automationServerEnabled },
                set: {
                    appState.settings.automationServerEnabled = $0
                    appState.automationServer.updateActivation()
                }
            ))
            Text("CLI 安裝與 token 設定在「診斷」分頁的「自動化介面」。")
                .font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("完成") { showingAutomation = false } }
        }.padding(24).frame(width: 440)
    }

    private func settingsBinding<Value>(_ keyPath: WritableKeyPath<LidSleepSettings, Value>) -> Binding<Value> {
        Binding(get: { guardController.settings[keyPath: keyPath] }, set: { guardController.settings[keyPath: keyPath] = $0 })
    }
    private func sourceBinding(_ keyPath: ReferenceWritableKeyPath<SettingsStore, Bool>) -> Binding<Bool> {
        Binding(get: { appState.settings[keyPath: keyPath] }, set: {
            appState.settings[keyPath: keyPath] = $0
            configureSources()
        })
    }
    private func configureSources() {
        appState.keepAwake.sourceHub.configure(appState.settings.keepAwakeSourceSettings)
        appState.keepAwake.reevaluate()
    }
    private func installHelper(intent: Explanation) {
        guard !guardController.isConfirmedNoLid else { return }
        operationError = nil
        operationInProgress = true
        Task { @MainActor in
            defer { operationInProgress = false }
            do {
                let wasEnabled = guardController.settings.enabled
                // User's sheet confirmation authorizes this action; no installation on appearance.
                if intent == .repair {
                    let replace = LidSleepSettingsPresentation.repairRequiresReplace(availability: availability)
                    if replace { guardController.settings.enabled = false }
                    try await LidSleepSettingsPresentation.performRepair(
                        replaceRegisteredHelper: replace,
                        unregister: { try await guardController.unregisterHelper() },
                        register: { try await guardController.registerHelper() }
                    )
                } else if availability != .ready {
                    try await guardController.registerHelper()
                }
                if !guardController.isConfirmedNoLid, intent == .enable || wasEnabled || enableAfterHelperOp {
                    guardController.settings.enabled = true
                }
                enableAfterHelperOp = false
                guardController.endAwaitingHelperApproval()
                await guardController.refreshHelperAvailabilityAsync(reason: .userAction)
                serviceAvailability = guardController.helperAvailability
            } catch where LidSleepSettingsPresentation.isAwaitingApproval(error) {
                // BTM 擋下 register：不顯示 NSError 原文，改成「等待允許」並在允許後自動打開功能。
                enableAfterHelperOp = false
                guardController.beginAwaitingHelperApproval()
                await guardController.refreshHelperAvailabilityAsync(reason: .userAction)
                serviceAvailability = guardController.helperAvailability
            } catch {
                enableAfterHelperOp = false
                operationError = String(localized: "輔助程序操作失敗：\(String(describing: error))")
            }
        }
    }
    private func removeHelper() {
        operationError = nil
        operationInProgress = true
        Task { @MainActor in
            defer { operationInProgress = false }
            do {
                // C06 verifies release/readback, other holders, and recovery before unregister.
                // Stop new policy acquisitions before removal; preserve disabled state on failure.
                guardController.settings.enabled = false
                guardController.endAwaitingHelperApproval()
                try await guardController.unregisterHelper()
                confirmingRemoval = false
                serviceAvailability = .notRegistered
            } catch { operationError = String(localized: "無法移除輔助程序：\(String(describing: error))") }
        }
    }
    private func chooseCLI() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let path = url.path
            Task { @MainActor in
                let valid = await Task.detached(priority: .utility) {
                    var isDirectory: ObjCBool = false
                    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                    return exists && LidSleepSettingsPresentation.acceptsCLI(
                        isDirectory: isDirectory.boolValue,
                        isExecutable: FileManager.default.isExecutableFile(atPath: path)
                    )
                }.value
                if valid {
                    appState.settings.keepAwakeOrcaCLIPath = path
                    cliError = nil
                    configureSources()
                } else {
                    cliError = String(localized: "選取的檔案無法執行，請選擇 orca CLI。")
                }
            }
        }
    }
}
