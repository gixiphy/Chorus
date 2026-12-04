# Chorus 閒置效能預算實作計畫

**任務** REQ-20261204-1，依 Fi 於 2026-12-04 拍板的任務理解卡。程式基線為 `b450eadf889583a7825aba9a55b091d2c7cfbb77`。

> Fi，2026-12-04：「採樣時間可以改成自動 不讓使用者調整」

**目標** 狀態 B 的 Chorus 程序組 CPU mean ≤0.5%，且 `top MEM` median ≤50,000,000 bytes。狀態 A 用同一方法建立前後紀錄。建議 **L2**，因為取樣與子系統生命週期跨 App、ChorusCore 與多個功能入口，需驗證快速切換、失敗恢復和重啟後狀態。

**界線** Fi 已口頭核准移除 System Monitor 的間隔控制。此次 UI 改動僅移除該控制項，其餘外觀維持原樣，免再出深色／淺色設計圖。helper XPC 介面、簽章驗證、watchdog、心跳、pmset、外部 SleepDisabled 保護與 Release 測試開關界線均維持現行規格。實作只做本機 commit。push、PR、merge、release、安裝、系統設定修改、helper 註冊及 sudo 均不在此計畫的授權內。

## 一、檔案

下列為改動白名單。量測階段只寫 `.coord-evidence/idle-budget/`。各批列出的測試檔可加對應回歸案例，既有斷言僅在下文點名的契約變動處調整。

| 批次 | 允許修改的檔案與責任 |
| --- | --- |
| 0 基準 | `.coord-evidence/idle-budget/`，保存測試腳本與證據。 |
| 1 選單列 | `Chorus/Monitor/SystemMonitorStatusItemController.swift`、`Chorus/MenuBarClock/MenuBarClockStatusItemController.swift`、`Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusItem.swift`，負責更新觸發、畫面等價與提交。測試使用 `Tests/ChorusAppTests/SystemMonitorStatusItemControllerTests.swift`、`MenuBarClockStatusItemControllerTests.swift`、`StatusItemSharpnessTests.swift`（後兩項與下表相同，未加目錄的測試檔都在 `Tests/ChorusAppTests/`）。 |
| 2 採樣、歷史與自動化 | ChorusCore 的 `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorCadence.swift`、`SystemMonitorHistory.swift`、`SystemMonitor.swift`（含 `SystemMonitorInterval`、`SystemMonitorConfiguration` 及 request）。App 的 `Chorus/Monitor/SystemMonitorStore.swift`、`SystemMonitorSampler.swift`、`SystemMonitorPreferences.swift`、`SystemMonitorOneShot.swift`、`SystemMonitorStatusItemController.swift`（本批只接頁尾讀值），`Chorus/UI/SystemMonitorSettingsView.swift` 及 `Chorus/Display/SystemNetworkReader.swift`。Core 測試限 `Packages/ChorusCore/Tests/ChorusCoreTests/` 的 `SystemMonitorCadenceTests.swift`、`SystemMonitorHistoryTests.swift`、`SystemMonitorStatusItemTests.swift`、`SystemMonitorTests.swift`、`SystemMonitorPanelOrderTests.swift`、`SystemMonitorExtendedTests.swift`。App 測試限 `SystemMonitorStoreTests.swift`、`SystemMonitorSamplerTests.swift`、`SMCSensorSessionTests.swift`、`SystemMonitorPreferencesTests.swift`、`SystemMonitorSettingsEffectTests.swift`、`SystemMonitorStatusItemControllerTests.swift`、`SystemMonitorStyleRenderTests.swift`、`SystemMonitorPopoverHeightTests.swift`、`ChorusPanelChromeTests.swift`。 |
| 3 面板暖機記憶體 | `Chorus/UI/SystemMonitorSparkline.swift`、`Chorus/UI/SystemMonitorDetailView.swift`、`Chorus/Monitor/SystemMonitorStatusItemController.swift`。測試使用 `SystemMonitorStyleRenderTests.swift`、`SystemMonitorPopoverHeightTests.swift`、`TopProcessesPanelTests.swift`。 |
| 4 殘餘熱點 | 若批次 0–3 的證據歸因到相應路徑，才改 `Chorus/Audio/Taps/TapEngine.swift`、`Chorus/Audio/Taps/CoreAudioTapBackend.swift`、`Chorus/Sync/SyncSessionManager.swift`、`Chorus/MenuBarTidy/MenuBarTidyController.swift` 或 `Chorus/Dock/DockOverlayController.swift`。測試使用 `TapEngineTests.swift`、`SyncTransportTests.swift`、`MenuBarTidyControllerTests.swift`、`DockOverlayControllerTests.swift`。每個模組單獨一個 commit。 |

`Chorus/Resources/Localizable.xcstrings` 禁止由實作批次提交。移除控制項後留下的未使用字串，由後續 A02／Antigravity 確認引用後清理。

### 熱點盤點

以下從直接觀察到的堆疊與配置成本開始排序。所述採樣與歷史行為以 build 169 程式基線為準。後列項目已有靜態呼叫路徑，CPU、bytes/s 或常駐省幅仍待歸因，並依批次 0 的量測調整實作優先序。

