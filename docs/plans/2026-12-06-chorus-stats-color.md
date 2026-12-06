# 實作計畫：系統監控狀態色改為綠／黃／紅，加上遲滯，並出可辨識的測試版（r3）

- 需求：REQ-20261206-1（任務鍵與通知鍵都是 `chorus-stats-color`）
- 版本：**r3**。r3 只修第二輪複審（`.coord-evidence/plan-review-r2.md`，sha256 `150a986551d649b2abaacb37ec83f2526b00055d7aebbebb0c603a30f9f056cc`）殘留的 High 1：證據與候選包檢核改成每次執行都用新的結果路徑和空的輸出目錄，先確認當次測試通過，再只驗當次產物（§3.1、§4.4、S10-b、§5A 第 14 條、§5B B4，對照見 §11.1）。r2 的 commit 是 `aace93abfa3053318e9ca297a68e9e35af1a86a4`。r2 依計畫審查 r1（`.coord-evidence/plan-review-r1.md`，sha256 `020023d302c508adf018afc8d1189e1aa4ec0812db1f2570249b5d9a8e4a40df`）修正三項 High，並順手處理兩項其他發現。r1 的 commit 是 `69b429e89c37db145a8497afeeb18909831476e6`，修訂對照見 §11。
- 基線 commit：`1aadcae44b6765f12ff09f65eb7b4ad62b7bbdc2`（`origin/main`，已包含 PR #6 menubar-app-list 的合併；1.16.1 b170）
- 分支／worktree：`gixiphy/stats-color`，`/Volumes/Coding/orca/workspaces/Chorus/stats-color`（M5）
- 回滾點：`1aadcae44b6765f12ff09f65eb7b4ad62b7bbdc2`。本卡只改程式與 build 設定，不寫使用者設定，也不改資料格式，所以回滾只需回到這個 commit，不必還原任何資料（見 §7）。
- 風險等級：**L2**。理解卡寫的是 L1，本計畫往上調一級，理由見 §9 第 2 條。
- UI：會改變使用者看得到的顏色。Fi 已在 2026-12-06 14:08 免除本項的設計預覽圖（決定頁 eb788d44），所以本計畫不附深淺色預覽。實作後的證據圖在 S9 產出。
- 拍板者核准的門檻：CPU／GPU 低於 60 綠、60～85 黃、超過 85 紅；記憶體跟著 macOS 記憶體壓力 normal／warning／critical，對應綠／黃／紅；硬碟已用低於 80 綠、80～90 黃、超過 90 紅。**本計畫不改這些數字。**

---

## 0. 現況對照（在基線 commit 讀程式，靜態閱讀）

| # | 位置 | 現況 | 與目標卡 `input/CURRENT.md` 的差異 |
|---|---|---|---|
| 0.1 | `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusStyle.swift:328-341` | `SystemMonitorStatusThresholds.cpuGPUMemory`：≥70 為 `.warning`，≥90 為 `.critical`，其餘 `.primary`。`diskUsed`：≥90 為 `.warning`，≥95 為 `.critical`。這兩個都是無狀態函式，沒有遲滯 | 與 CURRENT 相同 |
| 0.2 | `SystemMonitorStatusItem.swift:466-472` | `SystemMonitorStatusItemTint` 只有 `primary`、`secondary`、`warning`、`critical`、`unavailable` 五種，沒有綠色那一檔 | 相同 |
| 0.3 | `SystemMonitorStatusItem.swift:683-686`、`960-963` | 記憶體顏色是用「已用 ÷ 總量」的百分比套 70／90，沒有用 `MemoryUsage.pressure` | 相同 |
| 0.4 | `SystemMonitorStatusItem.swift:631-632`、`657-660`、`685-686`、`714-715` | 個別模組在 `valueOnly` 模式時，tint 被強制設成 `.primary`，所以只顯示數字的個別模組**完全不變色** | CURRENT 沒提到 |
| 0.5 | `Chorus/UI/SystemMonitorStatusGlyphRenderer.swift:55-68`、`170-180`、`222-228`；`SystemMonitorStatusItemView.swift:343-347`、`443-445` | 合併圖示 `cpuGPU`、`memoryDisk` 兩組畫成**黑色 alpha 的 template 圖**，由選單列統一上色，GlyphKey 也把 `colorMode` 固定成 `.monochrome`。所以在預設的「合併圖示＋雙行」樣式下，CPU／GPU／記憶體／硬碟的環**不會出現任何狀態色**。只有單行樣式的主值文字會套用 `column.tint`（`SystemMonitorStatusItemView.swift:449-460`） | **與 CURRENT 不同**：CURRENT 說「選單列已經會依狀態上色」，但這只在個別模組的圖示模式與合併單行文字成立，預設樣式沒有顏色 |
| 0.6 | `SystemMonitorStatusItemView.swift:669-677`；`GlyphRenderer.swift:266-281`、`705-723`；`SystemMonitorPeerRows.swift:111-125` | 各處 tint 對應的顏色：選單列 `warning` 是 `systemOrange`，`critical` 是 `systemRed`，`primary` 是 `labelColor` | 相同 |
| 0.7 | `Chorus/UI/SystemMonitorDetailView.swift:272-331`（`rowHeader`）、`603`（`MonitorHeadlineTextField` 固定用 `.labelColor`）、`302-304`（圖示固定用 `secondaryText`） | 面板上 CPU、GPU、記憶體、硬碟的標題列，圖示和摘要數字**都沒有狀態色** | 相同 |
| 0.8 | `SystemMonitorPeerRows.swift:55-80` → `SystemMonitorStatusItemFormatting.peerSummaryColumns` | 面板中的「其他裝置」列，使用與選單列**相同**的 `stackColumns` 和 `GlyphRenderer`。所以改 tint 會一併影響這些列 | CURRENT 沒提到 |
| 0.9 | `Packages/ChorusCore/Sources/ChorusCore/SystemSummaryMessage.swift:17-34`、`95-` | 對端送來的摘要只有 `memoryUsedPercent`，**沒有記憶體壓力**。轉成 snapshot 後，`memory.pressure` 一律是 nil | CURRENT 沒提到 |
| 0.10 | `Chorus/Monitor/SystemMonitorStore.swift:7-8`、`86`、`113`、`177`、`248`、`257`、`300-308` | `@MainActor @Observable` 的 store，`snapshot` 在 6 個地方被指定。記憶體壓力在 `300-307` 由 `MemoryPressureMonitor` 或 sysctl 填入 | — |
| 0.11 | `Chorus/UI/SystemMonitorPanelDesign.swift:38-47` | 面板已有可隨深淺色切換的 `Palette.warn`（淺 #B45309／深 #FF9F0A）與 `Palette.hot`（淺 #C8102E／深 #FF5A4F），供高佔用程序列使用 | — |
| 0.12 | `Chorus/UI/SettingsView.swift:159-165` | 「一般」分頁的「版本」列顯示 `"\(short) (build \(build))"`。App 沒有使用系統的 About 面板（找不到 `orderFrontStandardAboutPanel`），所以這一列就是使用者看得到的「關於」版號位置 | — |
| 0.13 | `project.yml:167-173`、`Chorus/Support/Info.plist:21-24`；`scripts/package.sh:43-55` | 版本在 `project.yml` 的 `info.properties`：`1.16.1`／`170`。`package.sh` 一律把 build +1，還會安裝到 `/Applications`，所以**本卡不能用它** | — |
| 0.14 | `Chorus/UI/SystemMonitorSettingsView.swift:104-206`（選單列系統狀態區）、`289-294`（「顏色」選單：`colorMode` 單色／狀態色） | 設定頁沒有任何可以輸入門檻數字的地方 | 相同 |

---

## 1. 設計總覽

