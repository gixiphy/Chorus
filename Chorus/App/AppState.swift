import AppKit
import ChorusCore
import Foundation
import MenuBarTidyKit
import Observation

/// App 的根狀態，只在 MainActor 上讀寫。
@MainActor
@Observable
final class AppState {
    let instance: InstanceConfig
    let settings: SettingsStore
    let displayManager: DisplayManager
    let audioManager: AudioDeviceManager
    /// 選單列圖示「調整當下才出現的數字」。
    let statusReadout = StatusReadoutController()
    let pairedPeers: PairedPeersStore
    let sessionManager: SyncSessionManager
    let pairing: PairingController
    let coordinator: ControlCoordinator
    let autoBrightness: AutoBrightnessController
    /// 所在地座標，只供時間排程算日出日落。
    let location: LocationProvider
    let diagram: DiagramStore
    let advisor: LightingAdvisor
    let mediaKeys: MediaKeyInterceptor
    let windowManager: WindowManager
    let virtualDriver: VirtualAudioDriverController
    let keepAwake: KeepAwakeController
    let emergencyRestore: EmergencyRestoreMonitor
    let displayConfiguration: DisplayConfigurationController
    let automation: AutomationExecutor
    let sceneStore: SceneStore
    /// 限時場景（B7）：套用場景 → 倒數 → 結束時原樣放回去。
    let focus: FocusSessionController
    /// 限時場景結束時的系統通知（B7-3）。預設關。
    let focusNotifier: any FocusNotifying
    /// 設定備份到 iCloud Drive（B8）。只寫不讀；預設關。
    let cloudBackup: CloudBackup
    /// 選單列的 AI 額度。預設關；開啟後可手動更新，CLI 收工後也會更新一次。
    let quota: QuotaStore
    let tapEngine: TapEngine
    let autoEq: AutoEqCatalog
    /// 可用的 AU effect 清單（AU-3；只掃描不實例化，永遠安全）。
    let auCatalog = AUEffectCatalog()
    /// 音訊調音顧問（EQ＋AU 推薦；沿用光環境顧問的引擎層）。
    let audioTuner: AudioTuningAdvisor
    let uiTranslator: UITranslator
    let alertVolume: AlertVolumeController
    let automationEvents: AutomationEventHub
    let automationServer: ControlHTTPServer
    /// 藍牙耳機電量（選單列＋選單內）。
    let headsetBattery: HeadsetBatteryMonitor
    // MARK: 系統狀態（REQ-20261124-2）
    let systemMonitorPreferences: SystemMonitorPreferences
    let fanTakeover: FanTakeoverController
    let systemMonitor: SystemMonitorStore
    let systemMonitorOneShot: SystemMonitorOneShot
    let systemMonitorStatusItem: SystemMonitorStatusItemController
    let menuBarClockPreferences: MenuBarClockPreferences
    let menuBarClockStatusItem: MenuBarClockStatusItemController
    let windowArrangementStatusItem: WindowArrangementStatusItemController
    let dockStatusItem: DockStatusItemController
    let menuBarTidy: MenuBarTidyController
    let menuBarTidyStatusItem: MenuBarTidyStatusItemController
    let menuBarExtrasInstaller: MenuBarExtrasInstaller
    let systemSummaryResponder: SystemSummaryResponder
    let peerSystemSummaries: PeerSystemSummaryStore
    /// Shared Carbon hotkey dispatcher (window + Dock).
    let hotKeyCenter: HotKeyCenter
    /// Shared on-screen display for media keys and Dock shortcuts.
    let keyOSD: KeyOSDController
    /// Dock catalog + hotkey overlay entries.
    let dockCoordinator: DockCoordinator
    /// Hotkey Dock overlay (⌃⌥⇧D by default).
    let dockOverlayController: DockOverlayController
    /// Settings sheet request from menu / status items / panels.
    var openDockSettingsRequested = false
    var openGeneralSettingsRequested = false
    var openDateTimeSettingsRequested = false
    var openSystemMonitorSettingsRequested = false
    var openWindowArrangementSettingsRequested = false
    /// Formal settings TabView selection — deep links write here before showSettingsWindow.
    var settingsSelectedTab: SettingsTab = .general
    /// Tab observed at the moment `presentSettingsWindow()` starts — write-after-present fails tests.
    private(set) var settingsTabAtPresentForTesting: SettingsTab?
    /// Registered from SwiftUI `@Environment(\.openSettings)` — preferred over showSettingsWindow:.
    /// Only `OpenSettingsRegistrar` / `registerOpenSettingsFromEnvironment` may set this for
    /// deep-link tests; direct assignment leaves `openSettingsSource` as `.none`.
    private(set) var openSettingsAction: (() -> Void)?
    /// Provenance of `openSettingsAction` — environment registration vs unset.
    private(set) var openSettingsSource: OpenSettingsSource = .none
    /// Incremented each time the registered environment action actually runs.
    private(set) var openSettingsInvocationCount = 0

