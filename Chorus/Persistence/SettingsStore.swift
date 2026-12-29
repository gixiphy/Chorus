import ChorusCore
import Foundation
import Observation

/// App 設定，存在該 instance 的 UserDefaults suite。
/// 顯示器相關設定以 display UUID 為 key（display ID 重開機會變、UUID 穩定）。
@MainActor
@Observable
final class SettingsStore {
    private let defaults: UserDefaults

    /// 拖桿路徑（音量／亮度／逐 App 表／EQ）的持久化去抖。這些值在拖動
    /// 時每秒寫 30–60 次，逐筆 JSON encode ＋ XPC 給 cfprefsd 是純浪費
    /// ——記憶體裡的值才是權威，defaults 只要拿到尾端那筆。App 被殺
    /// 最多丟半秒的滑桿位置，這些鍵都只是「上次的值」，可以承受。
    @ObservationIgnored private var pendingPersists: [String: Task<Void, Never>] = [:]
    private func persistDebounced(_ key: String, _ write: @escaping @MainActor () -> Void) {
        pendingPersists[key]?.cancel()
        pendingPersists[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            write()
            self?.pendingPersists[key] = nil
        }
    }

    private enum Key {
        static let forceSoftwareDimming = "chorus.display.forceSoftwareDimming"
        static let subZeroDimming = "chorus.display.subZeroDimming"
        static let disableDDCRead = "chorus.display.disableDDCRead"
        static let lastBrightness = "chorus.display.lastBrightness"
        static let modePreferences = "chorus.display.modePreferences"
        static let lastVolume = "chorus.audio.lastVolume"
        static let syncBrightness = "chorus.sync.brightness"
        static let syncVolume = "chorus.sync.volume"
        static let autoBrightness = "chorus.ambient.autoBrightness"
        static let ambientExcludedDisplays = "chorus.ambient.excludedDisplays"
        static let ambientCurve = "chorus.ambient.curve"
        static let ambientDisplayOffsets = "chorus.ambient.displayOffsets"
        static let ambientDeviceOffset = "chorus.ambient.deviceOffset"
        static let ambientScheduleEnabled = "chorus.ambient.scheduleEnabled"
        static let ambientSchedule = "chorus.ambient.schedule"
        static let ambientLocation = "chorus.ambient.location"
        static let hiddenAudioDevices = "chorus.audio.hiddenDevices"
        static let mediaKeyCapture = "chorus.mediaKeys.enabled"
        static let showHeadsetBatteryInMenuBar = "chorus.audio.showHeadsetBatteryInMenuBar"
        static let audioBridgeDisabled = "chorus.audio.bridgeDisabled"
        static let peerKnownControls = "chorus.peer.knownControls"
        static let advisorEngineID = "chorus.advisor.engineID"
        static let advisorCustomPaths = "chorus.advisor.customPaths"
        static let advisorConfirmed = "chorus.advisor.confirmed"
        static let advisorDisabledEngines = "chorus.advisor.disabledEngines"
        static let audioTaps = "chorus.audio.tapsEnabled"
        static let appAudio = "chorus.audio.appSettings"
        static let excludedApps = "chorus.audio.excludedApps"
        static let excludedDevices = "chorus.audio.excludedDevices"
        static let deviceBalance = "chorus.audio.deviceBalance"
        static let softwareVolume = "chorus.audio.softwareVolumeDevices"
        static let deviceEQ = "chorus.audio.deviceEQ"
        static let deviceEffects = "chorus.audio.deviceEffects"
        static let effectQuarantine = "chorus.audio.effectQuarantine"
        static let effectPendingLoad = "chorus.audio.effectPendingLoad"
        static let outputPriority = "chorus.audio.outputPriority"
        static let keepAwakeSystemSleep = "chorus.keepAwake.preventSystemSleep"
        static let keepAwakeDisplayUUID = "chorus.keepAwake.displayUUID"
        static let keepAwakeAppBundleID = "chorus.keepAwake.appBundleID"
        static let keepAwakeAgentMode = "chorus.keepAwake.agentMode"
        static let keepAwakeSystemLoadMode = "chorus.keepAwake.systemLoadMode"
        static let keepAwakeSystemLoadConfiguration = "chorus.keepAwake.systemLoadConfiguration"
        static let keepAwakeProcessDetection = "chorus.keepAwake.processDetection"
        static let keepAwakeCustomProcessNames = "chorus.keepAwake.customProcessNames"
        static let keepAwakeBatteryFloor = "chorus.keepAwake.batteryFloor"
        static let keepAwakeAgentIdleBlankEnabled = "chorus.keepAwake.agentIdleBlank"
        static let keepAwakeAgentIdleMinutes = "chorus.keepAwake.agentIdleMinutes"
        // §8.1 lid keep-awake (C08)
        static let keepAwakeLidGuard = "chorus.keepAwake.lidGuard"
        static let keepAwakeOrcaEnabled = "chorus.keepAwake.orcaEnabled"
        static let keepAwakeOrcaCountsPermission = "chorus.keepAwake.orcaCountsPermission"
        static let keepAwakeOrcaCLIPath = "chorus.keepAwake.orcaCLIPath"
        static let keepAwakeDesktopAgentsEnabled = "chorus.keepAwake.desktopAgentsEnabled"
        static let keepAwakeGrokBotEnabled = "chorus.keepAwake.grokBotEnabled"
        static let virtualTargetUID = "chorus.audio.virtualTargetUID"
        static let automationServer = "chorus.automation.serverEnabled"
        static let automationPort = "chorus.automation.serverPort"
        static let focusSession = "chorus.focus.session"
        static let focusLastDuration = "chorus.focus.lastDuration"
        static let focusNotifyOnEnd = "chorus.focus.notifyOnEnd"
        static let focusPendingRestores = "chorus.focus.pendingPeerRestores"
        static let cloudBackup = "chorus.cloud.backupEnabled"
        static let quotaEnabled = "chorus.quota.enabled"
        static let quotaDisplayMode = "chorus.quota.displayMode"
        static let uiTranslationLanguage = "chorus.ui.translationLanguage"
        static let builtinLanguage = "chorus.ui.builtinLanguage"
        static let windowArrangementEnabled = "chorus.windowArrangement.enabled"
        static let windowArrangementStatusItemVisible = "chorus.windowArrangement.statusItemVisible"
        static let menuBarTidyEnabled = "chorus.menuBarTidy.enabled"
        static let menuBarTidyStatusItemVisible = "chorus.menuBarTidy.statusItemVisible"
        static let menuBarTidyHiddenBundleIDs = "chorus.menuBarTidy.hiddenBundleIDs"
        static let menuBarTidyKnownBundleIDs = "chorus.menuBarTidy.knownBundleIDs"
        static let menuBarTidyIconlessBundleIDs = "chorus.menuBarTidy.iconlessBundleIDs"
        static let menuBarTidyMenuBarIconBundleIDs = "chorus.menuBarTidy.menuBarIconBundleIDs"
        static let menuBarTidyPressMethods = "chorus.menuBarTidy.pressMethods"
        static let windowArrangementGap = "chorus.windowArrangement.gap"
        static let windowArrangementDragEnabled = "chorus.windowArrangement.dragEnabled"
        static let windowArrangementExcludedBundleIDs = "chorus.windowArrangement.excludedBundleIDs"
        static let windowArrangementSplitDisplays = "chorus.windowArrangement.splitDisplays"
        static let windowArrangementTemplatesByDisplay = "chorus.windowArrangement.templatesByDisplay"
        static let windowArrangementSnapCycle = "chorus.windowArrangement.snapCycle"
        static let windowArrangementShortcuts = "chorus.windowArrangement.shortcuts"
        static let windowArrangementShortcutsBuild = "chorus.windowArrangement.shortcutsBuild"
        static let volumeModes = "chorus.audio.volumeModes"
        static let dockOverlayEnabled = DockSettingsCoding.overlayEnabledKey
        static let dockOverlayHotKey = DockSettingsCoding.overlayHotKeyKey
        static let dockOverlayCapturesMediaKeys = DockSettingsCoding.overlayCapturesMediaKeysKey
        static let remoteBrightnessEnabled = "chorus.remote.brightnessEnabled"
        static let remoteVolumeEnabled = "chorus.remote.volumeEnabled"
        static let remoteEndpointNames = "chorus.remote.endpointNames"
        static let remoteDisplayOffsets = "chorus.remote.displayOffsets"
    }