| 代號 | 設計 | 理由 |
|---|---|---|
| D1 | `SystemMonitorStatusItemTint` 新增兩個 case：`.normal`（綠）、`.caution`（黃）。CPU、GPU、記憶體、硬碟這四項只會產生 `.normal`、`.caution`、`.critical`、`.unavailable`、`.primary`（`.primary` 只在記憶體壓力讀不到時使用，見 D4） | 沿用原本那條 tint 路徑，不另外做一套上色管線。電池、溫度、Wi-Fi 仍然產生原本的 `.primary`、`.warning`、`.critical`，所以它們的顏色**完全不變** |
| D2 | 「黃」是新的 `.caution`，不重用 `.warning`（systemOrange） | 如果改 `.warning` 的顏色，電池、溫度、Wi-Fi 會被默默改色，違反目標卡第 6 條。代價是四項指標的黃色和電池、溫度的橙色會並存，見 §6 假設 A3 |
| D3 | 門檻與遲滯寫成純值型別（ChorusCore）：`SystemMonitorStatusBand`、`SystemMonitorStatusThresholdSet`、`SystemMonitorStatusLevelTracker` | 方便用單元測試鎖住。日後若要讓使用者自訂門檻，只需要把設定值傳進 `ThresholdSet`（見 §8） |
| D4 | 記憶體：`pressure` 對應顏色為 `.normal`→綠、`.warning`→黃、`.critical`→紅。`pressure == nil` 時使用 `.primary`（中性前景色，不表示好壞），**不會**退回用已用百分比判斷 | 目標卡第 2 條要求不再用已用百分比決定記憶體顏色。記憶體壓力本身就是分級值，核心對它已有遲滯，所以不再另加 |
| D5 | 遲滯規則採「回退要多走一段」：升級立即生效，降級時要把數值加上 margin 之後仍落在較低的等級才降。CPU／GPU 的 margin 是 5，硬碟是 2 | 不採「連續 N 次取樣」：store 合併 partial 樣本時，未更新的欄位會原值再送一次（`SystemMonitorStore.swift:300`），所以用次數計算會被重複值干擾。margin 規則對重複值是冪等的 |
| D6 | 遲滯狀態放在 `SystemMonitorStore`（每台機器一份），選單列與面板都讀 `store.statusLevels`，確保兩邊顏色一致 | 單一來源，不會出現選單列已經變黃、面板還是綠的情況 |
| D7 | 合併圖示 `cpuGPU`、`memoryDisk`：在 `ring.colorMode == .status`（預設值）時，改成畫上實際顏色、不再是 template。軌道使用前景色加原有的 inactive alpha，進度弧使用狀態色，中央符號使用前景色。`colorMode == .monochrome` 時維持現在的 template 行為 | 不這樣改的話，預設樣式根本看不到顏色（0.5）。這和 `batteryThermal` 已有的實際顏色畫法相同，不是新管線 |
| D8 | 文字顏色：個別模組在 `valueOnly` 時，CPU、GPU、記憶體、硬碟也套狀態 tint。合併的 `cpuGPU`、`memoryDisk`，主值與次值文字在「單行」或「valueOnly」時套各自的狀態 tint；雙行加環時文字維持前景色，由環表達顏色。`colorMode == .monochrome` 時，文字的 `.normal` 顯示成前景色（不顯示綠色），`.caution`／`.critical` 仍然上色，和現在單行文字在單色模式下仍會變橙／紅的行為一致 | 目標卡第 4 條要求「合併圖示與個別模組兩種樣式都要變色」。單色模式的使用者在正常狀態下，看到的畫面和現在完全相同 |
| D9 | 面板：CPU、GPU、記憶體、硬碟的標題列，**符號圖示**與**摘要數字**套狀態色。展開時摘要數字會隱藏（`showsHeadline`），所以圖示一定要變色。摘要內容不變：記憶體仍顯示已用容量，硬碟仍顯示可用容量 | 目標卡第 4 條要求「不要默默拿掉數字」。展開時還有圖示可以看出顏色 |
| D10 | 顏色集中定義在新檔 `Chorus/UI/SystemMonitorStatusPalette.swift`。`.normal` 用綠色（淺 #248A3D／深 #30D158），`.caution` 用黃色（淺 #9C7A00／深 #FFD60A）。`.critical` 在選單列沿用 `systemRed`，在面板使用 `Palette.hot`。顏色用 `NSColor(name:)` 依 appearance 解析 | 淺色選單列上的 systemGreen／systemYellow 對比度大約只有 2:1，看不清楚。每種顏色在深淺兩種背景下都要用測試鎖住 ≥3:1（S8） |
| D11 | 「其他裝置」列（0.8）跟著改用新門檻與綠黃紅，但**不套遲滯**（無狀態分類）。對端記憶體沒有壓力資料，所以依 D4 顯示中性色 | 共用同一路徑，不另外分岔。要讓對端也帶壓力資料，必須改 wire format（跨版本相容，屬 L2 以上），不在本卡範圍內，記為後續建議 |
| D12 | 測試版標記：`project.yml` 的 Chorus `info.properties` 新增 `ChorusBuildTag: "$(CHORUS_BUILD_TAG)"`，Chorus target 的 `settings.base` 新增 `CHORUS_BUILD_TAG: ""`。打測試包時在 xcodebuild 命令列加上 `CHORUS_BUILD_TAG=stats-color-t1`。「版本」列在標記不是空字串時，改顯示 `1.16.1 (build 170) · 測試版 stats-color-t1`。**`CFBundleShortVersionString`（1.16.1）與 `CFBundleVersion`（170）都不改** | 不能動 170 或 1.16.1（目標卡第 9 條與硬限制）。`CFBundleVersion` 也被 PowerHelper 用來比對版本（`PowerHelperClient.swift:351`），改它有風險。正式版走 `package.sh` 時不會帶這個參數，所以標記是空字串，畫面和現在完全一樣 |

### 1.1 門檻與遲滯的精確規則

`SystemMonitorStatusBand(cautionAtOrAbove: c, criticalAbove: r, releaseMargin: m)`：

- 無狀態分類 `classify(v)`：`v` 不是有限值時回傳 nil（呼叫端轉成 `.unavailable`）。`v > r` 為紅，`v >= c` 為黃，其餘為綠。
  - CPU／GPU：`c = 60`，`r = 85`。所以 59.9 是綠，60 是黃，85 是黃，85.01 是紅。
  - 硬碟（已用百分比）：`c = 80`，`r = 90`。所以 79.9 是綠，80 是黃，90 是黃，90.01 是紅。
- 有狀態的更新 `next(current, v)`：
  1. `v` 不是有限值時，回傳 nil，並清除狀態。下一個有限值重新從無狀態分類開始。
  2. `raw = classify(v)`。若 `current == nil` 或 `raw >= current`，結果是 `raw`（升級或持平都立即生效）。
  3. 否則結果是 `min(current, classify(v + m))`。也就是要「多退 m」才降級。
- 推導出的邊界（測試要逐一鎖住）：

| 指標 | 進黃 | 黃退綠 | 進紅 | 紅退黃 | 紅直接退綠 |
|---|---|---|---|---|---|
| CPU／GPU（m = 5） | ≥ 60 | < 55（55.0 仍是黃） | > 85 | ≤ 80（80.01 仍是紅） | < 55 |
| 硬碟（m = 2） | ≥ 80 | < 78（78.0 仍是黃） | > 90 | ≤ 88（88.01 仍是紅） | < 78 |

- GPU 為 `.unsupported` 時，維持現在的 `.unavailable` 加虛線軌道。GPU 為 nil 時，視為非有限值，結果是 `.unavailable`（現況也是如此：`cpuGPUMemory(.nan)` 回傳 `.unavailable`）。

### 1.2 型別與 API（ChorusCore）

新檔 `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusLevels.swift`：

```swift
public enum SystemMonitorStatusLevel: Int, Sendable, Equatable, Comparable { case normal, caution, critical }
public struct SystemMonitorStatusBand: Sendable, Equatable {
    public var cautionAtOrAbove: Double
    public var criticalAbove: Double
    public var releaseMargin: Double
    public func classify(_ value: Double) -> SystemMonitorStatusLevel?
    public func next(from current: SystemMonitorStatusLevel?, value: Double) -> SystemMonitorStatusLevel?
}
public struct SystemMonitorStatusThresholdSet: Sendable, Equatable {
    public var cpu: SystemMonitorStatusBand      // 60 / 85 / 5
    public var gpu: SystemMonitorStatusBand      // 60 / 85 / 5
    public var disk: SystemMonitorStatusBand     // 80 / 90 / 2
    public static let `default`: SystemMonitorStatusThresholdSet
}
/// Tint per metric, already resolved (incl. hysteresis when produced by a tracker).
public struct SystemMonitorStatusLevels: Sendable, Equatable {
    public var cpu: SystemMonitorStatusItemTint
    public var gpu: SystemMonitorStatusItemTint
    public var memory: SystemMonitorStatusItemTint
    public var disk: SystemMonitorStatusItemTint
    public init(...)   // all default to .unavailable
    /// Stateless mapping (peers, settings preview, title text).
    public static func stateless(_ snapshot: SystemMonitorSnapshot?, thresholds: SystemMonitorStatusThresholdSet = .default) -> Self
}
public struct SystemMonitorStatusLevelTracker: Sendable {
    public init(thresholds: SystemMonitorStatusThresholdSet = .default)
    public mutating func update(_ snapshot: SystemMonitorSnapshot?) -> SystemMonitorStatusLevels
}
public extension SystemMonitorStatusLevel { var tint: SystemMonitorStatusItemTint }  // .normal/.caution/.critical
```

- 硬碟已用百分比只在一個地方計算：新增 `public static func diskUsedPercent(_ disk: DiskCapacity) -> Double`（`totalBytes == 0` 時回傳 NaN），讓 `moduleColumns`、`memoryDiskColumn`、`Levels` 三處共用（目前 `SystemMonitorStatusItem.swift:706-708` 和 `969-971` 各算一次）。
- 記憶體：`SystemMonitorStatusThresholds.memoryPressure(_ level: MemoryPressureLevel?) -> SystemMonitorStatusItemTint`（nil 回傳 `.primary`）。
- `SystemMonitorStatusThresholds.cpuGPUMemory(percent:)` 改名為 `cpuGPU(percent:)`，內容改成委派給 `ThresholdSet.default.cpu.classify`。`diskUsed(percent:)` 保留名稱，改成委派給 `.disk`。`battery*`、`thermal`、`smcCelsius`、`wifiLevel` **一行都不改**。
- `stackColumns`、`statusRender`、`moduleColumns`、`combinedColumns`、`cpuGPUColumn`、`memoryDiskColumn` 都新增參數 `levels: SystemMonitorStatusLevels? = nil`。nil 時使用 `.stateless(snapshot)`。`peerSummaryColumns` 與 `statusTitle` 不傳這個參數。
- `memoryDiskColumn` 與 `cpuGPUColumn` 要設定 `secondaryTint`（分別是 `levels.disk`、`levels.gpu`）。目前這兩組的 `secondaryTint` 都是預設的 `.primary`。

---

## 2. 允許修改的檔案

