# Chorus 系統狀態面板實作計畫

**REQ-20261209-2** · 規劃候選 · 待跨家計畫審查與 Fi 核准深淺色設計

使用者在 Chorus 選單列展開 CPU 就能比較各類核心的負載，也能從其他模組的摘要、明細與趨勢快速定位瓶頸。範圍採 B（依 AirStats 全模組資訊密度），CPU 採 A（展開即見分核心），文案採 C（依介面語言 zh-Hant／en）。沿用 Swift 6、SwiftUI／AppKit、ChorusCore、macOS 26 以上與 Apple Silicon。

- 目標卡與參考圖為 `.coord-evidence/input/GOAL.md`、`ref-01` 至 `ref-11`。本計畫對照 Chorus 基線與下方固定版本的 AirStats 來源。
- 基線與整體回滾點為 `879ccfd6df8b96b3977289c58478c1e420290ac1`。每切片做獨立本機 commit 並在驗收記錄其父 SHA。單片撤回從最新片往前逐筆 revert 相關實作 commit，保留其他工作；有相依的後續切片先撤。設定保留舊欄位與原始值，不需資料重建。
- 初版規劃 commit 包含本計畫與兩張 PNG，本次審查修正 commit 僅更新計畫。產品實作風險初判 L1（本機唯讀面板與採樣）。跨家審查和 Fi 看圖核准後，才拆實作任務。驗收由不同家重跑完整產品測試和操作，後續交 Fi 試用。推送、整合、公證、sudo、主工作區、風扇行為、helper／XPC 均在授權範圍外。
- 所列產品檔僅供實作任務分派。保留狀態列、桌面 widget、peer、模組排序和既有狀態色契約。字串目錄由 A02 維護。

## 設計預覽

| 深色 | 淺色 |
| --- | --- |
| [深色原圖](../../.coord-evidence/design/monitor-dark.png) | [淺色原圖](../../.coord-evidence/design/monitor-light.png) |

![Chorus 深色面板設計](../../.coord-evidence/design/monitor-dark.png)

![Chorus 淺色面板設計](../../.coord-evidence/design/monitor-light.png)

兩圖顯示相同的繁中假資料。四欄是個別展開狀態的圖板，行程欄並排展示互斥的三種選擇。正式介面為現行 320pt 單欄 popover，內容在既有高度上限內捲動，設定頁尾固定。標題保留 disclosure、模組圖示、迷你走勢和右齊摘要；展開區使用短標籤、右齊等寬數值、必要時兩欄與滿寬歷史圖。16 顆以上依可用寬度換行，按 Mach slot 排序，每格可由 VoiceOver 讀出類別、核心編號與數值。狀態有文字與圖形提示；深淺色沿用 Chorus chrome 和語意色，長字串與 IPv6 可換行。預覽 CPU 是 E/P 裝置；S 核與未知型別在相同版位增加分組，待取樣以文字與空軌表示。

## 現況、範圍與優先序

Chorus 的正式入口是 `SystemMonitorPopoverRoot.detailView`。`SystemMonitorDetailView` 負責模組列、展開與採樣狀態，`SystemMonitorExtendedRows` 承接巢狀核心、磁碟 I/O、電池健康、Wi-Fi、行程 Top-5。資料路徑為 reader → `SystemMonitorSampler` → `SystemMonitorPartial` → `SystemMonitorStore` 的 snapshot 合併、retaining 與 history → popover。基線 `CoreLoads.values` 是扁平 `[Double?]`。CPU 總使用率、CPU 核心 ticks 和執行緒數已有採樣；只有詳細面板依設定請求 `.cpuCores`。既有 history 是記憶體內保留的長短走勢，網路兩方向已分列，磁碟為可用容量而非 I/O，行程歷史目前取排名陣列長度。

