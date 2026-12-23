import Foundation
import Testing
@testable import Chorus

@Suite("AppHider")
struct AppHiderTests {
    private let hider = AppHider(ownPID: 1, ownBundleID: "com.hermes.Chorus")

    @Test("others 只隱藏一般 App，並保留前景")
    func othersKeepsFrontmostRegularAppsOnly() {
        var hiddenPIDs: [pid_t] = []
        let report = hider.hide(
            apps: Self.apps,
            request: .others(keep: []),
            frontmostBundleID: "com.example.front",
            hide: { pid in
                hiddenPIDs.append(pid)
                return true
            }
        )

        #expect(Set(report.hidden.map(\.bundleID)) == ["com.example.other"])
        #expect(hiddenPIDs == [30])
        #expect(report.alreadyHidden.map(\.bundleID) == ["com.example.hidden"])
        #expect(!report.hidden.contains { $0.bundleID == "com.hermes.Chorus" })
        #expect(report.notAttempted.contains { $0.bundleID == "com.hermes.Chorus" })
    }

    @Test("others 給了 keep 就只保留清單")
    func othersKeepList() {
        let report = hider.hide(
            apps: Self.apps,
            request: .others(keep: ["com.example.other"]),
            frontmostBundleID: "com.example.front",
            hide: { _ in true }
        )

        #expect(Set(report.hidden.map(\.bundleID)) == ["com.example.front"])
    }

    @Test("明列 Chorus 不會隱藏自己")
    func listedChorusExcluded() {
        var hiddenPIDs: [pid_t] = []
        let report = hider.hide(
            apps: Self.apps,
            request: .listed(["com.hermes.Chorus", "com.example.other"]),
            frontmostBundleID: nil,
            hide: { pid in
                hiddenPIDs.append(pid)
                return true
            }
        )

        #expect(hiddenPIDs == [30])
        #expect(report.hidden.map(\.bundleID) == ["com.example.other"])
        #expect(report.notAttempted.contains { $0.bundleID == "com.hermes.Chorus" })
    }

    @Test("原本就隱藏的 App 列入 alreadyHidden，不重送 hide")
    func alreadyHiddenRecognized() {
        var hiddenPIDs: [pid_t] = []
        let report = hider.hide(
            apps: Self.apps,
            request: .listed(["com.example.hidden"]),
            frontmostBundleID: nil,
            hide: { pid in
                hiddenPIDs.append(pid)
                return true
            }
        )

        #expect(hiddenPIDs.isEmpty)
        #expect(report.alreadyHidden.map(\.bundleID) == ["com.example.hidden"])
        #expect(report.hidden.isEmpty)
    }

    @Test("未啟用視窗排列時不隱藏")
    @MainActor
    func hideAppsRequiresArrangementEnabled() {
        let defaults = UserDefaults(suiteName: "hide-\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        settings.windowArrangementEnabled = false
        var hideCalls = 0
        let fake = FakeWindowBackend(windows: [:])
        let manager = WindowManager(
            settings: settings,
            worker: fake,
            captureTopology: { generation in
                ScreenTopology(generation: generation, screens: [], primaryHeight: 900)
            },
            listRunningApps: {
                [AppHider.App(pid: 30, bundleID: "com.example.other", name: "Other", isHidden: false, isRegular: true)]
            },
            hideRunningApp: { _ in
                hideCalls += 1
                return true
            },
            frontmostBundleID: { "com.example.front" }
        )

        let result = manager.hideApps(.others(keep: []))
        #expect(result.outcome == .disabled)
        #expect(result.report == nil)
        #expect(hideCalls == 0)
    }

    @Test("沒有 keep 又找不到前景時不隱藏")
    func othersWithoutFrontmostDoesNothing() {
        #expect(
            hider.decide(apps: Self.apps, request: .others(keep: []), frontmostBundleID: nil)
                == .missingFrontmost
        )
    }

    private static let apps: [AppHider.App] = [
        .init(pid: 1, bundleID: "com.hermes.Chorus", name: "Chorus", isHidden: false, isRegular: true),
        .init(pid: 10, bundleID: "com.example.front", name: "Front", isHidden: false, isRegular: true),
        .init(pid: 20, bundleID: "com.example.hidden", name: "Hidden", isHidden: true, isRegular: true),
        .init(pid: 30, bundleID: "com.example.other", name: "Other", isHidden: false, isRegular: true),
        .init(pid: 40, bundleID: "com.example.agent", name: "Agent", isHidden: false, isRegular: false),
    ]
}