| 檔案 | 改什麼 |
|---|---|
| `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusLevels.swift`（新） | §1.2 的型別 |
| `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusStyle.swift` | 只改 `SystemMonitorStatusThresholds` 中的 `cpuGPUMemory`→`cpuGPU`、`diskUsed`，新增 `memoryPressure`。其他段落不動 |
| `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorStatusItem.swift` | Tint 新增兩個 case；`stackColumns` 系列加上 `levels`；`valueOnly` 不再強制 `.primary`（只限 cpu／gpu／memory／disk）；設定 `secondaryTint`；改用共用的 `diskUsedPercent` |
| `Packages/ChorusCore/Sources/ChorusCore/AppVersionDisplay.swift`（新） | `public enum AppVersionDisplay { static func string(short:build:tag:) -> String }`：tag 是 nil 或空白時回傳 `"\(short) (build \(build))"`，否則回傳 `"\(short) (build \(build)) · 測試版 \(tag)"` |
| `Packages/ChorusCore/Tests/ChorusCoreTests/SystemMonitorStatusLevelTests.swift`（新） | §4.1 |
| `Packages/ChorusCore/Tests/ChorusCoreTests/SystemMonitorStatusStyleTests.swift` | **只改** TH-1 中 `cpuGPUMemory`／`diskUsed` 這 8 行（`:314-322`），見 §4.3。其餘不動 |
| `Packages/ChorusCore/Tests/ChorusCoreTests/AppVersionDisplayTests.swift`（新） | §4.1 V 系列 |
| `Chorus/UI/SystemMonitorStatusPalette.swift`（新） | D10 的顏色，以及 `menuBarColor(for:colorMode:isText:)`、`panelColor(for:)` |
| `Chorus/UI/SystemMonitorStatusItemView.swift` | `tintColor` 新增 case；`usesAbsoluteCombinedColors` 在 `cpuGPU`／`memoryDisk` 加上 `ring.colorMode == .status` 條件；依 D8 的文字顏色規則修改 `combinedPrimaryValueColor`、`combinedSecondaryValueColor` |
| `Chorus/UI/SystemMonitorStatusGlyphRenderer.swift` | GlyphKey：`cpuGPU`／`memoryDisk` 在 `.status` 模式時保留 `appearance` 與 `colorMode`；`drawGroup` 依 D7 分開軌道色與進度色；`isTemplate` 只在單色模式時為 true；`color(for:)`、`thermalAccent` 新增 case |
| `Chorus/UI/SystemMonitorPeerRows.swift` | `tintColor` 新增 case；`usesAbsoluteCombinedColors` 與 StatusItemView 使用相同條件；次值文字依 D8 修改 |
| `Chorus/UI/SystemMonitorDetailView.swift` | 新增 `var statusLevels: SystemMonitorStatusLevels = .init()`；`rowHeader` 新增可選參數 `statusTint: SystemMonitorStatusItemTint?`，套到圖示與 `MonitorHeadlineTextField`（新增 `textColor` 參數，預設 `.labelColor`）；只有 cpu／gpu／memory／disk 這四個模組會傳入非 nil 的值 |
| `Chorus/Monitor/SystemMonitorStore.swift` | `private(set) var statusLevels`、`@ObservationIgnored private var statusLevelTracker`；`snapshot` 加上 `didSet { statusLevels = statusLevelTracker.update(snapshot) }` |
| `Chorus/Monitor/SystemMonitorStatusItemController.swift` | `refreshTitle`（`:540`）與 `stackColumnsForTesting`（`:690`）傳入 `levels: store?.statusLevels`；建立 `SystemMonitorDetailView`（`:711`）時傳入 `statusLevels: store.statusLevels` |
| `Chorus/UI/SettingsView.swift` | 只改「版本」列（`:159-165`）：整段 `LabeledContent("版本") { … }` 換成 `SettingsVersionRow(bundle: .main)`，見 S7 |
| `Chorus/UI/SettingsVersionRow.swift`（新，r2） | 「版本」列元件，從傳入的 `Bundle` 讀值，見 S7 |
| `Tests/ChorusAppTests/SettingsVersionRowTests.swift`（新，r2） | §4.2 VR 系列 |
| `Tests/ChorusAppTests/SystemMonitorPanelStatusColorTests.swift`（新，r2） | §4.2 P-1（r1 未指定檔案，r2 固定放這裡） |
| `project.yml`、`Chorus/Support/Info.plist`（由 xcodegen 重新產生） | D12。只新增 `ChorusBuildTag` 與 `CHORUS_BUILD_TAG: ""`，**不動**任何版本數字 |
| `Tests/ChorusAppTests/SystemMonitorStatusGlyphRendererTests.swift` | 只改 G-4 contrast 測試中 cpuGPU 的段落（`:235-262`），見 §4.3；新增 §4.2 的測試 |
| `Tests/ChorusAppTests/SystemMonitorPeerRowsTests.swift` | 只改 `:40-45` 的 isTemplate 斷言，見 §4.3 |
| `Tests/ChorusAppTests/SystemMonitorStoreTests.swift`、`SystemMonitorStatusItemControllerTests.swift` | 只新增測試 |
| `Tests/ChorusAppTests/SystemMonitorStatusColorEvidenceTests.swift`（新） | S9 的證據圖產生器 |

**禁止修改**：`SystemMonitorStatusThresholds` 中的 `batteryCombined`、`batteryModules`、`thermal`、`smcCelsius`、`wifiLevel`；`ProcessUsageLevel`（高佔用程序門檻）；`SystemMonitorPanelDesign.Palette.warn`／`hot` 的色值；網路上下行的藍／橘色；`SystemSummaryMessage`（wire format）；`SystemMonitorDesktopWidget`；`Localizable.xcstrings`（本計畫不新增任何在地化 key，見 S7）；`scripts/package.sh`、`scripts/release.sh`。

---

## 3. 步驟（依序進行；每一步做完就跑對應的測試）

### S1 — ChorusCore：門檻、遲滯、Levels（純邏輯）
1. 新增 `SystemMonitorStatusLevels.swift`（§1.2）。
2. `SystemMonitorStatusItemTint` 新增 `.normal`、`.caution`。
3. 修改 `SystemMonitorStatusThresholds`：`cpuGPU`、`diskUsed`、`memoryPressure`。
4. **同一步內**把 `SystemMonitorStatusItem.swift` 中所有 `cpuGPUMemory` 呼叫端換掉（r2，套件在本步結束時就要能編譯與通過測試）：cpu／gpu 改用 `cpuGPU(percent:)`；memory 改用 `memoryPressure(snapshot?.memory?.pressure)`（`:685`、`:963`）。同時依 §4.3 改寫 TH-1 的 `:314-322`。`levels` 參數留到 S2 才加。
5. 先寫好 §4.1 的 L、H、M、D 系列測試，再寫實作讓它們通過（TDD）。
6. 跑 `swift test --package-path Packages/ChorusCore`，必須全部通過。App target 這時會因為 tint 的 switch 不完整而無法編譯，這是預期內的，在 S3 修好；S1、S2 只跑套件測試。

### S2 — ChorusCore：欄位改用 Levels
1. `stackColumns` 系列加上 `levels` 參數（§1.2）。
2. 個別模組（`moduleColumns` 的 cpu／gpu／memory／disk）：`tint = levels.x`，**不再**因為 `valueOnly` 改成 `.primary`。gauge 的 `tint` 同步改用 `levels.x`。gauge 的 `level`（環的填滿程度）維持百分比分桶，記憶體仍依已用百分比填環。
3. 合併：`cpuGPUColumn` 的 `tint = levels.cpu`、`secondaryTint = levels.gpu`，ring outer／inner 也用這兩個值。`memoryDiskColumn` 的 `tint = levels.memory`、`secondaryTint = levels.disk`。
4. `batteryThermalColumn`、`networkWiFiColumn`，以及個別模組的 battery、thermal、wifi、network **不改**。
5. 跑 §4.1 的 C 系列測試，以及 ChorusCore 全部測試。

### S3 — App：顏色表與選單列
1. 新增 `SystemMonitorStatusPalette.swift`，內容：
   - `static let normal = NSColor(name:)`：淺 #248A3D、深 #30D158。`static let caution`：淺 #9C7A00、深 #FFD60A。
   - `static func menuBar(_ tint:, colorMode:, isText:) -> NSColor`：`.normal` 在 `.status` 模式回傳 normal，在 `.monochrome` 模式回傳 `labelColor`；`.caution` 回傳 caution；`.critical` 回傳 `systemRed`；`.warning` 回傳 `systemOrange`；`.primary` 回傳 `labelColor`；`.secondary`／`.unavailable` 回傳 `secondaryLabelColor`。glyph 使用時，若是 `.monochrome`，一律回傳 `labelColor`（和現行 `color(for:)` 相同）。
   - `static func panel(_ tint:) -> Color?`：`.normal` 回傳 normal，`.caution` 回傳 caution，`.critical` 回傳 `Palette.hot`，其他回傳 nil（呼叫端維持原色）。
2. `SystemMonitorStatusItemView.tintColor`、`GlyphRenderer.color(for:)`、`thermalAccent`、`PeerRows.tintColor`：補上兩個新 case，委派給 Palette。舊 case 的回傳值**一字不改**。
3. GlyphRenderer（D7）：
   - `GlyphKey.init(group:)`：`cpuGPU`／`memoryDisk` 在 `ring.colorMode == .status` 時，`appearance` 保留實際值，`ring.colorMode = .status`；`.monochrome` 時維持現在的 `.light` 與 `.monochrome`。thickness 與 size 仍然固定（`regular`／`large`）。
   - `drawGroup` 的 `cpuGPU`／`memoryDisk` 在 status 模式時：`mainTrack = bottomTrack = center = menuBarPrimary(appearance)`；`mainProgress = Palette.menuBar(outerTint)`；`bottomProgress = Palette.menuBar(innerTint)`。`strokeTrioMainTrack` 與 `strokeTrioMainProgress` 原本共用 `mainColor`，要拆成兩個變數。
   - `isTemplate`：`cpuGPU`／`memoryDisk` 只在 monochrome 時為 true。