| 順序 | 參考 | 現況 → 計畫 |
| --- | --- | --- |
| 1 · CPU | 01 | 總負載／可選平鋪核心／執行緒 → 自動呈現 E/P/S／未知分組、各核與類別平均、1/5/15 分鐘平均負載、執行緒與使用率歷史 |
| 2 · 記憶體 | 02 | 容量、壓力、App／Wired／Compressed／Cached／Swap → 容量組成、壓力條、總容量、獨立記憶體 Top-5 與已用歷史 |
| 2 · GPU | 03 | 使用率及 driver 明細 → 利用率、共享記憶體已用／配置、Renderer／Tiler 與歷史 |
| 3 · 網路 | 04 | 上下行、主要介面、可選 Wi-Fi → 下行摘要、上行、當前介面區域 IP、訊號／連線速率與雙線歷史 |
| 3 · 磁碟 | 05 | 根卷宗、可清除、可選 I/O → 起始與其他掛載本機卷宗容量條、讀／寫與 I/O 雙線歷史 |
| 4 · 電池 | 06 | 電量、電源／時間、可選健康 → 電量條、轉接器、狀態／時間、健康／循環及電量歷史，保留 UPS 與無電池分支 |
| 4 · 溫度 | 07 | Thermal pressure、opt-in SMC → CPU 溫度摘要／歷史、熱壓力、現有 GPU 感測和唯讀 RPM |
| 5 · 高佔用程序 | 08、10、11 | CPU Top-5 → CPU／磁碟／耗能分頁，各有前五名、行程總數與等待／無活動／不可用狀態 |
| 5 · 系統 | 09 | 無本機系統模組 → uptime 摘要、機型／晶片／macOS 展開列 |