    enum OpenSettingsSource: Equatable {
        case none
        case swiftUIEnvironment
    }

    /// Only path that marks the action as coming from SwiftUI `openSettings`.
    func registerOpenSettingsFromEnvironment(_ action: @escaping () -> Void) {
        openSettingsAction = { [weak self] in
            self?.openSettingsInvocationCount += 1
            action()
        }
        openSettingsSource = .swiftUIEnvironment
    }

    /// Open Settings and select the Dock tab (Dock entry points).
    func openDockSettings() {
        settingsSelectedTab = .dock
        openDockSettingsRequested = true
        presentSettingsWindow()
    }

    /// Open Settings and select 系統狀態 (monitor panel / status item).
    func openSystemMonitorSettings() {
        settingsSelectedTab = .systemMonitor
        openSystemMonitorSettingsRequested = true
        presentSettingsWindow()
    }

    /// Open Settings and select 一般.
    func openGeneralSettings() {
        settingsSelectedTab = .general
        openGeneralSettingsRequested = true
        presentSettingsWindow()
    }

    /// Open Settings and select 日期與時間 (calendar footer / clock settings).
    func openDateTimeSettings() {
        settingsSelectedTab = .dateTime
        openDateTimeSettingsRequested = true
        presentSettingsWindow()
    }

    /// Open Settings and select 視窗排列 (dedicated status-item settings link).
    func openWindowArrangementSettings() {
        settingsSelectedTab = .windowArrangement
        openWindowArrangementSettingsRequested = true
        presentSettingsWindow()
    }