4. `usesAbsoluteCombinedColors(group)`（StatusItemView 與 PeerRows 各一份）：`networkWiFi`、`batteryThermal` 回傳 true；`cpuGPU`、`memoryDisk` 在 `ring.colorMode == .status` 時回傳 true。PeerRows 傳入的 ring 是 `.default`（`SystemMonitorPeerRows.swift:63`），也就是 status 模式。
5. 文字顏色（D8）：`combinedPrimaryValueColor` 與 `combinedSecondaryValueColor` 在 `cpuGPU`／`memoryDisk` 時，若 `layout == .singleLine || column.mode == .valueOnly`，分別使用 `Palette.menuBar(column.tint／column.secondaryTint, colorMode: ring.colorMode, isText: true)`；否則使用 `labelColor`。個別模組的文字原本就用 `tintColor(column.tint)`，S2 改好後就會跟著變色。PeerRows 的 `primaryValueColor`／`secondaryValueColor` 依同一條規則修改。
6. 跑 §4.2 的 G 系列測試與 §4.3 修改過的舊測試。

### S4 — App：store 持有遲滯狀態
1. `SystemMonitorStore`：`snapshot` 加上 `didSet`。若 `@Observable` 巨集在這個 SDK 不允許對追蹤屬性使用 `didSet`（編譯失敗），改為新增 `private func setSnapshot(_:)`，並把 `:86`、`:113`、`:177`、`:248`、`:257`、`:308` 六處改成呼叫它。兩種做法只能選一種，並寫進交接紀錄。
2. `snapshot = nil`（`:248`）時，tracker 也要重設（由 `update(nil)` 處理）。
3. Controller 傳入 `levels`（§2）。
4. 跑 §4.2 的 ST、SC 系列測試。

### S5 — App：面板
1. `SystemMonitorDetailView` 新增 `statusLevels`；在 `rowHeader` 中，若 `Palette.panel(statusTint)` 不是 nil，就用它設定圖示的 `foregroundStyle` 與標題文字的 `textColor`（`NSColor`，用 `NSColor(Palette...)` 或在 Palette 中同時提供 NSColor 版本）。
2. 只有 `module ∈ {.cpu, .gpu, .memory, .disk}` 會傳入 tint；network、battery、thermal、processes 等模組傳入 nil，維持原樣。
3. 標題數字的內容（`:740-780`）不改。
4. 跑 §4.2 的 P 系列測試，以及既有的面板測試（`SystemMonitorPanelAlignmentTests`、`SystemMonitorPopoverHeightTests`、`SystemMonitorPanelHideHeaderTests`、`TopProcessesPanelTests`）。

### S6 — 設定頁自訂門檻：**本卡不做**（研究結論見 §8）
不改 `SystemMonitorSettingsView.swift` 或 `SystemMonitorPreferences.swift`。

### S7 — 測試版標記（D12）
1. 修改 `project.yml`：在 Chorus target 的 `info.properties` 新增 `ChorusBuildTag: "$(CHORUS_BUILD_TAG)"`，在 `settings.base` 新增 `CHORUS_BUILD_TAG: ""`。**不動** `CFBundleShortVersionString`、`CFBundleVersion`、`CURRENT_PROJECT_VERSION`、`MARKETING_VERSION`（app 與 helper 都不動）。
2. 執行 `xcodegen generate`，重新產生 `Chorus/Support/Info.plist`。確認 diff 只多出 `ChorusBuildTag` 這一組 key 和 value。
3. 新增 `Chorus/UI/SettingsVersionRow.swift`（r2）：
   ```swift
   struct SettingsVersionRow: View {
       let bundle: Bundle
       /// The exact string the row draws. Reads CFBundleShortVersionString,
       /// CFBundleVersion and ChorusBuildTag from `bundle.infoDictionary`.
       static func displayText(for bundle: Bundle) -> String
       static func buildTag(for bundle: Bundle) -> String?   // trimmed; nil when empty
       var body: some View   // LabeledContent("版本") { … }
   }
   ```
   - `buildTag` 是 nil 時，body 保留原本的 `Text("\(short) (build \(build))")`（在地化 key 不變）；否則用 `Text(verbatim: AppVersionDisplay.string(short:build:tag:))`。兩種情況的值 `Text` 都加 `.accessibilityIdentifier("settings-version-value")`，並保留原本的 `.foregroundStyle(.secondary)`、`.textSelection(.enabled)`。
   - `displayText(for:)` 必須和 body 畫出的字串相同（兩者都只透過 `AppVersionDisplay.string` 組字），測試靠它與 AX 值雙重確認。
   - 使用 verbatim 是為了不新增 xcstrings key；「測試版」只出現在測試版，英文介面也顯示中文，這點可以接受（見 §6 A5）。
4. `SettingsView.swift:159-165` 整段換成 `SettingsVersionRow(bundle: .main)`。`SettingsView` 不可以再自己讀 `CFBundleShortVersionString`／`CFBundleVersion` 來組版本列（`:1790` 的診斷用途不在此限）。
5. 跑 §4.1 的 V 系列與 §4.2 的 VR-1、VR-3（VR-2 屬於候選包檢核，在 S10 跑）。

### S8 — 對比度與回歸測試
§4.2 的 K 系列測試：新顏色在深淺兩種選單列背景與面板背景上的對比度都要 ≥3:1。然後跑 §4.4 的完整指令。

### S9 — 證據圖（實作階段產出，不是預覽）
1. 新增測試 `SystemMonitorStatusColorEvidenceTests`，用 Swift Testing 的 `.enabled(if: ProcessInfo.processInfo.environment["CHORUS_EVIDENCE_DIR"] != nil)`（和 `DockOverlayKeySessionTests.swift:282` 的既有做法相同）。沒設定時測試報告顯示 skipped；有設定時，目錄不存在要自己建立，任何一張圖寫入失敗都要 `#expect` 失敗，不能默默跳過。測試行程看到的變數名是 `CHORUS_EVIDENCE_DIR`，由 xcodebuild 從 `TEST_RUNNER_CHORUS_EVIDENCE_DIR` 去掉前綴後注入（指令見 §4.4）。這是測試 target 的程式，Release App 不包含它。
2. 用固定的樣本 snapshot，分成三種狀態：
   - 綠：CPU 30、GPU 20、記憶體壓力 normal、硬碟 50%。
   - 黃：CPU 70、GPU 65、記憶體壓力 warning、硬碟 85%。
   - 紅：CPU 95、GPU 90、記憶體壓力 critical、硬碟 95%。
3. 每種狀態都要在 `.aqua` 與 `.darkAqua` 兩種外觀下，各畫出：
   - 合併雙行（預設）
   - 合併單行
   - 個別模組 iconAndValue
   - 個別模組 valueOnly
   - 面板中 CPU／GPU／記憶體／硬碟四列（收合狀態）

   做法是用 `NSHostingView` 加上 `cacheDisplay`，寫成 PNG，檔名例如 `menubar-combined-twoLine-yellow-dark.png`。
4. 樣本中不放任何檔名或使用者名稱。硬碟的 `volumeName` 設為 nil，對端列表設為空。
5. 圖檔輸出到**當次執行目錄**的 `screens/`（`$RUN/screens`，見 §3.1；r3 起不再用固定的 `.coord-evidence/stats-color/screens/`）。共 3 種狀態 × 2 種外觀 × 5 種畫面 = **30 張 PNG**，§4.4 的檢查指令會數張數。不寫入 `/Applications`，也不啟動已安裝的 Chorus。

### S10 — 候選測試包與成品檢核（r2：在**功能驗收（§5A）PASS 之後**才做；M5 建置名額與記憶體門檻見 §4.4）
r1 把「打包」放在驗收之後，卻又要求驗收檢查包，兩邊互相等待。r2 把驗收分成兩段：
- **§5A 功能驗收**：只看程式 commit 與測試、證據圖，**不需要測試包**。
- **§5B 候選包檢核**：在 §5A PASS 之後，由實作者依下列步驟打包，再由驗收者（與 §5A 同一位不同家驗收者，只讀）逐條檢核。**§5B PASS 是寫交件、發 `need-fi` 的前提條件**；§5B 不過，不交件。

S10-a 打包（實作者；在 §5A PASS 的那個 commit 上，工作樹要乾淨）：
```sh
cd /Volumes/Coding/orca/workspaces/Chorus/stats-color
test -z "$(git status --porcelain -- . ':!.coord-evidence')" || { echo "worktree not clean" >&2; exit 1; }
git rev-parse HEAD > .coord-evidence/stats-color/candidate.sha   # 必須等於 §5A PASS 的 SHA
xcodegen generate
{ xcodebuild build -project Chorus.xcodeproj -scheme Chorus -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData \
    CHORUS_BUILD_TAG=stats-color-t1 ; } 2>&1 | xcsift -f toon -w -E
APP=~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData/Build/Products/Release/Chorus.app
PKG=/Volumes/Coding/orca/coord/chorus-stats-color-20261206/pkg
mkdir -p "$PKG"
ditto -c -k --keepParent "$APP" "$PKG/Chorus-1.16.1-b170-stats-color-t1-unnotarized.zip"
shasum -a 256 "$PKG/Chorus-1.16.1-b170-stats-color-t1-unnotarized.zip" > .coord-evidence/stats-color/candidate-zip.sha256
```