    /// 跨機同步亮度（雙向：不廣播自己的變更、也不套用收到的）。
    var syncBrightnessEnabled: Bool {
        didSet { defaults.set(syncBrightnessEnabled, forKey: Key.syncBrightness) }
    }

    /// 跨機同步音量／靜音。
    var syncVolumeEnabled: Bool {
        didSet { defaults.set(syncVolumeEnabled, forKey: Key.syncVolume) }
    }

    /// 強制軟體調光的顯示器 UUID。
    var forceSoftwareDimming: Set<String> {
        didSet { defaults.set(Array(forceSoftwareDimming), forKey: Key.forceSoftwareDimming) }
    }

    /// Sub-zero dimming 的顯示器 UUID：滑桿下段先讓硬體亮度到底、
    /// 再以 gamma 繼續變暗（外接螢幕的硬體 0 常常還是很亮）。
    var subZeroDimming: Set<String> {
        didSet { defaults.set(Array(subZeroDimming), forKey: Key.subZeroDimming) }
    }

    /// 停用 DDC read 的顯示器 UUID（部分螢幕 read 會失敗或造成閃爍）。
    var disableDDCRead: Set<String> {
        didSet { defaults.set(Array(disableDDCRead), forKey: Key.disableDDCRead) }
    }

    /// 各顯示器最後設定的亮度（UUID → 0–1），重啟後作為初始值。
    private var lastBrightness: [String: Double] {
        didSet {
            persistDebounced(Key.lastBrightness) { [weak self] in
                guard let self else { return }
                self.defaults.set(self.lastBrightness, forKey: Key.lastBrightness)
            }
        }
    }

    /// 顯示模式偏好（UUID → preference）。不自動套用；需明確選項才 applyOnReconnect。
    var displayModePreferences: [String: DisplayModePreference] {
        didSet {
            persistDebounced(Key.modePreferences) { [weak self] in
                guard let self else { return }
                if let data = try? JSONEncoder().encode(self.displayModePreferences) {
                    self.defaults.set(data, forKey: Key.modePreferences)
                }
            }
        }
    }

    /// 各音訊裝置最後設定的音量（device UID → 0–1）；DDC 橋接裝置讀不到現值時用。
    private var lastVolume: [String: Double] {
        didSet {
            persistDebounced(Key.lastVolume) { [weak self] in
                guard let self else { return }
                self.defaults.set(self.lastVolume, forKey: Key.lastVolume)
            }
        }
    }

    /// 自動亮度（環境光感器驅動）總開關。
    var autoBrightnessEnabled: Bool {
        didSet { defaults.set(autoBrightnessEnabled, forKey: Key.autoBrightness) }
    }

    /// 不參與自動亮度的顯示器 UUID。
    var ambientExcludedDisplays: Set<String> {
        didSet { defaults.set(Array(ambientExcludedDisplays), forKey: Key.ambientExcludedDisplays) }
    }

    /// lux → 亮度曲線參數。
    var ambientCurve: AmbientCurve {
        didSet {
            if let data = try? JSONEncoder().encode(ambientCurve) {
                defaults.set(data, forKey: Key.ambientCurve)
            }
        }
    }

    /// 各顯示器的亮度差異值（UUID → -0.5…+0.5），疊加在環境基準之上。
    /// 自動模式下手動調整會「學」進這裡（配置圖也編輯同一份）。
    var ambientDisplayOffsets: [String: Double] {
        didSet { defaults.set(ambientDisplayOffsets, forKey: Key.ambientDisplayOffsets) }
    }

    /// 整機亮度差異值（-0.5…+0.5），peer 可經配置圖遠端調整。
    var ambientDeviceOffset: Double {
        didSet { defaults.set(ambientDeviceOffset, forKey: Key.ambientDeviceOffset) }
    }

    /// 無本機感器且無 peer 回報時，是否改依時間排程估計環境光（最低位階的兜底）。
    var ambientScheduleEnabled: Bool {
        didSet { defaults.set(ambientScheduleEnabled, forKey: Key.ambientScheduleEnabled) }
    }

    /// 時間排程的參數（日夜 lux、天亮天黑時間）。
    var ambientSchedule: AmbientSchedule {
        didSet {
            if let data = try? JSONEncoder().encode(ambientSchedule) {
                defaults.set(data, forKey: Key.ambientSchedule)
            }
        }
    }

    /// 最後一次定位 [緯度, 經度]，只給日出日落計算用；綁機、不進備份。
    var ambientLocation: [Double]? {
        didSet {
            if let ambientLocation {
                defaults.set(ambientLocation, forKey: Key.ambientLocation)
            } else {
                defaults.removeObject(forKey: Key.ambientLocation)
            }
        }
    }

    /// 選單列不顯示的音訊裝置 UID（虛擬裝置如 Teams Audio 等）。
    /// 僅影響清單顯示；成為預設輸出時仍會顯示。
    var hiddenAudioDevices: Set<String> {
        didSet { defaults.set(Array(hiddenAudioDevices), forKey: Key.hiddenAudioDevices) }
    }

    /// 使用者標記「螢幕不支援 DDC 音量」的音訊裝置 UID：不再嘗試橋接，
    /// 滑桿誠實地停用（實測 Q34E2G5 亮度支援 0x10 但音量 0x62 寫讀皆不通）。
    var audioBridgeDisabled: Set<String> {
        didSet { defaults.set(Array(audioBridgeDisabled), forKey: Key.audioBridgeDisabled) }
    }

    /// 媒體鍵接管（需輔助使用權限，預設關閉）。只在 macOS 原生處理走不通的
    /// 情境接手：螢幕喇叭音量鍵、無內建螢幕機器的亮度鍵。
    var mediaKeyCaptureEnabled: Bool {
        didSet { defaults.set(mediaKeyCaptureEnabled, forKey: Key.mediaKeyCapture) }
    }