    private func presentSettingsWindow() {
        // Capture before any showSettingsWindow side effect — tests lock write-before-present.
        settingsTabAtPresentForTesting = settingsSelectedTab
        NSApp.activate(ignoringOtherApps: true)
        if openSettingsSource == .swiftUIEnvironment, let openSettingsAction {
            openSettingsAction()
        } else {
            DiagnosticLog.shared.write(
                level: .info,
                category: "settings",
                message: "openSettingsAction nil; falling back to selector"
            )
            if #available(macOS 14.0, *) {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } else {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
            }
        }
        NSApp.windows
            .first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }?
            .makeKeyAndOrderFront(nil)
    }

    init(instance: InstanceConfig = .current) {
        // 最先開：啟動本身（列舉、iCloud Drive 探測）的停頓也要量得到
        #if DEBUG
        FaultRegistry.shared.configure(arguments: ProcessInfo.processInfo.arguments)
        #endif
        MainLoopWatchdog.shared.start()
        MemoryPressureMonitor.shared.start()
        // 哨兵要在任何可能 crash 的初始化之前寫下；MetricKit 訂閱與 .ips 掃描在背景
        CrashReportCollector.shared.start()
        // 每一步之後打點：選單出來之前主執行緒花在哪裡（Batch F）
        var timeline = StartupTimeline()
        self.instance = instance
        let settings = SettingsStore(defaults: instance.defaults)
        self.settings = settings
        timeline.mark("settings")
        // 使用者自翻的介面語言要在**任何 View 建立前**掛上 Bundle.main
        let translationStore = UITranslationStore(
            directory: UITranslationStore.defaultDirectory(instance: instance, environment: ProcessInfo.processInfo.environment)
        )
        // 這個行程實際跑的語言：覆蓋掛上了就是自翻語言，否則是使用者選的內建語言
        // （靠 AppleLanguages 生效，選定時就寫好了）或跟隨系統。設定頁靠它判斷要不要重啟。
        UITranslator.runningSelection = settings.builtinLanguage.map { .builtin($0) } ?? .system
        if let language = settings.uiTranslationLanguage {
            if translationStore.installOverride(language: language) {
                UITranslator.runningSelection = .translated(language)
                ChorusLog.app.notice("介面翻譯覆蓋已掛上：\(language)")
            } else {
                ChorusLog.app.notice("介面翻譯 \(language) 的檔不在，退回內建語言")
            }
        }
        // 實際生效的介面語言：內建語言選了什麼靠 AppleLanguages，Foundation 早在
        // 這行之前就決定完了，log 出來才有辦法對照使用者選的是什麼。
        ChorusLog.app.notice(
            "介面語言：\(Bundle.main.preferredLocalizations.first ?? "?")"
                + "（選定 \(settings.uiTranslationLanguage ?? settings.builtinLanguage ?? "跟隨系統")）"
        )
        timeline.mark("translationOverride")
        displayManager = DisplayManager(settings: settings)
        timeline.mark("displayManager")
        audioManager = AudioDeviceManager(settings: settings, displayManager: displayManager)
        timeline.mark("audioManager")
        pairedPeers = PairedPeersStore(
            defaults: instance.defaults,
            keychain: KeychainStore(service: instance.keychainService)
        )
        sessionManager = SyncSessionManager(instance: instance, pairedPeers: pairedPeers)
        timeline.mark("pairedPeers+sync")
        pairing = PairingController(instance: instance, pairedPeers: pairedPeers, sessionManager: sessionManager)
        coordinator = ControlCoordinator(
            localPeerID: instance.peerID,
            settings: settings,
            sessionManager: sessionManager,
            displayManager: displayManager,
            audioManager: audioManager
        )
        coordinator.pairedPeers = pairedPeers
        timeline.mark("coordinator")
        let sensor = AmbientLightSensorClient(fakeALS: instance.fakeALS, disabled: instance.disableALS)
        location = LocationProvider(settings: settings)
        autoBrightness = AutoBrightnessController(
            localPeerID: instance.peerID,
            settings: settings,
            displayManager: displayManager,
            sensor: sensor,
            location: location
        )
        timeline.mark("ambient")
        diagram = DiagramStore(instance: instance)
        advisor = LightingAdvisor(
            instance: instance,
            settings: settings,
            displayManager: displayManager,
            pairedPeers: pairedPeers,
            autoBrightness: autoBrightness,
            coordinator: coordinator,
            diagram: diagram
        )

        timeline.mark("advisor")
        // 能力（含 "als"）要在 sessionManager.start() 之前設定，Bonjour TXT 與 hello 才帶得到
        var capabilities = [
            "display", "audio", "displayModes.v1",
            ControlCoordinator.deviceDirectoryCapability,
            SystemSummary.capability,
        ]
        if sensor.isAvailable { capabilities.append("als") }
        // HDR 寫入未驗證前不宣告 displayHDR.v1；狀態仍可在本機 UI 顯示
        sessionManager.localCapabilities = capabilities
        pairing.localCapabilities = capabilities

        let keyOSD = KeyOSDController()
        self.keyOSD = keyOSD
        let hotKeyCenter = HotKeyCenter()
        self.hotKeyCenter = hotKeyCenter
        mediaKeys = MediaKeyInterceptor(
            settings: settings,
            displayManager: displayManager,
            audioManager: audioManager,
            osd: keyOSD
        )
        windowManager = WindowManager(settings: settings)
        windowManager.attachHotKeyCenter(hotKeyCenter)

        let dockCoordinator = DockCoordinator(
            settings: settings.dock,
            menuBarTidySettingsStore: settings
        )
        self.dockCoordinator = dockCoordinator
        let sharedKeyOSD = keyOSD
        let overlayPresenter = DockOverlayPanelPresenter()
        let dockOverlay = DockOverlayController(
            center: hotKeyCenter,
            presenter: overlayPresenter,
            fnTriggerInstaller: CarbonDockOverlayFnTriggerInstaller(),
            entriesProvider: { [weak dockCoordinator] in
                guard let dockCoordinator else { return ([], 0) }
                dockCoordinator.reloadCatalog()
                return (dockCoordinator.overlayEntries, dockCoordinator.catalog.snapshot.version)
            },
            perform: { [weak dockCoordinator] entry in
                guard let dockCoordinator else { return .failed }
                return await dockCoordinator.perform(entry)
            },
            notice: { title in
                sharedKeyOSD.show(icon: "exclamationmark.triangle", level: nil, title: title)
            },
            resultLabel: { Self.dockResultLabel($0) }
        )
        self.dockOverlayController = dockOverlay
        dockCoordinator.attach(overlayController: dockOverlay)
        dockCoordinator.onSettingsChange = { newSettings in
            settings.dock = newSettings
        }
        dockCoordinator.isPrimaryInstance = (instance.name == nil)
        AppStateRegistry.dockCoordinator = dockCoordinator
        _ = dockCoordinator.catalog.reload()
        dockOverlay.apply(
            settings: dockCoordinator.settings,
            isPrimaryInstance: dockCoordinator.isPrimaryInstance
        )
        dockCoordinator.reconcile()

        timeline.mark("mediaKeys")
        virtualDriver = VirtualAudioDriverController()
        audioManager.virtualDriver = virtualDriver

        keepAwake = KeepAwakeController(settings: settings, displayManager: displayManager)
        emergencyRestore = EmergencyRestoreMonitor(displayManager: displayManager)
        displayConfiguration = DisplayConfigurationController(displayManager: displayManager)

        timeline.mark("keepAwake")
        displayManager.autoController = autoBrightness
        displayManager.audioManager = audioManager
        displayManager.statusReadout = statusReadout
        audioManager.statusReadout = statusReadout
        displayManager.keepAwake = keepAwake
        displayManager.emergencyRestore = emergencyRestore
        displayManager.configurationController = displayConfiguration
        displayConfiguration.attach(displayManager: displayManager)
        AppStateRegistry.keepAwake = keepAwake
        coordinator.attachAutoController(autoBrightness)
        autoBrightness.coordinator = coordinator
        coordinator.attachKeepAwake(keepAwake)

        timeline.mark("wiring")
        let tapRegistry = AudioProcessRegistry()
        // PERF1-R6: no runtime XCTest switches in Release — Debug test-host skip at most.
        // Hosted ChorusAppTests share UserDefaults (audioTapsEnabled=true) and would
        // otherwise call CoreAudio beginProbe on the main thread during AppState.init,
        // wedging the runner before XCTest can connect (M2 host hang).
        #if DEBUG
        let underTestHost =
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        let tapBackend: any TapBackend
        if instance.fakeTaps || underTestHost {
            let fake = FakeTapBackend()
            TestSupport.fakeTapBackend = fake
            tapBackend = fake
        } else {
            tapBackend = CoreAudioTapBackend()
        }
        #else
        let underTestHost = false
        let tapBackend: any TapBackend = CoreAudioTapBackend()
        #endif

        // Menu-bar tidy must be created after underTestHost is known (fake backend under tests).
        let tidyBackend: (any AssertionBackend)?
        #if DEBUG
        if underTestHost {
            tidyBackend = MenuBarTidyTestAssertionBackend()
        } else {
            tidyBackend = nil
        }
        #else
        tidyBackend = nil
        #endif
        let menuBarTidyController = MenuBarTidyController(
            settings: settings,
            isPrimaryInstance: instance.name == nil,
            ownBundleID: Bundle.main.bundleIdentifier ?? "com.hermes.Chorus",
            backend: tidyBackend
        )
        #if DEBUG
        if underTestHost {
            menuBarTidyController.installLocationOKForTesting = true
            menuBarTidyController.accessibilityTrustedForTesting = true
            menuBarTidyController.privateAPIAvailableForTesting = true
            menuBarTidyController.clockTapOKForTesting = true
            menuBarTidyController.osSupportsForTesting = true
        }
        #endif
        self.menuBarTidy = menuBarTidyController
        AppStateRegistry.menuBarTidy = menuBarTidyController
        let tidyRouter = MenuBarTidyOverlayRouter(controller: menuBarTidyController)
        dockCoordinator.menuBarTidyRouter = tidyRouter
        overlayPresenter.hiddenMenuBarBundleIDs = { [weak menuBarTidyController] in
            guard let menuBarTidyController, menuBarTidyController.isHoldingAssertion else {
                return []
            }
            return menuBarTidyController.hiddenBundleIDs
        }
        menuBarTidyController.start()

        tapEngine = TapEngine(backend: tapBackend, registry: tapRegistry, settings: settings)
        timeline.mark("tapEngine")
        autoEq = AutoEqCatalog(instance: instance)
        timeline.mark("autoEq")
        alertVolume = AlertVolumeController()
        headsetBattery = HeadsetBatteryMonitor()
        audioManager.tapEngine = tapEngine
        tapEngine.stateChangedHandler = { [weak audioManager] in
            audioManager?.refreshBridges()
        }
        timeline.mark("alertVolume")
        headsetBattery.attach(audioManager: audioManager, settings: settings)
        timeline.mark("headsetBattery")
        systemMonitorPreferences = SystemMonitorPreferences(defaults: instance.defaults)
        fanTakeover = FanTakeoverController(preferences: systemMonitorPreferences)
        fanTakeover.start()
        if systemMonitorPreferences.fanTakeoverEnabled {
            let preferences = systemMonitorPreferences
            Task { await preferences.refreshFanTakeoverCapabilityIfNeeded() }
        }
        systemMonitor = SystemMonitorStore(
            preferences: systemMonitorPreferences,
            sampler: SystemMonitorSampler()
        )
        systemMonitorOneShot = SystemMonitorOneShot()
        systemSummaryResponder = SystemSummaryResponder(
            preferences: systemMonitorPreferences,
            oneShot: systemMonitorOneShot
        )
        peerSystemSummaries = PeerSystemSummaryStore()
        coordinator.attachSystemSummary(
            responder: systemSummaryResponder,
            store: peerSystemSummaries
        )
        systemMonitor.attachPeerSummaryRequester { [weak coordinator] in
            coordinator?.requestSystemSummaries()
        }
        // Controllers exist now; install() runs after every stored property is initialized.
        // Under the test host use RecordingStatusHosting so §7 Toggle tests can assert
        // item 3 create/remove without touching the real menu bar.
        let extras: MenuBarExtrasInstaller
        #if DEBUG
        if underTestHost {
            // Recording hosts for monitor/clock (offline Toggle locks).
            // Window arrangement uses a real NSStatusBarHosting so §O visibility
            // tests can assert button create/remove on the formal system bar.
            extras = MenuBarExtrasInstaller(
                windowArrangementHosting: NSStatusBarHosting()
            )
        } else {
            extras = MenuBarExtrasInstaller(sharedSystemBar: true)
        }
        #else
        extras = MenuBarExtrasInstaller(sharedSystemBar: true)
        #endif
        menuBarExtrasInstaller = extras
        systemMonitorStatusItem = extras.monitorController
        menuBarClockPreferences = MenuBarClockPreferences(defaults: instance.defaults)
        menuBarClockStatusItem = extras.clockController
        windowArrangementStatusItem = extras.windowArrangementController
        dockStatusItem = extras.dockController
        menuBarTidyStatusItem = extras.menuBarTidyController
        #if DEBUG
        if underTestHost {
            // Never present a real EventKit TCC sheet from the XCTest host.
            menuBarClockStatusItem.setEventsStoreForTesting(FakeMenuBarCalendarEventsStore())
        }
        #endif
        timeline.mark("systemMonitor")
        coordinator.tapEngine = tapEngine
        // 與光環境顧問共用同一份引擎 registry（設定頁只有一組引擎選擇）
        audioTuner = AudioTuningAdvisor(
            settings: settings,
            registry: advisor.registry,
            tapEngine: tapEngine,
            audioManager: audioManager,
            catalog: auCatalog
        )
        timeline.mark("audioTuner")
        uiTranslator = UITranslator(
            store: translationStore, settings: settings, registry: advisor.registry,
            languageDefaults: UITranslator.languageDefaults(
                instance: instance, environment: ProcessInfo.processInfo.environment
            )
        )

        timeline.mark("uiTranslator")
        sceneStore = SceneStore(defaults: instance.defaults)
        automation = AutomationExecutor(
            settings: settings,
            displayManager: displayManager,
            audioManager: audioManager,
            tapEngine: tapEngine,
            alertVolume: alertVolume,
            autoBrightness: autoBrightness,
            keepAwake: keepAwake,
            coordinator: coordinator,
            pairedPeers: pairedPeers,
            sessionManager: sessionManager,
            scenes: sceneStore,
            displayConfiguration: displayConfiguration
        )
        automation.windowManager = windowManager

        timeline.mark("automation")
        focus = FocusSessionController(settings: settings, executor: automation, scenes: sceneStore)
        AppStateRegistry.focus = focus
        automation.focus = focus
        focusNotifier = FocusNotifier()
        focus.notifier = focusNotifier
        AppStateRegistry.sceneTriggers = SceneTriggerController(focus: focus)
        // peer 連上就補送欠它的跨機還原（B7-4）
        coordinator.peerConnectedHandler = { _ in
            MainActor.assumeIsolated { AppStateRegistry.focus?.retryPendingRestores() }
        }

        timeline.mark("focus")
        cloudBackup = CloudBackup(
            files: CloudBackupFiles(
                // `--cloud-root` 是 E2E 的覆寫：同機雙實例不該把東西寫進
                // 使用者真的 iCloud Drive
                location: instance.cloudRoot.map { .fixed(URL(fileURLWithPath: $0)) } ?? .iCloudDrive,
                deviceName: instance.deviceDisplayName,
                deviceID: instance.peerID
            ),
            settings: settings,
            scenes: sceneStore
        )
        AppStateRegistry.cloudBackup = cloudBackup
        let quotaRegistry = advisor.registry
        quota = QuotaStore(
            settings: settings,
            defaults: instance.defaults,
            keys: QuotaKeyStorage(keychain: KeychainStore(service: instance.keychainService)),
            files: CloudBackupFiles(
                location: instance.cloudRoot.map { .fixed(URL(fileURLWithPath: $0)) } ?? .iCloudDrive,
                deviceName: instance.deviceDisplayName,
                deviceID: instance.peerID
            ),
            active: !underTestHost,
            fetch: { await QuotaFetcher.live().fetchAll(QuotaFetcher.targets(from: quotaRegistry)) }
        )

        timeline.mark("cloudBackup")
        automationEvents = AutomationEventHub()
        automationServer = ControlHTTPServer(
            settings: settings,
            keychain: KeychainStore(service: instance.keychainService),
            executor: automation,
            events: automationEvents,
            scenes: sceneStore
        )
        coordinator.automationEvents = automationEvents
        displayManager.automationEvents = automationEvents
        focus.events = automationEvents

        timeline.mark("automationServer")
        automationServer.systemStats = { [weak self] in
            await self?.systemStatsResponse() ?? AutomationHTTPTransport.Handlers.systemStatsUnavailable
        }
        // C09 keepawake handlers — C08 接上租約與 Fi A4 clearLeases。
        let keepAwakeController = keepAwake
        automationServer.setKeepAwakeHandlers(
            hold: { [weak keepAwakeController] body in
                keepAwakeController?.handleKeepAwakeHold(body: body)
                    ?? AutomationHTTPTransport.Handlers.keepAwakeUnavailable
            },
            release: { [weak keepAwakeController] body in
                keepAwakeController?.handleKeepAwakeRelease(body: body)
                    ?? AutomationHTTPTransport.Handlers.keepAwakeUnavailable
            },
            status: { [weak keepAwakeController] in
                keepAwakeController?.handleKeepAwakeStatus()
                    ?? AutomationHTTPTransport.Handlers.keepAwakeUnavailable
            },
            clearLeases: { [weak keepAwakeController] in
                keepAwakeController?.clearKeepAwakeLeases()
            }
        )
        // 匯入後讓 keep-awake 模式即時跟上（restore 原本只在啟動跑一次）
        cloudBackup.onImported = { [weak keepAwakeController] in
            keepAwakeController?.syncModeWithSettings()
        }
        // 綁定型模式跨重啟保留：螢幕 > App > Agent > 負載
        keepAwake.restoreSavedMode()
        // §6.6：殘留偵測在 restore 之後；選項關閉仍允許只讀 probe。
        if !underTestHost {
            Task { @MainActor [weak keepAwakeController] in
                await keepAwakeController?.lidGuard.detectLeftover()
            }
        }

        timeline.mark("keepAwakeRestore")
        displayManager.start()
        timeline.mark("display.start")
        audioManager.start()
        timeline.mark("audio.start")
        // PERF1-R6 / PERF-1: Debug test host must not block on Keychain/securityd during
        // SyncSessionManager.start (SecItemCopyMatching can wedge the runner).
        if !underTestHost {
            sessionManager.start()
        }
        timeline.mark("sync.start")
        autoBrightness.start()
        timeline.mark("ambient.start")
        mediaKeys.updateActivation()
        timeline.mark("mediaKeys.start")
        windowManager.updateActivation()
        timeline.mark("windowManager.start")
        virtualDriver.refreshStatus()
        timeline.mark("virtualDriver.refresh")
        // init 尾段才捕捉得到 self；報告在請求進來時才組，這裡只是接上來源
        automationServer.setDoctorSource { [weak self] in
            self.map { DoctorInputsCollector.report(appState: $0) }
        }
        // Debug test host: skip ControlHTTPServer keychain token read.
        if !underTestHost {
            automationServer.updateActivation()
        }
        timeline.mark("automationServer.start")
        // Test host already uses FakeTapBackend; still skip start so a future
        // accidental CoreAudio backend cannot wedge XCTest connection again.
        if !underTestHost {
            tapEngine.start()
        }
        timeline.mark("taps.start")
        // 上次沒正常結束時把限時場景接回來。**要等列舉完**——顯示器與音訊
        // 裝置還沒到齊時還原會誤判「裝置已不在」，所以是延後的，不在這裡直接跑
        focus.scheduleResume()
        if !underTestHost {
            AppStateRegistry.sceneTriggers?.startCalendar(
                store: menuBarClockStatusItem.eventsStore, defaults: instance.defaults
            )
        }
        timeline.mark("focus.resume")
        // Test host shares UserDefaults with the installed app; cloudBackupEnabled can
        // already be true. Starting the minute tick here races XCTest (updateActivation
        // → tick → snapshot) and can abort the host mid-suite. Same skip as tap/automation.
        if !underTestHost {
            cloudBackup.updateActivation()
            quota.follow(keepAwake.sourceHub)
            quota.updateActivation()
        }
        timeline.mark("cloudBackup.start")

        // Menu-bar extras: monitor, clock, window arrangement.
        // Chorus MenuBarExtra stays 1st (no window-arrangement section there).
        menuBarExtrasInstaller.install(
            store: systemMonitor,
            preferences: systemMonitorPreferences,
            peerProvider: { [weak self] in
                guard let self else { return [] }
                let names = Dictionary(
                    uniqueKeysWithValues: self.pairedPeers.peers.map { ($0.peerID, $0.deviceName) }
                )
                return self.peerSystemSummaries.active.map { entry in
                    (
                        peerID: entry.peerID,
                        deviceName: names[entry.peerID] ?? entry.peerID,
                        summary: entry.summary,
                        ageSeconds: entry.ageSeconds
                    )
                }
            },
            onOpenSystemMonitorSettings: { [weak self] in
                self?.openSystemMonitorSettings()
            },
            clockPreferences: menuBarClockPreferences,
            onOpenGeneralSettings: { [weak self] in
                self?.openDateTimeSettings()
            },
            appState: self,
            settings: settings,
            onOpenWindowArrangementSettings: { [weak self] in
                self?.openWindowArrangementSettings()
            }
        )
        timeline.finish()
        let info = Bundle.main.infoDictionary
        ChorusLog.app.notice(
            "啟動 \(info?["CFBundleShortVersionString"] ?? "?") (build \(info?["CFBundleVersion"] ?? "?")) "
            + "instance=\(instance.name ?? "default") macOS \(ProcessInfo.processInfo.operatingSystemVersionString) "
            + "log=\(DiagnosticLog.shared.fileURL.path)"
        )
    }

    private static func dockResultLabel(_ result: DockActionResult) -> String {
        switch result {
        case .launched: String(localized: "已啟動")
        case .activated: String(localized: "已啟用")
        case .unavailable: String(localized: "無法使用")
        case .failed: String(localized: "失敗")
        case .menuBarNotDrawn: "選單列圖示沒有出現"
        case .menuBarNoResponse: "某 App 沒有回應"
        case .menuBarNoRoom: "選單列沒有空間"
        case .menuBarBusy: "選單列整理忙碌中"
        }
    }
}

#if DEBUG
/// Fake assertion backend for the XCTest host — never dlopens MenuBarClientCore.
@MainActor
final class MenuBarTidyTestAssertionBackend: AssertionBackend {
    var isAvailable = true
    private(set) var activations = 0

    func activate(allowing bundleIDs: [String], reply: @escaping @Sendable (String?) -> Void) -> AnyObject? {
        activations += 1
        let token = NSObject()
        reply(nil)
        return token
    }

    func invalidate(_ assertion: AnyObject?) {}
}
#endif