S10-b 從**測試包本身**取值（驗收者；只讀，不安裝、不執行 `open`、不啟動解出來的 App；r3：每次檢核用新的執行目錄，規則見 §3.1）：
```sh
cd /Volumes/Coding/orca/workspaces/Chorus/stats-color
set -o pipefail
PKG=/Volumes/Coding/orca/coord/chorus-stats-color-20261206/pkg
ZIP="$PKG/Chorus-1.16.1-b170-stats-color-t1-unnotarized.zip"
RUN=".coord-evidence/stats-color/runs/candidate-$(date -u +%Y%m%dT%H%M%SZ)-$$"
test ! -e "$RUN" || { echo "run dir exists: $RUN" >&2; exit 1; }
mkdir -p "$RUN/unzip" "$RUN/screens"
shasum -a 256 -c .coord-evidence/stats-color/candidate-zip.sha256 | tee "$RUN/checks.log" || exit 1
ditto -x -k "$ZIP" "$RUN/unzip"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' \
    -c 'Print :ChorusBuildTag' "$RUN/unzip/Chorus.app/Contents/Info.plist" \
    | tee "$RUN/candidate-plist.txt"
printf '1.16.1\n170\nstats-color-t1\n' | cmp -s - "$RUN/candidate-plist.txt" \
  || { echo "candidate plist WRONG" | tee -a "$RUN/checks.log"; exit 1; }
echo "candidate plist OK" | tee -a "$RUN/checks.log"
{ TEST_RUNNER_CHORUS_CANDIDATE_APP="$PWD/$RUN/unzip/Chorus.app" \
  TEST_RUNNER_CHORUS_VR_OUT="$PWD/$RUN/screens" \
  xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData \
    -resultBundlePath "$PWD/$RUN/candidate-vr.xcresult" \
    -only-testing:ChorusAppTests/SettingsVersionRowTests ; } 2>&1 \
  | tee "$RUN/xcodebuild.log" | xcsift -f toon -w -E
rc=$?
test "$rc" -eq 0 || { echo "candidate VR run FAILED rc=$rc ($RUN)" | tee -a "$RUN/checks.log"; exit 1; }
xcrun xcresulttool get test-results tests --path "$RUN/candidate-vr.xcresult" > "$RUN/tests.json"
python3 -I .coord-evidence/stats-color/check-xcresult.py "$RUN/tests.json" SettingsVersionRowTests vr2CandidateVersionRow \
  | tee -a "$RUN/checks.log" || exit 1
test -s "$RUN/screens/version-row-candidate-light.png" && test -s "$RUN/screens/version-row-candidate-dark.png" \
  || { echo "version row png MISSING ($RUN)" | tee -a "$RUN/checks.log"; exit 1; }
shasum -a 256 -c .coord-evidence/stats-color/candidate-zip.sha256 | tee -a "$RUN/checks.log" || exit 1
echo "$RUN" > .coord-evidence/stats-color/latest-candidate-run.txt
```
- VR-2 用解出來的 `Chorus.app` 建立 `Bundle(url:)`，把**實際的** `SettingsVersionRow` 元件離屏渲染，讀 AX 值並輸出 `version-row-candidate-light.png`、`version-row-candidate-dark.png`（§4.2）。這就是「關於」畫面版本列的證據，來源是測試包本身，不是寫死的字串。
- 這一步重新編譯的是 Debug 測試 target，用來讀取候選包的 plist 並渲染元件；它不會修改候選包。檢核前後 zip 的 sha256 必須相同（區塊開頭與結尾各跑一次 `-c`）。
- 測試包檔名格式為 `Chorus-<語意版本>-b<build>-<標記>-unnotarized.zip`。檔名中的 `stats-color-t1` 必須和版本列顯示的標記相同。
- 若之後要重新打包，標記改成 `-t2`、`-t3`，依此類推，**不動 170**。任何程式改動都要重新走 §5A，再重新打包並重跑 §5B。
- 不跑 `package.sh`、`release.sh`、`notarytool`，不執行 `open`，不安裝。

### 3.1 每次執行的結果目錄與當次結果檢查（r3，回應複審 High 1）
`xcodebuild` 遇到已存在的 `-resultBundlePath` 會直接報錯結束（`man xcodebuild` 的 `-resultBundlePath` 說明），而舊的 PNG 和舊的 xcresult 仍留在原處，所以固定路徑在重跑時會讓檢查看到「上一次」的產物。r3 規定：

1. 每次執行 S9 證據圖或 S10-b 候選包檢核，都先建立**新的**執行目錄 `RUN=.coord-evidence/stats-color/runs/<種類>-<UTC 時間>-<PID>`。目錄已存在就停止，不覆寫、不沿用。PNG 輸出目錄 `$RUN/screens` 在執行前必須是空的（剛建立）。
2. `-resultBundlePath` 一律指向 `$RUN/<名稱>.xcresult`，這個路徑在執行前不存在。
3. 用 `set -o pipefail` 取得 `xcodebuild | xcsift -E` 的結束碼。**結束碼不是 0 就停止**，不跑後面的計數或檢查，該次執行算失敗。
4. 結束碼是 0 之後，才用 `xcresulttool` 匯出**當次** xcresult 的 JSON，交給下面的檢查器。檢查器要求指定的 suite 底下至少有一個 test case，而且全部都是 `Passed`（`Skipped`、`Failed`、`Expected Failure` 都算不過）；有指定 test case 名稱時，那一個也必須是 `Passed`。
5. 檢查器通過之後，才計算 **`$RUN/screens`** 裡的 PNG 張數。只計當次目錄，不看任何舊目錄。
6. 全部通過後，把 `$RUN` 的相對路徑寫進 `.coord-evidence/stats-color/latest-<種類>-run.txt`，並在交接紀錄寫明。驗收者只驗收這個檔案指到的目錄；目錄內必須同時有 xcresult、tests JSON、PNG 和 `checks.log`。
7. 舊的 `runs/` 目錄保留作為歷史，不刪除，也不拿來當本次證據。

檢查器（S9 和 S10-b 共用；用 `python3 -I` 執行，只讀 JSON）：
```sh
cat > .coord-evidence/stats-color/check-xcresult.py <<'EOF'
import json, sys
path, suite = sys.argv[1], sys.argv[2]
case = sys.argv[3] if len(sys.argv) > 3 else None
data = json.load(open(path))
def walk(nodes):
    for n in nodes:
        yield n
        yield from walk(n.get("children", []))
suites = [n for n in walk(data.get("testNodes", [])) if n.get("nodeType") == "Test Suite" and suite in n.get("name", "")]
cases = [c for s in suites for c in walk(s.get("children", [])) if c.get("nodeType") == "Test Case"]
bad = [(c.get("name"), c.get("result")) for c in cases if c.get("result") != "Passed"]
ok = bool(cases) and not bad
if case is not None:
    hit = [c for c in cases if case in c.get("name", "")]
    ok = ok and bool(hit) and all(c.get("result") == "Passed" for c in hit)
print(f"suite={suite} cases={len(cases)} notPassed={bad} requiredCase={case} -> {'PASS' if ok else 'FAIL'}")
sys.exit(0 if ok else 1)
EOF
```
- 這個檢查器是放在 `.coord-evidence/`（未追蹤）的驗證工具，不是產品程式，也不需要 commit。
- 若本機 `xcresulttool` 的 JSON 欄位名稱和上面不同（例如 `nodeType` 的值不同），檢查器會因為找不到 test case 而回報 FAIL，不會誤判成通過；遇到時回報協調者，不要放寬條件。

---

## 4. 測試

### 4.1 ChorusCore（`swift test --package-path Packages/ChorusCore`）— 新檔 `SystemMonitorStatusLevelTests.swift`

