import AppKit
import ChorusCore
import Foundation
import Security
import SwiftUI
import Testing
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
        let keys: Set<String> = Set(["v", "key", "services", "at", "windows", "kind", "used", "resets", "account"])
            .union(QuotaService.fetchable.map(\.rawValue))
        let kinds = Set(QuotaWindowKind.allCases.map(\.rawValue))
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
        let store = QuotaStore(settings: settings, defaults: defaults, keys: QuotaKeyStorage(keychain: keychain),
                               files: CloudBackupFiles(location: .fixed(root), deviceName: "Test", deviceID: UUID().uuidString)) {
            await QuotaFetcher(timeout: .seconds(10)).fetchAll(QuotaFetcher.targets(from: registry))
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
        #expect(store.readings[.heavy] == nil)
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
    }
}
