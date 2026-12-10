# 移除 Chorus 桌面小工具實作計畫

**結論**　整項移除系統狀態設定中的「桌面小工具」以及它的 App 內桌面層視窗、偏好和取樣需求。舊版已儲存的兩個偏好值由新版忽略，降版時仍可讀取。實作需在同一個 commit 一起移除呼叫端、Core 介面和對應測試，讓 App 與套件各自可建置。

**依據**　Fi 對 REQ-20261208-1 的範圍決定、本 repo 的 `AGENTS.md`，以及 `origin/main` 基線 `879ccfd6df8b96b3977289c58478c1e420290ac1`（Chorus 1.16.1，build 171）。回滾點為同一 SHA。

## 範圍與限制

- L1。使用 Swift 6、SwiftUI、AppKit 和 ChorusCore，平台維持 macOS 26 以上與 Apple Silicon。UI 直接刪除整個設定 Section，依派工判定可免深淺色設計預覽核准。
- 選單列狀態項目及詳細面板、設定深連結、採樣／歷史基線、SMC 與風扇行為維持既有規格。主工作區的 GPU 顯示變更、COORD-STATUS、既有 docs 均在範圍外。現有字串目錄由 A02 後續盤點專用死字串，須確認沒有其他使用者才刪。
- 僅在派工的 worktree 開發、驗證及本機 commit。禁止 push、開 PR、合併、發行、公證、sudo、修改系統設定或註冊服務。

## 允許修改檔案

| 路徑 | 變更 |
| --- | --- |
| `Chorus/UI/SystemMonitorSettingsView.swift` | 刪除「桌面小工具」Section 和 `desktopWidgetMetricToggle(_:_:)`。 |
| `Chorus/UI/SystemMonitorDesktopWidget.swift` | 刪檔，涵蓋 NSPanel、SwiftUI view、設定按鈕及觀察生命週期。 |
| `Chorus/App/AppState.swift` | 移除 controller 屬性、初始化、attach 與深連結註解中的小工具用途。 |
| `Chorus/Monitor/SystemMonitorPreferences.swift` | 移除專用型別的偏好屬性與兩個鍵的宣告及讀寫。 |
| `Chorus/Monitor/SystemMonitorStore.swift` | 移除 widget 可見性狀態、事件與 cadence 引數。 |
| `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorDesktopWidget.swift` | 刪檔，涵蓋專用 Codable 組態與 metrics 清理。 |
| `Packages/ChorusCore/Sources/ChorusCore/SystemMonitorCadence.swift` | 移除 widget 輸入、專用週期和需求合併分支。 |
| `Packages/ChorusCore/Tests/ChorusCoreTests/SystemMonitorCadenceTests.swift` | 移除 widget 案例，保留剩餘 consumer 的週期與 idle 斷言。 |
| `Tests/ChorusAppTests/SystemMonitorSettingsEffectTests.swift` | 刪除 widget toggle 測試及輔助函式，保留 master-off 測試的採樣斷言。 |
| `Tests/ChorusAppTests/SettingsDeepLinkTests.swift` | 以正式啟動的舊偏好回歸測試取代 widget 深連結測試，保留面板與 Dock 深連結測試。 |
| `Tests/ChorusAppTests/SystemMonitorPreferencesTests.swift` | 移除 widget 預設值斷言。 |
| `Tests/ChorusAppTests/ChorusPanelChromeTests.swift` | 移除共用外觀測試對已刪檔的讀取和 widget tuple。 |
| `Tests/ChorusAppTests/SystemMonitorStyleRenderTests.swift` | 移除 widget PNG 渲染及輸出，保留選單列、詳細面板、主選單檢查。 |

計畫階段只提交本檔 `docs/plans/remove-desktop-widget.md`。實作 commit 只可變更表內 13 個產品與測試檔。XcodeGen 已按 `Chorus/` 掃描來源，SPM 也按 target 目錄收檔。刪檔後重新產生本機 Xcode project，無須改 `project.yml`、`Package.swift` 或提交 `*.xcodeproj`。