| ID | 內容 |
|---|---|
| L-1 | CPU band 的無狀態分類：0、59.9 為綠；60、70、85 為黃；85.01、100 為紅；NaN、+∞ 回傳 nil |
| L-2 | 硬碟 band：79.9 為綠；80、90 為黃；90.01 為紅 |
| H-1 | CPU 從綠進黃：nil→59 為綠，再到 60 為黃 |
| H-2 | CPU 從黃退回綠：黃狀態下，57 仍是黃，55.0 仍是黃，54.99 變綠 |
| H-3 | CPU 從黃進紅：85 仍是黃，85.01 變紅 |
| H-4 | CPU 從紅退回黃：紅狀態下，82 仍是紅，80.01 仍是紅，80.0 變黃 |
| H-5 | CPU 從紅直接退回綠：紅狀態下 54 變綠；從綠直接進紅：綠狀態下 90 變紅 |
| H-6 | 邊界抖動：序列 59、61、59、61、58、61 → 綠、黃、黃、黃、黃、黃，顏色只換一次 |
| H-7 | 同值重送具冪等性：黃狀態下連續送 57 共 10 次，仍是黃 |
| H-8 | 非有限值會重設狀態：黃 → NaN（unavailable）→ 57 變綠（重新從無狀態分類開始） |
| H-9 | GPU 與 CPU 各自獨立追蹤：CPU 黃、GPU 綠，彼此不影響 |
| H-10 | 硬碟遲滯：nil→80 為黃；79 仍是黃；78.0 仍是黃；77.99 變綠；90.01 變紅；88.01 仍是紅；88.0 變黃 |
| M-1 | 記憶體壓力：normal、warning、critical 分別對應 `.normal`、`.caution`、`.critical`；nil 對應 `.primary` |
| M-2 | 記憶體不看百分比：`usedBytes / totalBytes = 95%` 且 `pressure = .normal` 時為 `.normal`；`5%` 且 `.critical` 時為 `.critical` |
| D-1 | 硬碟用已用百分比，不看可用容量：總量 4 TB、可用 600 GB（已用 85%）→ `.caution`；總量 100 GB、可用 25 GB（已用 75%）→ `.normal` |
| D-2 | `diskUsedPercent`：`totalBytes == 0` 時回傳 NaN，對應 `.unavailable` |
| C-1 | 合併 `cpuGPU`：`levels` 為 `cpu: .caution`、`gpu: .critical` 時，`tint`、`secondaryTint`、`rings.outer.tint`、`rings.inner.tint` 都正確 |
| C-2 | 合併 `memoryDisk`：`memory: .critical`、`disk: .normal`，四個 tint 欄位都正確 |
| C-3 | 個別模組 `valueOnly`：cpu、gpu、memory、disk 的 `tint` 都等於 levels 中的值（不再是 `.primary`） |
| C-4 | 傳入的 `levels` 優先於無狀態分類：snapshot 的 CPU 是 57，若傳入 `levels.cpu = .caution`，欄位就是 `.caution`；不傳 `levels` 時是 `.normal` |
| C-5 | 回歸：電池、溫度、Wi-Fi 欄位的 tint 和基線 commit 一樣（用基線的樣本，對每一種顯示模式逐一比對） |
| C-6 | `peerSummaryColumns`：`memoryUsedPercent = 80`（沒有壓力資料）時，記憶體為 `.primary`；CPU 70 為 `.caution` |
| V-1 | `AppVersionDisplay`：tag 為 nil、`""`、`"  "` 時都回傳 `1.16.1 (build 170)`；tag 為 `stats-color-t1` 時回傳 `1.16.1 (build 170) · 測試版 stats-color-t1` |

### 4.2 App 測試（新增）

| ID | 檔案 | 內容 |
|---|---|---|
| G-5 | GlyphRendererTests | 合併 `cpuGPU`／`memoryDisk` 在 `.status` 模式：`!isTemplate`；normal、caution、critical 三種 tint 畫出的 `tiffRepresentation` 兩兩不同；同一個 tint 在 light 和 dark 下的圖也不同 |
| G-6 | GlyphRendererTests | `.monochrome` 模式：`isTemplate == true`；三種 tint 畫出的圖完全相同（單色使用者看到的畫面維持現狀） |
| K-1 | GlyphRendererTests | `.normal`、`.caution`、`.critical` 在 status 模式下的合併圖示，和 G-4 使用的淺色背景（0.965）、深色背景（0.118）比較，`maxContrastRatio ≥ 3.0` |
| K-2 | 新檔或 GlyphRendererTests | `SystemMonitorStatusPalette` 的 normal 與 caution 在 aqua 與 darkAqua 下解析出的 sRGB 值，和白色（面板淺色）、#1E1E1E（面板深色）相比，對比度都 ≥ 3.0 |
| ST-1 | SystemMonitorStoreTests | 依序 `replaceSnapshotForTesting` CPU 61、57、54.9：`statusLevels.cpu` 依序為 `.caution`、`.caution`、`.normal`；設成 nil 後變成 `.unavailable` |
| ST-2 | SystemMonitorStoreTests | 記憶體壓力 warning、已用 20%：`statusLevels.memory == .caution` |
| SC-1 | SystemMonitorStatusItemControllerTests | store 依序送入 CPU 61、57 之後，`stackColumnsForTesting()` 中 CPU 欄位的 tint 是 `.caution`，`statusRenderForTesting()` 也一樣。這證明遲滯有傳到選單列 |
| P-1 | `SystemMonitorPanelStatusColorTests.swift`（新） | 用 `statusLevels.cpu = .critical` 建立 DetailView，`monitor-headline-cpu` 這個 `NSTextField` 的 `textColor` 不是 `.labelColor`，且等於 Palette 的 critical。network 的標題文字仍是 `.labelColor` |
| VR-1 | `SettingsVersionRowTests.swift`（新） | 用測試宿主的 `Bundle.main`（也就是本次建置出來的 Chorus.app）：`infoDictionary["ChorusBuildTag"]` 存在而且是 `String`（證明 project.yml → Info.plist 的接線）。若環境變數 `CHORUS_EXPECT_BUILD_TAG` 有設定，`SettingsVersionRow.buildTag(for: .main)` 必須等於它，否則必須是 nil；`displayText(for: .main)` 據此分別等於含或不含 `· 測試版 <tag>` 的字串 |
| VR-2 | 同上 | `.enabled(if: env["CHORUS_CANDIDATE_APP"] != nil)`。用 `Bundle(url:)` 開啟候選包裡的 Chorus.app（只讀 Info.plist，不啟動）：`displayText == "1.16.1 (build 170) · 測試版 stats-color-t1"`；把 `SettingsVersionRow(bundle: candidate)` 放進 `NSHostingView`，在 aqua 與 darkAqua 下各渲染一次，找到 AX id `settings-version-value` 的元素，它的值要包含 `測試版 stats-color-t1`；PNG 寫到環境變數 `CHORUS_VR_OUT` 指定的目錄（S10-b 傳入當次執行目錄的 `screens/`），檔名 `version-row-candidate-{light,dark}.png`；`CHORUS_VR_OUT` 沒設定時 VR-2 要失敗。測試函式名稱固定為 `vr2CandidateVersionRow`，讓 §3.1 的檢查器可以點名（只在 S10-b 執行） |
| VR-3 | 同上 | 一般建置（不帶 `CHORUS_BUILD_TAG`）時，`SettingsVersionRow` 渲染出的 AX 值等於 `"\(short) (build \(build))"`，而且不含「測試版」，也就是正式路徑和基線一樣 |

### 4.3 必須修改的舊測試（**只限下列這些**；其他舊測試若失敗，實作者要停下來回報，不可以自己改預期值）

| 檔案:行 | 原本 | 改成 | 理由 |
|---|---|---|---|
| `Packages/ChorusCore/Tests/ChorusCoreTests/SystemMonitorStatusStyleTests.swift:314-317` | `cpuGPUMemory` 69→primary、70→warning、89→warning、90→critical | `cpuGPU` 59.9→normal、60→caution、85→caution、85.01→critical | 門檻改為 Fi 核准的 60／85 |
| 同檔 `:319-322` | `diskUsed` 89→primary、90→warning、94→warning、95→critical | 79.9→normal、80→caution、90→caution、90.01→critical | 門檻改為 80／90 |
| `Tests/ChorusAppTests/SystemMonitorStatusGlyphRendererTests.swift:235-262`（G-4 contrast 中 cpuGPU 那一段） | 斷言 `image.isTemplate` 並模擬 template 上色 | 改為斷言 `!image.isTemplate`，直接量測實際顏色的對比度 ≥ 3.0（network 那一段不動） | D7：status 模式下不再是 template |
| `Tests/ChorusAppTests/SystemMonitorPeerRowsTests.swift:40-45` | `cpuGPU`／`memoryDisk` 斷言 `isTemplate` | 改為斷言 `!isTemplate`（ring 是 `.default`，也就是 status 模式） | D7 |

TH-1 中 battery、smc、thermal、wifi 的斷言（`:324-342`）、TH-2、T-1～T-3、UPS 系列：**不改**，而且必須通過。