AirStats 查閱版本 `ae5b123899aafbc93ad9c7bdc05cc5656a65fc27`。其明細畫面使用分群和圖表，來源的 CPU 實作使用 Mach ticks、sysctl 反向層序假設與 weighted busy。Chorus 使用自己的面板、資料與版面，參考其欄位順序和密度。 [PanelModuleDetails.swift](https://github.com/byrencheema/airstats/blob/ae5b123899aafbc93ad9c7bdc05cc5656a65fc27/Sources/AirStatUI/Panel/PanelModuleDetails.swift) · [CoreGrid.swift](https://github.com/byrencheema/airstats/blob/ae5b123899aafbc93ad9c7bdc05cc5656a65fc27/Sources/AirStatUI/Charts/CoreGrid.swift) · [CPUCollector.swift](https://github.com/byrencheema/airstats/blob/ae5b123899aafbc93ad9c7bdc05cc5656a65fc27/Sources/AirStatKit/Collectors/CPUCollector.swift) · [Snapshots.swift](https://github.com/byrencheema/airstats/blob/ae5b123899aafbc93ad9c7bdc05cc5656a65fc27/Sources/AirStatKit/Core/Snapshots.swift)

## 檔案

| 責任 | 預計修改或新增 |
| --- | --- |
| 切片 1 · 核心模型與排程 | `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorExtended.swift`、`SystemMonitor.swift`、`SystemMonitorCadence.swift`、`SystemMonitorPanelLayout.swift`（同目錄） |
| 切片 1 · 讀取與保留 | `Chorus/Monitor/SystemCoreLoadReader.swift`、新增 `Chorus/Monitor/SystemCPUCoreTopologyReader.swift`、`Chorus/Monitor/SystemMonitorSampler.swift`、`Chorus/Monitor/SystemMonitorStore.swift` |
| 切片 1 · 介面與歷史 | `Chorus/UI/SystemMonitorDetailView.swift`、`SystemMonitorExtendedRows.swift`、`SystemMonitorSettingsView.swift`（同目錄）、`Chorus/Monitor/SystemMonitorStatusItemController.swift`、新增 `Chorus/UI/SystemMonitorDetailHistory.swift`、`Packages/ChorusCore/Sources/ChorusCore/SystemMonitorHistory.swift` |
| 切片 2 · 記憶體／GPU | 共用面板、模型、sampler、store、cadence、history；`Chorus/Monitor/SystemProcessReader.swift`；`Chorus/Monitor/SystemMonitorStatusItemController.swift` 將實際 panelExpanded 提供給 store 的 detail demand（以實際持有的 preferences 為單一來源） |
| 切片 3 · 網路／磁碟 | 共用面板、模型、sampler、history；`Chorus/Display/SystemNetworkReader.swift`、`Chorus/Monitor/SystemDiskReader.swift` |
| 切片 4 · 電池／溫度 | 共用面板、模型、sampler、history；`Chorus/Monitor/BatteryDetailReader.swift`、`Packages/ChorusCore/Sources/ChorusCore/SystemMonitorThermalPanel.swift`（沿用唯讀來源） |
| 切片 5 · 行程／系統 | 共用面板、模型、sampler、store、history；`Chorus/Monitor/SystemMonitorPreferences.swift`、`Chorus/Monitor/SystemMonitorStatusItemController.swift`（傳遞系統模組展開 binding）、`Chorus/Monitor/SystemProcessReader.swift`、新增 `Chorus/Monitor/SystemMonitorMachineInfoReader.swift` |
| 切片 1–5 · 雙語暫用字 | 切片 1 新增 `Chorus/UI/SystemMonitorDetailStrings.swift`，切片 2–5 可在同檔補各自欄位 |
| 測試 | `Packages/ChorusCore/Tests/ChorusCoreTests/SystemMonitor{Extended,Cadence,History,PanelLayout,PanelOrder}Tests.swift`；`Tests/ChorusAppTests/SystemMonitor{Sampler,Store,ExtendedReader,Reader,PanelAlignment,PopoverHeight,PanelModuleOrderUI,Preferences,SettingsEffect}Tests.swift`；需要新 fixture 優先用 `Tests/ChorusAppTests/SystemMonitorStyleFixtures.swift` |
| 資源 | `Chorus/Resources/Localizable.xcstrings` 只列下方交 A02 的工作，不進本任務或非 A02 實作 commits；新增 Swift 檔後 `xcodegen generate`，生成的 project 留在本機 |

## 步驟

### 切片 1 · CPU 大小核與共用歷史

- [ ] **來源與模型。** 在 `CoreLoads` 保留原 `init(_ values: [Double?])`、`values` 比例與缺值語意，新增同長度的 `kinds: [CoreKind]`（`.efficiency, .performance, .super, .unknown`），無分類或長度錯誤時全為 unknown。保留原 `SystemMonitorDelta.coreLoads(previous:current:)` 行為，取樣完成後附上分類；UI 以索引作穩定識別，群組百分比採有效格的算術平均，無有效格顯示「—」。總使用率仍取既有 host CPU 採樣；類別平均是等核心權重，和全機百分比無加總關係。加入 `CPULoadAverage(one:five:fifteen:)` optional snapshot 欄，`.fast` 且詳細面板展開 CPU 時以 `getloadavg` 取完整三值，失敗獨立清空。使用既有 `SystemTaskCounts.threads`。
- [ ] **核心類型解析邊界。** 保持 `PROCESSOR_CPU_LOAD_INFO` 為負載來源，按回傳索引取各核 ticks；核種不能從負載、QoS、tick 比例或 CPU 品牌猜出。用 `sysctlbyname` 讀 `hw.nperflevels`、`hw.perflevelN.logicalcpu` 與 `hw.logicalcpu` 核對層級及計數。Apple 文件保證 N 越小代表較高效能層級，Mach 陣列順序則沒有公開保證。`hw.perflevelN.name` 是可讀但未列於該公開文件的字串，僅接受明確的 Efficiency、Performance、Super。 [Apple · Determining system capabilities](https://developer.apple.com/documentation/kernel/1387446-sysctlbyname/determining_system_capabilities)
- [ ] **slot 對位與降級。** `SystemCPUCoreTopologyReader.read(expectedCount:) -> [CoreKind]` 用 Mach `PROCESSOR_BASIC_INFO` 的 `slot_num` 把 payload 索引連到 IORegistry IODeviceTree 的 CPU 結點 `logical-cpu-id`；該屬性與 `cluster-type` 是非公開資料契約，透過 IOKit 公開讀取介面取值。XNU 來源顯示兩個 Mach flavor 共用同一 processor array 走訪，這是實作證據；實機照驗收比對。檢查完整 Mach array 長度、ID 唯一和 registry 可一對一對位，並核對有效層級計數與 Mach count。E 類 slot 需要 registry E 與 sysctl Efficiency 計數相符；registry P 只視為非 E 類候選，僅在剩下恰有一個已知非 E 層級、計數吻合時用其 sysctl 名稱（M4 → Performance，所查 M5 → Super）。S/P 同時存在時，能驗證的 E 可保留，無法可靠區分的槽標未知。日後有實證的可區分 registry 欄位，再補映射。整體失配全標未知；未知仍顯示全部各核負載。計畫階段在 Mac17,2 讀到 Mach slots 0…9、registry 0…5 標 E、6…9 標 P 而 sysctl 報 Super 4／Efficiency 6。尚需在其他實機建立對位證據。 [XNU host_processor_info](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/host.c) · [XNU processor_info](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/processor.c)
- [ ] **生命週期。** topology 快取在 sampler actor，首次有效請求讀取，reset 或 core count 變動重建。同數量但資料讀取失敗清核心基線與分類；基線已過期時重熱身並重驗分類。縮短的 Mach buffer 算 reader failure，不產生較短、看似有效的核心資料；以 `defer` 釋放 Mach 與 IOKit 資源。新增 sampler 注入 seam 測 topology 與平均負載讀取。
- [ ] **正常入口和設定。** cadence inputs 增加 `detailExpanded: Set<SystemMonitorMetric>`（預設空），store 讀取現有 `SystemMonitorPreferences.panelExpanded`；CPU disclosure 寫入後經現有 preferencesChanged 路徑重算，必要時補 popover 的變更通知。只在 detail consumer 開啟、CPU 啟用並展開時，把 `.cpuCores` 加進 effective request，包括過往未勾選 `.cpuCores` 的設定。隱藏設定 UI 的分核心開關及其拖曳列，解碼／編碼與原順序 raw keys 保留。舊 `.cpuCores` 資料從 panel demand 排除再按條件加入，避免偷跑；關閉／收合／停用時移除核心和 load average 的呈現與待更新請求；retaining 即使 idle 也移除舊 `.cpuCores`，CPU 總負載其他 consumer 照原 cadence。重開走 store 新 rate 指標 warmup 路徑。
- [ ] **CPU 明細與歷史。** 在既有 disclosure 下渲染分組、百分比、Load／Threads；ready→warmup／failed 不顯示舊數值謊報即時。共用 `SystemMonitorDetailHistory` 加 5 分鐘／24 小時切換，使用 bounded history（近期可加獨立 300 個一秒 bucket，長期沿用 288 個五分鐘 bucket），同時保留原 header sparkline 的短歷史與自動選擇。以時間和可用點為準，單一慢系列的正常採樣間隔不畫成人為掉線；真正 read failure／遺失樣本斷線，缺值排除統計，24h 統計註明是 bucket 平均序列。雙線用同一 scale、不同線型並有標籤；固定百分比軸 0–100，無足夠點顯示等待。有視窗選擇和展開狀態時數值更新不重設。

### 切片 2 · 記憶體與 GPU

- [ ] **記憶體。** 用 `MemoryUsage` 以實體總量為分母分配 App／Wired／Compressed；其餘用中性色，Cached 獨立標註可回收，與組成分母分開。用 `availablePercent` 推導可用比例時沿用 Chorus 的估算標註，僅有壓力等級時顯示等級。已用百分比歷史新增來源系列，保留原 `.memoryUsed` bytes。記憶體 Top-5 取獨立的 footprint 排名（含 CPU 0 的項目），與切片 5 共用一個本使用者 PID 掃描，擴充 request 的 panel demand 以記憶體或行程展開觸發現有 `.processes` 來源，結果分欄合併。只啟用記憶體仍有 Top-5，面板關閉則不啟動掃描。行程讀取失敗不影響記憶體條與圖。
- [ ] **GPU。** 用 `SystemMonitorGPUDetail` 放 Renderer／Tiler 與 shared memory 使用／配置比例；分母缺失時只畫有值的讀數，避免顯示虛假的容量。保留現有 unsupported 退化與重探語意。GPU 歷史只接受有效 utilization。

### 切片 3 · 網路與磁碟

- [ ] **網路。** 沿用 `NetworkRate` 統計範圍和速率，主介面以既有方式選擇。對同一輪 `getifaddrs` 用介面名篩 active、非 loopback 的有效 IPv4，沒有則取非 loopback IPv6 或介面名；IPv6 可保留 scope 供讀取。Wi-Fi 顯示既有 RSSI／tx rate、RSSI 有值時以 −90 至 −30 dBm 線性 clamp 畫相對訊號條，讀數顯示原 dBm；未授權 SSID 或 Ethernet 仍有上下行與介面資訊。僅本機讀取，歷史沿用 `.netDown/.netUp`。
- [ ] **磁碟。** 保留 `snapshot.disk` 為起始卷宗與既有狀態色來源，另用 `FileManager.mountedVolumeURLs(includingResourceValuesForKeys:options:)` 列本機非隱藏卷宗，要求 `volumeIsLocal == true`，保留外接實體卷宗；磁碟映像若無可靠識別則同樣依本機可見卷宗處理。依 volume identifier 排除根卷宗別名並去重、根卷在前，逐卷處理掛載變動或讀取失敗。容量一律以 important usage 可用值為基礎，clamp 到 total 後推 occupied，保留可清除語意。`DiskIORate` 為系統讀寫而非 per-volume，沿 `.fast` 附加兩個歷史系列，尊重既有 I/O 開關。

### 切片 4 · 電池與溫度

- [ ] **電池。** 沿用 `PowerReading`、`BatteryHealth`、UPS 或 desktop fallback；電池新增已知轉接器瓦數／名稱的 optional 欄，使用 IOPowerSources 現行匯出的 `IOPSCopyExternalPowerAdapterDetails`，只在展開且接電時讀取，無結果省略名稱或顯示未知。選用既有健康度開關，保留計算中／剩餘時間、充電／接電／電池狀態；無電池也無 UPS 仍隱藏。使用 `.battery` 歷史。 [AirStats PowerCollector 供應來源對照](https://github.com/byrencheema/airstats/blob/ae5b123899aafbc93ad9c7bdc05cc5656a65fc27/Sources/AirStatKit/Collectors/PowerCollector.swift)
- [ ] **溫度。** 由 `SystemMonitorThermalPanel` 共用 SMC 現有已分類 CPU／GPU 感測值與既有 RPM，溫度歷史統計列用目前 locale 的溫度單位格式。CPU 圖與摘要取同一代表值（沿用摘要的選取規則）；沒有 CPU 溫度就以既有 thermal pressure 顯示且圖表不可用。SMC off／blocked／partial 維持可辨識，0 RPM 是有效值，無風扇不佔行。只讀現有 SMC payload，維持目前設定、權限與採樣預算。

### 切片 5 · 高佔用程序與系統

- [ ] **行程排名。** 保留本使用者與既有 PID 上限，在展開高佔用程序時沿既有 3 秒來源使用 `proc_pid_rusage(RUSAGE_INFO_V6)` 收 per-PID start identity、read/write bytes、energy nJ、footprint，沿既有 CPU 時間來源或使用同筆核對過的 CPU nanos。用 PID + start identity 跨樣本配對，delta/elapsed 得 B/s；能源差值 ÷ 1e9 ÷ 秒得 W，UI 顯示 mW。不可讀或重用 PID 不進排名，counter 回退單項無效。正值降序、同值 PID 遞增、先算排名再限五，名稱與圖示沿用現有 App lookup 和 fallback。重用 rusage footprint 避免雙重 syscall，只有記憶體展開時省略能源／磁碟差值工作；必要時量測掃描耗時。資料初次用三個頁籤的各自狀態顯示準備中、無活動或不可用。部分 PID 有讀數則允許排名，有明確錯誤語意以免宣稱全系統。Header 取既有 `taskCounts.tasks`（系統 task 計數，和本使用者榜不同）；`.processCount` 歷史以有效 task count 更新，禁止用排名長度。
- [ ] **系統。** 新增 panel-only System disclosure，放在既有可排序模組之後、peer 區之前。展開狀態由 `SystemMonitorPreferences.panelSystemExpanded: Bool` 持久化，使用同一個 `UserDefaults` 寫入獨立 key `chorus.monitor.panelSystemExpanded`。缺 key（含升級前的設定）預設 `false`（收合），兩種狀態皆保存，重開 popover 或重啟 App 時讀回。正式入口 `SystemMonitorPopoverRoot.detailView` 傳入獨立的 `Binding<Bool>`。既有 `panelExpanded: Set<SystemMonitorMetric>` 和 `chorus.monitor.panelExpanded` 的 metric raw-value 字串陣列照原方式讀寫，兩個 disclosure 狀態互不影響。以只在 popover 內存活的 60 秒 `TimelineView` 更新 uptime（開啟即更新），取 `ProcessInfo.systemUptime` 及 `operatingSystemVersion`，用 `sysctlbyname` 讀取有值的 `hw.model`／`machdep.cpu.brand_string`。快取靜態本機資料；機型能解析人類可讀名稱才替換識別碼。無讀數顯示未知。沿用 panel visibility 和 scroll。系統模組維持 panel-only，不進共用 metric enum、排序資料或 detail demand。

## 本地化鍵與暫用字

利用現有系統／App 語言選擇規則，面板新增鍵用 `systemMonitor.detail.` 前綴、穩定 suffix。切片 1 新增 App UI 檔 `Chorus/UI/SystemMonitorDetailStrings.swift`，集中供應下表 zh-Hant／en 暫用字和 placeholder，後續切片依欄位補齊。依 App 實際生效的語言選字（含跟隨系統），回傳已格式化的 `String`。新增暫用字在 SwiftUI 以 `Text(verbatim:)` 顯示，避免讓 Xcode 把這些新增鍵擷取進字串目錄。A02 補齊兩語目錄後，統一在此檔改接標準 lookup。數字採目前 locale；測試識別碼依 metric／field／slot，與譯字無關。純資料名稱如 App、macOS、SSID、卷宗由系統提供。

| suffix | zh-Hant | en |
| --- | --- | --- |
| `core.efficiency` / `core.performance` / `core.super` / `core.unknown` | 效率核／效能核／超級核心／未知類型 | Efficiency cores / Performance cores / Super cores / Unknown core type |
| `core.accessibility` / `loadAverage` / `threads` | {類別}，核心 {編號}，{使用率}／平均負載／執行緒 | {kind}, core {number}, {usage} / Load average / Threads |
| `history.recent` / `history.day` / `history.now` / `history.stats` | 5 分鐘／24 小時／現在／最低 {值} · 平均 {值} · 最高 {值} | 5 min / 24 hr / Now / Min {value} · Avg {value} · Max {value} |
| `memory.app` / `memory.wired` / `memory.compressed` / `memory.cached` / `memory.swap` / `memory.pressure` / `memory.total` / `memory.top` | App／固定／已壓縮／快取／交換空間／記憶體壓力／總容量／記憶體佔用前五名 | App / Wired / Compressed / Cached / Swap / Memory pressure / Total / Top memory processes |
| `gpu.memory` / `gpu.renderer` / `gpu.tiler` | 共享記憶體／渲染器／圖塊處理 | Shared memory / Renderer / Tiler |
| `network.download` / `network.upload` / `network.localIP` / `network.signal` | 下行／上行／區域網路 IP／Wi-Fi 訊號 | Download / Upload / Local IP / Wi-Fi signal |
| `disk.read` / `disk.write` / `disk.capacity` / `disk.free` | 讀取／寫入／{已用}／{總量}／{容量} 可用 | Read / Write / {used} of {total} / {capacity} free |
| `battery.adapter` / `battery.health` / `battery.cycles` / `battery.state` | 電源轉接器／電池健康度／循環次數／狀態 | Power adapter / Battery health / Cycles / State |
| `thermal.pressure` / `thermal.fan` | 熱壓力／風扇 {編號} | Thermal pressure / Fan {number} |
| `process.cpu` / `process.disk` / `process.energy` / `process.running` / `process.noActivity` | CPU／磁碟／耗能／{數量} 執行中／無活動 | CPU / Disk / Energy / {count} running / No activity |
| `system.title` / `system.model` / `system.chip` / `system.uptime` | 系統／機型／晶片／開機時間 | System / Model / Chip / Uptime |
| `state.warmingUp` / `state.unavailable` / `state.unknown` | 等待取樣／無法讀取／未知 | Waiting for sample / Unavailable / Unknown |

A02 一併掃描切片內遷移到面板的既有 title、單位、壓力、充電、無硬體、估計、時間及 AX 文案，重用可用既有鍵。程式內對應的 raw identifier 保持穩定，測試覆蓋語言切換。

## 測試

- [ ] 產品修改前保存基線的 CPU／記憶體 panel 截圖、設定排序、已開／收合、popover 高度及 reader 呼叫 log，作差異與回滾對照。
- [ ] Core 套件 `swift test --package-path Packages/ChorusCore`。依全域規則，實體 scratch 置於 `~/Library/Caches/DevBuild/Chorus_monitor-airstats_display_spm`，用原 `.build` symlink 或 `--scratch-path` 指到該處。完成後的完整 app 驗證使用 `xcodebuild test -scheme Chorus -derivedDataPath "$HOME/Library/Caches/DevBuild/Chorus_monitor-airstats_display_xcode"`；新增檔案先 `xcodegen generate`。保持 AGENTS.md 的兩個測試入口，只有 build 資料位置變更。
- [ ] 非 A02 的切片，在每次 Xcode build（含 `xcodebuild test`）前確認字串目錄乾淨。Build 後執行 `git diff --name-only HEAD -- Chorus/Resources/Localizable.xcstrings`。若 build 改寫目錄，執行 `git checkout HEAD -- Chorus/Resources/Localizable.xcstrings` 還原並重查。提交前確認 `git diff --name-only` 與 `git diff --cached --name-only` 均未列出 `Localizable.xcstrings`。
- [ ] Core fixtures 驗證 E/P、E/S、S/P 有歧義、單層／缺名、錯誤總數、重複 slot、Mach 次序打亂、讀取失敗、單一無 ticks、合法零與 32-bit wrap。驗證算術平均只計有效核心、index 對位與不相依欄位仍可用。以 Core cadence 測舊 CPU-only、舊核心開啟／關閉兩種 prefs、CPU collapsed、無 CPU 但有舊 core toggle、status-only、widget-only。用 Store／Sampler 測合併、retaining、重開與失敗後重新 warmup。
- [ ] History fixtures 驗證 5m 邊界／24h 有界、跨 cadence 不重複寫入慢系列、失敗與 gap、統計排除缺值、雙線同 scale、現有 header sparklines 行為。Memory／GPU tests 驗證分母 0、cached 不進使用組成、pressure 只有 level、idle process 仍能入 memory 榜、GPU unsupported／分母未知。
- [ ] Network／Disk tests 驗證 Ethernet、SSID 拒絕、IPv6 寬度、介面切換後速率再 warmup、掛載卸載、重複 APFS 別名、權限拒絕、容量上下界及讀寫單位。Battery／Thermal fixtures 驗證 UPS、桌機、無轉接器、健康缺值、SMC off／blocked、fanless 和 0 RPM。Process tests 驗證 nil／0、CPU >100%、排序 ties、PID reuse、counter reset、失敗不偽裝成 0、部分結果、nJ→mW、全局 task count 不用排名長度、2 個需求同時出現只掃一次。System fixture 驗證 uptime、硬體欄位缺值與可折疊。`SystemMonitorPreferencesTests` 驗證舊 prefs 缺獨立 key 時預設收合，展開與收合都可在新建 preferences 後讀回，切換 System 不改動 `panelExpanded`。正式入口 smoke 驗證關閉再開 popover 與重啟 App 後的狀態。
- [ ] 真機在設定有／無 legacy cpuCores 各測一次，開啟 popover 後展開 CPU，抓兩個連續採樣與 topology 診斷；比對 `sysctl hw.nperflevels` 與逐層 `name/logicalcpu`、Mach BASIC slot 和 IORegistry `logical-cpu-id`。至少一台 E/P、能取得時加一台 E/S／S/P；缺的實機標未驗證。合蓋／喚醒驗證只需既有正常睡醒操作，或以 sampler 時鐘注入重現長間隔。收合及關閉後核對 CPU detail 和行程採樣計數停止。
- [ ] 深淺色及 zh-Hant／en 經正式 popover 入口手動 smoke；核對 320pt 的畫面、固定頁尾、scroll 高度、長名稱和多核心換行、鍵盤與 VoiceOver 焦點順序、Reduce Motion、色彩以外的標識、斷線與空資料。另為 S 核、未知類型和等待取樣各留一張實作 smoke 截圖，記錄實機或 fixture 來源。逐模組與預覽核對相同的標題、欄位和順序；畫面可用實機有資料的等效狀態。切片 2 與 5 量測正式入口面板關閉時無額外 PID 掃描、兩榜全開最多每個 `.processes` tick 一次 PID 掃描。
- [ ] 實作者每片留單元＋操作 smoke 證據，整體交付前重跑完整套件和 app tests。不同家驗收者對同一實作候選 SHA 重跑並提交 log、實機截圖和驗收判定。記錄 commit、機器、命令、exit、測試數量、輸出路徑與 sha256；exit 0 且測試數量可核對才可標 PASS。macOS app tests 需可執行 Chorus 的 Apple Silicon Mac；若派用 box 且環境吻合，才套用 §9 所列 test-gate／記憶體前置及沙箱規約。證據按 candidate SHA 分目錄，§9 的八檔與 scope diff 由實作／驗收階段補齊。

## 驗收條件

- [ ] 切片 1 在 CPU 展開當下可看見分核心區和適用的等候狀態，第二個有效樣本顯示每核、種類與分組負載。無須改設定，舊 CPU 核心開關不影響此行為。未知拓撲仍有正確個數與各核數值。關閉、收合、停用 CPU 或畫面無需求時不額外採樣該區。
- [ ] 切片 2–5 逐個覆蓋對照表八個後續模組，互不掩蓋已有讀數；CPU 之外沒有額外強制展開。拆任務時依測試清單為每片列出 2–3 條可勾選的驗收條件，對應 fixture 或來源日誌，核對數值定義、單位和顯示狀態。
- [ ] 依語言切換，軸標籤、分組、失敗狀態、頁籤和可存取敘述一致，兩種外觀皆可讀。全展開時以捲動檢視，popover 能縮回，既有標題列、設定頁尾、拖曳排序、狀態項和 widget 驗證通過。
- [ ] `git diff --name-only <切片基線>..<候選SHA>` 符合每片允許範圍；完整套件、app tests、跨家操作證據、Fi 的設計核准均可追溯。交試用後仍需 Fi 另行決定整合。

## 假設與理由

1. 320pt 與既有自訂順序優先於照搬參考面板寬度與預設排列；同時展開多個模組時沿用既有高度與捲動管理。
2. E/P 是參考裝置的實例。S（Super）和未知狀態在資料形狀先保留。S/P 混合機的 slot 分界缺少本次可驗證的來源，預設未知並保留可證明的分組。
3. 既有細項開關繼續管 Wi-Fi、磁碟 I/O、電池健康與 SMC。預覽代表這些選項開啟的狀態。額外資訊以 ref-01…11 實際出現欄位為準。AirStats 的公共 IP 查詢、配件電池和其他截圖以外的擴充可另立需求。
4. 記憶體寫「已使用」時採 Chorus 現行計法。行程排行沿用本使用者可讀範圍，能耗是 kernel 計數器區間估算，與全機耗電是不同來源。App 不需要取得他人行程或新權限。
5. 負載分組視覺比照同一拍板。圖上亮色百分比標示資訊層級；實作色值以既有狀態 palette 與對比測試為準。歷史短窗為 5m、長窗為 24h，初期實際只顯示採到的時間跨度。
6. 「系統」展開狀態比照既有模組跨開關與重啟保留，使用獨立布林值，讓舊版設定可直接沿用且不必遷移。初次顯示收合以維持原有面板密度。
