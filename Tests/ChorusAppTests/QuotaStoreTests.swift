import AppKit
import ChorusCore
import CommonCrypto
import CryptoKit
import Foundation
import Security
import SwiftUI
import Synchronization
import Testing
import Vision
@testable import Chorus

/// 合成帳號與暫存根目錄，不碰真的 iCloud Drive。
@MainActor
@Suite("AI 額度")
struct QuotaStoreTests {
    private static let accountID = "synthetic-account-0001"
    private static let workspaceID = "synthetic-workspace-0002"
    private static let workspaceName = "Synthetic Workspace"

    @MainActor
    private final class Source {
        var results: [QuotaService: Result<QuotaSample, QuotaFailure>]
        var calls = 0
        var gate: CheckedContinuation<Void, Never>?
        var hold = false
        init(_ results: [QuotaService: Result<QuotaSample, QuotaFailure>]) { self.results = results }
    }

    @MainActor
    private struct Device {
        let store: QuotaStore
        let settings: SettingsStore
        let defaults: UserDefaults
        let suite: String
        let keychain: KeychainStore
        let files: CloudBackupFiles
        let source: Source

        var file: URL { files.quotaDirectory!.appending(path: "\(files.deviceID).json") }
        func reading(_ service: QuotaService) -> QuotaReading? { store.readings[service]?.first }
        func enable() async {
            settings.quotaEnabled = true
            await store.updateActivation()?.value
        }
        func cleanUp() {
            keychain.delete(account: QuotaKeyStorage.account)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private static func sample(_ used: Double, _ account: QuotaAccount? = nil) -> Result<QuotaSample, QuotaFailure> {
        .success(QuotaSample(windows: [QuotaWindow(kind: .week, used: used)], account: account))
    }

    private static var full: [QuotaService: Result<QuotaSample, QuotaFailure>] {
        [.codex: sample(40, QuotaAccount(id: accountID)),
         .opencode: sample(20, QuotaAccount(id: workspaceID, name: workspaceName)),
         .claude: sample(10)]
    }

    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "chorus-quota-test-\(UUID().uuidString)")
    }

    private func device(
        _ root: URL?,
        results: [QuotaService: Result<QuotaSample, QuotaFailure>] = full,
        keys: QuotaKeyStorage? = nil,
        reusing previous: Device? = nil,
        offset: TimeInterval = 0
    ) -> Device {
        let suite = previous?.suite ?? "quota-test-\(UUID().uuidString)"
        let defaults = previous?.defaults ?? UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = previous?.keychain ?? KeychainStore(service: "QuotaStoreTests.\(UUID().uuidString)")
        let files = CloudBackupFiles(location: .fixed(root), deviceName: "Test Mac",
                                     deviceID: previous?.files.deviceID ?? UUID().uuidString)
        let source = Source(results)
        let store = QuotaStore(settings: settings, defaults: defaults, keys: keys ?? QuotaKeyStorage(keychain: keychain),
                               files: files, now: { Date().addingTimeInterval(offset) }) {
            source.calls += 1
            if source.hold { await withCheckedContinuation { source.gate = $0 } }
            return source.results
        }
        return Device(store: store, settings: settings, defaults: defaults, suite: suite,
                      keychain: keychain, files: files, source: source)
    }

    private func expectNoPlaintext(_ data: Data) {
        for secret in [Self.accountID, Self.workspaceID, Self.workspaceName] {
            #expect(data.range(of: Data(secret.utf8)) == nil)
            #expect(data.range(of: Data(Data(secret.utf8).base64EncodedString().utf8)) == nil)
        }
    }

    @Test("每個服務都有內建圖示")
    func everyServiceHasBundledIcon() throws {
        let bundle = Bundle(for: QuotaStatusItemController.self)
        var names = Set<String>()
        for service in QuotaService.allCases {
            let name = QuotaServiceIcon.assetName(service)
            names.insert(name)
            let image = try #require(bundle.image(forResource: name), "\(name)")
            #expect(image.size.width > 0 && image.size.height > 0)
            #expect(image.isTemplate == (service == .codex || service == .opencode))
        }
        #expect(names.count == QuotaService.allCases.count)
        #expect(try SourceText.load(repoRelative: "ThirdPartyNotices.md").contains("stablyai/orca"))
    }

    @Test("帳號數只算抓得到的不同帳號")
    func accountCountCountsKnownAccounts() {
        func reading(_ account: String?) -> QuotaReading {
            QuotaReading(service: .codex, capturedAt: 0, windows: [QuotaWindow(kind: .week, used: 40)],
                         account: account.map { QuotaAccount(id: $0) }, isLocal: true)
        }
        #expect(QuotaText.accountCount([]) == 0)
        #expect(QuotaText.accountCount([reading(nil)]) == 0)
        #expect(QuotaText.accountCount([reading("a"), reading("a"), reading("b"), reading(nil)]) == 2)
    }

    @Test("沒有帳號不顯示，有帳號顯示完整 id")
    func accountLineShowsFullIdOrNothing() {
        let missing = QuotaReading(
            service: .claude, capturedAt: 0, windows: [QuotaWindow(kind: .week, used: 1)], isLocal: true
        )
        #expect(QuotaText.account(missing) == nil)
        let id = "user-abc-f753"
        let known = QuotaReading(
            service: .codex, capturedAt: 0, windows: [QuotaWindow(kind: .week, used: 1)],
            account: QuotaAccount(id: id), isLocal: true
        )
        #expect(QuotaText.account(known) == id)
        let named = QuotaReading(
            service: .opencode, capturedAt: 0, windows: [QuotaWindow(kind: .week, used: 1)],
            account: QuotaAccount(id: id, name: "Default"), isLocal: true
        )
        #expect(QuotaText.account(named) == id)
        let missingOpenCode = QuotaReading(
            service: .opencode, capturedAt: 0, windows: [QuotaWindow(kind: .week, used: 1)], isLocal: true
        )
        #expect(QuotaText.account(missingOpenCode) == nil)
    }

    @Test("每一列標題都有用量頁")
    func everyServiceOpensUsagePage() {
        let generic = "https://opencode.ai/console/go"
        for service in QuotaService.allCases {
            #expect(QuotaText.usagePage(service, localID: nil) != nil)
        }
        #expect(QuotaText.usagePage(.heavy, localID: nil)?.absoluteString == "https://grok.com/?_s=usage")
        #expect(QuotaText.usagePage(.cursor, localID: "ignored")?.absoluteString == "https://cursor.com/dashboard/billing")
        #expect(QuotaText.usagePage(.claude, localID: "ignored")?.absoluteString == "https://claude.ai/settings/usage")
        #expect(QuotaText.usagePage(.codex, localID: "ignored")?.absoluteString == "https://chatgpt.com/settings/usage?tab=overview")
        #expect(QuotaText.usagePage(.antigravity, localID: "ignored")?.absoluteString == "https://antigravity.google.com/remote?settingsOpen=true&settingsScreen=Usage")
        #expect(QuotaText.usagePage(.opencode, localID: nil)?.absoluteString == generic)
        #expect(QuotaText.usagePage(.opencode, localID: "synthetic-ws-1")?.absoluteString == "https://opencode.ai/console/synthetic-ws-1/usage/me")
        #expect(QuotaText.usagePage(.opencode, localID: "bad/id")?.absoluteString == generic)
        #expect(QuotaText.usagePage(.opencode, localID: "")?.absoluteString == generic)
        #expect(QuotaText.usagePage(.opencode, localID: nil)?.absoluteString.contains("wrk_") == false)
    }

