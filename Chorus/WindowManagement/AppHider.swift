import AppKit
import ChorusCore

/// 隱藏 App 的純決策與執行回報。永遠排除 Chorus 自己；`others` 只處理一般 App。
struct AppHider {
    struct App: Equatable {
        var pid: pid_t
        var bundleID: String?
        var name: String
        var isHidden: Bool
        var isRegular: Bool
    }

    struct Item: Equatable {
        var pid: pid_t
        var bundleID: String?
        var name: String
    }

    /// 四類結果：本次隱藏、原本就隱藏、失敗、未執行。
    struct Report: Equatable {
        var hidden: [Item] = []
        var alreadyHidden: [Item] = []
        var failed: [Item] = []
        var notAttempted: [Item] = []
        /// 明列但不在執行中的 bundle id。
        var missingBundleIDs: [String] = []
    }

    enum Decision: Equatable {
        case targets([App])
        case missingFrontmost
    }

    var ownPID: pid_t
    var ownBundleID: String?

    func isSelf(_ app: App) -> Bool {
        if app.pid == ownPID { return true }
        if let ownBundleID, app.bundleID == ownBundleID { return true }
        return false
    }

    func decide(
        apps: [App],
        request: WindowActionCoding.HideApps,
        frontmostBundleID: String?
    ) -> Decision {
        switch request {
        case .others(let keep):
            let keepIDs: Set<String>
            if keep.isEmpty {
                guard let frontmostBundleID, !frontmostBundleID.isEmpty else {
                    return .missingFrontmost
                }
                keepIDs = [frontmostBundleID]
            } else {
                keepIDs = Set(keep)
            }
            let targets = apps.filter { app in
                guard app.isRegular, !isSelf(app) else { return false }
                guard let bundleID = app.bundleID else { return true }
                return !keepIDs.contains(bundleID)
            }
            return .targets(targets)
        case .listed(let ids):
            var targets: [App] = []
            for id in ids {
                if let ownBundleID, id == ownBundleID { continue }
                let matches = apps.filter { $0.bundleID == id && !isSelf($0) }
                targets.append(contentsOf: matches)
            }
            return .targets(targets)
        }
    }

    func hide(
        apps: [App],
        request: WindowActionCoding.HideApps,
        frontmostBundleID: String?,
        hide: (pid_t) -> Bool
    ) -> Report {
        var report = Report()
        switch decide(apps: apps, request: request, frontmostBundleID: frontmostBundleID) {
        case .missingFrontmost:
            return report
        case .targets(let targets):
            if case .listed(let ids) = request {
                for id in ids {
                    if let ownBundleID, id == ownBundleID {
                        if let selfApp = apps.first(where: { $0.bundleID == id || $0.pid == ownPID }) {
                            report.notAttempted.append(item(selfApp))
                        } else {
                            report.notAttempted.append(Item(pid: ownPID, bundleID: ownBundleID, name: "Chorus"))
                        }
                        continue
                    }
                    if !apps.contains(where: { $0.bundleID == id && !isSelf($0) }) {
                        report.missingBundleIDs.append(id)
                    }
                }
            }
            if case .others = request {
                for app in apps where isSelf(app) {
                    report.notAttempted.append(item(app))
                }
            }
            var seen = Set<pid_t>()
            for app in targets where seen.insert(app.pid).inserted {
                if app.isHidden {
                    report.alreadyHidden.append(item(app))
                    continue
                }
                if hide(app.pid) {
                    report.hidden.append(item(app))
                } else {
                    report.failed.append(item(app))
                }
            }
            return report
        }
    }

    private func item(_ app: App) -> Item {
        Item(pid: app.pid, bundleID: app.bundleID, name: app.name)
    }

    static func systemApps() -> [App] {
        NSWorkspace.shared.runningApplications.map { app in
            App(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                name: app.localizedName ?? app.bundleIdentifier ?? "App",
                isHidden: app.isHidden,
                isRegular: app.activationPolicy == .regular
            )
        }
    }
}