## 實作步驟

- [ ] 在 `SettingsDeepLinkTests.swift` 新增 `startupIgnoresLegacyDesktopPreferences()`，先以基線驗證能捕捉舊行為。用 UUID 命名的 `InstanceConfig`（帶 `--fake-taps`）及同一個 `instance.defaults`，預先寫入 `chorus.monitor.directMenuBarApplied = true`、`chorus.monitor.enabled = true`、編碼後的停用狀態項目（`SystemMonitorStatusItemConfiguration(enabled: false, metrics: [.cpu])`），以及原始 JSON `{"enabled":true,"metrics":["cpu"]}` 的 Data 和有效的 `NSStringFromRect` 字串至原有的兩個舊鍵。建構 `AppState(instance:)` 前先記錄可見視窗的物件識別。建構後斷言沒有新增且可見的桌面層 `NSPanel`（舊實作的 level 為 `Int(CGWindowLevelForKey(.desktopWindow)) + 1`）、`state.systemMonitor.currentPlanForTesting == .idle`、`!state.systemMonitor.isSampling`、兩筆舊值逐一等於 seed。用 `defaults.removePersistentDomain(forName:)` 清理該測試專用 suite（名稱為 bundle identifier 加 `.instance-<name>`）。以 `-only-testing:ChorusAppTests/SettingsDeepLinkTests` 跑紅燈，基線應建立視窗並啟動採樣。執行前先產生 Xcode project。
- [ ] 刪掉設定的整個 `Section("桌面小工具")`（含自己的 `.disabled`）、專用 metric binding helper、AppState 的 controller wiring 與兩個同名 widget Swift 檔。保留 AppState 的 `openSystemMonitorSettings()` 與面板頁尾入口。
- [ ] 移除 `SystemMonitorPreferences` 的 `Keys.desktopWidget`、`Keys.widgetFrame`、對應屬性、初始化及 `saveDesktopWidget()`。新版程式碼不再持有 `chorus.monitor.desktopWidget` 或 `chorus.monitor.widgetFrame` 字面值。保留既有的狀態項目 migration 及面板展開讀寫。
- [ ] 移除 Store 的 `desktopWidgetVisible`、`desktopWidgetVisibilityChanged(_:)` 及兩筆 cadence 引數。Core 的 `SystemMonitorCadenceInputs.init` 以 `statusItemDetailOpen: Bool = false` 為最後一個引數。移除兩個 widget 欄位、`widgetFastPeriod`、兩道 guard 中的 widget 條件及最後的 widget 合併分支。保留 `SystemMonitorCadence.plan(_:)` 的其他邏輯和 `menuOpen`／`sectionExpanded` 相容輸入。
- [ ] 更新表內現有測試。從 `statusItemOnlyFastFloorsAtFiveSeconds()` 移除 widget helper 參數與 widget-only 案例。將 `desktopWidgetVisibleConsumesWidgetMetrics()` 縮成 `closingDetailRestoresVisibleStatusItemCadence()`，用相同可見 CPU status item 的 detail open／closed inputs 分別驗證 fast 2／5 秒。將 `masterOffIdlesSamplerAndHidesWidget()` 改名 `masterOffIdlesSampler()`，由 detail open 啟動採樣，master off 後斷言 `!store.isSampling` 與 `.idle`。刪除 `desktopWidgetToggle()`、`collectWidgetTokens(controller:)`、`desktopWidgetSettingsUsesFormalAppStateAttach()` 及 widget 預設值斷言。從 `monitorAndMenuApplyPanelSurface()` 移除 widget 的來源讀取與 tuple。將混合渲染測試改名為 `afterStatusItemPanelAndMainMenuRender()`，移除 widget 建構、像素檢查及 `after-widget.png` 輸出。
- [ ] 重新產生 Xcode project，跑以下靜態及動態檢查。提交完整功能移除後，以實作候選 SHA 核對檔案範圍，並把證據交給協調者安排 L1 驗收。