    @Test("詳情頁重置時間維持日期，選單列用天時分")
    func resetCountdownUsesOneUnit() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let at = Int64(now.timeIntervalSince1970)
        #expect(QuotaText.reset(nil) == String(localized: "重置時間未知"))
        #expect(QuotaText.reset(at + 3_600).contains("重置"))
        #expect(!QuotaText.reset(at + 3_600).contains("時"))
        let expires = { (offset: TimeInterval) in now.addingTimeInterval(offset) }
        #expect(QuotaText.remaining(expires(86_400), now: now) == "1天")
        #expect(QuotaText.remaining(expires(90_000), now: now) == "1天")
        #expect(QuotaText.remaining(expires(86_399), now: now) == "23時")
        #expect(QuotaText.remaining(expires(3_600), now: now) == "1時")
        #expect(QuotaText.remaining(expires(3_599), now: now) == "59分")
        #expect(QuotaText.remaining(expires(30), now: now) == "1分")
        #expect(QuotaText.remaining(expires(-1), now: now) == nil)
        #expect(QuotaText.remainingSpan(expires(90_000), now: now) == "1天1時")
        #expect(QuotaText.remainingSpan(expires(86_400), now: now) == "1天")
        #expect(QuotaText.remainingSpan(expires(1_209_600), now: now) == "14天")
        #expect(QuotaText.remainingSpan(expires(9_000), now: now) == "2時30分")
        #expect(QuotaText.remainingSpan(expires(3_600), now: now) == "1時")
        #expect(QuotaText.remainingSpan(expires(30), now: now) == "1分")
    }

    @Test("用量頁只看本機 OpenCode id")
    func usagePageUsesLocalOpenCodeId() async throws {
        let generic = "https://opencode.ai/console/go"
        func page(_ store: QuotaStore) -> String? {
            QuotaText.usagePage(.opencode, localID: store.localAccounts[.opencode])?.absoluteString
        }

        do {
            let root = makeRoot()
            let local = device(root, results: [.opencode: Self.sample(10)])
            let remote = device(root, results: [.opencode: Self.sample(20, QuotaAccount(id: "synthetic-ws-remote"))], offset: 60)
            defer { local.cleanUp(); remote.cleanUp(); try? FileManager.default.removeItem(at: root) }
            await local.enable()
            await remote.enable()
            await local.store.refresh()
            await remote.store.refresh()
            await local.store.reload()
            #expect(local.store.localAccounts[.opencode] == nil)
            #expect(page(local.store) == generic)
        }

        do {
            let root = makeRoot()
            let local = device(root, results: [.opencode: Self.sample(10, QuotaAccount(id: "synthetic-ws-a"))])
            let remote = device(root, results: [.opencode: Self.sample(20, QuotaAccount(id: "synthetic-ws-b"))], offset: 60)
            defer { local.cleanUp(); remote.cleanUp(); try? FileManager.default.removeItem(at: root) }
            await local.enable()
            await remote.enable()
            await local.store.refresh()
            await remote.store.refresh()
            await local.store.reload()
            #expect(local.store.localAccounts[.opencode] == "synthetic-ws-a")
            #expect(page(local.store) == "https://opencode.ai/console/synthetic-ws-a/usage/me")
        }

        do {
            let root = makeRoot()
            let local = device(root, results: [.opencode: Self.sample(10, QuotaAccount(id: "synthetic-ws-same"))])
            let remote = device(root, results: [.opencode: Self.sample(30, QuotaAccount(id: "synthetic-ws-same"))], offset: 60)
            defer { local.cleanUp(); remote.cleanUp(); try? FileManager.default.removeItem(at: root) }
            await local.enable()
            await remote.enable()
            await local.store.refresh()
            await remote.store.refresh()
            await local.store.reload()
            #expect(local.reading(.opencode)?.isLocal == false)
            #expect(local.store.localAccounts[.opencode] == "synthetic-ws-same")
            #expect(page(local.store) == "https://opencode.ai/console/synthetic-ws-same/usage/me")
        }

        do {
            let root = makeRoot()
            let local = device(root, results: [:])
            let remote = device(root, results: [.opencode: Self.sample(20, QuotaAccount(id: "synthetic-ws-only-remote"))])
            defer { local.cleanUp(); remote.cleanUp(); try? FileManager.default.removeItem(at: root) }
            await local.enable()
            await remote.enable()
            await remote.store.refresh()
            await local.store.reload()
            #expect(local.store.localAccounts[.opencode] == nil)
            #expect(page(local.store) == generic)
        }

        do {
            let root = makeRoot()
            let local = device(root, results: [.opencode: Self.sample(10, QuotaAccount(id: "synthetic-ws-clear"))])
            defer { local.cleanUp(); try? FileManager.default.removeItem(at: root) }
            await local.enable()
            await local.store.refresh()
            #expect(local.store.localAccounts[.opencode] == "synthetic-ws-clear")
            local.settings.quotaEnabled = false
            local.store.updateActivation()
            #expect(local.store.localAccounts.isEmpty)
            #expect(page(local.store) == generic)
        }
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<20 {
            view.layoutSubtreeIfNeeded()
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("額度有自己的選單列圖示，關閉時不留圖示")
    func statusItemFollowsSetting() async throws {
        let installer = MenuBarExtrasInstaller()
        let hosting = try #require(installer.recordingQuotaHosting)
        #expect(MenuBarExtrasInstaller(sharedSystemBar: true).recordingQuotaHosting == nil)
        let a = device(makeRoot())
        defer { a.cleanUp() }
        let controller = installer.quotaController
        controller.attach(store: a.store, settings: a.settings)
        #expect(hosting.created == 0)

        // Observation alone, without an explicit preferencesChanged call.
        a.settings.quotaEnabled = true
        for _ in 0..<50 where hosting.created == 0 { await Task.yield() }
        #expect(hosting.handles.count == 1)
        #expect(hosting.handles.first?.autosaveName == QuotaStatusItemController.autosaveName)
        #expect(installer.makeOrder == ["quota"])

        hosting.handles.first?.performClick()
        #expect(controller.popoverForTesting != nil)
        a.settings.quotaEnabled = false
        installer.reevaluateAll()
        #expect(hosting.handles.isEmpty)
        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.popoverForTesting == nil)
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    @Test("點圖示開詳情頁，高度跟著額度內容")
    func statusItemOpensDetail() async throws {
        let a = device(makeRoot())
        defer { a.cleanUp() }
        await a.enable()
        let controller = QuotaStatusItemController(hosting: RecordingStatusHosting(label: "quota") { _ in })
        controller.attach(store: a.store, settings: a.settings)
        defer {
            a.settings.quotaEnabled = false
            controller.preferencesChanged()
        }
        let handle = try #require(controller.statusHandleForTesting)
        handle.performClick()
        let popover = try #require(controller.popoverForTesting)
        let content = try #require(popover.contentViewController as? NSHostingController<QuotaDetailView>)
        #expect(content.rootView.store === a.store)
        let before = popover.contentSize.height
        #expect(popover.contentSize.width == QuotaDetailView.panelWidth)
        #expect(before > 200)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: popover.contentSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = content.view
        window.orderFrontRegardless()
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(content.view)
        #expect(a.source.calls == 0)
        let scroll = try #require(scrollView(in: content.view))
        let document = try #require(scroll.documentView)
        #expect(abs(document.frame.height - before) <= 2)

        await a.store.refresh()
        #expect(a.reading(.codex) != nil)
        await settle(content.view)
        #expect(popover.contentSize.height > before)
        #expect(abs(document.frame.height - popover.contentSize.height) <= 2)

        window.contentView = nil
        handle.performClick()
        #expect(controller.popoverForTesting == nil)
    }

    @Test("詳情頁超過可用高度時改為捲動")
    func detailCapsHeight() async {
        let a = device(makeRoot())
        defer { a.cleanUp() }
        let host = NSHostingController(rootView: QuotaDetailView(store: a.store, maxHeight: 150))
        #expect(host.sizeThatFits(in: NSSize(width: QuotaDetailView.panelWidth, height: 1000)).height == 150)
    }

    @Test("真正的選單列圖示會打開詳情頁")
    func realStatusItemOpensDetail() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let a = device(makeRoot())
        defer { a.cleanUp() }
        a.settings.quotaEnabled = true
        let controller = MenuBarExtrasInstaller(sharedSystemBar: true).quotaController
        controller.attach(store: a.store, settings: a.settings)
        defer {
            a.settings.quotaEnabled = false
            controller.preferencesChanged()
        }
        let handle = try #require(controller.statusHandleForTesting as? NSStatusItemHandle)
        let button = try #require(handle.item.button)
        for _ in 0..<80 where button.window == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(button.image != nil)
        #expect(button.accessibilityIdentifier() == "status-item-quota")
        for _ in 0..<4 where controller.popoverForTesting?.isShown != true {
            button.window?.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            button.performClick(nil)
            try await Task.sleep(for: .milliseconds(100))
        }
        let popover = try #require(controller.popoverForTesting)
        #expect(popover.isShown)
        let content = try #require(popover.contentViewController as? NSHostingController<QuotaDetailView>)
        await settle(content.view)
        #expect(content.view.bounds.height > 200)
        a.settings.quotaEnabled = false
        controller.preferencesChanged()
        #expect(!popover.isShown)
        #expect(controller.statusHandleForTesting == nil)
    }

    @Test("開關在 AI 引擎頁，主選單沒有額度區")
    func toggleLivesOnAdvisorTab() async throws {
        let settingsSource = SourceText.withoutComments(try SourceText.load(repoRelative: "Chorus/UI/SettingsView.swift"))
        #expect(settingsSource.components(separatedBy: "QuotaSettingsSection(").count == 2)
        let advisorTab = try #require(settingsSource.components(separatedBy: "struct AdvisorSettingsTab").dropFirst().first?
            .components(separatedBy: "struct AudioSettingsTab").first)
        #expect(advisorTab.contains("QuotaSettingsSection("))
        let menuSource = SourceText.withoutComments(try SourceText.load(repoRelative: "Chorus/UI/MenuBarView.swift"))
        #expect(!menuSource.localizedCaseInsensitiveContains("quota"))

        let name = "quota-ui-\(UUID().uuidString)"
        let instance = InstanceConfig(arguments: ["/Chorus", "--instance", name, "--fake-taps"])
        let state = AppState(instance: instance)
        defer {
            state.settings.quotaEnabled = false
            state.menuBarExtrasInstaller.reevaluateAll()
            instance.defaults.removePersistentDomain(
                forName: "\(Bundle.main.bundleIdentifier ?? "com.hermes.Chorus").instance-\(name)")
        }
        let hosting = try #require(state.menuBarExtrasInstaller.recordingQuotaHosting)
        #expect(!state.settings.quotaEnabled)
        #expect(hosting.handles.isEmpty)

        let host = NSHostingView(rootView: SettingsTab.advisor.rootView.environment(state))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: CGSize(width: 760, height: 560))
        defer { window.close() }
        await settle(host)
        func switches(in view: NSView) -> [NSSwitch] {
            (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap { switches(in: $0) }
        }
        // The quota section is the first one on the page.
        let toggle = try #require(switches(in: host).min {
            $0.convert($0.bounds, to: host).minY < $1.convert($1.bounds, to: host).minY
        })
        #expect(toggle.state == .off)
        toggle.performClick(nil)
        await settle(host)
        #expect(state.settings.quotaEnabled)
        #expect(hosting.handles.count == 1)
        toggle.performClick(nil)
        await settle(host)
        #expect(!state.settings.quotaEnabled)
        #expect(hosting.handles.isEmpty)
    }

    // MARK: 雙圈圖示

    private static let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    private static func reading(
        _ service: QuotaService = .claude,
        _ windows: [QuotaWindow],
        account: String? = nil
    ) -> QuotaReading {
        QuotaReading(service: service, capturedAt: Int64(fixedNow.timeIntervalSince1970), windows: windows,
                     account: account.map { QuotaAccount(id: $0) }, isLocal: true)
    }

    @MainActor
    private final class Clock {
        var now = Date()
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    private func ringController(_ device: Device, _ clock: Clock) -> QuotaStatusItemController {
        let controller = QuotaStatusItemController(hosting: RecordingStatusHosting(label: "quota") { _ in }) { clock.now }
        controller.attach(store: device.store, settings: device.settings)
        return controller
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("外圈取同一列已用最高的視窗")
    func ringPicksHighestWindowInRow() throws {
        let now = Self.fixedNow
        let claude = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 3), QuotaWindow(kind: .week, used: 100)])
        let value = try #require(QuotaRingSelection.value(for: .claude, readings: [claude], now: now))
        #expect(value.kind == .week)
        #expect(value.used == 100)
        #expect(value.rowIndex == 0)

        let tie = Self.reading(.codex, [QuotaWindow(kind: .month, used: 50), QuotaWindow(kind: .day, used: 50),
                                        QuotaWindow(kind: .week, used: 50)])
        #expect(QuotaRingSelection.value(for: .codex, readings: [tie], now: now)?.kind == .day)

        for used in [0.0, 25, 100] {
            let row = Self.reading(.cursor, [QuotaWindow(kind: .month, used: used)])
            #expect(QuotaRingSelection.value(for: .cursor, readings: [row], now: now)?.used == used)
        }

        let invalid = Self.reading(.codex, [QuotaWindow(kind: .fiveHours, used: .nan), QuotaWindow(kind: .day, used: 101),
                                            QuotaWindow(kind: .week, used: -1), QuotaWindow(kind: .month, used: 12)])
        #expect(QuotaRingSelection.value(for: .codex, readings: [invalid], now: now)?.kind == .month)
        #expect(QuotaRingSelection.value(for: .codex, readings: [], now: now) == nil)

        let first = Self.reading(.codex, [QuotaWindow(kind: .fiveHours, used: 10)], account: "a")
        let second = Self.reading(.codex, [QuotaWindow(kind: .week, used: 90)], account: "b")
        let picked = try #require(QuotaRingSelection.value(for: .codex, readings: [first, second], now: now))
        #expect(picked.rowIndex == 0 && picked.used == 10)

        let label = QuotaText.ringLabel([QuotaRing(service: .claude, value: value)])
        #expect(label.hasPrefix(String(localized: "AI 額度")))
        #expect(label.contains("Claude"))
        #expect(label.contains(QuotaText.window(.week)))
        #expect(label.contains(String(localized: "已用 \(QuotaText.percent(100))")))
    }

    @Test("過期視窗不參與外圈選值")
    func ringSkipsExpiredWindows() throws {
        let now = Self.fixedNow
        let at = Int64(now.timeIntervalSince1970)
        let row = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 90, resets: at + 60),
                                         QuotaWindow(kind: .week, used: 40, resets: at + 600)])
        let before = try #require(QuotaRingSelection.value(for: .claude, readings: [row], now: now))
        #expect(before.kind == .fiveHours)
        #expect(before.expiresAt == Date(timeIntervalSince1970: Double(at + 60)))
        #expect(QuotaRingSelection.value(for: .claude, readings: [row], now: before.expiresAt)?.kind == .week)
        #expect(QuotaRingSelection.value(for: .claude, readings: [row], now: now.addingTimeInterval(600)) == nil)

        let next = Self.reading(.claude, [QuotaWindow(kind: .month, used: 5)], account: "b")
        let fallback = try #require(QuotaRingSelection.value(for: .claude, readings: [row, next], now: now.addingTimeInterval(600)))
        #expect(fallback.rowIndex == 1 && fallback.kind == .month)

        let undated = Self.reading(.codex, [QuotaWindow(kind: .day, used: 20)])
        #expect(QuotaRingSelection.value(for: .codex, readings: [undated], now: now)?.expiresAt
            == Date(timeIntervalSince1970: Double(at + QuotaWindowKind.day.duration)))
    }

    @Test("Heavy 不拿 Cursor Ultra 的數字")
    func heavyNeverBorrowsCursor() throws {
        let cursor = Self.reading(.cursor, [QuotaWindow(kind: .month, used: 70)])
        let readings: [QuotaService: [QuotaReading]] = [.cursor: [cursor]]
        let available = QuotaRingSelection.available(readings: readings, failures: [:], now: Self.fixedNow)
        #expect(available.map(\.service) == [.cursor])
        #expect(QuotaRingSelection.value(for: .heavy, readings: [cursor], now: Self.fixedNow) == nil)
        let own = try #require(QuotaRingSelection.value(
            for: .heavy, readings: [Self.reading(.heavy, cursor.windows)], now: Self.fixedNow
        ))
        #expect(own.service == .heavy && own.used == 70)
        #expect(QuotaRingSelection.value(for: .claude, readings: [cursor], now: Self.fixedNow) == nil)
    }

    @Test("輪顯每 5 秒換一個服務")
    func rotationAdvancesEveryFiveSeconds() {
        var rotation = QuotaRotation()
        let services: [QuotaService] = [.cursor, .claude, .codex]
        var now = Self.fixedNow
        #expect(rotation.update(services: services, now: now, paused: false) == .cursor)
        #expect(rotation.nextChange == now.addingTimeInterval(5))
        #expect(rotation.update(services: services, now: now.addingTimeInterval(4.9), paused: false) == .cursor)
        now = now.addingTimeInterval(5)
        #expect(rotation.update(services: services, now: now, paused: false) == .claude)
        now = now.addingTimeInterval(5)
        #expect(rotation.update(services: services, now: now, paused: false) == .codex)
        now = now.addingTimeInterval(5)
        #expect(rotation.update(services: services, now: now, paused: false) == .cursor)

        now = now.addingTimeInterval(2)
        #expect(rotation.update(services: [.claude, .codex], now: now, paused: false) == .claude)
        #expect(rotation.nextChange == now.addingTimeInterval(5))
        #expect(rotation.update(services: [.cursor, .claude], now: now, paused: true) == .claude)
        #expect(rotation.nextChange == nil)
        #expect(rotation.update(services: [.cursor, .codex], now: now, paused: false) == .codex)
        #expect(rotation.update(services: [.cursor, .claude], now: now, paused: false) == .cursor)
        #expect(rotation.update(services: [.claude], now: now, paused: false) == .claude)
        #expect(rotation.nextChange == nil)
        #expect(rotation.update(services: [], now: now, paused: false) == nil)
    }

    @Test("選單列依顯示方式輪顯、並列或固定")
    func controllerFollowsDisplayMode() async throws {
        let a = device(nil)
        defer { a.cleanUp() }
        await a.enable()
        let clock = Clock()
        let controller = ringController(a, clock)
        defer {
            a.settings.quotaEnabled = false
            controller.preferencesChanged()
        }
        let handle = try #require(controller.statusHandleForTesting)
        #expect(controller.ringsForTesting == [.placeholder])
        #expect(!handle.title.contains("%"))
        #expect(controller.nextUpdateForTesting == nil)

        await a.store.refresh()
        await waitUntil { controller.ringsForTesting.first?.service == .claude }
        #expect(controller.ringsForTesting.map(\.service) == [.claude])
        let next = try #require(controller.nextUpdateForTesting)
        #expect(next == clock.now.addingTimeInterval(5))

        clock.advance(3)
        a.source.results[.claude] = Self.sample(11)
        await a.store.refresh()
        await waitUntil { controller.ringsForTesting.first?.value?.used == 11 }
        #expect(controller.ringsForTesting.first?.value?.used == 11)
        #expect(controller.nextUpdateForTesting == next)
        let calls = a.source.calls

        clock.advance(2)
        controller.tickForTesting()
        #expect(controller.ringsForTesting.map(\.service) == [.codex])

        handle.performClick()
        let paused = try #require(controller.nextUpdateForTesting)
        #expect(paused > clock.now.addingTimeInterval(5))
        clock.advance(10)
        controller.tickForTesting()
        #expect(controller.ringsForTesting.map(\.service) == [.codex])
        handle.performClick()
        #expect(controller.nextUpdateForTesting == clock.now.addingTimeInterval(5))

        controller.setScreensAsleepForTesting(true)
        #expect(controller.nextUpdateForTesting == nil)
        controller.setScreensAsleepForTesting(false)
        #expect(controller.nextUpdateForTesting == clock.now.addingTimeInterval(5))

        a.settings.quotaDisplayMode = .sideBySide
        await waitUntil { controller.ringsForTesting.count == 3 }
        #expect(controller.ringsForTesting.map(\.service) == [.claude, .codex, .opencode])
        #expect(controller.statusHandleForTesting === handle)
        let lines = handle.title.split(separator: "\n")
        #expect(lines.count == 4)
        #expect(lines.dropFirst().map { $0.split(separator: " ").first.map(String.init) } == ["Claude", "Codex", "OpenCode"])
        for secret in [Self.accountID, Self.workspaceID, Self.workspaceName] {
            #expect(!handle.title.contains(secret))
        }
        #expect(try #require(controller.nextUpdateForTesting) > clock.now.addingTimeInterval(5))

        a.settings.quotaDisplayMode = .service(.heavy)
        controller.preferencesChanged()
        #expect(controller.ringsForTesting == [QuotaRing(service: .heavy, value: nil)])
        #expect(handle.title.contains("SuperGrok Heavy"))
        #expect(handle.title.contains(String(localized: "沒有可用讀數")))
        #expect(!handle.title.contains("%"))
        #expect(controller.nextUpdateForTesting == nil)
        #expect(a.source.calls == calls)

        a.settings.quotaDisplayMode = .rotate
        controller.preferencesChanged()
        #expect(controller.nextUpdateForTesting != nil)
        a.settings.quotaEnabled = false
        controller.preferencesChanged()
        #expect(controller.statusHandleForTesting == nil)
        #expect(controller.nextUpdateForTesting == nil)
        #expect(controller.ringsForTesting.isEmpty)
        #expect(a.settings.quotaDisplayMode == .rotate)
    }

    @Test("到期後改用剩下的視窗，更新失敗時保留讀數")
    func controllerHandlesExpiryAndFailure() async throws {
        let clock = Clock()
        let at = Int64(clock.now.timeIntervalSince1970)
        let a = device(nil, results: [.claude: .success(QuotaSample(windows: [
            QuotaWindow(kind: .fiveHours, used: 80, resets: at + 100),
            QuotaWindow(kind: .week, used: 30, resets: at + 200),
        ]))])
        defer { a.cleanUp() }
        await a.enable()
        await a.store.refresh()
        a.source.results[.claude] = .failure(.timedOut)
        await a.store.refresh()
        let controller = ringController(a, clock)
        defer {
            a.settings.quotaEnabled = false
            controller.preferencesChanged()
        }
        let handle = try #require(controller.statusHandleForTesting)
        #expect(controller.ringsForTesting.first?.value?.kind == .fiveHours)
        #expect(handle.title.contains(String(localized: "這次更新失敗：\(QuotaText.reason(.timedOut))")))
        let deadline = Date(timeIntervalSince1970: Double(at + 100))
        let scheduled = try #require(controller.nextUpdateForTesting)
        #expect(scheduled <= deadline)
        #expect(scheduled == controller.ringsForTesting.first?.value?.nextElapsedChange)

        clock.now = deadline
        controller.tickForTesting()
        #expect(controller.ringsForTesting.first?.value?.kind == .week)
        #expect(try #require(controller.nextUpdateForTesting) <= Date(timeIntervalSince1970: Double(at + 200)))
        clock.now = Date(timeIntervalSince1970: Double(at + 200))
        controller.tickForTesting()
        #expect(controller.ringsForTesting == [.placeholder])
        #expect(controller.nextUpdateForTesting == nil)
        #expect(a.source.calls == 2)
    }

    @Test("顯示方式預設輪顯，只存在本機")
    func displayModePreferencePersists() throws {
        let a = device(nil), b = device(nil)
        defer { a.cleanUp(); b.cleanUp() }
        #expect(a.settings.quotaDisplayMode == .rotate)
        #expect(a.defaults.object(forKey: "chorus.quota.displayMode") == nil)
        for mode in [QuotaDisplayMode.sideBySide, .service(.codex), .rotate] {
            a.settings.quotaDisplayMode = mode
            #expect(SettingsStore(defaults: a.defaults).quotaDisplayMode == mode)
        }
        a.settings.quotaDisplayMode = .service(.opencode)
        #expect(SettingsStore(defaults: b.defaults).quotaDisplayMode == .rotate)
        for raw in ["", "unknown", "service:", "service:nope"] {
            a.defaults.set(raw, forKey: "chorus.quota.displayMode")
            #expect(SettingsStore(defaults: a.defaults).quotaDisplayMode == .rotate)
        }
        let backup = SourceText.withoutComments(try SourceText.load(repoRelative: "Chorus/Persistence/CloudBackup.swift"))
        #expect(!backup.contains("quotaDisplayMode"))
    }

    private func snapshot(_ view: some View, size: CGSize) async throws -> Data {
        let host = NSHostingView(rootView: AnyView(view))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: size)
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        await settle(host)
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test("設定區的顯示方式選單跟著偏好")
    func displayModePickerShowsPreference() async throws {
        let source = SourceText.withoutComments(try SourceText.load(repoRelative: "Chorus/UI/QuotaSection.swift"))
        let section = try #require(source.components(separatedBy: "struct QuotaSettingsSection").last)
        let picker = try #require(section.components(separatedBy: "Picker(\"圖示顯示方式\"").dropFirst().first?
            .components(separatedBy: "quota-display-mode-picker").first)
        #expect(picker.contains("settings.quotaDisplayMode = mode"))
        #expect(picker.contains("onChange()"))
        #expect(!picker.contains("updateActivation"))
        #expect(picker.contains("QuotaDisplayMode.rotate"))
        #expect(picker.contains("QuotaDisplayMode.sideBySide"))
        #expect(picker.contains("QuotaDisplayMode.service(service)"))
        #expect(picker.contains(".disabled(!settings.quotaEnabled)"))

        let a = device(nil)
        defer { a.cleanUp() }
        a.settings.quotaEnabled = true
        let form = Form { QuotaSettingsSection(store: a.store, settings: a.settings) {} }.formStyle(.grouped)
        let size = CGSize(width: 640, height: 360)
        let rotate = try await snapshot(form, size: size)
        a.settings.quotaDisplayMode = .service(.opencode)
        let fixed = try await snapshot(form, size: size)
        #expect(rotate != fixed)
        a.settings.quotaEnabled = false
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let data: [UInt8]
        let scale: CGFloat

        init(_ image: NSImage, scale: CGFloat) throws {
            let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            width = cg.width
            height = cg.height
            self.scale = scale
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            let base = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            data = Array(UnsafeBufferPointer(start: base, count: width * height * 4))
        }

        /// 以左上為原點的點座標。
        func at(_ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int, a: Int) {
            let px = min(width - 1, Int(x * scale)), py = min(height - 1, Int(y * scale))
            let i = (py * width + px) * 4
            return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        }

        func main(_ progress: Double) -> (r: Int, g: Int, b: Int, a: Int) {
            let point = QuotaRingGlyph.mainPoint(progress)
            return at(point.x, point.y)
        }

        func bottom(_ progress: Double) -> Int {
            let point = QuotaRingGlyph.bottomPoint(progress)
            return at(point.x, point.y).a
        }
    }

    private func render(_ view: some View, dark: Bool = false, scale: CGFloat = 2) throws -> NSImage {
        let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
        return try #require(StatusItemRasterizer.image(of: view, scale: scale, appearance: appearance))
    }

    private func glyph(_ content: QuotaRingGlyph.Content, dark: Bool = false, scale: CGFloat = 2) throws -> Pixels {
        let image = try render(QuotaRingGlyph(content: content), dark: dark, scale: scale)
        #expect(image.size == NSSize(width: 22, height: 22))
        return try Pixels(image, scale: scale)
    }

    @Test("雙圈在淺色、深色與兩種縮放下都能畫出")
    func ringRendersInBothAppearances() throws {
        for dark in [false, true] {
            for scale: CGFloat in [1, 2] {
                for service in QuotaService.allCases {
                    let pixels = try glyph(.init(service: service, used: 50, elapsed: 50), dark: dark, scale: scale)
                    #expect(pixels.width == Int(22 * scale))
                    #expect(pixels.main(0.25).a > pixels.main(0.75).a)
                }
            }
        }
        for service in [QuotaService.codex, .opencode] {
            for dark in [false, true] {
                let pixels = try glyph(.init(service: service, used: 50), dark: dark)
                var strongest = (r: 0, g: 0, b: 0, a: 0)
                for x in stride(from: 6.5, to: 15.5, by: 0.5) {
                    for y in stride(from: 7.0, to: 15.5, by: 0.5) {
                        let pixel = pixels.at(x, y)
                        if pixel.a > strongest.a { strongest = pixel }
                    }
                }
                #expect(strongest.a > 128)
                #expect(dark ? strongest.r > 128 : strongest.r < 64)
            }
        }
    }

    @Test("主弧跟著用量，底弧跟著已過時間，無讀數畫虛線")
    func ringProgressMatchesUsage() throws {
        func pixels(_ used: Double?, _ elapsed: Int? = nil) throws -> Pixels {
            try glyph(.init(service: .claude, used: used, elapsed: elapsed))
        }
        let zero = try pixels(0), quarter = try pixels(25, 50), full = try pixels(100, 100), missing = try pixels(nil)
        #expect(zero.main(0.1).a > 0 && zero.main(0.1).a < 128)
        #expect(zero.bottom(0.5) > 0 && zero.bottom(0.5) < 128)
        #expect(quarter.main(0.1).a > 200 && quarter.main(0.5).a < 128)
        #expect(quarter.bottom(0.2) > 180 && quarter.bottom(0.85) < 128)
        #expect(full.main(0.1).a > 200 && full.main(0.9).a > 200)
        #expect(full.bottom(0.85) > 180)
        let dashes = stride(from: 0.05, to: 0.95, by: 0.01).map { missing.main($0).a }
        #expect(dashes.max()! > 80)
        #expect(dashes.max()! < 160)
        #expect(dashes.min()! < 20)
    }

    @Test("主弧依用量變色")
    func ringColorFollowsUsage() throws {
        #expect(QuotaRingGlyph.tint(for: 0) == .normal)
        #expect(QuotaRingGlyph.tint(for: 79) == .normal)
        #expect(QuotaRingGlyph.tint(for: 80) == .caution)
        #expect(QuotaRingGlyph.tint(for: 90) == .caution)
        #expect(QuotaRingGlyph.tint(for: 91) == .critical)
        for dark in [false, true] {
            let low = try glyph(.init(service: .claude, used: 40), dark: dark).main(0.2)
            let high = try glyph(.init(service: .claude, used: 95), dark: dark).main(0.2)
            #expect(low.g > low.r + 40)
            #expect(high.r > high.g + 80)
        }
    }

    @Test("底弧是同一視窗已過的時間比例")
    func elapsedTimeFollowsWindow() throws {
        let now = Self.fixedNow
        let at = Int64(now.timeIntervalSince1970)
        let half = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 30, resets: at + 9_000)])
        let value = try #require(QuotaRingSelection.value(for: .claude, readings: [half], now: now))
        #expect(value.elapsed == 50)
        let next = try #require(value.nextElapsedChange)
        let later = try #require(QuotaRingSelection.value(for: .claude, readings: [half], now: next))
        #expect(QuotaRingGlyph.Content(QuotaRing(service: .claude, value: later)).elapsed == 51)
        #expect(QuotaText.ringLabel([QuotaRing(service: .claude, value: value)], now: now)
            .contains(String(localized: "還有 2時30分")))

        let far = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 30, resets: at + 90_000)])
        #expect(QuotaRingSelection.value(for: .claude, readings: [far], now: now)?.elapsed == 0)
        let unknown = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 30)])
        let undated = try #require(QuotaRingSelection.value(for: .claude, readings: [unknown], now: now))
        #expect(undated.elapsed == nil && undated.nextElapsedChange == nil)
    }

    @Test("版面尺寸沿用系統監控，並列寬度隨服務數增加")
    func sideBySideWidth() throws {
        let rings = QuotaService.fetchable.map { QuotaRingGlyph.Content(service: $0, used: 40, elapsed: 20) }
        let item = QuotaRingStrip.itemWidth
        #expect(try render(QuotaRingStrip(rings: Array(rings.prefix(2)))).size == NSSize(width: item * 2 + 14, height: 22))
        #expect(try render(QuotaRingStrip(rings: rings)).size == NSSize(width: QuotaRingStrip.width(count: rings.count), height: 22))
        let single = NSSize(width: item + 8, height: 22)
        #expect(try render(QuotaRingStrip(rings: [.init(.placeholder)])).size == single)
        #expect(try render(QuotaRingStrip(rings: [.init(service: .codex, used: 100, elapsed: 100)])).size == single)
    }

    @Test("真正的選單列按鈕換上雙圈影像")
    func realStatusItemShowsRings() async throws {
        await StatusBarTestGate.acquire()
        defer { StatusBarTestGate.release() }
        let a = device(nil)
        defer { a.cleanUp() }
        await a.enable()
        await a.store.refresh()
        let controller = MenuBarExtrasInstaller(sharedSystemBar: true).quotaController
        controller.attach(store: a.store, settings: a.settings)
        defer {
            a.settings.quotaEnabled = false
            controller.preferencesChanged()
        }
        let item = try #require((controller.statusHandleForTesting as? NSStatusItemHandle)?.item)
        let button = try #require(item.button)
        let single = QuotaRingStrip.width(count: 1)
        #expect(button.image?.size == NSSize(width: single, height: 22))
        #expect(item.length == single + 8)
        #expect(button.toolTip?.contains("Claude") == true)
        #expect(button.accessibilityLabel() == button.toolTip)

        button.appearance = NSAppearance(named: .aqua)
        await waitUntil { button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }
        try await Task.sleep(for: .milliseconds(50))
        let light = button.image
        button.appearance = NSAppearance(named: .darkAqua)
        await waitUntil { button.image !== light }
        #expect(button.image !== light)
        button.appearance = nil

        a.settings.quotaDisplayMode = .sideBySide
        controller.preferencesChanged()
        #expect(button.image?.size.width == QuotaRingStrip.width(count: 3))
        #expect(item.length == QuotaRingStrip.width(count: 3) + 8)
        a.settings.quotaDisplayMode = .rotate
        controller.preferencesChanged()
        #expect(item.length == single + 8)
    }

    @Test("詳情頁標出外圈採用的視窗")
    func detailMarksRingWindow() async throws {
        let now = Self.fixedNow
        let row = Self.reading(.claude, [QuotaWindow(kind: .fiveHours, used: 3), QuotaWindow(kind: .week, used: 100)])
        let marked = try #require(QuotaPanel.markedRing(service: .claude, readings: [row], mode: .rotate, now: now))
        #expect(marked == QuotaRingSelection.available(readings: [.claude: [row]], failures: [:], now: now).first)
        #expect(marked.kind == .week)
        #expect(QuotaPanel.markedRing(service: .claude, readings: [row], mode: .service(.codex), now: now) == nil)
        func panel(_ mode: QuotaDisplayMode) -> some View {
            QuotaPanel(readings: [.claude: [row]], localAccounts: [:], failures: [:], isRefreshing: false, isSynced: true,
                       now: now, displayMode: mode, refresh: {})
                .background(Color.white)
        }
        let size = CGSize(width: 360, height: 600)
        let shown = try await snapshot(panel(.rotate), size: size)
        #expect(shown == (try await snapshot(panel(.service(.claude)), size: size)))
        #expect(shown != (try await snapshot(panel(.service(.codex)), size: size)))
    }

    @Test("雙圈新字串有 en 與 zh-Hans")
    func ringStringsAreTranslated() throws {
        let source = try SourceText.load(repoRelative: "Chorus/Resources/Localizable.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in ["圖示顯示方式", "輪顯（多模型）", "並列（多模型）", "沒有可用讀數", "已用 %@", "還有 %@", "選單列外圈顯示這個視窗",
                    "Antigravity 不提供帳號資訊，其他服務也可能查不到；查不到時無法分辨各台登入的不同帳號。沒有帳號資訊且較舊的讀數不會顯示，即使它可能屬於另一個帳號。"] {
            let localizations = try #require((strings[key] as? [String: Any])?["localizations"] as? [String: Any], "\(key)")
            for language in ["en", "zh-Hans"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                #expect(unit?["state"] as? String == "translated")
                #expect((unit?["value"] as? String)?.isEmpty == false)
            }
        }
    }

    @Test("預設關閉，關閉時不查也不寫")
    func disabledByDefault() async {
        let root = makeRoot()
        let a = device(root)
        defer { a.cleanUp() }
        #expect(!a.settings.quotaEnabled)
        #expect(a.store.updateActivation() == nil)
        await a.store.refresh()
        await a.store.reload()
        #expect(a.source.calls == 0)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(a.keychain.itemStatus(forAccount: QuotaKeyStorage.account) == errSecItemNotFound)
    }

    @Test("兩台共用目錄：可還原帳號、沒有明文、只寫自己的檔")
    func syncBetweenDevices() async throws {
        let root = makeRoot()
        let a = device(root), b = device(root)
        defer { a.cleanUp(); b.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await b.enable()
        let bBefore = try Data(contentsOf: b.file)
        await a.store.refresh()
        #expect(try Data(contentsOf: b.file) == bBefore)
        #expect(a.store.isSynced == true)
        #expect(a.reading(.codex)?.isLocal == true)

        await b.store.reload()
        #expect(b.source.calls == 0)
        let codex = try #require(b.reading(.codex))
        #expect(codex.windows.first?.used == 40)
        #expect(!codex.isLocal)
        #expect(codex.account?.id == Self.accountID)
        #expect(b.reading(.opencode)?.account?.name == Self.workspaceName)

        let raw = try Data(contentsOf: a.file)
        expectNoPlaintext(raw)
        expectNoPlaintext(try #require(a.defaults.data(forKey: QuotaStore.snapshotKey)))
        try checkWhitelist(raw)

        let file = try #require(QuotaSyncFile.decode(raw, now: Date()))
        #expect(file[.claude]?.account == nil)
        let stranger = QuotaMerge.readings(from: [QuotaPeerFile(deviceID: a.files.deviceID, file: file)],
                                           localID: b.files.deviceID, privateKey: QuotaAccountCrypto.makePrivateKey())
        #expect(stranger.allSatisfy { $0.account == nil })
        #expect(a.files.scan().isEmpty)
    }

    private func checkWhitelist(_ data: Data) throws {
        let keys: Set<String> = Set(["v", "key", "services", "at", "windows", "extras", "lane", "kind", "used", "resets", "account", "antigravity-claude"])
            .union(QuotaService.fetchable.map(\.rawValue))
        let kinds = Set(QuotaWindowKind.allCases.map(\.rawValue)).union(QuotaExtraLane.allCases.map(\.rawValue))
        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                for (key, child) in object {
                    #expect(keys.contains(key) || UUID(uuidString: key) != nil)
                    walk(child)
                }
            } else if let array = value as? [Any] {
                array.forEach(walk)
            } else if let text = value as? String {
                #expect(kinds.contains(text) || Data(base64Encoded: text).map { $0.count >= 32 } == true)
            }
        }
        walk(try JSONSerialization.jsonObject(with: data))
    }

    @Test("抓不到帳號時沒有 account 鍵")
    func noAccount() async throws {
        let root = makeRoot()
        let a = device(root, results: [.codex: Self.sample(5)])
        defer { a.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await a.store.refresh()
        #expect(!String(decoding: try Data(contentsOf: a.file), as: UTF8.self).contains("account"))
    }

    @Test("還沒放公鑰的裝置要等對方再更新才看得到帳號")
    func lateJoiner() async throws {
        let root = makeRoot()
        let a = device(root), b = device(root)
        defer { a.cleanUp(); b.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await a.store.refresh()
        await b.enable()
        #expect(b.reading(.codex)?.windows.first?.used == 40)
        #expect(b.reading(.codex)?.account == nil)
        await a.store.refresh()
        await b.store.reload()
        #expect(b.reading(.codex)?.account?.id == Self.accountID)
    }

    @Test("重開後解回自己的帳號，更新失敗保留舊讀數")
    func relaunchAndFailure() async throws {
        let root = makeRoot()
        let a = device(root)
        defer { a.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await a.store.refresh()
        let before = try #require(a.reading(.codex))

        let again = device(root, results: [.codex: .failure(.timedOut)], reusing: a, offset: 60)
        await again.store.updateActivation()?.value
        #expect(again.reading(.codex) == before)
        await again.store.refresh()
        #expect(again.reading(.codex) == before)
        #expect(again.store.failures[.codex] == .timedOut)
    }

    @Test("遺失私鑰、密文竄改、壞公鑰時額度照常")
    func brokenKeys() async throws {
        let root = makeRoot()
        let a = device(root), b = device(root)
        defer { a.cleanUp(); b.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await b.enable()
        let bad = UUID().uuidString
        try Data(#"{"v":1,"key":"AQID","services":{}}"#.utf8).write(to: root.appending(path: "quota/\(bad).json"))
        await a.store.refresh()
        var file = try #require(QuotaSyncFile.decode(try Data(contentsOf: a.file), now: Date()))
        #expect(file[.codex]?.account?[bad] == nil)

        let lost = device(root, reusing: b)
        b.keychain.delete(account: QuotaKeyStorage.account)
        await lost.store.updateActivation()?.value
        #expect(lost.reading(.codex)?.windows.first?.used == 40)
        #expect(lost.reading(.codex)?.account == nil)

        await a.store.refresh()
        file = try #require(QuotaSyncFile.decode(try Data(contentsOf: a.file), now: Date()))
        var box = try #require(file[.codex]?.account?[b.files.deviceID].flatMap { Data(base64Encoded: $0) })
        box[box.count - 1] ^= 1
        file[.codex]?.account?[b.files.deviceID] = box.base64EncodedString()
        try file.encoded().write(to: a.file)
        await lost.store.reload()
        #expect(lost.reading(.codex)?.windows.first?.used == 40)
        #expect(lost.reading(.codex)?.account == nil)
        #expect(lost.reading(.opencode)?.account?.id == Self.workspaceID)
        expectNoPlaintext(try Data(contentsOf: a.file))
    }

    @Test("鑰匙圈不可用時不放公鑰、不附帳號")
    func keychainUnavailable() async throws {
        let root = makeRoot()
        let broken = QuotaKeyStorage(status: { errSecInteractionNotAllowed }, read: { nil }, write: { _ in
            Issue.record("讀不到時不應覆寫私鑰")
            return false
        })
        let a = device(root, keys: broken)
        defer { a.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await a.store.refresh()
        let raw = try Data(contentsOf: a.file)
        let file = try #require(QuotaSyncFile.decode(raw, now: Date()))
        #expect(file.key == nil)
        #expect(file[.codex]?.account == nil)
        #expect(a.reading(.codex)?.windows.first?.used == 40)
        #expect(a.reading(.codex)?.account == nil)
        expectNoPlaintext(raw)
    }

    @Test("iCloud 不可用時只留本機")
    func cloudUnavailable() async {
        let a = device(nil)
        defer { a.cleanUp() }
        await a.enable()
        await a.store.refresh()
        #expect(a.store.isSynced == false)
        #expect(a.reading(.codex)?.account?.id == Self.accountID)
        #expect(a.defaults.data(forKey: QuotaStore.snapshotKey) != nil)
        #expect(a.files.quotaDirectory == nil)
        #expect(throws: (any Error).self) { try a.files.writeQuota(Data()) }
    }

    @Test("更新途中關閉開關就不寫入")
    func disableDuringRefresh() async throws {
        let root = makeRoot()
        let a = device(root)
        defer { a.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        let before = try Data(contentsOf: a.file)
        let snapshot = a.defaults.data(forKey: QuotaStore.snapshotKey)
        a.source.hold = true
        let task = Task { await a.store.refresh() }
        while a.source.gate == nil { await Task.yield() }
        a.settings.quotaEnabled = false
        a.store.updateActivation()
        a.source.gate?.resume()
        await task.value
        #expect(try Data(contentsOf: a.file) == before)
        #expect(a.defaults.data(forKey: QuotaStore.snapshotKey) == snapshot)
        #expect(a.store.readings.isEmpty)
        #expect(!a.store.isRefreshing)
    }

    // MARK: 抓取

    private func stub(_ directory: URL, _ name: String, _ script: String) throws -> URL {
        let url = directory.appending(path: name)
        try ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func stubDirectory() throws -> URL {
        let directory = makeRoot()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test("假 CLI 更新後有百分比與擷取時間")
    func fakeCLIRefresh() async throws {
        let directory = try stubDirectory()
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: directory); try? FileManager.default.removeItem(at: root) }
        let pidFile = directory.appending(path: "pid").path
        let codex = try stub(directory, "codex", """
            echo $$ > '\(pidFile)'
            [ -f .ai-memory.toml ] || exit 3
            read a; read b; read c
            echo '{"id":1,"result":{}}'
            sleep 0.2
            echo '{"id":2,"result":{"accountId":"synthetic-account-0001","rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300,"resetsAt":4102444800}}}}'
            cat > /dev/null
            """)
        let agy = try stub(directory, "agy", """
            [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 4
            echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5}]}]}}}'
            """)
        let claude = try stub(directory, "claude", "exit 1")
        let suite = "quota-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = KeychainStore(service: "QuotaStoreTests.\(UUID().uuidString)")
        defer { keychain.delete(account: QuotaKeyStorage.account); defaults.removePersistentDomain(forName: suite) }
        let registry = AdviceEngineRegistry(settings: settings, scanOnInit: false)
        func engine(_ id: String, _ url: URL) -> AdviceEngineRegistry.DetectedEngine {
            .init(engine: KnownCLIEngine.catalog.first { $0.id == id }!, url: url)
        }
        registry.injectDetected([engine("codex", codex), engine("agy", agy), engine("claude", claude), engine("grok", claude)])
        registry.setEnabled(false, engineID: "grok")
        let heavy = Source([.heavy: .success(QuotaSample(windows: [QuotaWindow(kind: .week, used: 25, resets: 4_102_444_800)]))])
        let store = QuotaStore(settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
                               files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: UUID().uuidString)) {
            let sample = heavy.results[.heavy] ?? .failure(.commandFailed)
            let fetcher = QuotaFetcher(timeout: .seconds(10), fetchHeavy: { sample })
            return await fetcher.fetchAll(QuotaFetcher.targets(from: registry))
        }
        settings.quotaEnabled = true
        await store.updateActivation()?.value
        let started = Int64(Date().timeIntervalSince1970)
        await store.refresh()
        let reading = try #require(store.readings[.codex]?.first)
        #expect(reading.windows.first?.used == 42)
        #expect(reading.capturedAt >= started)
        #expect(reading.account?.id == Self.accountID)
        #expect(store.readings[.antigravity]?.first?.windows.first?.used == 50)
        #expect(store.failures[.claude] == .commandFailed)
        #expect(store.failures[.cursor] == .disabled)
        #expect(store.failures[.opencode] == .notInstalled)
        let heavyReading = try #require(store.readings[.heavy]?.first)
        #expect(heavyReading.windows.first?.used == 25)
        #expect(heavyReading.capturedAt >= started)
        heavy.results[.heavy] = .failure(.timedOut)
        await store.refresh()
        #expect(store.readings[.heavy]?.first == heavyReading)
        #expect(store.failures[.heavy] == .timedOut)
        let pid = try #require(pid_t(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) != 0)
    }

    @Test("keepStdinOpen 在輸出完整前不關 stdin")
    func keepStdinOpen() async throws {
        let directory = try stubDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appending(path: "pid").path
        // 先讀一行，再用短暫等待確認 stdin 仍開著。
        let url = try stub(directory, "rpc", """
            echo $$ > '\(pidFile)'
            read first
            if /usr/bin/perl -e 'my $r=""; vec($r,0,1)=1; exit(select($r,undef,undef,0.3) ? 0 : 1)'; then exit 9; fi
            echo done
            cat > /dev/null
            """)
        let output = try await CLIProcessRunner.run(
            executable: url, arguments: [], stdin: "hello\n", timeout: .seconds(10),
            isComplete: { $0.contains("done\n") }, keepStdinOpen: true
        )
        #expect(output.status == 0)
        #expect(output.stdout == "done\n")
        let pid = try #require(pid_t(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(pid, 0) != 0)
    }

    @Test("Claude 參數關掉 hooks，Heavy 不執行")
    func invocations() async {
        let claude = QuotaFetcher.invocation(for: .claude).arguments
        #expect(claude.contains(#"{"disableAllHooks":true}"#))
        #expect(claude.contains("--no-session-persistence"))
        #expect(await QuotaFetcher().fetch(.heavy, target: .executable(URL(fileURLWithPath: "/bin/echo"))) == .failure(.unsupported))
        #expect(QuotaFetcher.identityArguments(for: .claude) == ["auth", "status", "--json"])
        #expect(QuotaFetcher.identityArguments(for: .cursor) == ["whoami", "--format", "json"])
        #expect(QuotaFetcher.identityArguments(for: .opencode) == nil)
    }

    @Test("假 CLI 帶回 Claude 與 Cursor 帳號，失敗時額度仍成功")
    func fakeCLIIdentity() async throws {
        let directory = try stubDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let org = "00000000-0000-4000-8000-0000000000AA"
        let other = "00000000-0000-4000-8000-0000000000BB"
        let claudeQuota = #"{"num_turns":0,"is_error":false,"result":"Current week (all models): 10% used"}"#
        let cursorQuota = #"{"status":"ok","plan":"Ultra","period":"monthly","usedPercent":12,"resetsAt":"2030-01-01T00:00:00Z"}"#

        let claude = try stub(directory, "claude", """
            if [ "$1" = "auth" ]; then
              echo '{"loggedIn":true,"authMethod":"claude.ai","orgId":"\(org)","subscriptionType":"pro"}'
              exit 0
            fi
            echo '\(claudeQuota)'
            """)
        let grok = try stub(directory, "grok", """
            if [ "$1" = "whoami" ]; then
              echo '{"isAuthenticated":true,"userInfo":{"userId":123456}}'
              exit 0
            fi
            echo '\(cursorQuota)'
            """)
        let fetcher = QuotaFetcher(timeout: .seconds(10), fetchHeavy: { .failure(.unsupported) })
        let claudeSample = try await fetcher.fetch(.claude, target: .executable(claude)).get()
        #expect(claudeSample.account?.id == org)
        #expect(claudeSample.windows.first?.used == 10)
        let cursorSample = try await fetcher.fetch(.cursor, target: .executable(grok)).get()
        #expect(cursorSample.account?.id == "123456")
        #expect(cursorSample.windows.first?.used == 12)

        let mismatchCount = directory.appending(path: "claude-id-count").path
        let claudeMismatch = try stub(directory, "claude-mismatch", """
            if [ "$1" = "auth" ]; then
              n=0
              [ -f '\(mismatchCount)' ] && n=$(cat '\(mismatchCount)')
              echo $((n+1)) > '\(mismatchCount)'
              if [ "$n" = "0" ]; then
                echo '{"loggedIn":true,"authMethod":"claude.ai","orgId":"\(org)","subscriptionType":"pro"}'
              else
                echo '{"loggedIn":true,"authMethod":"claude.ai","orgId":"\(other)","subscriptionType":"pro"}'
              fi
              exit 0
            fi
            echo '\(claudeQuota)'
            """)
        let mismatched = try await fetcher.fetch(.claude, target: .executable(claudeMismatch)).get()
        #expect(mismatched.windows.first?.used == 10)
        #expect(mismatched.account == nil)

        let failCount = directory.appending(path: "claude-fail-count").path
        let claudeFail = try stub(directory, "claude-fail", """
            if [ "$1" = "auth" ]; then
              n=0
              [ -f '\(failCount)' ] && n=$(cat '\(failCount)')
              echo $((n+1)) > '\(failCount)'
              exit 1
            fi
            echo '\(claudeQuota)'
            """)
        let failedIdentity = try await fetcher.fetch(.claude, target: .executable(claudeFail)).get()
        #expect(failedIdentity.windows.first?.used == 10)
        #expect(failedIdentity.account == nil)
        #expect(try String(contentsOfFile: failCount, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "1")

        let hangCount = directory.appending(path: "grok-hang-count").path
        let grokHang = try stub(directory, "grok-hang", """
            if [ "$1" = "whoami" ]; then
              n=0
              [ -f '\(hangCount)' ] && n=$(cat '\(hangCount)')
              echo $((n+1)) > '\(hangCount)'
              sleep 8
              echo '{"isAuthenticated":true,"userInfo":{"userId":123456}}'
              exit 0
            fi
            echo '\(cursorQuota)'
            """)
        let hung = try await fetcher.fetch(.cursor, target: .executable(grokHang)).get()
        #expect(hung.windows.first?.used == 12)
        #expect(hung.account == nil)
        #expect(try String(contentsOfFile: hangCount, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    // MARK: SuperGrok Heavy

    @Test("Heavy 逐一嘗試設定檔，只採用確認是 Heavy 的那個")
    func heavyProfiles() async throws {
        let chrome = try FakeChrome()
        defer { chrome.remove() }
        try chrome.profile("Default", cookies: [.init(value: "synthetic-regular")])
        let server = FakeGrok { request in
            let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let isHeavy = cookie.contains("synthetic-heavy")
            return request.url == GrokWebQuota.subscriptionsURL
                ? .init(body: FakeGrok.plan(heavy: isHeavy))
                : .init(body: FakeGrok.credits(isHeavy ? 20 : 55))
        }
        #expect(await chrome.quota(server).fetch() == .failure(.unrecognizedPlan))

        try chrome.profile("Profile 10", cookies: [.init(value: "synthetic-later")])
        try chrome.profile("Profile 2", cookies: [.init(value: "synthetic-heavy")])
        let result = try await chrome.quota(server).fetch().get()
        #expect(result.windows.first?.used == 20)
        #expect(result.account == nil)
        let cookies = server.requests.compactMap { $0.value(forHTTPHeaderField: "Cookie") }
        #expect(cookies.count == 6)
        #expect(cookies.filter { $0 == "sso=synthetic-regular" }.count == 4)
        #expect(cookies.filter { $0 == "sso=synthetic-heavy" }.count == 2)
        #expect(!cookies.contains("sso=synthetic-later"))
    }

    @Test("讀 Cookies 不擋寫入，有寫入跡象就丟棄")
    func chromeCookieLiveRead() async throws {
        let chrome = try FakeChrome()
        defer { chrome.remove() }
        let old = try FakeChrome.encrypt("OLD"), new = try FakeChrome.encrypt("NEW")
        let newHex = FakeChrome.hex(new)
        func fresh(_ name: String) throws -> String {
            let path = try chrome.profile(name, cookies: [.init(value: "OLD")])
            try FakeChrome.sqlite(path, """
                WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 300)
                INSERT INTO cookies SELECT '.example.com', 'x' || i, randomblob(2800), 1, 14000000000000000, '' FROM c;
                """)
            return path
        }
        let update = "BEGIN; UPDATE cookies SET encrypted_value = X'\(newHex)' WHERE name = 'sso'; "
            + "UPDATE cookies SET encrypted_value = randomblob(2800) WHERE host_key = '.example.com'; "
        let pragma = "PRAGMA journal_mode=TRUNCATE; PRAGMA busy_timeout=0; PRAGMA cache_size=10; PRAGMA cache_spill=1; "

        for stage in GrokWebQuota.SnapshotStage.allCases {
            for commit in [true, false] {
                let path = try fresh("\(stage)-\(commit)")
                var attempts = 0
                var writer: Int32?
                let store = try GrokWebQuota.cookieStore(at: path, now: Date(), retryDelay: 1_000) { current in
                    if current == .opened { attempts += 1 }
                    guard current == stage, attempts == 1 else { return }
                    writer = FakeChrome.run(path, pragma + update + (commit ? "COMMIT;" : "ROLLBACK;"))
                }
                #expect(writer == 0)
                #expect(attempts == 2)
                #expect(store.cookies.map(\.encrypted) == [commit ? new : old])
            }
        }

        let held = try fresh("held")
        let holder = try FakeChrome.hold(held, pragma + update)
        let raw = [UInt8](try Data(contentsOf: URL(fileURLWithPath: held)))
        #expect(Data(raw).range(of: new) != nil)
        #expect(throws: GrokWebQuota.SnapshotError.journal) { try GrokWebQuota.snapshot(held) }
        #expect(holder.finish("ROLLBACK;") == 0)
        #expect(try GrokWebQuota.cookieStore(at: held, now: Date()).cookies.map(\.encrypted) == [old])

        let crashed = try fresh("crashed")
        try FakeChrome.hold(crashed, pragma + update).kill()
        #expect(throws: GrokWebQuota.SnapshotError.journal) {
            try GrokWebQuota.cookieStore(at: crashed, now: Date(), retryDelay: 1_000)
        }

        let wal = try fresh("wal")
        try FakeChrome.sqlite(wal, "PRAGMA journal_mode=WAL;")
        #expect(throws: GrokWebQuota.SnapshotError.format) { try GrokWebQuota.cookieStore(at: wal, now: Date()) }

        let broken = try fresh("broken")
        var bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: broken)))
        for index in 100..<bytes.count { bytes[index] = 0xFF }
        try Data(bytes).write(to: URL(fileURLWithPath: broken))
        #expect(throws: GrokWebQuota.SnapshotError.format) { try GrokWebQuota.cookieStore(at: broken, now: Date()) }

        #expect(throws: GrokWebQuota.SnapshotError.volume) { try GrokWebQuota.snapshot("/dev/null") }
    }

    @Test("只解開未過期的 grok.com 登入")
    func chromeCookieDecrypt() async throws {
        let chrome = try FakeChrome()
        defer { chrome.remove() }
        let path = try chrome.profile("Default", cookies: [
            .init(value: "synthetic-sso"),
            .init(name: "sso-rw", value: "synthetic-rw"),
            .init(name: "sso-rw", value: "synthetic-expired", expires: Date(timeIntervalSinceNow: -60)),
            .init(host: ".example.com", value: "synthetic-other"),
            .init(host: "evilgrok.com", value: "synthetic-lookalike"),
            .init(name: "other", value: "synthetic-unrelated"),
            .init(value: "synthetic-partitioned", partition: "https://example.com"),
        ])
        let key = try #require(GrokWebQuota.deriveKey(FakeChrome.password))
        let store = try GrokWebQuota.cookieStore(at: path, now: Date())
        #expect(store.version == 24)
        #expect(store.cookies.count == 2)
        #expect(GrokWebQuota.cookieHeader(store, key: key) == "sso=synthetic-sso; sso-rw=synthetic-rw")

        var moved = try #require(store.cookies.first)
        moved.host = "grok.com"
        #expect(GrokWebQuota.decrypt(moved, version: 24, key: key) == nil)
        #expect(GrokWebQuota.cookieHeader(.init(version: 24, cookies: [moved]), key: key) == nil)

        let empty = try FakeChrome()
        defer { empty.remove() }
        try empty.profile("Default", cookies: [.init(value: "synthetic-expired", expires: Date(timeIntervalSinceNow: -60))])
        let reads = Counter()
        var quota = empty.quota(FakeGrok { _ in .init() })
        quota.readPassword = { reads.increment(); return FakeChrome.password }
        #expect(await quota.fetch() == .failure(.notLoggedIn))
        #expect(reads.value == 0)

        var denied = chrome.quota(FakeGrok { _ in .init() })
        denied.readPassword = { nil }
        #expect(await denied.fetch() == .failure(.commandFailed))
    }

    @Test("鑰匙圈卡住時其他服務照常，且不重複讀金鑰")
    func heavyKeychainStall() async throws {
        let chrome = try FakeChrome()
        defer { chrome.remove() }
        try chrome.profile("Default", cookies: [.init(value: "synthetic-sso")])
        let claude = try stub(chrome.root, "claude", """
            echo '{"num_turns":0,"is_error":false,"result":"Current session: 10% used"}'
            """)
        let reads = Counter()
        let release = DispatchSemaphore(value: 0)
        var quota = chrome.quota(FakeGrok { _ in .init() })
        quota.worker = GrokWebQuota.worker
        quota.readDeadline = .milliseconds(300)
        quota.readPassword = {
            reads.increment()
            release.wait()
            return nil
        }
        defer { release.signal() }
        let stalled = quota
        for _ in 0..<2 {
            let fetcher = QuotaFetcher(timeout: .seconds(10), fetchHeavy: { await stalled.fetch() })
            let results = await fetcher.fetchAll([.claude: .executable(claude)])
            #expect(results[.heavy] == .failure(.timedOut))
            #expect(try results[.claude]?.get().windows.first?.used == 10)
        }
        #expect(reads.value == 1)
        release.signal()
        for _ in 0..<200 where !GrokWebQuota.worker.isIdle { try await Task.sleep(for: .milliseconds(10)) }
        #expect(GrokWebQuota.worker.isIdle)
    }

    @Test("Heavy 只連兩個指定網址、拒絕重新導向、同步檔不含 cookie")
    func heavyRequests() async throws {
        let chrome = try FakeChrome()
        defer { chrome.remove() }
        let secret = "synthetic-cookie-secret"
        try chrome.profile("Default", cookies: [.init(value: secret)])
        let server = FakeGrok { request in
            .init(body: request.url == GrokWebQuota.subscriptionsURL ? FakeGrok.plan(heavy: true) : FakeGrok.credits(30))
        }
        let result = await chrome.quota(server).fetch()
        #expect(Set(server.requests.compactMap(\.url)) == [GrokWebQuota.subscriptionsURL, GrokWebQuota.creditsURL])
        #expect(server.requests.count == 2)
        let credits = try #require(server.requests.first { $0.url == GrokWebQuota.creditsURL })
        #expect(credits.httpMethod == "POST")
        #expect(credits.value(forHTTPHeaderField: "Content-Type") == "application/grpc-web+proto")
        #expect(credits.value(forHTTPHeaderField: "x-grpc-web") == "1")

        let root = makeRoot()
        let a = device(root, results: [.heavy: result])
        defer { a.cleanUp(); try? FileManager.default.removeItem(at: root) }
        await a.enable()
        await a.store.refresh()
        let raw = try Data(contentsOf: a.file)
        try checkWhitelist(raw)
        #expect(raw.range(of: Data(secret.utf8)) == nil)
        #expect(a.defaults.data(forKey: QuotaStore.snapshotKey)?.range(of: Data(secret.utf8)) == nil)
        #expect(a.reading(.heavy)?.windows.first?.used == 30)

        let redirect = FakeGrok { _ in .init(status: 302, location: "https://example.com/elsewhere") }
        #expect(await chrome.quota(redirect).fetch() == .failure(.commandFailed))
        #expect(redirect.requests.count == 2)
        #expect(redirect.requests.allSatisfy { $0.url?.host == "grok.com" })

        let unauthorized = FakeGrok { _ in .init(status: 401) }
        #expect(await chrome.quota(unauthorized).fetch() == .failure(.notLoggedIn))
        let rejected = FakeGrok { request in
            request.url == GrokWebQuota.subscriptionsURL ? .init(body: FakeGrok.plan(heavy: true)) : .init(grpcStatus: "16")
        }
        #expect(await chrome.quota(rejected).fetch() == .failure(.notLoggedIn))
    }


    // MARK: Antigravity 多列

    private static let panelNow = Date(timeIntervalSince1970: 1_800_000_000)
    private static let panelAt: Int64 = 1_799_999_400

    private typealias PanelBucket = (window: String, left: Any?, reset: Int64?)

    private func panelJSON(_ gemini: [PanelBucket]?, _ claude: [PanelBucket]?, extra: [Any] = []) -> String {
        func bucket(_ item: PanelBucket) -> [String: Any] {
            var object: [String: Any] = ["window": item.window]
            if let left = item.left { object["remaining_fraction"] = left }
            if let reset = item.reset {
                object["reset_time"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(reset)))
            }
            return object
        }
        var groups = extra
        if let gemini { groups.append(["name": "Gemini Models", "buckets": gemini.map(bucket)]) }
        if let claude { groups.append(["name": "Claude and GPT models", "buckets": claude.map(bucket)]) }
        let object: [String: Any] = ["status": "SUCCESS", "command": ["data": ["groups": groups]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func panelRows(_ text: String) -> [QuotaReading] {
        let sample = QuotaParser.parse(.antigravity, stdout: text, now: Self.panelNow)
        let file = QuotaMerge.update(QuotaSyncFile(), with: [.antigravity: sample], at: Self.panelAt,
                                     localID: "00000000-0000-4000-8000-000000000001", localKey: nil, peers: [])
        let decoded = QuotaSyncFile.decode(try! file.encoded(), now: Self.panelNow)!
        return QuotaMerge.merge(QuotaMerge.readings(
            from: [QuotaPeerFile(deviceID: "00000000-0000-4000-8000-000000000001", file: decoded)],
            localID: "00000000-0000-4000-8000-000000000001", privateKey: nil
        ))[.antigravity] ?? []
    }

    private func expectedRows(_ rows: [QuotaReading]) -> [String] {
        rows.flatMap { reading in
            reading.windows.map { window in
                let name = QuotaText.window(window.kind, service: reading.service, claude: reading.isAntigravityClaude)
                return "\(name)|\(QuotaText.percent(window.used))|\(QuotaText.reset(window.resets))"
                    .filter { !$0.isWhitespace }
            }
        }
    }

    /// 畫出真正的詳情頁，塗白進度條後再辨識含百分比的列。辨識離開主執行緒，而且一次只跑一個。
    @MainActor
    private func renderedQuotaRows(_ rows: [QuotaReading]) async throws -> [String] {
        let size = CGSize(width: 360, height: 900)
        let view = QuotaPanel(
            readings: rows.isEmpty ? [:] : [.antigravity: rows],
            localAccounts: [:], failures: [:], isRefreshing: false, isSynced: true, now: Self.panelNow, refresh: {}
        )
        .padding(12)
        .frame(width: 360, alignment: .leading)
        .background(Color.white)
        let host = NSHostingView(rootView: AnyView(view))
        let window = AccessibilityRenderProbe.attachToWindow(host, size: size)
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        await settle(host)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1_080, pixelsHigh: 2_700, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 115, y: 0, width: 84, height: size.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = try #require(rep.cgImage)
        return try await QuotaPanelOCR.recognize(image)
    }

    @Test("A1：四列都有時，詳情頁依序顯示名稱、百分比與重置時間", .timeLimit(.minutes(3)))
    func antigravityPanelShowsFourRows() async throws {
        let g5: PanelBucket = ("5h", 0.89, Self.panelAt + 9_000)
        let gw: PanelBucket = ("weekly", 0.78, Self.panelAt + 300_000)
        let c5: PanelBucket = ("5h", 0.67, nil)
        let cw: PanelBucket = ("weekly", 0.56, Self.panelAt + 400_000)
        let rows = panelRows(panelJSON([gw, g5], [cw, c5]))
        let want = expectedRows(rows)
        #expect(want == [
            "Gemini5小時|11%|\(QuotaText.reset(g5.reset))".filter { !$0.isWhitespace },
            "Gemini每週|22%|\(QuotaText.reset(gw.reset))".filter { !$0.isWhitespace },
            "Claude5小時|33%|重置時間未知",
            "Claude每週|44%|\(QuotaText.reset(cw.reset))".filter { !$0.isWhitespace },
        ])
        for _ in 1...3 {
            #expect(try await renderedQuotaRows(rows) == want)
        }
    }

    @Test("A2：缺資料時詳情頁只少那一列，不編造", .timeLimit(.minutes(3)))
    func antigravityPanelOmitsMissingRows() async throws {
        let g5: PanelBucket = ("5h", 0.89, Self.panelAt + 9_000)
        let gw: PanelBucket = ("weekly", 0.78, Self.panelAt + 300_000)
        let c5: PanelBucket = ("5h", 0.67, nil)
        let cw: PanelBucket = ("weekly", 0.56, Self.panelAt + 400_000)
        let cases: [(String, [Int])] = [
            (panelJSON([gw], [c5, cw]), [1, 2, 3]),
            (panelJSON([g5], [c5, cw]), [0, 2, 3]),
            (panelJSON([g5, gw], [cw]), [0, 1, 3]),
            (panelJSON([g5, gw], [c5]), [0, 1, 2]),
            (panelJSON(nil, [c5, cw]), [2, 3]),
            (panelJSON([g5, gw], nil), [0, 1]),
        ]
        let full = expectedRows(panelRows(panelJSON([g5, gw], [c5, cw])))
        for (text, keep) in cases {
            let rows = panelRows(text)
            let want = keep.map { full[$0] }
            #expect(expectedRows(rows) == want)
            #expect(try await renderedQuotaRows(rows) == want)
        }
    }

    @Test("A3：假 CLI 先回四列，再只回 Claude 時保留 Gemini 並提示")
    func antigravityFakeCLIPartialRefresh() async throws {
        let directory = try stubDirectory()
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: directory); try? FileManager.default.removeItem(at: root) }
        let payload = directory.appending(path: "agy.json")
        let g5: PanelBucket = ("5h", 0.89, Self.panelAt + 9_000)
        let gw: PanelBucket = ("weekly", 0.78, Self.panelAt + 300_000)
        let c5: PanelBucket = ("5h", 0.67, nil)
        let cw: PanelBucket = ("weekly", 0.56, Self.panelAt + 400_000)
        try panelJSON([g5, gw], [c5, cw]).write(to: payload, atomically: true, encoding: .utf8)
        let agy = try stub(directory, "agy", """
            [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 4
            cat '\(payload.path)'
            """)
        let missing = try stub(directory, "missing", "exit 1")
        let suite = "quota-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = KeychainStore(service: "QuotaStoreTests.\(UUID().uuidString)")
        defer { keychain.delete(account: QuotaKeyStorage.account); defaults.removePersistentDomain(forName: suite) }
        let registry = AdviceEngineRegistry(settings: settings, scanOnInit: false)
        func engine(_ id: String, _ url: URL) -> AdviceEngineRegistry.DetectedEngine {
            .init(engine: KnownCLIEngine.catalog.first { $0.id == id }!, url: url)
        }
        registry.injectDetected([engine("agy", agy), engine("codex", missing), engine("claude", missing), engine("grok", missing)])
        let clock = Mutex(Self.panelNow)
        let store = QuotaStore(
            settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
            files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: UUID().uuidString),
            now: { clock.withLock { $0 } }
        ) {
            await QuotaFetcher(timeout: .seconds(10), fetchHeavy: { .failure(.unsupported) })
                .fetchAll(QuotaFetcher.targets(from: registry))
        }
        settings.quotaEnabled = true
        await store.updateActivation()?.value
        await store.refresh()
        let first = try #require(store.readings[.antigravity])
        #expect(first.count == 2)
        #expect(first[0].windows.map(\.used) == [11, 22])
        #expect(first[1].isAntigravityClaude)
        #expect(store.failures[.antigravity] == nil)
        let geminiAt = first[0].capturedAt
        try panelJSON(nil, [("5h", 0.1, nil)]).write(to: payload, atomically: true, encoding: .utf8)
        clock.withLock { $0 = $0.addingTimeInterval(60) }
        await store.refresh()
        let second = try #require(store.readings[.antigravity])
        #expect(second[0].capturedAt == geminiAt)
        #expect(second[0].windows.map(\.used) == [11, 22])
        #expect(second[1].capturedAt == geminiAt + 60)
        #expect(second[1].windows == [QuotaWindow(kind: .fiveHours, used: 90)])
        #expect(store.failures[.antigravity] == .geminiUnreadable)
        #expect(QuotaText.reason(.geminiUnreadable) == "Gemini · " + QuotaText.reason(.unreadable))
        let raw = try #require(defaults.data(forKey: QuotaStore.snapshotKey))
        try checkWhitelist(raw)
        let file = try #require(QuotaSyncFile.decode(raw, now: Self.panelNow))
        #expect(file.services["antigravity"]?.windows.map(\.kind) == [.fiveHours, .week])
        #expect(file.services["antigravity-claude"]?.windows.map(\.kind) == [.fiveHours])
    }

    @Test("A4：選單列圓環只看 Gemini")
    func antigravityRingIgnoresClaude() {
        let high = panelRows(panelJSON([("5h", 0.9, nil)], [("5h", 0.1, nil)]))
        #expect(QuotaRingSelection.value(for: .antigravity, readings: high, now: Self.panelNow)?.used == 10)
        let claudeOnly = panelRows(panelJSON(nil, [("5h", 0.1, nil)]))
        #expect(QuotaRingSelection.value(for: .antigravity, readings: claudeOnly, now: Self.panelNow) == nil)
        let gemini = QuotaRingSelection.value(for: .antigravity, readings: high, now: Self.panelNow)
        #expect(QuotaText.ringLabel([QuotaRing(service: .antigravity, value: gemini)]).contains("Gemini 5 小時"))
    }

    @Test("A5：Antigravity 列名帶組名，其他服務名稱不變")
    func antigravityWindowNames() {
        #expect(QuotaText.window(.fiveHours, service: .antigravity) == "Gemini 5 小時")
        #expect(QuotaText.window(.week, service: .antigravity) == "Gemini 每週")
        #expect(QuotaText.window(.fiveHours, service: .antigravity, claude: true) == "Claude 5 小時")
        #expect(QuotaText.window(.week, service: .antigravity, claude: true) == "Claude 每週")
        #expect(QuotaText.window(.week, service: .codex) == "每週")
        #expect(QuotaText.window(.fiveHours, service: .claude) == "5 小時")
        #expect(QuotaText.usagePage(.antigravity, localID: "ignored")?.absoluteString == "https://antigravity.google.com/remote?settingsOpen=true&settingsScreen=Usage")
    }

    @Test("六列相同只有一處說明；兩台遠端同一秒與同分鐘不同秒都分得開")
    func captureCaptionsStayDistinct() {
        let at: Int64 = 1_798_000_020
        func row(_ service: QuotaService, local: Bool, device: String, captured: Int64) -> QuotaReading {
            QuotaReading(
                service: service, capturedAt: captured,
                windows: [QuotaWindow(kind: .week, used: 10)],
                isLocal: local, deviceID: device
            )
        }
        let same = QuotaService.allCases.map { row($0, local: true, device: "local", captured: at) }
        let shared = QuotaText.captureCaptions(same)
        #expect(shared.shared != nil)
        #expect(shared.rows.isEmpty)
        #expect(same.allSatisfy { shared.rowCaption(for: $0) == nil })

        let remoteA = row(.claude, local: false, device: "mac-b", captured: at)
        let remoteB = row(.codex, local: false, device: "mac-c", captured: at)
        let remotes = QuotaText.captureCaptions([remoteA, remoteB])
        let captionA = remotes.rowCaption(for: remoteA) ?? remotes.shared
        let captionB = remotes.rowCaption(for: remoteB) ?? remotes.shared
        #expect(captionA != nil && captionB != nil && captionA != captionB)

        let earlier = row(.claude, local: true, device: "local", captured: at)
        let later = row(.codex, local: true, device: "local", captured: at + 46)
        let seconds = QuotaText.captureCaptions([earlier, later])
        let laterCaption = seconds.rowCaption(for: later) ?? seconds.shared
        let earlierCaption = seconds.rowCaption(for: earlier) ?? seconds.shared
        #expect(earlierCaption != laterCaption)
        #expect(QuotaText.time(at) == QuotaText.time(at + 46))
        #expect((earlierCaption ?? "").contains(QuotaText.timeWithSeconds(at)))
    }

    @Test("設定頁與字串目錄沒有帳號未確認，新字串有英文與簡中")
    func settingsCopyDropsUnconfirmedAccount() throws {
        let section = try SourceText.load(repoRelative: "Chorus/UI/QuotaSection.swift")
        let catalog = try SourceText.load(repoRelative: "Chorus/Resources/Localizable.xcstrings")
        for text in [section, catalog] {
            #expect(!text.contains("帳號未確認"))
            #expect(!text.contains("Account unconfirmed"))
            #expect(!text.contains("账号未确认"))
        }
        #expect(section.contains("更新額度"))
        #expect(catalog.contains("\"其他 Mac %lld\""))
        #expect(catalog.contains("Other Mac %lld"))
        #expect(catalog.contains("沒有帳號資訊且較舊的讀數不會顯示"))
        #expect(catalog.contains("Older readings without account information are hidden"))
        #expect(catalog.contains("没有账号信息且较旧的读数不会显示"))
        #expect(catalog.contains("when you click Refresh and after CLI work finishes"))
        #expect(catalog.contains("以及检测到 CLI 工作结束后"))
    }

    @Test("防睡眠關閉時工作結束才更新一次；途中收工會補一次；切模式與清租約不更新；閒置不查")
    func refreshOnceAfterWorkEnds() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let logs = root.appending(path: "sessions")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)

        final class Clock: @unchecked Sendable {
            var uptime = 1_000.0
            var now = Date()
        }
        let clock = Clock()
        let leases = KeepAwakeLeaseSource(
            wallNow: { clock.now },
            uptimeNow: { clock.uptime }
        )
        let hub = KeepAwakeSourceHub(
            agentActivity: AgentActivityMonitor(
                sources: [ResolvedAgentLogSource(engine: "Codex", root: logs)],
                processSampler: nil,
                now: { clock.now }
            ),
            orca: OrcaActivitySource(
                runner: KeepAwakeSourceHubTests.FakeRunner(),
                workspaceCenter: NotificationCenter(),
                presence: KeepAwakeSourceHubTests.FakePresence(),
                now: { clock.now }
            ),
            leases: leases,
            tickInterval: .seconds(3_600),
            now: { clock.now }
        )
        hub.agentActivity.chromiumThrottleWarningOverride = false
        hub.configure(KeepAwakeSourceSettings(orcaEnabled: false, desktopAgentsEnabled: false, grokBotEnabled: false))

        let suite = "quota-follow-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = SettingsStore(defaults: defaults)
        let keychain = KeychainStore(service: "QuotaStoreTests.\(UUID().uuidString)")
        let files = CloudBackupFiles(location: .fixed(root), deviceName: "Test Mac", deviceID: UUID().uuidString)
        let source = Source(Self.full)
        let store = QuotaStore(
            settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
            files: files, now: { clock.now }
        ) {
            source.calls += 1
            if source.hold { await withCheckedContinuation { source.gate = $0 } }
            return source.results
        }
        defer {
            keychain.delete(account: QuotaKeyStorage.account)
            defaults.removePersistentDomain(forName: suite)
            hub.setWorkObserved(false)
        }

        store.follow(hub)
        settings.quotaEnabled = true
        await store.updateActivation()?.value
        #expect(hub.agentActivity.isPolling)
        #expect(!hub.isRunning)

        func writeLog(_ date: Date) throws {
            let url = logs.appending(path: "rollout.jsonl")
            try Data("{}\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        func waitCalls(_ count: Int) async {
            for _ in 0..<80 {
                if source.calls >= count, !store.isRefreshing { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        await hub.agentActivity.refresh()
        #expect(source.calls == 0)

        clock.now = clock.now.addingTimeInterval(1)
        let start = clock.now
        try writeLog(start)
        await hub.agentActivity.refresh()
        #expect(source.calls == 0)
        clock.now = start.addingTimeInterval(180)
        await hub.agentActivity.refresh()
        await waitCalls(1)
        #expect(source.calls == 1)

        // 更新途中收工：手動更新卡住時寫入並收工，結束後再掃一次要補更新。
        source.hold = true
        let manual = Task { await store.refresh() }
        for _ in 0..<50 where source.gate == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let second = clock.now.addingTimeInterval(10)
        clock.now = second
        try writeLog(second)
        await hub.agentActivity.refresh()
        clock.now = second.addingTimeInterval(180)
        await hub.agentActivity.refresh()
        #expect(source.calls == 2)
        source.hold = false
        source.gate?.resume()
        source.gate = nil
        await manual.value
        await hub.agentActivity.refresh()
        await waitCalls(3)
        #expect(source.calls == 3)

        // 清租約與切模式不是收工。
        hub.start()
        leases.start()
        _ = leases.hold(id: "job", ttl: 600)
        leases.clearImmediately()
        clock.now = clock.now.addingTimeInterval(200)
        await hub.agentActivity.refresh()
        await waitCalls(3)
        #expect(source.calls == 3)
        hub.stop()
        await hub.agentActivity.refresh()
        #expect(source.calls == 3)
        clock.uptime += 600
        clock.now = clock.now.addingTimeInterval(1)
        await hub.agentActivity.refresh()
        await waitCalls(4)
        #expect(source.calls == 4)

    }
}

/// 詳情頁文字辨識：離開主執行緒，而且一次只跑一個。
private enum QuotaPanelOCR {
    private static let gate = Mutex(false)

    static func recognize(_ image: CGImage) async throws -> [String] {
        try await Task.detached {
            while true {
                let acquired = gate.withLock { busy -> Bool in
                    if busy { return false }
                    busy = true
                    return true
                }
                if acquired { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            defer { gate.withLock { $0 = false } }
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hant", "en-US"]
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            var bands: [(y: CGFloat, items: [(CGFloat, String)])] = []
            for observation in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
                let item = (observation.boundingBox.minX, observation.topCandidates(1).first?.string ?? "")
                if let last = bands.indices.last, abs(bands[last].y - observation.boundingBox.midY) < 0.008 {
                    bands[last].items.append(item)
                } else {
                    bands.append((observation.boundingBox.midY, [item]))
                }
            }
            return bands.map { band in
                band.items.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "|").filter { !$0.isWhitespace }
            }.filter { $0.contains("%") }
        }.value
    }
}

private final class Counter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func increment() { count.withLock { $0 += 1 } }
}

/// 合成的 Chrome 設定檔，放在 APFS 的系統暫存目錄。
private struct FakeChrome {
    static let password = Data("synthetic-safe-storage".utf8)

    struct Cookie {
        var host = ".grok.com"
        var name = "sso"
        var value: String
        var expires = Date(timeIntervalSinceNow: 86_400)
        var partition = ""
    }

    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "chorus-fake-chrome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var fs = statfs()
        try #require(statfs(root.path, &fs) == 0)
        let type = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        try #require(type == "apfs")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func quota(_ server: FakeGrok) -> GrokWebQuota {
        var quota = GrokWebQuota()
        quota.chromeRoot = root
        quota.readPassword = { Self.password }
        quota.worker = BackupIOWorker(files: CloudBackupFiles(location: .fixed(nil), deviceName: "Test", deviceID: "test"))
        quota.retryDelay = 1_000
        quota.configureSession = server.install
        return quota
    }

    @discardableResult
    func profile(_ name: String, cookies: [Cookie]) throws -> String {
        let directory = root.appending(path: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appending(path: "Cookies").path
        var sql = """
            PRAGMA journal_mode=TRUNCATE;
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
            INSERT INTO meta VALUES ('version', '24');
            CREATE TABLE cookies(host_key TEXT, name TEXT, encrypted_value BLOB, has_expires INTEGER, expires_utc INTEGER, top_frame_site_key TEXT);
            """
        for cookie in cookies {
            let blob = Self.hex(try Self.encrypt(cookie.value, host: cookie.host))
            let expires = Int64((cookie.expires.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
            sql += "INSERT INTO cookies VALUES ('\(cookie.host)', '\(cookie.name)', X'\(blob)', 1, \(expires), '\(cookie.partition)');"
        }
        try Self.sqlite(path, sql)
        return path
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }

    static func encrypt(_ value: String, host: String = ".grok.com") throws -> Data {
        let key = try #require(GrokWebQuota.deriveKey(password))
        let plain = Data(SHA256.hash(data: Data(host.utf8))) + Data(value.utf8)
        let iv = [UInt8](repeating: 0x20, count: 16)
        var output = [UInt8](repeating: 0, count: plain.count + 16)
        let capacity = output.count
        var written = 0
        let status = key.withUnsafeBytes { keyBytes in
            plain.withUnsafeBytes { input in
                CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, keyBytes.count, iv, input.baseAddress, input.count, &output, capacity, &written)
            }
        }
        try #require(status == kCCSuccess)
        return Data("v10".utf8) + Data(output[..<written])
    }

    /// 寫入一律交給另一個行程。
    static func run(_ path: String, _ sql: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-bail", path, sql]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func sqlite(_ path: String, _ sql: String) throws {
        try #require(run(path, sql) == 0)
    }

    struct Holder {
        let process: Process
        let input: FileHandle

        func finish(_ sql: String) -> Int32 {
            input.write(Data((sql + "\n").utf8))
            try? input.close()
            process.waitUntilExit()
            return process.terminationStatus
        }

        func kill() {
            Darwin.kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
    }

    static func hold(_ path: String, _ sql: String) throws -> Holder {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-bail", path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data((sql + "\n.print held\n").utf8))
        var seen = ""
        while !seen.contains("held") {
            let chunk = output.fileHandleForReading.availableData
            try #require(!chunk.isEmpty)
            seen += String(decoding: chunk, as: UTF8.self)
        }
        return Holder(process: process, input: input.fileHandleForWriting)
    }
}

/// 攔截 URLSession 請求的假 grok.com。
private final class FakeGrok: Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data()
        var location: String?
        var grpcStatus: String?
    }

    private let id = UUID().uuidString
    private let reply: @Sendable (URLRequest) -> Reply
    private let seen = Mutex<[URLRequest]>([])
    var requests: [URLRequest] { seen.withLock { $0 } }

    init(_ reply: @escaping @Sendable (URLRequest) -> Reply) {
        self.reply = reply
        FakeGrokProtocol.servers.withLock { $0[id] = self }
    }

    var install: @Sendable (URLSessionConfiguration) -> Void {
        let id = id
        return { configuration in
            configuration.protocolClasses = [FakeGrokProtocol.self]
            configuration.httpAdditionalHeaders = [FakeGrokProtocol.header: id]
        }
    }

    func handle(_ request: URLRequest) -> Reply {
        seen.withLock { $0.append(request) }
        return reply(request)
    }

    static func plan(heavy: Bool) -> Data {
        let tier = heavy ? "SUBSCRIPTION_TIER_SUPER_GROK_PRO" : "SUBSCRIPTION_TIER_GROK_PRO"
        return Data(#"{"subscriptions":[{"tier":"\#(tier)","status":"SUBSCRIPTION_STATUS_ACTIVE","billingSystem":"BILLING_SYSTEM_LEGACY"}]}"#.utf8)
    }

    static func credits(_ used: Float) -> Data {
        func varint(_ value: UInt64) -> [UInt8] {
            var rest = value, out: [UInt8] = []
            while rest >= 0x80 { out.append(UInt8(rest & 0x7F) | 0x80); rest >>= 7 }
            return out + [UInt8(rest)]
        }
        func message(_ field: UInt8, _ body: [UInt8]) -> [UInt8] { [field << 3 | 2] + varint(UInt64(body.count)) + body }
        let start = UInt64(Date().timeIntervalSince1970) - 86_400
        let period = message(2, [0x08] + varint(start)) + message(3, [0x08] + varint(start + 7 * 86_400))
        let float = [0x0D] + (0..<4).map { UInt8(truncatingIfNeeded: used.bitPattern >> ($0 * 8)) }
        let body = message(1, float + message(8, period))
        return Data([0, 0, 0, 0, UInt8(body.count)] + body)
    }
}

private final class FakeGrokProtocol: URLProtocol {
    static let header = "X-Fake-Grok"
    static let servers = Mutex<[String: FakeGrok]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.header),
              let server = Self.servers.withLock({ $0[id] }), let url = request.url
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let reply = server.handle(request)
        var headers: [String: String] = [:]
        headers["Location"] = reply.location
        headers["grpc-status"] = reply.grpcStatus
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        if let location = reply.location.flatMap(URL.init(string:)) {
            var next = request
            next.url = location
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