    /// 選單列圖示旁常駐顯示藍牙耳機電量。預設開；關掉後選單內仍會顯示。
    var showHeadsetBatteryInMenuBar: Bool {
        didSet { defaults.set(showHeadsetBatteryInMenuBar, forKey: Key.showHeadsetBatteryInMenuBar) }
    }

    /// 視窗排列總開關（預設關；需輔助使用權限）。
    var windowArrangementEnabled: Bool {
        didSet { defaults.set(windowArrangementEnabled, forKey: Key.windowArrangementEnabled) }
    }

    /// 是否在選單列顯示視窗排列圖示（預設顯示）。
    var windowArrangementStatusItemVisible: Bool {
        didSet {
            defaults.set(
                windowArrangementStatusItemVisible,
                forKey: Key.windowArrangementStatusItemVisible
            )
        }
    }

    /// 半屏快捷鍵循環 ½→⅔→⅓。預設開啟；關閉後快捷鍵永遠是 ½。
    var windowArrangementSnapCycleEnabled: Bool {
        didSet { defaults.set(windowArrangementSnapCycleEnabled, forKey: Key.windowArrangementSnapCycle) }
    }

    /// 選單列整理總開關（預設關）。
    var menuBarTidyEnabled: Bool {
        didSet { defaults.set(menuBarTidyEnabled, forKey: Key.menuBarTidyEnabled) }
    }

    /// 是否在選單列顯示『選單列整理』圖示（預設顯示）。
    var menuBarTidyStatusItemVisible: Bool {
        didSet {
            defaults.set(menuBarTidyStatusItemVisible, forKey: Key.menuBarTidyStatusItemVisible)
        }
    }

    /// 使用者選擇隱藏的 App bundle ID（已過濾自己與 com.apple.*）。
    var menuBarTidyHiddenBundleIDs: [String] {
        didSet {
            defaults.set(
                Self.sanitizedMenuBarTidyBundleIDs(menuBarTidyHiddenBundleIDs),
                forKey: Key.menuBarTidyHiddenBundleIDs
            )
        }
    }

    /// 曾見過的 App bundle ID（只增不減）。
    var menuBarTidyKnownBundleIDs: [String] {
        didSet {
            defaults.set(menuBarTidyKnownBundleIDs, forKey: Key.menuBarTidyKnownBundleIDs)
        }
    }

    /// 確認沒有選單列圖示的 App。
    var menuBarTidyIconlessBundleIDs: [String] {
        didSet {
            defaults.set(menuBarTidyIconlessBundleIDs, forKey: Key.menuBarTidyIconlessBundleIDs)
        }
    }

    /// 上次掃描確認有選單列圖示的 App（供一般 App 分區判斷；未執行時沿用）。
    var menuBarTidyMenuBarIconBundleIDs: [String] {
        didSet {
            defaults.set(menuBarTidyMenuBarIconBundleIDs, forKey: Key.menuBarTidyMenuBarIconBundleIDs)
        }
    }

    /// 各 App 偏好的按下方式（accessibility / click）。
    var menuBarTidyPressMethods: [String: String] {
        didSet {
            defaults.set(menuBarTidyPressMethods, forKey: Key.menuBarTidyPressMethods)
        }
    }

    /// 版型間距（pt），預設 8，允許 0–24。
    var windowArrangementGap: Double {
        didSet { defaults.set(windowArrangementGap, forKey: Key.windowArrangementGap) }
    }

    /// 拖曳吸附（M2）；M1 僅持久化，介面暫不啟用操作。
    var windowArrangementDragEnabled: Bool {
        didSet { defaults.set(windowArrangementDragEnabled, forKey: Key.windowArrangementDragEnabled) }
    }

    /// 不參與排列的 App bundle ID。
    var windowArrangementExcludedBundleIDs: Set<String> {
        didSet {
            defaults.set(
                Array(windowArrangementExcludedBundleIDs).sorted(),
                forKey: Key.windowArrangementExcludedBundleIDs
            )
        }
    }

    /// 開啟左右邏輯切分的實體螢幕 UUID。沒存過是空集合。
    var windowArrangementSplitDisplays: Set<String> {
        didSet {
            defaults.set(
                Array(windowArrangementSplitDisplays).sorted(),
                forKey: Key.windowArrangementSplitDisplays
            )
        }
    }

    /// 視窗指令的全域快捷鍵（JSON）。沒存過＝預設那一組。
    var windowArrangementShortcuts: ShortcutBindings {
        didSet {
            defaults.set(
                try? JSONEncoder().encode(windowArrangementShortcuts),
                forKey: Key.windowArrangementShortcuts
            )
        }
    }

    /// 每台螢幕記住的超寬版型 ID（display UUID → LayoutTemplateID.rawValue）。
    var windowArrangementTemplatesByDisplay: [String: String] {
        didSet {
            defaults.set(
                windowArrangementTemplatesByDisplay,
                forKey: Key.windowArrangementTemplatesByDisplay
            )
        }
    }

    /// 逐轉送目標的音量模式偏好（device UID → `VolumeMode.rawValue`）。
    /// 缺席＝`.auto`；升級的使用者因此一律維持既有自動行為。
    ///
    /// 以**目標裝置**為鍵而不是全域一個：同一台 Mac 接了會 DDC 的螢幕與
    /// 一副 AirPods，「這台螢幕我要走 DDC」跟耳機沒有關係。切換轉送目標時
    /// 載入該目標的偏好。
    private var volumeModes: [String: String] {
        didSet { defaults.set(volumeModes, forKey: Key.volumeModes) }
    }

    func volumeMode(for uid: String) -> VolumeMode {
        volumeModes[uid].flatMap(VolumeMode.init(rawValue:)) ?? .auto
    }

    /// `.auto` 不寫進去——預設值不需要佔一筆記錄，清掉也讓「從沒選過」與
    /// 「選回自動」在備份裡長得一樣。
    func setVolumeMode(_ mode: VolumeMode, for uid: String) {
        if mode == .auto {
            volumeModes.removeValue(forKey: uid)
        } else {
            volumeModes[uid] = mode.rawValue
        }
    }

    /// 已啟用遠端亮度控制的端點（`RemoteEndpointID.storageKey`）。
    ///
    /// **預設不啟用**：首次發現的裝置留在同步設定的清單裡，使用者勾了才會
    /// 進入操作介面。既有配對升級時也不依整機能力猜測要開哪些端點——
    /// 猜錯的代價是使用者的選單列突然多出一排不認得的滑桿。
    var remoteBrightnessEnabled: Set<String> {
        didSet { defaults.set(Array(remoteBrightnessEnabled), forKey: Key.remoteBrightnessEnabled) }
    }

    /// 已啟用遠端音量控制的端點。與亮度**分別記錄**：這是控制端的顯示偏好，
    /// 「我要遙控那台的螢幕亮度」不代表也要遙控它的喇叭。
    var remoteVolumeEnabled: Set<String> {
        didSet { defaults.set(Array(remoteVolumeEnabled), forKey: Key.remoteVolumeEnabled) }
    }

    /// 遠端端點最後已知的顯示名稱（storageKey → 名稱）。
    /// 離線的端點在同步設定裡仍要看得出是哪一台，不能只剩一串 UUID。
    var remoteEndpointNames: [String: String] {
        didSet { defaults.set(remoteEndpointNames, forKey: Key.remoteEndpointNames) }
    }