| 優先 | 證據性質與路徑 | 關窗後的行為與處置 |
| --- | --- | --- |
| 1．AppKit replicant | **實測** 協調者在 build 169 的 5 秒樣本看見主執行緒約 200/2473 個樣本落於 `__CFRunLoopDoTimers → __NSFireDelayedPerform → -[NSStatusItem _updateReplicantsUnlessMenuIsTracking:]`。**靜態** `Chorus/Monitor/SystemMonitorStatusItemController.swift` 的 `observeStoreSnapshot`、`reportVisibility`、`refreshTitle` 與 `Chorus/UI/StatusItemRasterizer.swift`。 | SystemMonitor 的 CPU/GPU、網路速率、電池與溫度快照依來源週期合併後會通知 item，同時可見或 occluded 的 item 還有 500 ms 補刷新。前兩路都先做 render 和文字格式化，且真實按鈕在 render 相等判斷前仍寫入空標題。內容變動時 Release 須替換 bitmap，寬度變動時還會寫 item length，兩者可使 AppKit 再更新 replicant。點陣化消除了在按鈕內反覆排 SwiftUI 的路徑。**未知** 系統堆疊無 item 身分，真機上由哪個 item／哪種寫入排程、各占多少須做呼叫鏈與計數。 |
| 2．採樣與 tick 分配 | **靜態** `SystemMonitorCadence.swift` 的 `plan`、`period`、`due`，`SystemMonitorStore.swift` 的 `reevaluate`，`SystemMonitorSampler.swift` 的 `sample`，以及 `SystemMonitorHistory.swift`。 | 沒有 item、detail 或 widget consumer 時為 idle。單 item 的 fast = max(設定, 2 s)，occluded 時再乘 4。detail 開啟才走設定的 1／2／5 s 且依欄位加入 process 每 max(設定, 3 s)、磁碟與電池健康每 60 s、Wi-Fi 每 10 s。磁碟與 Wi-Fi 也可由 item 欄位各自要求。電源／thermal state 每 max(設定, 10 s)。合併所有非同步來源共同使用一條採樣 loop，依最短週期醒來，建 due Set／periods Dictionary，讀取並 merge snapshot，整筆交給短、長歷史 bucket。歷史目前會把未更新的保留值重複加入，status formatting 另做欄位陣列和字串。**未知** 每 tick malloc、wakeups、歷史 COW 和各 reader 成本，需短窗 Allocations 與 reader 計數。 |
| 3．Graphics 與暖機記憶體 | **實測** 本次安裝版足跡詳見第三節，主要類別是 Malloc Small，另有 CoreAnimation、CG Image 與 IOAccelerator。**靜態** `Chorus/UI/SystemMonitorSparkline.swift` 使用 Canvas，detail 的 `sparkline(for:)` 建立它。Release 的選單列 bitmap 用 `ImageRenderer`，widget 的網速峰值也讀歷史。 | Canvas 由 detail view 建立，關閉前曾開啟卻留下資源是待測假設。**未知** cold B 有沒有載入 Metal、warm B 哪一塊 graphics／allocator 記憶體持續、哪個 API 造成。只看到載入 Metal 或 graphics 類別不足以歸因給 Canvas，必須做開啟面板前後再回關的對照。 |
| 4．網路、GPU 與 SMC | **靜態** `Chorus/Display/SystemNetworkReader.swift` 的 `read` 透過 `NET_RT_IFLIST2` 配置 buffer 並轉 Data，另查 SystemConfiguration；`SystemGPUReader.swift`、`SystemMonitorSampler.swift` 的 `readGPU`、`readSMC` 及 `Chorus/Monitor/SMCSensorSession.swift`。 | 選單列選了對應欄位才會讀 CPU/GPU/memory/network 等 fast 指標。GPU unsupported 重探有 60 s 節流。network counters 與介面分類各有成本，切換介面後要重建正確 baseline。SMC 需啟用、可用，且 detail 開啟或 status item 選 TEMP，每 max(設定, 5 s) 取有上限的感測 keys。B 停用實驗 SMC，但保留系統 thermal state。面板關閉時無 SMC 消費者應停止 session，item 需要 °C 時仍取樣。**未知** 各 reader 每次耗時、SMC 探測與穩態成本。 |
| 5．MenuBarClock 與其他 item | **靜態** `Chorus/MenuBarClock/MenuBarClockStatusItemController.swift`、`Packages/ChorusCore/Sources/ChorusCore/MenuBarClock/MenuBarClockFormat.swift`、`Chorus/App/ChorusApp.swift`、`Chorus/UI/MenuBarLabel.swift`。 | 時鐘開啟時依實際格式在秒／分鐘邊界喚醒，日曆事件由開窗觸發。雙行 bitmap 有 signature，但先走 icon 和格式化，單行會設定 title、image 和顯示屬性。時鐘在 B 關閉，在 A 依 Fi 設定。主選單列標籤的 transient readout 等變動也可能觸發，需連同 Dock、Window Arrangement、MenuBarTidy item 一起歸因。**未知** 各 item 的 AppKit replicant 占比。 |
| 6．KeepAwake 與系統負載 | **靜態** `Chorus/Display/KeepAwakeController.swift` 的 `activate`、`updateAgentMonitor`、`updateSystemLoadMonitor`，及同目錄 `SystemLoadMonitor.swift`、`SystemLoadSampler.swift`、`KeepAwakeSourceHub.swift`、`AgentActivityMonitor.swift`、`DesktopAgentSource.swift`、`OrcaActivitySource.swift`。 | B 模式 off，應無負載或工作來源常駐輪詢。A 若啟用合併模式，SystemLoad 每 5 s 另讀已啟用的 CPU/GPU/網路，有既有 `load.sample.*` 耗時；控制器亦每 5 s 重評。hub 與一般 Agent 每 30 s、桌面 Agent 每 30 s、Orca CLI 正常每 30 s／連續失敗回退 120 s，依來源 toggle 啟動。lease 到期和 grace 仍按現有邏輯，Grok Bot opt-in 同樣保留。**未知** 安裝版當下有哪些來源執行及成本。 |
| 7．TapEngine／IOThread 與一般音控 | **靜態** `Chorus/App/AppState.swift`、`Chorus/Audio/Taps/TapEngine.swift` 的 `start`、`reconcileSessions`、`shutdownSessions`，`CoreAudioTapBackend.swift` 的 `AudioDeviceCreateIOProcIDWithBlock`／`AudioDeviceStart`，以及 `Chorus/Audio/AudioWorker.swift`。 | 啟用 TapEngine 才會啟動 probe（探測每 1 s health tick），權限取得後按需要建 per-app／global tap，停用應收掉 probe、tap 與 retry。沒有播放不代表沒有已設的 global tap。B 要確認無這些 session 或活躍 IO callback；HAL 裝置與音量通知仍服務一般音控。**未知** 任一 IOThread 的實際歸屬，需和 callback stack、工作情境前後對照。 |
| 8．同步與備份 | **靜態** `Chorus/App/AppState.swift`、`Chorus/Sync/SyncSessionManager.swift` 的 `start`／`heartbeatTick`、`Chorus/Sync/PairingController.swift`、`Chorus/Persistence/CloudBackup.swift`。 | 正式啟動即開始 Bonjour browse／advertise 與 10 s 心跳任務，即使關窗或無 peer。對已連線 peer、首次發現與被動配對，關窗仍有需求。無 session 時可在量出成本後停止空心跳，保留發現與被動配對。備份有 60 s tick，關閉設定應不啟動。**未知** network wake 和計時器的實際成本。 |
| 9．Dock、MenuBarTidy | **靜態** `Chorus/Dock/DockOverlayController.swift` 的 `apply`、`startAXRetry`、`startTapHealthCheck` 與 `Chorus/MenuBarTidy/MenuBarTidyController.swift` 的 `start`、`reevaluate`、`scheduleLaunchScan`。 | Dock overlay 關窗仍須可從快捷鍵開啟。設定關閉應卸載觸發器，啟用時 5 s AX retry 或 30 s tap 健檢視狀態運作。Tidy 啟動會裝 upstream／workspace observers，關閉設定會阻止 restriction 和真正掃描，但 app launch 仍可排 2 s 延遲工作。B 若證實有空工作才減掉，保留啟用後的觸發與重新掛接。**未知** 觀察者、健康檢查和重試耗時。 |
| 10．helper | **實測** build 169 有獨立 root helper PID。**靜態** `Chorus/Display/LidSleepGuardController.swift` 的 `startHeartbeat`、`Packages/ChorusCore/Sources/ChorusCore/PowerHelperXPC.swift`、`PowerHelper/PowerHelperService.swift`。 | 持有條件成立才送 20 s App 心跳。helper 活著時有 10 s watchdog 和 30 s safety timer，符合 idle-exit 條件後預設 30 s 退出。B 不應有持有或心跳；啟動時可能為殘留檢查而短暫啟動 helper。量測期間以真實程序狀態納入其成本。**未知** 既有 helper PID 持續存活的原因，獨立記錄，不從 CPU 值推定持有。 |