## 測試指令

在指派的 macOS 測試環境由 repo 根目錄執行。每條建置／測試各自保留完整 log 和 exit code 至 `.coord-evidence/`，並記錄候選 SHA、機器、測試數／失敗數與 log sha256。若有既定 test-gate，依 §9 使用該機環境的入口。下列為 Chorus 的驗證命令，快取直接指向 DevBuild。

```sh
CHORUS_WIDGET_CACHE="$HOME/Library/Caches/DevBuild"
mkdir -p "$CHORUS_WIDGET_CACHE"
xcodegen generate
swift test --package-path Packages/ChorusCore --scratch-path "$CHORUS_WIDGET_CACHE/Chorus_remove-desktop-widget_SPM"
xcodebuild test -scheme Chorus -derivedDataPath "$CHORUS_WIDGET_CACHE/Chorus_remove-desktop-widget_DerivedData"
xcodebuild build -scheme Chorus -configuration Release -derivedDataPath "$CHORUS_WIDGET_CACHE/Chorus_remove-desktop-widget_DerivedData"
```

迭代時 Core 可加 `--filter SystemMonitorCadenceTests`。App 可對表內各 suite 加 `-only-testing:ChorusAppTests/<測試型別>`。交付時執行兩套全測與 Release 建置，記錄 exit 0 與非零測試數。逾時 exit 124 記 `TIMEOUT`，未執行記 `NOT_RUN`。

```sh
git grep -niE 'desktop.?widget|桌面小工具|widgetFrame|widgetFastPeriod|widget-open-settings|widget-row-|after-widget|WidgetOpenSettingsButton' HEAD -- Chorus CLI Packages Tests project.yml
git diff --name-status 879ccfd6df8b96b3977289c58478c1e420290ac1..HEAD
```

第一條只應命中 `SettingsDeepLinkTests.swift` 的兩個舊鍵 fixture。再加 `':!Tests/ChorusAppTests/SettingsDeepLinkTests.swift'` 重跑，預期 exit 1、無輸出。第二條預期包含本計畫檔及表列檔案，兩個 widget Swift 檔標記為 `D`。

## 驗收條件

- [ ] 由未改過產品檔的驗收者在實作候選上核對範圍、重跑驗證，保存可對應同一完整 SHA 的結果。
- [ ] 新安裝與帶舊版 enabled widget payload 及有效視窗位置的正式啟動皆無桌面小工具。舊偏好回歸測試通過，舊值不變。在無可見狀態項目且 detail 關閉時維持 idle。
- [ ] 開啟「系統狀態」設定，確認整個小工具 Section 消失、相鄰控制正常。使用選單列狀態項目開關詳細面板，操作面板頁尾的設定按鈕，確認仍選中「系統狀態」。在隔離的 Debug instance 發動 smoke，留設定與面板畫面及候選 SHA。
- [ ] master off 會停止採樣。可見 status item 的 fast 為 5 秒，occluded 為 20 秒，detail 開啟且需要 fast 指標時為 2 秒，關閉後恢復 5 秒。既有慢速來源、SMC、面板外觀以及主選單測試仍滿足原斷言。

## 回滾與假設

- 基線與回滾點均為 `879ccfd6df8b96b3977289c58478c1e420290ac1`。回滾實作用本機 `git revert <實作 commit 的完整 SHA>` 保留計畫及工作歷史，或以基線建置供隔離實例驗證。兩筆舊偏好保持原存值，降版無須資料轉換。
- 「移除偏好鍵」在本計畫指產品程式移除所有宣告及讀寫。新版忽略已存值以取消功能並保留降版資料，因此無須啟動時清除使用者 defaults。測試可保留原始鍵字面值作為升級 fixture。
- 規劃階段僅核對基線和引用。基線紅燈、產品建置、測試和 smoke 均留給實作與驗收階段。