    /// 遠端螢幕的亮度差異值快取（storageKey → −0.5…+0.5）。
    ///
    /// **權威在所屬 Mac**（它保存並回報）；這份只是控制端的最後已知值，
    /// 給管理介面與光環境分析的還原用。離線時顯示得出來，但不會拿它去寫硬體。
    var remoteDisplayOffsets: [String: Double] {
        didSet {
            persistDebounced(Key.remoteDisplayOffsets) { [weak self] in
                guard let self else { return }
                defaults.set(remoteDisplayOffsets, forKey: Key.remoteDisplayOffsets)
            }
        }
    }

    /// 各 peer 最後已知的語意層數值（peerID → {"brightness"/"volume" → 0–1}）。
    /// 來源：對方的 stateUpdate/fullState 與我們送出的遙控指令；
    /// 遙控滑桿以此初始化，跨重啟保留（不需要 iCloud——值走既有同步通道）。
    var peerKnownControls: [String: [String: Double]] {
        didSet { defaults.set(peerKnownControls, forKey: Key.peerKnownControls) }
    }

    /// 光環境顧問選定的分析引擎 id（已知 CLI 目錄的 id；預設 claude）。
    var advisorEngineID: String {
        didSet { defaults.set(advisorEngineID, forKey: Key.advisorEngineID) }
    }

    /// 各引擎的自訂執行檔路徑（engine id → path），偵測時優先於 PATH。
    var advisorCustomPaths: [String: String] {
        didSet { defaults.set(advisorCustomPaths, forKey: Key.advisorCustomPaths) }
    }

    /// 使用者用 CLI 自翻的介面語言（DESIGN-20260902-user-cli-translation）；
    /// nil＝用內建語言。啟動時據此把翻譯 bundle 掛上 `Bundle.main`。
    var uiTranslationLanguage: String? {
        didSet { defaults.set(uiTranslationLanguage, forKey: Key.uiTranslationLanguage) }
    }

    /// 使用者指定的內建語言（zh-Hant／zh-Hans／en）；nil＝跟隨系統。
    /// 真正讓語言生效的是 App domain 的 `AppleLanguages`（`UITranslator` 選定時寫），
    /// 這個鍵只是記住使用者選了什麼，好在設定頁顯示與判斷要不要重啟。
    var builtinLanguage: String? {
        didSet { defaults.set(builtinLanguage, forKey: Key.builtinLanguage) }
    }

    /// 首次分析的「照片將交給本機 CLI」確認已被記住。
    var advisorConfirmed: Bool {
        didSet { defaults.set(advisorConfirmed, forKey: Key.advisorConfirmed) }
    }

    /// 被使用者停用的引擎（engine id）。停用＝不准 spawn、也不成為回落對象
    /// （計費走使用者訂閱，回落到沒選過的引擎等於替人花錢）。預設全部啟用。
    var advisorDisabledEngines: Set<String> {
        didSet { defaults.set(Array(advisorDisabledEngines).sorted(), forKey: Key.advisorDisabledEngines) }
    }

    /// Process tap 引擎（per-app 音量的基礎設施，B6）。**預設關閉**
    /// （權限功能紀律）；開啟時走 DESIGN-M12 §1.2 的權限流程。
    var audioTapsEnabled: Bool {
        didSet { defaults.set(audioTapsEnabled, forKey: Key.audioTaps) }
    }

    /// 逐 App 的音量／靜音／路由（bundle id → 設定，B6-2）。
    /// 只存「有調整過」的 App——歸零就從表裡消失，因此這份表同時就是
    /// 「哪些 App 需要 tap」的清單（DESIGN §2.3 規則 2）。
    ///
    /// 存 JSON 而不是 plist 字典：`AppAudioSetting` 之後還會長欄位
    /// （B6-3 路由、B6-5 EQ），Codable 的往返比手工拆字典可靠。
    var appAudio: AppAudioSettings {
        didSet {
            persistDebounced(Key.appAudio) { [weak self] in
                guard let self, let data = try? JSONEncoder().encode(self.appAudio) else { return }
                self.defaults.set(data, forKey: Key.appAudio)
            }
        }
    }

    /// 排除清單（Excluded Applications）：Chorus 完全不碰這些 App 的音訊
    /// （bundle id）。per-app tap 不建（既有調整保留、只是不生效），
    /// 裝置級全域 tap 也把它們的行程排除——DAW、遊戲、視訊會議可以
    /// 完全退出處理鏈，即使裝置 EQ／軟體音量開著。
    var excludedApps: Set<String> {
        didSet { defaults.set(Array(excludedApps).sorted(), forKey: Key.excludedApps) }
    }

    /// 排除的**裝置** UID：Chorus 不在這些裝置上做任何「裝置級處理」
    /// （軟體音量、EQ、左右平衡、AU 效果鏈——也就是那條 tap 鏈）。
    ///
    /// 與 `excludedApps` 是不同的軸，別混用：
    /// - `excludedApps`＝這個 **App** 的音訊 Chorus 完全不碰（tap 不建）。
    /// - `excludedDevices`＝這個**裝置**上不插入處理；per-app 路由到它時，
    ///   App 層的增益調整仍然有效。
    ///
    /// 排除 **不等於**不控制：音量滑桿照常運作（那是寫 HAL 原生音量，
    /// 不是處理）、裝置照常顯示。既有的 EQ／效果／平衡設定保留不刪，
    /// 取消排除即恢復。
    var excludedDevices: Set<String> {
        didSet { defaults.set(Array(excludedDevices).sorted(), forKey: Key.excludedDevices) }
    }

    /// 使用者為哪些裝置開啟了「軟體音量」（三後端矩陣第三條，B6-4）。
    /// **預設不啟用**：它會讓該裝置的所有音訊繞道 Chorus，多一個 buffer
    /// 的延遲（實測 ~10.7 ms）——這個代價要由使用者明確決定，
    /// 不是我們替沒有硬體音量的裝置自動打開。
    var softwareVolumeDevices: Set<String> {
        didSet { defaults.set(Array(softwareVolumeDevices), forKey: Key.softwareVolume) }
    }

    /// **軟體平衡**的持久化（device UID → −1…+1；置中就從表裡消失）。
    /// 只存「沒有原生平衡」的裝置——native 裝置（vmbc／stereo pan）
    /// 以 HAL 為唯一真相，存第二份只會出現不同步的來源。
    var deviceBalance: [String: Double] {
        didSet { defaults.set(deviceBalance, forKey: Key.deviceBalance) }
    }

    /// 每輸出裝置的等化設定（device UID → EQ，B6-5）。**預設關閉**：
    /// EQ 一開就代表該裝置的所有音訊要繞道 Chorus，與軟體音量同一個代價。
    ///
    /// 以 device UID 為鍵而不是名稱：同型號兩支耳機的名稱一樣，
    /// 而 AutoEq 校正是綁在**那一支**上的。
    var deviceEQ: [String: EQSettings] {
        didSet {
            persistDebounced(Key.deviceEQ) { [weak self] in
                guard let self, let data = try? JSONEncoder().encode(self.deviceEQ) else { return }
                self.defaults.set(data, forKey: Key.deviceEQ)
            }
        }
    }