### 4.4 指令（M5；一次只跑一個 xcodebuild；遵守 CLAUDE.md §6、§7）
開跑前先確認三件事：`chorus-reopen-no-window` 與 `chorus-menubar-app-list-merge` 都已經不再佔用建置；MemAvailable ≥ 2.40 GiB；沒有其他 xcodebuild 在跑。
```sh
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
xcodegen generate
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData \
    -only-testing:ChorusAppTests/SystemMonitorStatusGlyphRendererTests \
    -only-testing:ChorusAppTests/SystemMonitorPeerRowsTests \
    -only-testing:ChorusAppTests/SystemMonitorStoreTests \
    -only-testing:ChorusAppTests/SystemMonitorStatusItemControllerTests \
    -only-testing:ChorusAppTests/SystemMonitorStyleRenderTests \
    -only-testing:ChorusAppTests/SystemMonitorPanelAlignmentTests \
    -only-testing:ChorusAppTests/SystemMonitorPopoverHeightTests \
    -only-testing:ChorusAppTests/SystemMonitorPanelHideHeaderTests \
    -only-testing:ChorusAppTests/TopProcessesPanelTests \
    -only-testing:ChorusAppTests/StatusItemSharpnessTests \
    -only-testing:ChorusAppTests/SystemMonitorSettingsEffectTests ; } 2>&1 | xcsift -f toon -w -E
# 交驗收前，跑完整 app 測試：
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData ; } 2>&1 | xcsift -f toon -w -E
# 版本列接線（帶標記的 Debug 測試建置；VR-1 會比對 CHORUS_EXPECT_BUILD_TAG）：
{ TEST_RUNNER_CHORUS_EXPECT_BUILD_TAG=stats-color-t1 \
  xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData \
    CHORUS_BUILD_TAG=stats-color-t1 \
    -only-testing:ChorusAppTests/SettingsVersionRowTests ; } 2>&1 | xcsift -f toon -w -E
# 證據圖（r3：每次用新的執行目錄與 xcresult，先確認當次測試通過，再只數當次 PNG；規則見 §3.1）：
cd /Volumes/Coding/orca/workspaces/Chorus/stats-color
set -o pipefail
RUN=".coord-evidence/stats-color/runs/evidence-$(date -u +%Y%m%dT%H%M%SZ)-$$"
test ! -e "$RUN" || { echo "run dir exists: $RUN" >&2; exit 1; }
mkdir -p "$RUN/screens"
{ TEST_RUNNER_CHORUS_EVIDENCE_DIR="$PWD/$RUN/screens" \
  xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_stats-color_DerivedData \
    -resultBundlePath "$PWD/$RUN/evidence.xcresult" \
    -only-testing:ChorusAppTests/SystemMonitorStatusColorEvidenceTests ; } 2>&1 \
  | tee "$RUN/xcodebuild.log" | xcsift -f toon -w -E
rc=$?
test "$rc" -eq 0 || { echo "evidence run FAILED rc=$rc ($RUN)" | tee "$RUN/checks.log"; exit 1; }
xcrun xcresulttool get test-results tests --path "$RUN/evidence.xcresult" > "$RUN/tests.json"
python3 -I .coord-evidence/stats-color/check-xcresult.py "$RUN/tests.json" SystemMonitorStatusColorEvidenceTests \
  | tee "$RUN/checks.log" || exit 1
n=$(find "$RUN/screens" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ')
test "$n" = 30 || { echo "evidence png count WRONG: $n ($RUN)" | tee -a "$RUN/checks.log"; exit 1; }
echo "evidence png count OK: $n ($RUN)" | tee -a "$RUN/checks.log"
echo "$RUN" > .coord-evidence/stats-color/latest-evidence-run.txt
```
- 本段與 S10、§3.1 的指令都已用 `zsh -n` 與 `bash -n` 檢查過語法（r3 結果見 §11.1）。上面的 `exit 1` 是給「整段貼進一個新 shell 或存成腳本執行」用的；不要在自己常用的互動 shell 裡逐行貼上，以免 `exit` 關掉該 shell。
- 版本列那一次帶 `CHORUS_BUILD_TAG` 的建置會讓 DerivedData 中的 Debug App 帶有標記；之後跑一般測試時，xcodebuild 會依新的 build setting 重新處理 Info.plist，VR-1 在一般執行時會確認標記回到空值。
- 判斷結果以 TOON 的 `status:` 為準，並記錄測試數量。完整輸出存到 `.coord-evidence/stats-color/`。
- 環境變數一律用 `TEST_RUNNER_` 前綴，xcodebuild 會去掉前綴後注入測試行程。若檢查器回報 suite 下的 test case 是 `Skipped`，代表變數沒有傳進去，S9 算未完成，要回報，不能用其他方式補圖。
- 有一個既有測試在基線 commit 上就已經失敗時，先在基線 commit 重跑一次確認，記錄為既有問題，**不修**。

---

## 5. 驗收條件（驗收者逐條打勾，附證據）

r2 分成兩段，見 S10 開頭的說明：**§5A** 是功能驗收，在實作 commit 上做，不需要測試包；**§5B** 是候選包檢核，在 §5A PASS 之後、交件之前做。兩段都 PASS，才可以寫交件並發 `need-fi`。

### 5A 功能驗收（實作 commit；不需要測試包）

1. **門檻**：L-1、L-2、M-1、M-2、D-1 通過。程式中 CPU／GPU 為 60／85、硬碟為 80／90，沒有其他數字。（以 `grep -n "60\|85\|80\|90" SystemMonitorStatusLevels.swift` 和 §1.1 對照）
2. **遲滯**：H-1 到 H-10 通過，涵蓋剛好落在邊界、綠進黃、黃退綠、黃進紅、紅退黃，以及抖動。
3. **記憶體跟著壓力**：M-2 通過；ST-2 通過；`SystemMonitorStatusItem.swift` 中，記憶體的 tint 計算不再引用 `usedBytes`（`usedBytes` 只用在數字與填環）。
4. **硬碟用已用百分比**：D-1 通過。
5. **選單列合併（雙行預設與單行）與個別模組（iconAndValue 與 valueOnly）**：C-1 到 C-4、G-5、SC-1 通過；S9 證據圖中，四種樣式 × 綠黃紅 × 深淺，每一格都看得出顏色。
6. **面板**：P-1 通過；S9 證據圖中，面板的四列在綠黃紅與深淺下都看得出顏色；收合時標題數字和基線相同（記憶體顯示已用容量、硬碟顯示可用容量）。
7. **深淺色可辨**：K-1、K-2 通過（≥3:1）。
8. **單色模式不變**：G-6 通過。
9. **沒有默默改掉的舊規則**：C-5 通過；TH-1 中 battery、smc、thermal、wifi 的斷言沒改而且通過；`git diff 1aadcae -- Packages/ChorusCore/Sources/ChorusCore/SystemMonitorExtended.swift Chorus/UI/TopProcessRow.swift Chorus/UI/SystemMonitorPanelDesign.swift Packages/ChorusCore/Sources/ChorusCore/SystemSummaryMessage.swift` 沒有輸出。
10. **舊測試**：只有 §4.3 列出的位置被修改（用 `git diff 1aadcae -- Packages/ChorusCore/Tests Tests` 檢查：除了新增的檔案與新增的測試函式，只有這 4 處有變動）；ChorusCore 全部測試通過；完整 app 測試通過，或者失敗項目已確認是基線既有的問題。
11. **測試版標記（程式與接線部分）**：V-1、VR-1（帶標記與不帶標記兩次執行都要通過）、VR-3 通過；`git diff 1aadcae -- project.yml` 中，`170`、`1.16.1`、`CURRENT_PROJECT_VERSION`、`MARKETING_VERSION` 都沒有變動；`SettingsView.swift` 的版本列只呼叫 `SettingsVersionRow(bundle: .main)`（用 `grep -n "SettingsVersionRow\|CFBundleShortVersionString" Chorus/UI/SettingsView.swift` 核對）。**只看 V-1 不算過**：V-1 只驗字串組法，不能取代 VR 系列。
12. **正式路徑不受影響**：VR-3 通過，而且 VR-1 在不帶標記的那次執行中確認 `buildTag == nil`。
13. **權限**：沒有 push、PR、合併、公證、安裝、`release.sh`、`package.sh`；沒有開啟或關閉正式版 Chorus；`/Applications/Chorus.app` 沒有被動過（驗收者可以比對 `stat -f %m` 前後的值）。
14. **證據圖（當次執行）**：`.coord-evidence/stats-color/latest-evidence-run.txt` 指到的 `$RUN` 必須是在本次受驗 commit 上新建的目錄（交接紀錄寫明 commit 與 `$RUN`）；`$RUN/checks.log` 含檢查器的 `-> PASS` 與 `evidence png count OK: 30`；`$RUN/evidence.xcresult` 與 `$RUN/tests.json` 存在；30 張 PNG 都在 `$RUN/screens`。驗收者可以自己用 §3.1 的檢查器對 `$RUN/tests.json` 再跑一次。舊的 `runs/` 目錄、舊的固定路徑 `screens/` 或 `evidence.xcresult` 都不算數。

### 5B 候選包檢核（§5A PASS 之後；交件前條件）
B1. `candidate.sha` 等於 §5A PASS 的完整 SHA，而且打包時工作樹是乾淨的。
B2. 測試包檔名是 `Chorus-1.16.1-b170-stats-color-t1-unnotarized.zip`，`candidate-zip.sha256` 在檢核前後都對得上（`$RUN/checks.log` 中有兩次 `OK`）。以下 B3、B4 的 `$RUN` 一律是 `.coord-evidence/stats-color/latest-candidate-run.txt` 指到、在這次打包之後新建的目錄。
B3. `$RUN/candidate-plist.txt` 三行依序是 `1.16.1`、`170`、`stats-color-t1`。
B4. `$RUN/checks.log` 中檢查器對 `SettingsVersionRowTests` 與 `vr2CandidateVersionRow` 的結果是 `-> PASS`（Skipped 或 Failed 都不算過）；`$RUN/screens/version-row-candidate-light.png` 與 `-dark.png` 存在，圖中看得到 `測試版 stats-color-t1`。
B5. 檢核過程沒有啟動解出來的 App，也沒有安裝；§5A 第 13 條在此再確認一次。

---

## 6. 假設與理由（照假設繼續做；Fi 試用時若不滿意，屬於回饋歸屬，回到本任務修改）

| # | 假設 | 理由 |
|---|---|---|
| A1 | CPU／GPU 的遲滯 margin 是 5 個百分點，硬碟是 2 個百分點 | CPU 每 2 秒左右就會大幅跳動，5 點足以擋掉抖動，又不會拖太久。硬碟變化很慢，2 點就夠了；如果用 5 點，黃退回綠要降到 75%，和 Fi 說的 80 相差太多 |
| A2 | 升級立即生效，不延遲 | Fi 的門檻是「超過就是黃／紅」，延遲升級會讓使用者晚看到警告 |
| A3 | 四項指標的「黃」是真正的黃色（深 #FFD60A／淺 #9C7A00），電池、溫度、Wi-Fi 維持原本的橙色 | Fi 說的是綠黃紅；改 `.warning` 會動到沒點名的舊規則。淺色的黃偏芥末色，這是為了對比度不得不做的折衷，要在證據圖上給 Fi 確認 |
| A4 | 記憶體壓力讀不到時（含對端裝置）顯示中性前景色，不顯示綠色 | 沒有資料就不表示「正常」 |
| A5 | 「版本」列的測試版字串用 verbatim，不新增 xcstrings key | 只有測試版會出現；AGENTS.md 限制 xcstrings 的提交 |
| A6 | 標記值是 `stats-color-t1` | 標出這是哪一張卡的第幾次測試包；看到就知道不是 b170 正式版 |
| A7 | 雙行加環的樣式中，文字維持前景色，只有環變色 | 數字全部變成綠色太刺眼；有環時顏色已經很清楚 |
| A8 | 對端列不套遲滯 | 對端每幾十秒才更新一次，抖動的機會很低；如果要套，必須為每個 peer 保存狀態，會增加複雜度（§4.2 邊緣狀況「先問再加」） |