AirStats 作者自述 M3 Pro 選單列顯示、面板關閉，160 次同窗採樣 CPU mean 0.046%、resident 約 11 MB、5 threads，使用過面板或設定後約 70 MB。其設計提供按可見需求採樣、避免 tick 分配與重複繪製的對照。硬體、已載入功能與記憶體單位以各自證據為準。來源：[AirStats](https://github.com/byrencheema/airstats)、[benchmark.py](https://github.com/byrencheema/airstats/blob/main/Scripts/benchmark.py)。

## 二、步驟

### 0．實作期本機診斷

- [ ] 直接用第三節已有的 build 169 唯讀樣本和靜態呼叫路徑，重現可定位的 item 冗餘更新與 monitor cadence 問題。用固定 snapshot 序列、fake status item、fake sampler 和可控時鐘做單元／benchmark 對照，記錄基線與批次 1–2 的變化。歸因只到現有證據支持的程度，Release 專屬行為留正式環境補量。
- [ ] 若用 App 測試宿主補診斷，先確認為 Debug、bundle ID `com.hermes.Chorus.debug` 和 helper label `com.hermes.Chorus.debug.PowerHelper`，選用測試替身且不註冊 helper。Fi 日常機的正式版 `com.hermes.Chorus` defaults／BTM 與程序保持原狀，禁止直接啟動 DerivedData Release build 或把正式版切為 B。這一階段只產出診斷數據，正式門檻在批次 2 後的受控階段判定。批次 1–2 以本機測試與診斷證據推進，不必等維護時段。
- [ ] 以這批證據決定後續歸因。回滾基點為 `b450eadf889583a7825aba9a55b091d2c7cfbb77`，此批沒有產品程式 commit。

### 1．先消除無效的 item 更新

- [ ] 用現有 status item controller 測試 seam 建立相同畫面不寫 title/image/length、格式或主題改變只提交一次的回歸。覆蓋 slider／設定、出現與 occlusion 恢復、1×／2× 螢幕與 VoiceOver 文案。時鐘的秒格式、午夜、時區切換與 calendar popover 沿用現有測試。
- [ ] 將 SystemMonitor 更新收斂到快照、顯示偏好、appearance 和 backing 變動。以當下 item window 的 backing change 與切換顯示器事件取代輪詢對 scale 的隱含覆蓋。先以相同輸入短路，再以現有 `SystemMonitorStatusRender` 配合 scale、可用高度和 a11y 內容判斷是否需要提交。用現有 snapshot observation 推送畫面，驗證 false occlusion 仍有更新後移除 500 ms 重複 loop。只允許把 `statusItemRefreshIntervalStays500Milliseconds` 替換成「無變更無重複更新，occluded 仍收到快照」的行為測試。保留 Release 離屏 rasterizer、Debug test seam 和 fallback。clock 只有批次 0 證明重複提交才加等價檢查，保留秒／分邊界與月圖示。
- [ ] 以批次 0 的 fixture 記錄相同畫面與穩定 tick 的 refresh、render 和寫入次數，用既有測試驗證數字、VoiceOver 與縮放仍更新。真實 Release 的 AppKit mutations/s、raster/s、每 tick 分配、replicant 比例與省幅留待受控階段。通過對應測試後以 `perf: avoid redundant status item updates` 單獨 commit，回滾此 commit 可恢復原更新機制。

### 2．讓 monitor 採樣與歷史自動跟隨可見內容

基本採樣與歷史改動已提交（`perf: sample monitor metrics by visible demand`）。以下自動採樣契約取代原批次 2 的使用者間隔契約，並以獨立 follow-up commit 交付。

- [ ] 移除 `SystemMonitorSettingsView` 的「更新頻率」區段與 1／2／5 秒 Picker。將採樣策略集中於 `SystemMonitorCadence`。從偏好組態、schedule 和 sample request 移除舊的 `SystemMonitorInterval`，以各來源實際 `periods` 驅動採樣。`SystemMonitorConfiguration` 解碼忽略舊 JSON 的 `interval`（包含 1／2／5、未知值、欄位缺失與舊欄位格式異常），仍讀取原本的 metrics 與 panel order。沿用 `chorus.monitor.configuration`，在下次正常寫入時省略 `interval`，載入時無須重寫 defaults。保留 detail 頁尾的唯讀頻率文案、版面與設定入口，秒數由同一個自動 detail fast 常數提供。一次性 HTTP 採樣保留既有 1 s 暖機與現行各來源間距。
- [ ] 先釘住 planner 與 Store 行為。只要有 fast 欄位，實際可見的 item 使用 5 s，occluded 使用 20 s（5 s × 4）。detail 開啟且要求 fast 欄位時自動加速至 2 s，widget 獨立要求 2 s。共用 fast 取最快有效需求。沒有任何 fast 欄位時省略 fast，沒有消費需求時為 idle。各慢來源的既有需求條件照用，週期固定為 process 3 s、SMC 5 s、power／thermal 10 s、Wi-Fi 10 s、disk／battery health 60 s。detail 開啟即排採樣，關閉後回到其餘消費者的 cadence。Store 以有效 schedule 判斷是否換代，保留現有暖機、速率 baseline、取消與寫回防護。
- [ ] 既有測試只允許變更下列採樣／偏好斷言。其他白名單測試若需配合型別修改，只調整 fixture 或呼叫簽章，維持原驗證語義。
  - `SystemMonitorStatusItemTests.cadenceStatusItemConsumerAndOcclusion()` 保留可見 5 s、occluded 20 s 的 period 及 periods 斷言，移除舊設定參數表，detail 合併由 1 s 改驗 2 s。`SystemMonitorCadenceTests` 的 `sourcesFollowEnabledMetricsAndPeriods()`、`planEqualityTracksInterval()`、`statusItemOnlyFastFloorsAtFiveSeconds()` 改驗自動週期、相同需求同計畫以及需求改變時的週期差異。`desktopWidgetVisibleConsumesWidgetMetrics()` 補驗 widget 2 s，並覆蓋 widget 與 item 共存、detail 關閉後的需求重算。保留慢欄位、due 容差及 baseline 重建斷言。
  - `SystemMonitorExtendedTests.cadenceSchedulesExtendedSources()` 改驗 process 固定 3 s，移除舊設定為 5 s 時的 5 s 斷言。`cadenceSchedulesSMCOnlyWhenEnabledAndNotBlocked()` 維持 SMC 5 s 與需求條件，去掉已移除的間隔參數。
  - `SystemMonitorStoreTests.changingIntervalRestartsLoop()` 改驗 detail 開關造成的 5→2→5 s 週期切換及現有 baseline 保留。`enabledOpenExpandedStartsWithResetThenSample()` 以 request 的 fast period 2 s 取代舊 `interval:2` 記錄。`SystemMonitorSamplerTests` 的 fixture 改用各來源 period，保留 miss／resume、gap、暖機與速率斷言。
  - `SystemMonitorTests` 的 `defaultConfigurationHasM1SevenMetricsAndTwoSecondInterval()`、`configurationJSONRoundTrip()`、`emptyEnabledMetricsRoundTripStaysEmpty()`、`unknownMetricSkippedAndUnknownIntervalBecomesTwo()` 改驗七項預設 metrics、既有 metrics／順序語義、舊 `interval` 被忽略及重存省略該欄位。`SystemMonitorPanelOrderTests.legacySevenItemSettingsKeepOrderAndSwitches()` 移除 `.five` 斷言並保留舊 JSON 順序與開關斷言。`SystemMonitorPreferencesTests.valuesRoundTripAcrossInstances()`、`emptyEnabledMetricsPersistsAsEmpty()` 移除舊間隔斷言，另驗舊 defaults 的 1／2／5 都進入相同自動策略且 metrics／順序仍在。
  - `SystemMonitorSettingsEffectTests.intervalShownInFooter()` 改驗自動 detail 2 s 的唯讀顯示，並驗證正式設定頁沒有間隔 Picker。外觀、可存取性、面板高度和其他設定的既有斷言維持原意。
- [ ] 在 `SystemMonitorCadence.plan` 產生固定 schedule，Store 重用該代的 periods 和 tick，不在每次 loop 重建不變資料。用 sampler 的 partial／due 資訊只更新本次採得的歷史序列，保留已存 24 小時趨勢、網速峰值、缺樣與正常零值的語義。process 列表依既有 detail＋已啟用欄位啟動，關閉就停；peer 摘要輪詢維持關窗取消。有 TEMP 以外的面板 SMC 讀取時，最後 SMC consumer 消失才在舊 loop 結束後停止；重開等待 stop 完成再重啟。介面分類只有批次 0 證明分配或成本顯著才快取，並測預設路由／介面變動即失效，保持 counter 合併與差分語義。
- [ ] 慢 reader 在 open→close→open 或 disable→enable 期間只能讓最新一代寫回。沿用 Store 等待前一 loop 和 generation guard。速率重新暖機要用兩次樣本、重置後 follow-up 仍為 1 s。縮短／拉長 cadence 時保持 CPU/GPU／網速單位與 unavailable 值。本機用可控時鐘和 fake sampler 比較 reader 次數，覆蓋網路切換、stale sample、趨勢缺點、速率跳變與 SMC 重開失敗。真實 reader 成本、分配／bytes 與 A／B CPU 和 MEM 留待受控階段。
- [ ] 通過本批對應測試後，提交自動間隔、遷移與 Picker 移除，再產生正式受控候選版。單獨回滾 follow-up 可回到原批次 2，整批回滾可回到批次 1。回滾演練依第三節回復原 profile。

### 正式受控 Release A／B 與批次 3–4 閘門

- [ ] Fi 於 2026-12-04（問題 #1）已核准本機維護時段，M5／mini／M1 皆可，本輪先用本機 M5。需求持續推進。實作 follow-up 完成後，在核准的維護窗暫停日常正式版，依第三節順序量 build 169 與含自動採樣 follow-up 的候選 Release 的 A、B cold、B warm。兩版逐一啟動及量測，先核對各自的執行路徑、設定、簽章和 helper 身分。非維護窗維持批次 0–2 的唯讀及隔離界線，禁止啟動 DerivedData Release 或覆寫日常 BTM／defaults。
- [ ] 在受控環境另跑 3 次至少 30 秒 Time Profiler 與 Allocations，覆蓋 A、B cold、B warm，與正式 `top` 分時。以各 item 的 refresh 來源、畫面等價、title／image／length 寫入及 raster 時間對照 replicant，必要時按單一 item 操作做診斷。量 reader 次數、CPU／耗時與 tick 分配。比較 warm 前後的 `footprint`／`vmmap -summary`，以 thread stack 辨識 IOThread；Metal 映射需用前後差異及 render stack 歸因，僅看到庫名稱就記 loaded。診斷插樁限白名單模組，保存獨立 diff 並從正式量測產物移除。未歸因的熱點記未確認。
- [ ] 若受控結果證實面板暖機保留成本，進批次 3。以批次 1–2 候選或批次 3 後候選的受控結果，判斷是否有可歸因的子系統空轉進批次 4。各批有改動時在核准環境重測對應前後值，最終候選再按第三節跑完整 A／B。證據不足時保留量測並跳過對應修改。

### 3．降低暖機後圖表與面板的資源保留

- [ ] 依受控階段的 warm B 證據，查 `NSPopover`、hosting tree、圖表資源在關閉後的 retain chain。用 Allocations generations 區分仍有 strong owner 的配置與已釋放但 allocator 保留的頁面，對最大責任來源逐一隔離。修正已證明的關閉／取消路徑，再與原版比較。若 Canvas 是確認來源，使用同一 Path／Shape 描畫，保留點數門檻、nil gaps、正規化、雙線 opacity、1.25 pt round stroke、尺寸與 accessibility。用既有 render、popover 與 process panel 測試加對照。
- [ ] 同次開啟順序量 cold→開 detail／Settings→關閉後 warm 的 MEM 與 allocation 責任點。保留雙縮放與亮／暗外觀。沒有可重現的 warm 差異則留證據並跳過改碼。必須改時以 `perf: release monitor panel rendering resources` commit，若像素或記憶體改善驗證失敗，單獨 revert。

### 4．處理量到的子系統空轉

- [ ] 依受控階段對候選 Release 的歸因，僅對仍有已證明的 idle 成本動手。優先處理已停用仍發生的工作（例如 Tidy 停用時先擋 launch scan task，或 Dock overlay 關閉後仍在運作的 retry），以及 Sync 無 session 時的空 10 s 心跳。Sync 第一次 session 建立時啟動心跳、最後 session 離開時取消，保持無 peer 的 Bonjour、被動配對、有 peer 的斷線重撥和 30 s timeout。切換設定、休眠喚醒及兩個 peer 重疊上線須測。
- [ ] 若 B 仍量到獨立 tap callback，用 probe／global／per-app handle 的建立與釋放證明具體漏收處，再修該路徑。保持 probe 權限流程、已啟用設定重啟自動恢復、有效 EQ／音量／路由與來電 handoff。若 KeepAwake off 仍有安全相關活動，先辨識本程式要求、helper 自有 watchdog、第三方 holder 與啟動殘留診斷。B 預設工作只記證據，擴及安全路徑需 Fi 另行拍板。
- [ ] 各模組以單獨 commit 交付，附修改前後計時器／IO callback、CPU、MEM。任何分支可只 revert 對應 commit。若 B 未達且剩餘成本來自已核對的背景契約、helper 或未列檔案，附量測及權衡請協調者決定下一輪範圍，現有驗收門檻照用。

## 三、測試

### 受控狀態與二進位

| 條件 | 設定與操作 |
| --- | --- |
| A．Fi 目前設定 | 由 Fi 在驗收環境確認並記錄目前 profile，包含監控欄位／樣式／SMC、widget、時鐘、音訊處理、各同步功能和 peer、Dock、Window Arrangement、MenuBarTidy、KeepAwake／Lid、亮度自動化、備份與 HTTP。舊版記錄原間隔，新版記錄自動策略及生效週期。保持原開關及有效裝置／peer；關閉互動視窗、popover、Dock overlay 和 Settings。若原本開啟 desktop widget，維持顯示並記錄。量測窗內不啟動外部播放，既有音量、EQ、route、tap 及背景服務保留。記錄 active sessions／probe、KeepAwake 模式及持有狀態。 |
| B．純選單列監控 | 使用同一份測試 profile 比對兩個產物。System Monitor 與其 status item 開啟、item 實際可見，使用 `newInstall` 的雙行 combined 樣式與四組全部啟用（CPU/GPU、memory/disk、network/Wi-Fi、battery/thermal），舊版間隔設定 2 s，新版依自動 cadence，並各自記錄。面板 metrics 保存 `SystemMonitorConfiguration.default` 的七項。實驗 SMC、desktop widget、peer summaries（顯示與分享）、額外時鐘、Dock status item／overlay、Window Arrangement、MenuBarTidy、TapEngine、媒體鍵捕捉、KeepAwake 模式、Lid、亮度自動化、環境排程、HTTP、雲備份與同步亮度／音量關閉。使用無已配對 peer 的測試 profile、一般實體輸出而非 Chorus 虛擬輸出，沒有 playback、global 或 per-app tap、EQ／音量 DSP、probe 或 handoff。主選單列 item 照常存在。關所有視窗／選單／popover，保留無 peer 時現版固有的 background browse 與一般 HAL 通知。關閉後用畫面與診斷比對實際生效狀態。 |
| B cold | 預先保存 B 設定。於核准的驗收環境啟動受測版本後，該次程序從未開啟 detail／Settings／widget。完成 settle 後量測。 |
| B warm | 同次程序完成 B cold 後，開監控 detail 15 秒讓圖表至少經過三次採樣，再關閉。開 Settings 的系統監控頁 15 秒後關閉。完成 settle 後量測，設定值保持 B。 |

**二進位來源。** 舊版使用 `/Applications/Chorus.app` 1.16.1 build 169，新版使用實作 worktree 的本機 Release build，記錄 Git SHA、CFBundle 版本／build、實際執行路徑、二進位 UUID 或 SHA256、簽章組態、機型／OS／Xcode。App build number 可以相同，以 SHA 和 UUID 區分。保持同 Mac、OS、電源、語系、顯示器／縮放、網路與周邊，記錄系統負載及 memory pressure，正式測試器不與 Instruments 或其他 Chorus 同時執行。KeepAwake 和配對若需有憑證的 A fixture，由 Fi 在核准的驗收環境使用既有權限配置，紀錄有無及狀態即可。

**維護窗操作。** Fi 已核准本機維護時段，M5／mini／M1 皆可，本輪預設本機 M5。由 Fi 或獲核准的驗證者確認 A 設定、外部裝置、執行位置及日常 BTM 狀態，保存原 profile（含舊間隔值）。在維護窗暫停日常正式版後，依上表及下列取樣順序執行已安裝的 build 169 與候選 Release。每次只啟動一版，核對 helper 是否對應該版。完成後退出候選版、回復原 profile 並核對日常 BTM 狀態後恢復正式版。非維護窗禁止啟動 DerivedData Release、覆寫日常 BTM／defaults 或將正式版切至 B。`--instance` 只隔離部分資料，Release 仍共用 bundle ID，不能用它繞過維護窗。若 A 啟用 MenuBarTidy、helper 等受安裝位置或簽章約束的功能，使用核准的等價執行位置及有效服務。若 A 有功能失效，標「A 有差異」並安排補跑。若正式版須持續使用，可改在同一台核准的驗收 Mac 順序量兩版。Debug 或條件不匹配的數字獨立標為診斷。

### 取樣指令與統計口徑

1. 每一版每一狀態各取得 **3 次有效 run，每次 n ≥60**，A 用相同的暖機操作重測三次（監控有開就開 detail 15 秒再關閉，Settings 開 15 秒再關閉），B 做三組新程序的 cold→warm。量測前在最終視窗／功能／音訊狀態 **settle 120 秒**。測試員不碰滑鼠、鍵盤、螢幕或音訊，記錄 sleep／wake、熱狀態、外部 peer 事件和 OS 背景作業。配對可用 old→new→new→old 順序分散主機漂移，並保留每次樣本。
2. 用 `ps -axco pid=,comm=` 先找完整程序名，再用 `ps -p <PID> -o pid=,uid=,lstart=,comm=` 驗證身分與來源。每個 interval 用一次 `LC_ALL=C /usr/bin/top -l 2 -s 1 -stats pid,command,cpu,mem,th -pid <AppPID> -pid <HelperPID>`。helper 確認自然未啟動時省略第二個 `-pid`，在記錄中寫 absent，量測前後分別執行 `ps -axco pid=,comm=` 並核對是否新出現 `ChorusPowerHelper`。出現新 helper 或程序身分改變時保留原 run 和原因，待進入穩態後補測。不可停止 helper 來取得樣本。有持續重啟或反覆喚醒時需先診斷，完整保留事件；若它是正常週期，改用同窗全程序 `top` 驗證並逐窗計入實際在場 helper，才可出結果。
3. 丟每次 `top` 的第一個區塊，只讀第二個。每區間先加總主程式和當時存在的 ChorusPowerHelper 的 CPU／MEM／threads 再算程序組統計。另列各 PID 數值，盤點有無獨立 Chorus 音訊 driver 程序或其他子程序，能歸因時另列數字，並確認沒有把工作移到它們。CPU 是 `top` 的單核心百分比，不除核心數。CPU mean 是算術平均，median 取中位，p95 是排序後第 `ceil(0.95*n)` 筆（n=60 為第 57 筆）。`#TH` 如 `9/1` 取總數 9，報 median 和 max。
4. **50 MB 以程序組 `top MEM` 的逐窗加總 median 為準。** `top` 的 K/M/G 以 1024 為級距轉為 bytes，去除變化符號後再轉。門檻用 50,000,000 bytes（約 47.684 MiB），不四捨五入後判定。表格可並列 MiB。窗外執行 `footprint -p <AppPID>` 與 `vmmap -summary <AppPID>` 保存 phys footprint、peak 和 memory category 以解釋 warm 差異。單一 footprint 不判門檻。保存所有原始區間與排除理由，CPU 高值、正常時鐘／同步／helper 活動均納入有效 run。
5. 以 `python3 .coord-evidence/idle-budget/measure.py <新輸出目錄> 60 <AppPID> [HelperPID]` 可重放已驗證的固定 PID 版本。腳本只會檢查傳入的 PID，省略 `HelperPID` 時由操作者另外執行上一步的前後 `ps` 並保存結果。輸出每窗、每 PID 的 CPU%、MEM MiB、thread 數；由 bytes 原值計算門檻可用 `mem_median_mib * 1048576`。每個 run 另存 UTC／本地時間、電源與配置指紋、啟動時間、有效或失效原因。儀器跑完再量 `top` 時重新 settle。

### 本階段唯讀觀察

Apple M5、macOS 27.2.1（26B131），實際程序為安裝版 Chorus 1.16.1 (169) PID 76978（arm64 UUID `B1C4BFC9-B8DC-39F5-88C2-8C5DCBD8E71E`）與 root helper PID 50971。主程式已運行約一天，沒有獨立控制視窗、音訊、設定、背景負載或 cold／warm。以下屬於既有程序的觀察值，受控 A、B 和 worktree Release 均待實作／驗收階段執行。

| 觀察 | n | CPU mean | median | p95 | top MEM median | threads median／max | App footprint／peak |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 本次主程式＋helper | 60 | 9.745% | 7.25% | 16.40% | 176.470 MiB（185.042 MB） | 13／15 | 171.1M／303.6M（vmmap） |
| 本次主程式 | 60 | 9.687% | 7.20% | 16.40% | 172.000 MiB | 10／12 | 同上 |
| 本次 helper | 60 | 0.058% | 0.00% | 0.40% | 4.470 MiB | 3／3 | — |
| 協調者較早觀察，主程式＋helper | 30 | 9.760% | 6.95% | 14.20% | 175.9 MB（原紀錄顯示單位） | 14／— | 171 MB／303.6 MB（原紀錄） |

證據位於 `.coord-evidence/idle-budget/installed-observed-valid/` 的 `top.txt`、`samples.csv`、`summary.json`、`identity-*.txt`、`footprint.txt`、`vmmap-summary.txt` 和 `sample.txt`。前兩個中止的採集目錄保存了最初未處理 `#TH` 斜線格式的原始輸出。表內只用修正 parser 後完整的 60 組。量測腳本與原始資料依交付所在 worktree 讀取，程式基準仍以 Git SHA 辨識。

同次 5 秒 sample 再次看到 replicant 路徑，`_updateReplicantsUnlessMenuIsTracking:` 的互斥分支共 151／2810 個主執行緒樣本。另見兩條 `com.apple.audio.IOThread.client`（多數樣本在等 semaphore，各有 11／26 個 sample 進入 Chorus 的未符號化 frame）與已映射的 Metal framework。這是已有暖機歷史的程序。其 IO 回呼功能、Metal 載入來源與負責重繪的 item 未確認，採樣與 graphics 成本按批次 0 歸因。

### 自動測試與本機建置

實作期跑批次對應測試及收尾全套。此 worktree 尚無 `Chorus.xcodeproj`，第一次建置前執行 `xcodegen generate`，新增檔案時重新產生（產生檔留本機）。所有建置用可重建的 cache，xcsift 篩選 stdout/stderr，保存命令與真實 exit status。以下從 repo 根目錄執行，`-derivedDataPath` 和 `--scratch-path` 直接導往 repo 規定的 cache。

```sh
set -o pipefail
CHORUS_IDLE_CACHE="$HOME/Library/Caches/DevBuild"
mkdir -p "$CHORUS_IDLE_CACHE"
swift test --package-path Packages/ChorusCore \
  --scratch-path "$CHORUS_IDLE_CACHE/Chorus_idle-budget_SPM" \
  2>&1 | xcsift -f toon -w -E
xcodebuild test -scheme Chorus \
  -derivedDataPath "$CHORUS_IDLE_CACHE/Chorus_idle-budget_DerivedData" \
  2>&1 | xcsift -f toon -w -E
xcodebuild build -scheme Chorus -configuration Release \
  -derivedDataPath "$CHORUS_IDLE_CACHE/Chorus_idle-budget_DerivedData" \
  2>&1 | xcsift -f toon -w -E
```

針對單項測試可用 `swift test … --filter SystemMonitorCadenceTests` 或 `xcodebuild test … -only-testing:ChorusAppTests/SystemMonitorStoreTests`，保留前述 cache 及 xcsift 參數。正式接受需全套兩條測試均成功並有 Release build 證據。本階段未執行產品建置與測試。

## 四、驗收條件

- [ ] **預算** 新版 B cold、B warm 各 3 個有效 run，每個 run ≥60 點，**逐次**符合 CPU mean ≤0.5% 且程序組 `top MEM` median ≤50,000,000 bytes。任一次超標即記失敗並分 cold／warm 追因，不能以其他 run 平均掩蓋。
- [ ] **比較** 舊、新各有同機完整 A／B 表格。A 逐項保留 Fi profile／功能有效狀態並記錄變化，無預算門檻。正式表格每列填 `Git SHA／bundle version／二進位 UUID | 狀態／cold-warm／run | settings fingerprint／helpers／音訊狀態 | n | CPU mean／median／p95 | MEM median bytes／MiB | threads median／max | App footprint／peak | raw evidence 路徑及排除理由`。
- [ ] **顯示及採樣** 選單列保持既有外觀、模式、單位、可見欄位與 VoiceOver 文字。固定同一輸入不得反覆寫 title／image／length。CPU/記憶體、GPU、網速、磁碟、電源、thermal、SMC、Wi-Fi、裝置與有效 unavailable 值對照現有 reader 或原版。面板開啟即安排一次採樣，速率暖機 follow-up 1 s，之後按批次 2 的自動 cadence 採樣。驗證設定頁已移除間隔控制，舊 profile 載入後自動採樣且保留其餘偏好。驗證五次開關、快速 close→reopen、換主副螢幕／縮放／亮暗色、介面切換、睡眠喚醒。狀態 B item 沒有凍結，且可見 fast 週期為 5 s。另驗 occlusion 20 s、detail 2 s、widget 2 s、共用時取最快需求及慢來源固定週期。
- [ ] **關窗生命週期** process list 和 peer summary 只在現有條件成立時啟動，關窗停止且重新開啟後恢復。仍顯示 TEMP 或 widget 時，相關採樣不被旁路取消。執行一次 slow reader／SMC unavailable 或中途取消，確認舊結果不覆蓋新畫面。確認歷史短長趨勢、重開後已有趨勢、網路峰值、雙線圖表與 panel layout 符合既有行為。
- [ ] **音訊** 實機或等價真實 HAL 環境，從 B 啟用後依原流程完成權限探測，驗證 per-app 音量／EQ、全域處理和指定輸出，換裝置或停用後相應 callback／probe／sessions 收尾。重啟恢復已啟用的設定。用既有 fake backend 測 probe 失敗、重試、快速關閉再啟用及 handoff，確認首段聲音和原本路由生效。無使用者授權時，以證據標實機未驗收。
- [ ] **背景功能** A 核對時鐘秒／分及日曆、同步有 peer／首次配對／被動發現與重連、已啟用的備份、Dock 快捷鍵、Tidy／Workspace、KeepAwake 來源、Lid 安全狀態與一般音控。實際觸碰需核准的系統功能由 Fi 或已獲核准的驗證者執行。確認 B 沒有停用功能造成的空轉回歸。驗收 diff 證明 helper 與安全界線維持基線，並跑既有 helper tests。
- [ ] **L2 交件** 交付兩套全測與 Release build 的 xcsift 輸出和退出碼、各批改動 SHA 與受控量測。於驗收環境切回改動前二進位演練回滾，確認原設定、面板、音訊與配對仍可用。由不同實作者的驗收者按本計畫重現，包含失敗情境、重啟狀態和已知限制。

### 假設與理由

- 「純選單列監控」採新安裝的完整四組監控欄位與可見 item。舊版維持 2 s 設定，新版採自動週期。B fixture 透過既有設定隔離其他功能的成本，未配置的固定背景服務照實量入。
- 以十進位解讀 50 MB，採與標竿同一個 `top MEM` 欄位並公布原始 binary 單位。用 warm 與 cold 都達標定義真實閒置，因使用者正常開窗後仍會回到 B。三個獨立 run、120 s settle、最近名次 p95 與保留高值是本計畫的量測決策。
- 選單列 fast 5 s 沿用批次 2 的設計底線，detail 與 widget 的 2 s 沿用原預設設定下的節奏。若以已核准的取捨仍未達標，先交數據，再提需要更改的明確範圍。
- **目前需 Fi 決定事項** 無。受控量測已有核准環境，真機切換由 Fi 或獲核准的驗證者操作。碰 helper／安全契約、發布或安裝等事項仍需另行授權。