    /// 每裝置的 AU 效果鏈（B6-8）。與 deviceEQ 同一個責任層與代價：
    /// 鏈非空＝該裝置的所有音訊繞道 Chorus。順序即處理順序。
    var deviceEffects: [String: [AUEffectEntry]] {
        didSet {
            guard let data = try? JSONEncoder().encode(deviceEffects) else { return }
            defaults.set(data, forKey: Key.deviceEffects)
        }
    }

    /// 被隔離的 AU 元件 key（上次載入時把 App 帶走的那些）。
    /// 解除隔離是使用者的明確動作，不自動過期。
    var effectQuarantine: Set<String> {
        didSet { defaults.set(Array(effectQuarantine).sorted(), forKey: Key.effectQuarantine) }
    }

    /// 隔離閂：目前正在載入的元件 key。實例化前寫、成功後清；
    /// 啟動時發現殘留＝上次載它時崩潰 → 收養進 effectQuarantine。
    var effectPendingLoad: String? {
        didSet {
            defaults.set(effectPendingLoad, forKey: Key.effectPendingLoad)
            // 上閂時強制落盤：閂的意義是「實例化把 App 帶走時還讀得到」，
            // 而 defaults 平常是先送 cfprefsd 再非同步寫檔——AU 崩得夠快
            // 的話閂就白上了。只在武裝（非 nil）時付這個代價。
            if effectPendingLoad != nil {
                defaults.synchronize()
            }
        }
    }

    /// 輸出裝置的偏好順位（device UID，前面優先，B6-7）。**空陣列＝功能關閉**。
    ///
    /// 有順位時：偏好的裝置一接上就自動成為預設輸出，並還原它上次的音量。
    /// 只在**裝置清單真的變動**時作用——否則使用者手動選了別的裝置，
    /// 下一個 snapshot 就會被我們搶回去。
    var outputPriority: [String] {
        didSet { defaults.set(outputPriority, forKey: Key.outputPriority) }
    }

    /// 螢幕長亮時是否連系統待機一起擋（預設只擋螢幕待機）。
    var keepAwakePreventsSystemSleep: Bool {
        didSet { defaults.set(keepAwakePreventsSystemSleep, forKey: Key.keepAwakeSystemSleep) }
    }

    /// 「接著這台螢幕時防睡眠」綁定的顯示器 UUID。
    /// 只有綁定型的模式跨重啟保留——計時與無限期是當下的臨時決定，
    /// 重開機還幫使用者擋睡眠是意料之外的行為。
    var keepAwakeDisplayUUID: String? {
        didSet { defaults.set(keepAwakeDisplayUUID, forKey: Key.keepAwakeDisplayUUID) }
    }

    /// 「這個 App 執行中才防睡眠」綁定的 bundle ID。與 `keepAwakeDisplayUUID`
    /// 互斥：選單切模式時會把另一個清成 nil。
    var keepAwakeAppBundleID: String? {
        didSet { defaults.set(keepAwakeAppBundleID, forKey: Key.keepAwakeAppBundleID) }
    }

    /// 「有 agent 工作或高負載時」合併模式是否啟用。與螢幕／App 綁定互斥，
    /// 跨重啟保留——隔夜跑完開機後還沒開選單就該生效。
    var keepAwakeAgentMode: Bool {
        didSet { defaults.set(keepAwakeAgentMode, forKey: Key.keepAwakeAgentMode) }
    }

    /// Legacy：舊「高負載時」旗標。restore 時與 `keepAwakeAgentMode` OR 進合併模式；
    /// 新寫入只清 false，不再寫 true。
    var keepAwakeSystemLoadMode: Bool {
        didSet { defaults.set(keepAwakeSystemLoadMode, forKey: Key.keepAwakeSystemLoadMode) }
    }

    /// 合併模式的高負載門檻與時間設定。寫入前正規化；損壞資料回預設。
    var keepAwakeSystemLoadConfiguration: SystemLoadConfiguration {
        didSet {
            let normalized = keepAwakeSystemLoadConfiguration.normalized()
            if normalized != keepAwakeSystemLoadConfiguration {
                keepAwakeSystemLoadConfiguration = normalized
                return
            }
            if let data = try? JSONEncoder().encode(normalized) {
                defaults.set(data, forKey: Key.keepAwakeSystemLoadConfiguration)
            }
        }
    }

    /// Agent 模式的第二層偵測（有終端機的行程樹在不在燒 CPU）。**預設開啟**：
    /// 沒有全域 session log 的 agent 只靠這一層，關著的話那些人的機器照睡。
    var keepAwakeProcessDetection: Bool {
        didSet { defaults.set(keepAwakeProcessDetection, forKey: Key.keepAwakeProcessDetection) }
    }

    /// 註冊表以外、使用者自己補的 agent 行程名（已正規化、不含直譯器名）。
    var keepAwakeCustomProcessNames: [String] {
        didSet { defaults.set(keepAwakeCustomProcessNames, forKey: Key.keepAwakeCustomProcessNames) }
    }

    /// 用電池時電量低於此百分比就暫停長亮（預設 20%；`off` 關掉）。
    var keepAwakeBatteryFloor: KeepAwakeBatteryFloor {
        didSet { defaults.set(keepAwakeBatteryFloor.rawValue, forKey: Key.keepAwakeBatteryFloor) }
    }

    /// Agent 模式閒置熄屏（預設關閉）。
    var keepAwakeAgentIdleBlankEnabled: Bool {
        didSet { defaults.set(keepAwakeAgentIdleBlankEnabled, forKey: Key.keepAwakeAgentIdleBlankEnabled) }
    }

    /// 閒置多久後熄屏（分鐘）。
    var keepAwakeAgentIdleMinutes: KeepAwakeAgentIdleMinutes {
        didSet { defaults.set(keepAwakeAgentIdleMinutes.rawValue, forKey: Key.keepAwakeAgentIdleMinutes) }
    }

    /// 闔蓋防睡設定（spec §8.1）；讀寫時 `normalized()`，再套 Fi A3 核准界線（≤3h、AC 也限時）。
    var keepAwakeLidGuard: LidSleepSettings {
        didSet {
            let approved = Self.approvedLidGuardSettings(keepAwakeLidGuard)
            if approved != keepAwakeLidGuard {
                keepAwakeLidGuard = approved
            }
            if let data = try? JSONEncoder().encode(approved) {
                defaults.set(data, forKey: Key.keepAwakeLidGuard)
            }
        }
    }

    /// Fi A3／C8-3：生產上限 3h（含 AC）；舊存的 4h／AC 豁免保守遷移。
    static func approvedLidGuardSettings(_ raw: LidSleepSettings) -> LidSleepSettings {
        var copy = raw.normalized()
        if copy.maxLidClosedSeconds > 3 * 3600 {
            copy.maxLidClosedSeconds = 3 * 3600
        }
        copy.limitDurationOnAC = true
        return copy
    }

    /// Orca 工作來源（預設開）。
    var keepAwakeOrcaEnabled: Bool {
        didSet { defaults.set(keepAwakeOrcaEnabled, forKey: Key.keepAwakeOrcaEnabled) }
    }