---

## 7. 回滾

- 程式：`git reset` 或 `git revert` 回到 `1aadcae44b6765f12ff09f65eb7b4ad62b7bbdc2`。本卡沒有寫入使用者設定，也沒有改 `SystemMonitorPreferences` 的 schema，所以不需要遷移，也沒有資料要還原。
- `project.yml` 和 `Info.plist` 只多了一組 key，revert 之後執行 `xcodegen generate` 即可。
- 測試包只是本機的 zip，刪掉即可，沒有安裝在任何機器上。

---

## 8. 研究：門檻能不能在「系統狀態」設定頁自訂

**結論：本卡不做，只提建議，不擋測試版。**

- 需要做的事：
  - `SystemMonitorPreferences` 要新增會被保存的欄位（目前每個設定用各自的 UserDefaults key，`statusItem` 設定則是帶 `schemaVersion` 的 Codable JSON），新增欄位就要處理預設值、驗證與舊版相容。
  - 設定頁要新增一整個區塊：CPU／GPU 和硬碟各需要兩個 Stepper，再加上「恢復預設」按鈕。
  - 要做驗證：黃門檻必須小於紅門檻，數值要在 0～100 之間。
  - 要傳到三個地方：store 的 tracker（改了門檻要重設狀態）、對端列、設定頁預覽。
  - 新的 UI 字串要提供英文翻譯，會動到 `Localizable.xcstrings`。
- 估計約 4～6 個檔案、6～8 個新的 UI 字串，加上設定相容性測試。這已經超出「沿用既有寫法小改」的程度，而且屬於新增使用者設定（L2）。
- 本卡為日後保留的擴充點：門檻已經集中在 `SystemMonitorStatusThresholdSet`，tracker 的 `init(thresholds:)` 也能接收自訂值。之後若要做，只需要處理設定保存、設定頁 UI，以及把值傳進來。
- 建議做法：Fi 試用之後，如果覺得預設值不合用，再開一個新的 REQ。設定區塊放在「選單列系統狀態」的「顏色」選單下方，並且只在 `colorMode == .status` 時顯示。

---

## 9. 與任務理解卡（REQ-20261206-1）及目標卡的差異

1. **現況和描述不同**：理解卡與 CURRENT.md 都說「選單列已經會依狀態上色」。實際上，預設的合併雙行樣式中，CPU／記憶體這兩組是 template 圖，不會出現狀態色；只顯示數字的個別模組也被強制設成不上色（§0 的 0.4、0.5）。所以本卡除了改門檻，還要讓這兩組真的畫出顏色（D7、D8）。
2. **風險等級**：理解卡寫 L1，本計畫改為 **L2**。理由：
   - 改的範圍跨了 ChorusCore、選單列、面板、對端列四個顯示面。
   - 還新增了 `project.yml` 與 Info.plist 的版本標記，以及測試包流程，這部分接近 §4.3 表中 L3 的「版本、打包」。
   - 依「拿不準就往上標一級」，標為 L2。驗收時要另外核對 §5A 第 11–14 條與 §5B 全部。
3. **對端「其他裝置」列也會變色**（0.8、D11）：卡上沒提到。這是共用路徑必然的結果，計畫中已經明示；對端的記憶體因為沒有壓力資料，會顯示中性色。
4. **理解卡「不知道的事」中，測試版標法寫的是「CFBundle 非正式標記」**：本計畫改為**不動任何 CFBundle 版本欄位**，另外新增 `ChorusBuildTag` 這個 key（D12）。理由是 `CFBundleVersion` 也被 PowerHelper 用來比對版本。
5. **記憶體沒有自己的遲滯**：卡上要求「要有遲滯」。本計畫只對 CPU、GPU、硬碟套用 margin。記憶體壓力是核心給的分級值，沒有百分比可以用來設 margin，所以不另加（D4）。

---

## 10. 給實作者的注意事項

- 一律從 `1aadcae` 之後、本計畫的 commit 開始做。開工前先確認 `git status` 是乾淨的。
- 新增檔案之後要執行 `xcodegen generate`；`*.xcodeproj` 不要提交。
- `docs/` 在 `.gitignore` 中，提交計畫或交接紀錄時要用 `git add -f`。
- Swift 6 strict concurrency：`SystemMonitorStatusLevelTracker` 是 `Sendable` 的值型別，存在 `@MainActor` 的 store 裡，不需要 actor。
- `NSColor(name:)` 的動態顏色在 `GlyphRenderer` 中，必須放在 `performAsCurrentDrawingAppearance` 區塊內才能解析成 cgColor（目前的程式已經是這樣，`:150-165`）。不要在區塊外先取 `.cgColor` 存起來。
- 不要修改 §2「禁止修改」中列出的任何項目。如果發現非改不可，先回報協調者。
- commit 訊息要雙語，例如：
  `feat(monitor): green/yellow/red status colors with hysteresis`
  `功能（監控）：狀態色改為綠黃紅並加遲滯`

---

## 11. r2 修訂對照（第一輪計畫審查）

| 審查項目 | r2 怎麼改 | 段落 |
|---|---|---|
| High 1：證據圖指令把環境變數放在 `{ … }` 前，語法錯誤 | 變數指派移到群組內、`xcodebuild` 前面，改用 `TEST_RUNNER_CHORUS_EVIDENCE_DIR`；先建目錄，加 `-resultBundlePath` 以便確認測試不是 skipped；加上「PNG 必須 30 張」的檢查；證據測試在變數存在時寫檔失敗就要失敗。§4.4 的所有指令與 S10-a、S10-b 都已抽出來跑過 `zsh -n` 與 `bash -n`，結果都是 0（無語法錯誤） | S9 第 1、5 點；§4.4；§5A 第 14 條 |
| High 2：S10 在驗收後才打包，§5 第 11 條卻要求驗收看到包，互相等待 | 驗收拆成 §5A 功能驗收（不需要包）與 §5B 候選包檢核。打包（S10-a）在 §5A PASS 後、用同一個 SHA 進行；§5B 由同一位驗收者只讀檢核。§5B PASS 才能交件、發 `need-fi` | S10 開頭、S10-a、S10-b；§5 開頭；§5A 第 11 條；§5B |
| High 3：版本列可以用 V-1 的寫死字串代替，標記沒顯示也能過 | 版本列抽成 `SettingsVersionRow(bundle:)`，`SettingsView` 只呼叫它。新增 VR-1（實際建置的 `Bundle.main` 帶有 `ChorusBuildTag`，並比對預期標記）、VR-2（從測試包解出的 App 讀 Info.plist，渲染實際元件並讀 AX 值、輸出 PNG）、VR-3（正式路徑不顯示標記）。§5A 明訂只有 V-1 不算過；§5B 要求 VR-2 是 Passed | S7 第 3–5 點；§2；§4.2 VR 系列；§5A 第 11、12 條；§5B B3、B4 |
| 其他發現：S1 的套件測試切點過早 | S1 同時改名、換掉所有 `cpuGPUMemory` 呼叫端，並改寫 TH-1，套件在 S1 結束時就能通過 | S1 第 4、6 點 |
| 其他發現：P-1 檔案範圍漏列 | 固定為新檔 `Tests/ChorusAppTests/SystemMonitorPanelStatusColorTests.swift`，已列入 §2 | §2；§4.2 P-1 |

未改動：門檻數字、遲滯規則、顏色設計（D1–D12）、§6 假設、§8 研究結論、§9 差異。

### 11.1 r3 修訂對照（第二輪複審）

| 複審項目 | r3 怎麼改 | 段落 |
|---|---|---|
| High 1（第 2 輪）：固定的 `evidence.xcresult`／`candidate-vr.xcresult` 與 `screens/` 路徑，重跑時 xcodebuild 因結果路徑已存在而報錯結束，舊 PNG 計數卻仍可能印出 OK | 每次執行都建立新的 `runs/<種類>-<UTC 時間>-<PID>` 目錄（已存在就停止）；xcresult、PNG、log 都寫在這個目錄內；用 `pipefail` 取得結束碼，不是 0 就停止；之後用檢查器確認**當次** xcresult 中指定 suite／test case 全部 Passed；確認之後才數**當次** `screens/` 的 PNG。S10-b 同樣改用執行目錄，`CHORUS_VR_OUT` 也指到當次目錄，候選包解壓縮也放在當次目錄。驗收只看 `latest-*-run.txt` 指到的目錄 | §3.1；§4.4 證據圖段；S9 第 5 點；§4.2 VR-2；S10-b；§5A 第 14 條；§5B B2–B4 |

- 語法：§3.1、§4.4、S10-a、S10-b 的 shell 區塊都已抽出來跑過 `zsh -n` 與 `bash -n`，結果都是 0。檢查器的 Python 也跑過 `python3 -I -m py_compile`。
- 未改動：High 2、High 3 的修法（§5A／§5B 的分段、`SettingsVersionRow`、VR-1／VR-3），以及所有功能設計、門檻與遲滯規則。
