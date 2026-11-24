import ApplicationServices
import ChorusCore
import Foundation

/// 從 App 現況組出 `DoctorInputs`。只讀，不觸發任何權限對話框。
enum DoctorInputsCollector {
    static func tapState(_ state: TapEngine.State) -> (DoctorInputs.TapState, String?) {
        switch state {
        case .off: (.off, nil)
        case .probing: (.probing, nil)
        case .active: (.active, nil)
        case .denied: (.denied, nil)
        case let .failed(message): (.failed, message)
        }
    }

    @MainActor
    static func report(appState: AppState) -> DoctorReport {
        let (tap, tapError) = tapState(appState.tapEngine.state)
        let sync = appState.sessionManager
        let inputs = DoctorInputs(
            browserState: sync.browserStateDescription,
            listenerState: sync.listenerStateDescription,
            accessibilityTrusted: AXIsProcessTrusted(),
            tapState: tap,
            tapError: tapError,
            mainLoopResponsive: AutomationHTTPTransport.mainLoopResponsive(),
            lastExitWasCrash: CrashReportCollector.shared.snapshot().unacknowledged != nil,
            peers: sync.doctorPeers(policy: appState.pairedPeers.policy(for:)),
            lidKeepAwake: lidKeepAwakeSnapshot(from: appState.keepAwake)
        )
        var checks = DoctorRules.evaluate(inputs)
        checks.append(contentsOf: touchBarChecks(from: appState.dockCoordinator.lastProbe))
        return DoctorReport(generatedAt: Date(), checks: checks)
    }

    /// Touch Bar capability only — never lists user app paths.
    @MainActor
    static func touchBarChecks(from probe: TouchBarProbeReport?) -> [DoctorCheck] {
        guard let probe else {
            return [
                DoctorCheck(
                    id: "touchbar.capability",
                    status: .info,
                    title: String(localized: "Touch Bar 尚未探測")
                )
            ]
        }
        let abiNote = TouchBarPrivateBridge.abiVerified
            ? String(localized: "ABI 已驗證")
            : String(localized: "ABI 未驗證；呈現停用")
        let presentationOK = probe.presentationAllowed && TouchBarPrivateBridge.abiVerified
        return [
            DoctorCheck(
                id: "touchbar.capability",
                status: .info,
                title: String(
                    localized: "Touch Bar 硬體 \(probe.hardware.rawValue)，服務 \(probe.service.rawValue)"
                ),
                detail: "\(abiNote)；reasons=\(probe.reasons.joined(separator: ","))"
            ),
            DoctorCheck(
                id: "touchbar.presentation",
                status: presentationOK ? .ok : .info,
                title: String(localized: "Touch Bar 呈現"),
                detail: presentationOK
                    ? String(localized: "允許")
                    : TouchBarPrivateBridge.presentationDisabledReason
            ),
        ]
    }

    // MARK: - Lid keep-awake（spec §8.4／V-C10-*）

    /// 純函式：由 controller 快照組出 doctor 輸入（可測、不碰 XPC）。
    static func lidKeepAwakeSnapshot(
        phase: LidSleepGuardPhase,
        helperAvailability: LidHelperAvailability,
        helperStatus: PowerHelperStatus?,
        leftover: LeftoverSleepDisabled?,
        reports: [KeepAwakeSourceReport]
    ) -> DoctorInputs.LidKeepAwake {
        // V1-8: policy phase stays separate; availability comes from the helper client.
        _ = phase
        return DoctorInputs.LidKeepAwake(
            helperAvailability: availabilityWire(helperAvailability),
            sleepDisabled: helperStatus?.sleepDisabled,
            setByHelper: helperStatus.map(\.setByHelper),
            leftover: leftover.map(leftoverWire),
            sources: reports.map { report in
                let (health, reason) = healthWire(report.health)
                return .init(id: report.id, health: health, reason: reason)
            }
        )
    }

    @MainActor
    static func lidKeepAwakeSnapshot(from keepAwake: KeepAwakeController) -> DoctorInputs.LidKeepAwake {
        let lid = keepAwake.lidGuard
        return lidKeepAwakeSnapshot(
            phase: lid.phase,
            helperAvailability: lid.helperAvailability,
            helperStatus: lid.helperStatus,
            leftover: lid.leftover,
            reports: keepAwake.sourceHub.reports
        )
    }

    static func leftoverWire(_ leftover: LeftoverSleepDisabled) -> String {
        switch leftover {
        case .ownResidual: "ownResidual"
        case .foreign: "foreign"
        case .otherUserHolding: "otherUserHolding"
        case .unknownOwner: "unknownOwner"
        case .recoveryBlocked: "recoveryBlocked"
        }
    }

    static func availabilityWire(_ availability: LidHelperAvailability) -> String {
        switch availability {
        case .notRegistered: "notRegistered"
        case .requiresApproval: "requiresApproval"
        case .notFound: "notFound"
        case .connecting: "connecting"
        case .ready: "ready"
        case let .versionMismatch(helper, app):
            "versionMismatch(helper=\(helper),app=\(app))"
        case let .error(message):
            "error(\(sanitizeDoctorText(message)))"
        }
    }

    static func healthWire(_ health: KeepAwakeSourceHealth) -> (String, String?) {
        switch health {
        case .ok:
            return ("ok", nil)
        case let .degraded(reason):
            return ("degraded", sanitizeDoctorText(reason))
        case let .unavailable(reason):
            return ("unavailable", sanitizeDoctorText(reason))
        }
    }

    /// 診斷／doctor 共用消毒：去掉 path、uid、pid、token 樣式（V-C10-2／§14.3）。
    static func sanitizeDoctorText(_ text: String) -> String {
        var result = text
        let patterns: [(String, String)] = [
            (#"(?i)\buid[=:\s]+\d+"#, "uid=<redacted>"),
            (#"(?i)\bpid[=:\s]+\d+"#, "pid=<redacted>"),
            (#"(?i)\btoken[=:\s]+\S+"#, "token=<redacted>"),
            (#"(?:~|/|\./|\.\./)[^\s,;）)]+"#, "<path>"),
        ]
        for (pattern, replacement) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: replacement)
        }
        return result
    }
}