    /// Orca `permission` 算工作中（預設開；Fi A3）。
    var keepAwakeOrcaCountsPermission: Bool {
        didSet { defaults.set(keepAwakeOrcaCountsPermission, forKey: Key.keepAwakeOrcaCountsPermission) }
    }

    /// 覆寫 `orca` CLI 路徑；nil＝自動定位。
    var keepAwakeOrcaCLIPath: String? {
        didSet { defaults.set(keepAwakeOrcaCLIPath, forKey: Key.keepAwakeOrcaCLIPath) }
    }

    /// Codex／Claude 桌面 App 來源（預設開）。
    var keepAwakeDesktopAgentsEnabled: Bool {
        didSet { defaults.set(keepAwakeDesktopAgentsEnabled, forKey: Key.keepAwakeDesktopAgentsEnabled) }
    }

    /// Grok Bot App 開著就算（預設關；Fi A3／A4）。
    var keepAwakeGrokBotEnabled: Bool {
        didSet { defaults.set(keepAwakeGrokBotEnabled, forKey: Key.keepAwakeGrokBotEnabled) }
    }

    /// Hub 設定快照（給 `KeepAwakeSourceHub.configure`）。
    var keepAwakeSourceSettings: KeepAwakeSourceSettings {
        KeepAwakeSourceSettings(
            orcaEnabled: keepAwakeOrcaEnabled,
            orcaCountsPermission: keepAwakeOrcaCountsPermission,
            orcaCLIPath: keepAwakeOrcaCLIPath,
            desktopAgentsEnabled: keepAwakeDesktopAgentsEnabled,
            grokBotEnabled: keepAwakeGrokBotEnabled
        )
    }

    /// 虛擬輸出裝置的轉送目標：**nil＝自動**（跟著使用中的螢幕走，都沒有就
    /// 回內建輸出）。指定 UID 則固定送那台——但它不在時仍會自動退回，
    /// 不會讓聲音消失；它回來時再接回去。
    var virtualTargetUID: String? {
        didSet { defaults.set(virtualTargetUID, forKey: Key.virtualTargetUID) }
    }

    /// localhost 自動化 HTTP 介面。**預設關閉**（權限功能紀律）；
    /// 開啟時才生成 token。
    var automationServerEnabled: Bool {
        didSet { defaults.set(automationServerEnabled, forKey: Key.automationServer) }
    }

    /// 自動化介面的 port。預設 55780——BetterDisplay 用 55777，刻意避開，
    /// 兩個都裝的人才不會撞。
    /// 進行中的限時場景（B7）。**一開始就寫檔**：崩潰或強制結束之後，
    /// 下次啟動要能接續倒數或立即還原——只活在記憶體裡的話，那條路就斷了。
    ///
    /// 與 `effectPendingLoad` 同一個理由付 `synchronize()` 的代價：
    /// defaults 平常是先送 cfprefsd 再非同步寫檔，而我們防的正是「App 被
    /// 帶走」。start 是使用者手動觸發的低頻事件，一次同步寫很划算。
    /// 上次用過的限時場景時長（秒）。**全域一個，不逐場景**——逐場景的預設
    /// 時長是「有需求再加」的東西；一個記憶已經足以讓子選單的打勾對上直覺。
    var focusLastDuration: Double {
        didSet { defaults.set(focusLastDuration, forKey: Key.focusLastDuration) }
    }

    /// 限時場景結束時發系統通知。**預設關**（PLAN §8-6 的權限功能紀律：
    /// 要用才問權限）。關著時結束仍看得出來——選單列徽章、選單那一行、
    /// SSE 事件三處都會講。
    var focusNotifyOnEnd: Bool {
        didSet { defaults.set(focusNotifyOnEnd, forKey: Key.focusNotifyOnEnd) }
    }

    /// 因為對方離線而還沒送出去的跨機還原（B7-4）。
    ///
    /// 與 session 分開存：session 結束後這些請求還活著，等 peer 下次連上
    /// 補送。跨重啟保留——關掉 Chorus 不該讓對方的 Slack 永遠靜音。
    /// 自動把設定備份到 iCloud Drive（B8）。**預設關**——會把資料寫出本機的
    /// 功能要使用者親手開（與權限功能同一條紀律）。
    var cloudBackupEnabled: Bool {
        didSet { defaults.set(cloudBackupEnabled, forKey: Key.cloudBackup) }
    }

    /// 選單列的 AI 額度圖示。預設關，且不進 `DeviceBackup`：會寫出本機，每台自己開。
    var quotaEnabled: Bool {
        didSet { defaults.set(quotaEnabled, forKey: Key.quotaEnabled) }
    }

    /// AI 額度圖示的顯示方式。預設輪顯，只存在本機，不進 `DeviceBackup` 也不同步。
    var quotaDisplayMode: QuotaDisplayMode {
        didSet { defaults.set(quotaDisplayMode.storageValue, forKey: Key.quotaDisplayMode) }
    }

    /// Dock 快捷鍵 overlay（本機 only；不進 CloudBackup）。
    var dock: DockSettings {
        didSet { DockSettingsCoding.save(dock, to: defaults) }
    }

    var focusPendingPeerRestores: [ControlRequest] {
        didSet {
            if focusPendingPeerRestores.isEmpty {
                defaults.removeObject(forKey: Key.focusPendingRestores)
            } else if let data = try? JSONEncoder().encode(focusPendingPeerRestores) {
                defaults.set(data, forKey: Key.focusPendingRestores)
            }
        }
    }

    var focusSession: FocusSession? {
        didSet {
            if let focusSession, let data = try? JSONEncoder().encode(focusSession) {
                defaults.set(data, forKey: Key.focusSession)
                defaults.synchronize()
            } else {
                defaults.removeObject(forKey: Key.focusSession)
            }
        }
    }

    var automationServerPort: UInt16 {
        didSet { defaults.set(Int(automationServerPort), forKey: Key.automationPort) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        forceSoftwareDimming = Set(defaults.stringArray(forKey: Key.forceSoftwareDimming) ?? [])
        subZeroDimming = Set(defaults.stringArray(forKey: Key.subZeroDimming) ?? [])
        disableDDCRead = Set(defaults.stringArray(forKey: Key.disableDDCRead) ?? [])
        lastBrightness = (defaults.dictionary(forKey: Key.lastBrightness) as? [String: Double]) ?? [:]
        if let data = defaults.data(forKey: Key.modePreferences),
           let prefs = try? JSONDecoder().decode([String: DisplayModePreference].self, from: data) {
            displayModePreferences = prefs
        } else {
            displayModePreferences = [:]
        }
        lastVolume = (defaults.dictionary(forKey: Key.lastVolume) as? [String: Double]) ?? [:]
        syncBrightnessEnabled = defaults.object(forKey: Key.syncBrightness) as? Bool ?? true
        syncVolumeEnabled = defaults.object(forKey: Key.syncVolume) as? Bool ?? true
        autoBrightnessEnabled = defaults.object(forKey: Key.autoBrightness) as? Bool ?? false
        ambientExcludedDisplays = Set(defaults.stringArray(forKey: Key.ambientExcludedDisplays) ?? [])
        if let data = defaults.data(forKey: Key.ambientCurve),
           let curve = try? JSONDecoder().decode(AmbientCurve.self, from: data) {
            ambientCurve = curve
        } else {
            ambientCurve = AmbientCurve()
        }
        ambientDisplayOffsets = (defaults.dictionary(forKey: Key.ambientDisplayOffsets) as? [String: Double]) ?? [:]
        ambientDeviceOffset = defaults.object(forKey: Key.ambientDeviceOffset) as? Double ?? 0
        ambientScheduleEnabled = defaults.object(forKey: Key.ambientScheduleEnabled) as? Bool ?? false
        if let data = defaults.data(forKey: Key.ambientSchedule),
           let schedule = try? JSONDecoder().decode(AmbientSchedule.self, from: data) {
            ambientSchedule = schedule
        } else {
            ambientSchedule = AmbientSchedule()
        }
        ambientLocation = defaults.array(forKey: Key.ambientLocation) as? [Double]
        hiddenAudioDevices = Set(defaults.stringArray(forKey: Key.hiddenAudioDevices) ?? [])
        mediaKeyCaptureEnabled = defaults.bool(forKey: Key.mediaKeyCapture)
        showHeadsetBatteryInMenuBar =
            defaults.object(forKey: Key.showHeadsetBatteryInMenuBar) as? Bool ?? true
        windowArrangementEnabled = defaults.bool(forKey: Key.windowArrangementEnabled)
        windowArrangementStatusItemVisible =
            defaults.object(forKey: Key.windowArrangementStatusItemVisible) as? Bool ?? true
        windowArrangementSnapCycleEnabled =
            defaults.object(forKey: Key.windowArrangementSnapCycle) as? Bool ?? true
        menuBarTidyEnabled = defaults.bool(forKey: Key.menuBarTidyEnabled)
        menuBarTidyStatusItemVisible =
            defaults.object(forKey: Key.menuBarTidyStatusItemVisible) as? Bool ?? true
        menuBarTidyHiddenBundleIDs = Self.sanitizedMenuBarTidyBundleIDs(
            defaults.stringArray(forKey: Key.menuBarTidyHiddenBundleIDs) ?? []
        )
        menuBarTidyKnownBundleIDs = defaults.stringArray(forKey: Key.menuBarTidyKnownBundleIDs) ?? []
        menuBarTidyIconlessBundleIDs =
            defaults.stringArray(forKey: Key.menuBarTidyIconlessBundleIDs) ?? []
        menuBarTidyMenuBarIconBundleIDs =
            defaults.stringArray(forKey: Key.menuBarTidyMenuBarIconBundleIDs) ?? []
        menuBarTidyPressMethods =
            (defaults.dictionary(forKey: Key.menuBarTidyPressMethods) as? [String: String]) ?? [:]
        if defaults.object(forKey: Key.windowArrangementGap) != nil {
            windowArrangementGap = min(24, max(0, defaults.double(forKey: Key.windowArrangementGap)))
        } else {
            windowArrangementGap = 8
        }
        windowArrangementDragEnabled = defaults.bool(forKey: Key.windowArrangementDragEnabled)
        windowArrangementExcludedBundleIDs = Set(
            defaults.stringArray(forKey: Key.windowArrangementExcludedBundleIDs) ?? []
        )
        windowArrangementSplitDisplays = Set(
            defaults.stringArray(forKey: Key.windowArrangementSplitDisplays) ?? []
        )
        windowArrangementTemplatesByDisplay =
            (defaults.dictionary(forKey: Key.windowArrangementTemplatesByDisplay) as? [String: String]) ?? [:]
        if let data = defaults.data(forKey: Key.windowArrangementShortcuts),
           let bindings = try? JSONDecoder().decode(ShortcutBindings.self, from: data) {
            var migrated = bindings.migratedFromLegacy()
            // 113 之前存的對照沒有 1/4、3/4、放進第 N 區：補一次預設鍵，之後清掉就不再長回來
            if defaults.integer(forKey: Key.windowArrangementShortcutsBuild) < 113 {
                migrated = migrated.addingDefaults(for: ShortcutBindings.addedInBuild113)
                defaults.set(try? JSONEncoder().encode(migrated), forKey: Key.windowArrangementShortcuts)
            }
            windowArrangementShortcuts = migrated
        } else {
            windowArrangementShortcuts = ShortcutBindings()
        }
        defaults.set(113, forKey: Key.windowArrangementShortcutsBuild)
        audioBridgeDisabled = Set(defaults.stringArray(forKey: Key.audioBridgeDisabled) ?? [])
        peerKnownControls = (defaults.dictionary(forKey: Key.peerKnownControls) as? [String: [String: Double]]) ?? [:]
        advisorEngineID = defaults.string(forKey: Key.advisorEngineID) ?? "claude"
        uiTranslationLanguage = defaults.string(forKey: Key.uiTranslationLanguage)
        builtinLanguage = defaults.string(forKey: Key.builtinLanguage)
        advisorCustomPaths = (defaults.dictionary(forKey: Key.advisorCustomPaths) as? [String: String]) ?? [:]
        advisorConfirmed = defaults.bool(forKey: Key.advisorConfirmed)
        advisorDisabledEngines = Set(defaults.stringArray(forKey: Key.advisorDisabledEngines) ?? [])
        audioTapsEnabled = defaults.bool(forKey: Key.audioTaps)
        if let data = defaults.data(forKey: Key.appAudio),
           let decoded = try? JSONDecoder().decode(AppAudioSettings.self, from: data) {
            appAudio = decoded
        } else {
            appAudio = AppAudioSettings()
        }
        excludedApps = Set(defaults.stringArray(forKey: Key.excludedApps) ?? [])
        excludedDevices = Set(defaults.stringArray(forKey: Key.excludedDevices) ?? [])
        deviceBalance = (defaults.dictionary(forKey: Key.deviceBalance) as? [String: Double]) ?? [:]
        softwareVolumeDevices = Set(defaults.stringArray(forKey: Key.softwareVolume) ?? [])
        if let data = defaults.data(forKey: Key.deviceEQ),
           let decoded = try? JSONDecoder().decode([String: EQSettings].self, from: data) {
            deviceEQ = decoded
        } else {
            deviceEQ = [:]
        }
        if let data = defaults.data(forKey: Key.deviceEffects),
           let decoded = try? JSONDecoder().decode([String: [AUEffectEntry]].self, from: data) {
            deviceEffects = decoded
        } else {
            deviceEffects = [:]
        }
        // 隔離閂的收養（DESIGN-20260830-au-hosting §1.1）：殘留的載入中
        // key ＝ 上次載那個外掛時整個 App 被帶走 → 進隔離名單
        let adopted = EffectQuarantine.adopt(
            pendingLoadKey: defaults.string(forKey: Key.effectPendingLoad),
            into: Set(defaults.stringArray(forKey: Key.effectQuarantine) ?? [])
        )
        effectQuarantine = adopted
        defaults.set(Array(adopted).sorted(), forKey: Key.effectQuarantine)
        effectPendingLoad = nil
        defaults.removeObject(forKey: Key.effectPendingLoad)
        outputPriority = defaults.stringArray(forKey: Key.outputPriority) ?? []
        keepAwakePreventsSystemSleep = defaults.bool(forKey: Key.keepAwakeSystemSleep)
        keepAwakeDisplayUUID = defaults.string(forKey: Key.keepAwakeDisplayUUID)
        keepAwakeAppBundleID = defaults.string(forKey: Key.keepAwakeAppBundleID)
        keepAwakeAgentMode = defaults.bool(forKey: Key.keepAwakeAgentMode)
        keepAwakeSystemLoadMode = defaults.bool(forKey: Key.keepAwakeSystemLoadMode)
        if let data = defaults.data(forKey: Key.keepAwakeSystemLoadConfiguration),
           let decoded = try? JSONDecoder().decode(SystemLoadConfiguration.self, from: data) {
            keepAwakeSystemLoadConfiguration = decoded.normalized()
        } else {
            keepAwakeSystemLoadConfiguration = .default
        }
        keepAwakeProcessDetection = defaults.object(forKey: Key.keepAwakeProcessDetection) as? Bool ?? true
        keepAwakeCustomProcessNames = defaults.stringArray(forKey: Key.keepAwakeCustomProcessNames) ?? []
        if let raw = defaults.object(forKey: Key.keepAwakeBatteryFloor) as? Int,
           let floor = KeepAwakeBatteryFloor(rawValue: raw) {
            keepAwakeBatteryFloor = floor
        } else {
            keepAwakeBatteryFloor = .default
        }
        keepAwakeAgentIdleBlankEnabled = defaults.bool(forKey: Key.keepAwakeAgentIdleBlankEnabled)
        if let raw = defaults.object(forKey: Key.keepAwakeAgentIdleMinutes) as? Int,
           let minutes = KeepAwakeAgentIdleMinutes(rawValue: raw) {
            keepAwakeAgentIdleMinutes = minutes
        } else {
            keepAwakeAgentIdleMinutes = .default
        }
        if let data = defaults.data(forKey: Key.keepAwakeLidGuard),
           let decoded = try? JSONDecoder().decode(LidSleepSettings.self, from: data) {
            keepAwakeLidGuard = Self.approvedLidGuardSettings(decoded)
        } else {
            keepAwakeLidGuard = LidSleepSettings()
        }
        keepAwakeOrcaEnabled = defaults.object(forKey: Key.keepAwakeOrcaEnabled) as? Bool ?? true
        keepAwakeOrcaCountsPermission =
            defaults.object(forKey: Key.keepAwakeOrcaCountsPermission) as? Bool ?? true
        keepAwakeOrcaCLIPath = defaults.string(forKey: Key.keepAwakeOrcaCLIPath)
        keepAwakeDesktopAgentsEnabled =
            defaults.object(forKey: Key.keepAwakeDesktopAgentsEnabled) as? Bool ?? true
        keepAwakeGrokBotEnabled = defaults.bool(forKey: Key.keepAwakeGrokBotEnabled)
        virtualTargetUID = defaults.string(forKey: Key.virtualTargetUID)
        automationServerEnabled = defaults.bool(forKey: Key.automationServer)
        automationServerPort = UInt16(defaults.object(forKey: Key.automationPort) as? Int ?? 55780)
        volumeModes = defaults.dictionary(forKey: Key.volumeModes) as? [String: String] ?? [:]
        remoteBrightnessEnabled = Set(defaults.stringArray(forKey: Key.remoteBrightnessEnabled) ?? [])
        remoteVolumeEnabled = Set(defaults.stringArray(forKey: Key.remoteVolumeEnabled) ?? [])
        remoteEndpointNames = defaults.dictionary(forKey: Key.remoteEndpointNames) as? [String: String] ?? [:]
        remoteDisplayOffsets = defaults.dictionary(forKey: Key.remoteDisplayOffsets) as? [String: Double] ?? [:]
        cloudBackupEnabled = defaults.bool(forKey: Key.cloudBackup)
        quotaEnabled = defaults.bool(forKey: Key.quotaEnabled)
        quotaDisplayMode = QuotaDisplayMode(storageValue: defaults.string(forKey: Key.quotaDisplayMode))
        DockSettingsCoding.clearLegacyKeyboardFallbackKeys(from: defaults)
        DockSettingsCoding.clearLegacyOverlayMediaKeys(from: defaults)
        DockSettingsCoding.clearLegacyTouchBarKeys(from: defaults)
        dock = DockSettingsCoding.load(from: defaults)
        focusLastDuration = defaults.object(forKey: Key.focusLastDuration) as? Double ?? 1_500
        focusPendingPeerRestores = (defaults.data(forKey: Key.focusPendingRestores)
            .flatMap { try? JSONDecoder().decode([ControlRequest].self, from: $0) }) ?? []
        focusNotifyOnEnd = defaults.bool(forKey: Key.focusNotifyOnEnd)
        if let data = defaults.data(forKey: Key.focusSession) {
            // 解不開就當作沒有——舊格式的殘留不該讓 App 起不來，
            // 而還原一份讀不懂的快照比不還原更危險
            focusSession = try? JSONDecoder().decode(FocusSession.self, from: data)
        }
    }

    func lastBrightness(for uuid: String) -> Double? {
        lastBrightness[uuid]
    }

    func setLastBrightness(_ value: Double, for uuid: String) {
        lastBrightness[uuid] = value
    }

    func displayModePreference(for uuid: String) -> DisplayModePreference? {
        displayModePreferences[uuid]
    }

    func setDisplayModePreference(_ preference: DisplayModePreference?) {
        if let preference {
            displayModePreferences[preference.displayUUID] = preference
        }
    }

    func clearDisplayModePreference(for uuid: String) {
        displayModePreferences[uuid] = nil
    }

    func lastVolume(for uid: String) -> Double? {
        lastVolume[uid]
    }

    func setLastVolume(_ value: Double, for uid: String) {
        lastVolume[uid] = value
    }

    /// 轉送目標在數位衰減模式下最後的滑桿值（虛擬裝置的音量）。
    /// 與 `lastVolume` 分開記：同一台螢幕的 DDC／原生刻度和數位衰減的刻度
    /// 聽感不同，混在一起會在切模式時拿錯值。
    func lastDigitalVolume(for uid: String) -> Double? {
        lastVolume[Self.digitalVolumeKey(uid)]
    }

    func setLastDigitalVolume(_ value: Double, for uid: String) {
        lastVolume[Self.digitalVolumeKey(uid)] = value
    }

    private static func digitalVolumeKey(_ uid: String) -> String { "digital:" + uid }

    /// Drops Chorus itself, Apple agents, empties and duplicates; caps at 500.
    static func sanitizedMenuBarTidyBundleIDs(
        _ raw: [String],
        ownBundleID: String = Bundle.main.bundleIdentifier ?? "com.hermes.Chorus"
    ) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in raw {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed != ownBundleID,
                  !trimmed.hasPrefix("com.apple."),
                  !seen.contains(trimmed)
            else { continue }
            seen.insert(trimmed)
            result.append(trimmed)
            if result.count >= 500 { break }
        }
        return result
    }
}
