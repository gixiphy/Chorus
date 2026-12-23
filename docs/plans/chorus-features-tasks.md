# Chorus 功能路線圖任務卡

文件版本：2.0  
2026-12-24 重排版  
基線：`c467e2ea930b6fc473a2b177c20a23b541331061`  
主規格：`docs/plans/chorus-features-roadmap.md`  
待核准：`docs/plans/chorus-features-approvals.md`

各卡只改自己「檔案範圍」列出的檔案。完成時在本卡「交接」填寫，格式比照 `docs/plans/keepawake-handoff.md`：改了哪些檔案、測試指令與結果、驗收條件逐條打勾、偏離 spec 的地方及理由、給下游的注意事項。發現主規格有錯，寫進交接，不自行改主規格。

`Chorus/App/AppState.swift` 與 `Chorus/Persistence/SettingsStore.swift` 是共用接線檔，需要時各卡只加自己的行，不列入互斥衝突。`Chorus/Resources/Localizable.xcstrings` 只有 T10、T20、T40 可提交。

核准不成立時的取消與相依豁免，見主規格 §13。通則：被取消的卡，其相依視為滿足。例外：F01 取消時，F02 改相依 G01。

已出貨與擱置的卡只留對照表。舊卡全文見基線 `c467e2ea930b6fc473a2b177c20a23b541331061` 的本檔。

前面的卡新增、後面的卡再改的檔案，在該行註明「（G01 新增）」這類字樣。新檔的行要有「新」。

文件檢查：腳本、`grep` 與人工閱讀在 commit 前做。`git diff --name-only` 與 `git status` 在 commit 後做。

## 不再排入

| 類別 | 卡 | 依據 |
|---|---|---|
| 已進本機 main | W01 `2573e63`、W02 `b8087b4`、W03 `0240294`、W04 `3186955`、W05 `7040545`、S01 `941596e` | P0 驗收 PASS WITH FOLLOW-UP。未公開發行 |
| 併入他卡 | T00 併入 T10；V00 併入 V10 | 避免同一工作排兩次 |
| 擱置 | M00、M01、M02、M03、M05、M06，以及 A-03 | 拍板者 2026-12-24：「先將會議模式擱置之後再說(不常用到)」 |
| 由 G01 取代 | M04 | 仲裁骨架仍被 Focus 與行事曆需要 |

擱置候選 `98763afaba3ecc183407f7a03a3c8591f3b97cae`（分支 `chorus-features-p1`）只記位置，不當基線、不複製程式碼。

## 總表

| 卡 | 階段 | 角色 | 風險 | 相依 | 閘門 |
|---|---|---|---|---|---|
| K01 | P1 | 實作 | L1 | 無 | 無 |
| H01 | P1 | 實作 | L3 | 無 | 無（A-10 未回覆時照選項 a） |
| S02 | P1 | 實作 | L2 | 無 | A-11 |
| T10 | P1 | 測試資料 | L0 | K01、H01、S02 | 無 |
| V10 | P1 | 研究 | L3 | T10 | A-08、A-09、A-12 |
| G01 | P2 | 實作 | L2 | 無 | 無 |
| I00 | P2 | 研究 | L1 | 無 | A-08 |
| I01 | P2 | 實作 | L1 | I00 | 無 |
| F00 | P2 | 研究 | L1 | I00 | A-08 |
| F01 | P2 | 實作 | L2 | F00、G01 | 無 |
| F02 | P2 | 實作 | L2 | F01、G01；F01 取消時改相依 G01 | A-06（已准 a） |
| F03 | P2 | UI | L1 | F01、F02 | 無 |
| U32 | P2 | 實作 | L1 | S02 | A-09（兩台量測） |
| T20 | P2 | 測試資料 | L0 | T10、I01、F03、U32 | 無 |
| V20 | P2 | 研究 | L1 | T20 | A-08、A-09 |
| L00 | P3 | 研究 | L3 | V10 | A-04、A-05 |
| L01 | P4 | 實作 | L3 | L00、G01 | L00 為 Go |
| L02 | P4 | 實作 | L3 | L01、F02 | A-04 的 App 選項、A-05 的產品路徑 |
| L03 | P4 | 實作 | L3 | L01、G01 | 無 |
| L04 | P4 | UI | L2 | L02、L03、F03 | 無 |
| L05 | P4 | 實作 | L3 | L04 | A-07 |
| T40 | P4 | 測試資料 | L0 | T20、L04、L05 | 無 |
| V40 | P4 | 研究 | L3 | T40 | 無 |

K01、H01、S02 可並行。A-11 取消 S02 時，T10 與 U32 對 S02 的相依視為滿足。

<!-- cards:start -->

## K01

- 階段：P1
- 角色：實作
- 風險：L1

### 範圍
讓選單列月曆的星期列與日期列使用同一欄寬。新增 `columnWidth`，由面板寬、左右內距、8 欄算出。以現有常數推算是 (280 − 2×12) ÷ 8 = 32，這是設計推算，不是量測值。內距改成具名常數。不改面板寬度、高度計算、字型、行程區。

### 檔案範圍
- `Chorus/UI/MenuBarCalendarView.swift`
- 測試：`Tests/ChorusAppTests/MenuBarCalendarAlignmentTests.swift`（新）

### 不可碰的檔案
- `Packages/ChorusCore/Sources/ChorusCore/MenuBarClock/MenuBarCalendarGrid.swift`
- `Chorus/MenuBarClock/MenuBarCalendarEventsStore.swift`
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Tests/ChorusAppTests/MenuBarCalendarViewTests.swift` 的開啟流程（基線就有測試宿主崩潰，對齊測試不要走這條）

### 相依
無

### 閘門
無

### 風險與回復
欄距變寬是看得見的改變。回復方式是還原單一 commit。開工時先在舊碼量偏差，不要沿用未覆核的舊欄寬數字。

### 驗收
- [ ] 先寫測試並在舊碼上看到失敗，把實際偏差值記進交接
- [ ] 7 個星期欄與第一列日期格的水平中心差都小於 0.5，「週」與週次欄相同
- [ ] 系統週起始與 ISO 8601 兩種設定都成立
- [ ] 日期列右緣不超出面板內距
- [ ] `MenuBarCalendarPopoverHeightTests` 結果與基線相同

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定，不只看 xcsift。用 `AccessibilityRenderProbe.attachToWindow` 直接掛 `MenuBarCalendarView`，以 `frame(forIdentifier:)` 比較中心。若探針讀不到 SwiftUI 文字位置，星期格改用同檔既有的 `MenuBarCalendarLabel`。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：把舊碼偏差與 `columnWidth` 的推算寫進交接，標明何者是量測。

---

## H01

- 階段：P1
- 角色：實作
- 風險：L3

### 範圍
自動加強散熱改為不限機型。任何 Mac 在風扇數大於 0，且讀得到溫度鍵與模式鍵時，才允許寫入。溫度先 `TCMb` 再 `TC0P`；模式先 `F0md`，該鍵不存在才用 `F0Md`。第一個鍵讀失敗不得改寫別名。沒有鍵、沒有風扇、溫度讀不到就不寫。`Ftst` 存在就拒絕接管（A-10 選 a）。M3／M4 是否需要 `Ftst` 未確認。不拆卡。主工作區未提交草稿不讀、不抄。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/FanTakeover.swift`
- `Chorus/Monitor/FanControlSensorReader.swift`
- `Chorus/Monitor/FanTakeoverController.swift`
- `Chorus/Monitor/FanTakeoverDryRun.swift`
- `Chorus/Monitor/SystemMonitorPreferences.swift`
- `FanHelper/FanSMC.swift`
- `FanHelper/FanHelperService.swift`
- `FanHelper/main.swift`
- `AGENTS.md`（只改「支援機型只有 `Mac17,2`」那一行）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/FanTakeoverTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/FanHelperXPCTests.swift`（補協定只有兩個方法的反射測試）
- 測試：`Tests/ChorusAppTests/FanControlSensorReaderTests.swift`
- 測試：`Tests/ChorusAppTests/FanTakeoverControllerTests.swift`
- 測試：`Tests/ChorusFanHelperTests/FakeFanHardware.swift`
- 測試：`Tests/ChorusFanHelperTests/FanHelperServiceTests.swift`
- 測試：`Tests/ChorusFanHelperTests/FanHelperRecoveryTests.swift`

### 不可碰的檔案
- `Packages/ChorusCore/Sources/ChorusCore/FanHelperXPC.swift`
- `FanHelper/FanRecoveryStore.swift`
- `FanHelper/com.hermes.Chorus.FanHelper.plist`
- `FanHelper/com.hermes.Chorus.debug.FanHelper.plist`
- `FanHelper/ChorusFanHelper.entitlements`
- `project.yml`
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`、`README.en.md`（屬 T10）
- ChorusPowerHelper 相關產品碼

### 相依
無

### 閘門
無。A-10、A-12 都不擋寫程式與離線測試。A-10 未回覆時照選項 a。

### 風險與回復
root 權限寫入沒驗過的機型：功能預設關閉；既有讀回比對、異常偵測、交還都保留。多風扇用假硬體測，文件標未確認。接管後要連續 3 秒讀回一致，之後仍持續監看。`TC0P` 與 `TCMb` 的 85°C 門檻是否合適標未確認，本卡不改門檻。退回舊版前先關閉功能，確認已交還。

### 驗收
- [ ] 選鍵表五列都有測試，溫度與模式各一組；第一個鍵讀失敗時，紀錄證明沒讀第二個鍵
- [ ] 未知機型（例 `Mac99,9`）鍵齊全時可接管；機型讀不到時不接管
- [ ] 沒有風扇、沒有溫度鍵、溫度讀失敗、沒有模式鍵、模式讀失敗，五種情況寫入次數都是 0
- [ ] `Ftst` 存在時寫入次數是 0（A-10 選 a）
- [ ] 選定 `md` 後，模擬讀失敗或不存在都不會改成 `Md`
- [ ] 使用 `Md` 的機型只寫 `F<n>Md` 與 `F<n>Tg`；`Mo`、`Ftst` 無法編碼
- [ ] 未知機型上，斷線、租約到期、關閉功能都把每顆風扇設回 0
- [ ] 重啟後選不到模式鍵時，不寫、不刪恢復紀錄
- [ ] 風扇 XPC 協定只有兩個方法，以反射測試鎖定
- [ ] `Mac17,2` 的既有風扇測試行為不變，只更新機型清單與選鍵相關斷言

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。靜態檢查：XPC 檔、plist、entitlements 無差異；不寫 `Ftst`。本卡須由不同模型家族獨立審查。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：選鍵函式名稱、A-10 當時選項、未確認的機型鍵寫進交接。T10 依此改 README。

---

## S02

- 階段：P1
- 角色：實作
- 風險：L2

### 範圍
處理 P0 驗收留下的 FU-1 至 FU-4。FU-1 用 `String(localized:)`。FU-2 改用既有 `WindowCommand.title`。FU-3 還原寫入失敗時，預期位置記成最後讀回值。FU-4 還原後一律移除日誌。不是重做 W01–W05 或 S01。A-11 不核准時本卡取消。

### 檔案範圍
- `Chorus/UI/SceneSettingsSection.swift`
- `Chorus/Automation/AutomationExecutor.swift`
- `Chorus/WindowManagement/WindowManager.swift`
- 測試：`Tests/ChorusAppTests/SceneSettingsSectionTests.swift`
- 測試：`Tests/ChorusAppTests/WindowSceneJournalTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Chorus/WindowManagement/WindowCommandPresentation.swift`（只讀既有 title，不改）
- U32 才改的 32:9 檔案

### 相依
無

### 閘門
A-11

### 風險與回復
字串改為可翻譯後，英文介面才會變。還原紀錄語意變了，要有測試鎖住 FU-3、FU-4。回復方式是還原單一 commit。

### 驗收
- [ ] FU-1 所列字串改用 `String(localized:)`
- [ ] 場景區塊排列名稱與 `WindowCommand.title` 一致
- [ ] 還原寫入失敗後，預期位置是最後讀回值
- [ ] 還原有失敗項時，日誌仍被移除

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：實際採用的 A-11 選項寫進交接。T10 只翻本卡已改成可翻譯的字串。

---

## T10

- 階段：P1
- 角色：測試資料
- 風險：L0

### 範圍
收 T00 的範圍，並補 P1 測試資料、英文翻譯、README。不改產品邏輯。README 把「支援機型只有 `Mac17,2`」改為條件式說明，並寫明實機驗過哪些機型。A-11 未做完 FU-1 時，只翻得到的字串，其餘列已知限制。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`
- 測試：`Tests/ChorusAppTests/KeepAwakeMergedLocalizationTests.swift`（只在需要時補新鍵的存在檢查）

### 不可碰的檔案
- 任何產品 Swift 檔
- 風扇輔助程序與 XPC

### 相依
K01、H01、S02

### 閘門
無

### 風險與回復
翻譯漏鍵會讓英文介面繼續顯示中文。回復方式是還原本卡 commit。

### 驗收
- [ ] P0 尚未補齊、以及 P1 新增的 UI 字串有英文翻譯
- [ ] README 描述月曆對齊、條件式散熱支援、場景入口與 P0 已進本機 main 的項目
- [ ] 未把會議模式或未完成的 P2 功能寫成已推出
- [ ] 未把未公開發行寫成已公開發行

### 測試指令
確認 xcstrings 可讀。若改了 xcstrings，確認檔案可被建置讀取。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：列出本卡新增的字串鍵，以及 README 寫明的已驗證機型。

---

## V10

- 階段：P1
- 角色：研究
- 風險：L3

### 範圍
P1 上機驗收，並收 V00 的題目。含月曆截圖、M5 散熱迴歸、M1 與 mini 的只讀試跑。檢查 Release 沒有測試開關。正式 App 的捷徑與 Spotlight、以及仲裁注入點的 Release 檢查，不在本卡，留給 V20。只記錄，不改產品碼。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T10

### 閘門
A-08、A-09、A-12

### 風險與回復
上機可能改安裝狀態。未取得對應核准時，對應項目標未驗證，不得寫成已通過。不寫 SMC，除非另有逐機實寫核准。

### 驗收
- [ ] 主規格 §5.1、§5.2、§5.3 的上機可觀察項已記錄
- [ ] V00 留下的題目已記錄：`hide()`、按住快捷鍵是否重複送出、HTTP 批次期限、格點讀回誤差
- [ ] 月曆對齊截圖已記錄
- [ ] M5 散熱迴歸已記錄：接管、關閉、強制結束 App、睡眠喚醒。未取得實寫核准時標未驗證
- [ ] M1 與 mini 的只讀試跑已記錄風扇數、溫度鍵、模式鍵、`Ftst`；未取得安裝核准時標未驗證
- [ ] Release 成品沒有 P0 與 P1 測試開關
- [ ] 本卡不判定正式 App 的捷徑與 Spotlight
- [ ] 本卡不檢查仲裁注入點

### 測試指令
上機紀錄。需要安裝時先取得 A-08。M1 與 mini 另取 A-09。其他機型實寫另取 A-12 的逐機核准。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：把 `Ftst` 只讀結果交給 A-10 後續決定。L00 相依本卡完成。

---

## G01

- 階段：P2
- 角色：實作
- 風險：L2

### 範圍
觸發仲裁骨架，取代原 M04。優先序為手動＞Focus Filter＞行事曆。`origin` 遇到不認得的值要能解碼。建立 `SceneTriggerController` 骨架。不建立 `ContextSignals`，不含任何會議或麥克風欄位。8 小時上限（設計值）。`KeepAwakeSourceKind` 測試鎖定五種。在 `DisplayManager.swift` 只新增後續控制器需要的 `AppStateRegistry` 可選欄位，不改熄屏行為。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/SceneTriggerArbiter.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`（新）
- `Packages/ChorusCore/Sources/ChorusCore/FocusSession.swift`
- `Chorus/Automation/FocusSessionController.swift`
- `Chorus/Display/DisplayManager.swift`（只加 `AppStateRegistry` 可選欄位）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/SceneTriggerArbiterTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/FocusSessionTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/KeepAwakeSourcesTests.swift`
- 測試：`Tests/ChorusAppTests/SceneTriggerControllerTests.swift`（新）
- 測試：`Tests/ChorusAppTests/FocusSessionControllerTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`（不得新增 presence）
- `Chorus/Display/AgentIdleBlanker.swift`
- `Chorus/Automation/ContextSignals.swift`（由 L01 新增）
- 任何麥克風或會議檔

### 相依
無

### 閘門
無

### 風險與回復
仲裁錯誤會讓自動場景互相覆蓋。回復方式是還原單一 commit。測試注入點必須在 `#if DEBUG`。

### 驗收
- [ ] 優先序：手動＞Focus Filter＞行事曆
- [ ] 自動觸發不取代手動場景
- [ ] 手動結束後同一訊號須先消失才能再觸發
- [ ] 舊格式 session 檔可解碼
- [ ] 不認得的 `origin` 可解碼
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] 沒有建立 `ContextSignals`，也沒有會議或麥克風欄位

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：骨架型別與 registry 欄位名稱寫進交接。Release 的仲裁注入點由 V20 檢查。

---

## I00

- 階段：P2
- 角色：研究
- 風險：L1

### 範圍
用獨立的選單列測試小 App，實測同型態 App 以 Developer ID 簽署後，測試 intent 能否在捷徑與 Spotlight 出現，以及測試 App 未執行時的啟動行為。不改產品碼，不把測試 App 加入產品目標。A-08 不核准時本卡取消。

### 檔案範圍
- `scripts/spike-app-intents/README.md`（新；獨立選單列測試小 App 與一個測試 intent；不加入產品目標）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼
- `project.yml`（不得把測試 App 加進產品目標）
- `Chorus/Resources/Localizable.xcstrings`

### 相依
無

### 閘門
A-08

### 風險與回復
簽章與安裝未核准就停在本機，不產出正式結論。否定時依主規格取消 I01。

### 驗收
- [ ] 已記錄捷徑是否列出同型態的簽署測試 App
- [ ] 已記錄 Spotlight 是否列出同型態的簽署測試 App
- [ ] 已記錄測試 App 未執行時的啟動行為
- [ ] 測試 App 沒有加入產品目標
- [ ] 未取得 A-08 前不安裝、不簽章
- [ ] 正式 App 的結果不在本卡判定，留給 V20

### 測試指令
上機紀錄。簽章成品依 A-08。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：結論只寫測試 App 的觀察。否定時取消 I01。F00 沿用本目錄。

---

## I01

- 階段：P2
- 角色：實作
- 風險：L1

### 範圍
三個 App Intents：執行場景、排列視窗、隱藏 App。全部呼叫 `AutomationExecutor.executeAsync`。使用 `supportedModes`。`AppEnum` rawValue 用測試鎖定。不提供 `primary=meeting` 參數。A-08 不核准或 I00 否定時本卡取消。場景入口已在本機 main。

### 檔案範圍
- `Chorus/Intents/ChorusIntents.swift`（新）
- 測試：`Tests/ChorusAppTests/ChorusIntentsTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Chorus/Automation/AutomationExecutor.swift`（只呼叫，不改）
- 不加結束場景或 quit 的 intent
- `Packages/ChorusCore/Sources/ChorusCore/Automation/WindowActionCoding.swift` 既有的 `primary=meeting` 解碼（保留，不擴充）

### 相依
I00

### 閘門
無

### 風險與回復
Intent 若另寫一套視窗邏輯，會與 CLI 結果不一致。回復方式是還原單一 commit。

### 驗收
- [ ] 三個 intent 與同參數 CLI 結果一致
- [ ] 執行時不跳出主視窗
- [ ] 錯誤文字含 hint
- [ ] `AppEnum` rawValue 被測試鎖定
- [ ] 不提供 `primary=meeting`

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：Intent 名稱與參數寫進交接，T20 翻譯。正式 App 是否列出由 V20 確認。

---

## F00

- 階段：P2
- 角色：研究
- 風險：L1

### 範圍
在 I00 的同型態簽署測試 App 上加測試用 Focus Filter，實測系統設定是否列出篩選條件，以及進入、離開、切換時的呼叫次數與參數。不改產品碼。A-08 不核准時本卡取消。I00 否定時本卡仍做。

### 檔案範圍
- `scripts/spike-app-intents/README.md`（I00 新增；本卡只加測試用 Focus Filter）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼
- `project.yml`
- `Chorus/Resources/Localizable.xcstrings`

### 相依
I00

### 閘門
A-08

### 風險與回復
未取得簽章成品就無法記錄系統是否列出。否定時取消 F01。

### 驗收
- [ ] 記錄同型態的簽署測試 App 是否讓系統設定列出篩選條件
- [ ] 記錄進入、離開、切換時各呼叫幾次與參數
- [ ] 正式 App 的結果不在本卡判定，留給 V20
- [ ] 未確認項保持未確認

### 測試指令
上機紀錄。需要簽章成品時先取得 A-08。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：F01 依本卡實作離開路徑。

---

## F01

- 階段：P2
- 角色：實作
- 風險：L2

### 範圍
Focus Filter。進入套用場景，離開還原。使用 G01 已建立的 `SceneTriggerController`。A-08 不核准或 F00 否定時本卡取消。

### 檔案範圍
- `Chorus/Intents/ChorusFocusFilter.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`（G01 新增）
- 測試：`Tests/ChorusAppTests/ChorusFocusFilterTests.swift`（新）
- 測試：`Tests/ChorusAppTests/SceneTriggerControllerTests.swift`（G01 新增）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Chorus/MenuBarClock/MenuBarCalendarEventsStore.swift`（F02）
- 讀取 `Assertions.json`

### 相依
F00、G01

### 閘門
無

### 風險與回復
離開路徑若呼叫次數與 F00 紀錄不符，可能漏還原。回復方式是還原單一 commit。

### 驗收
- [ ] 進入套用、離開還原
- [ ] 不取代進行中的手動場景
- [ ] 程式碼中沒有 `Assertions.json`

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：離開呼叫的實際次數依 F00 紀錄處理。

---

## F02

- 階段：P2
- 角色：實作
- 風險：L2

### 範圍
行事曆觸發。新增與現在重疊的行程查詢，排除全天。使用者先選定行事曆。啟動時已進行中的行程要觸發。同步用途文字。本卡不依賴 App Intents；F01 取消時仍可獨立保留，並改相依 G01。

### 檔案範圍
- `Chorus/MenuBarClock/MenuBarCalendarEventsStore.swift`
- `Chorus/Automation/CalendarTriggerRule.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`（G01 新增）
- `project.yml`
- `Chorus/Support/Info.plist`（只同步用途文字；若由 xcodegen 產生，以產生結果為準並在交接說明）
- 測試：`Tests/ChorusAppTests/MenuBarCalendarEventsTests.swift`
- 測試：`Tests/ChorusAppTests/CalendarTriggerRuleTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 要求完整磁碟取用權限
- 讀取 `Assertions.json`

### 相依
F01、G01；F01 取消時改相依 G01

### 閘門
A-06

### 風險與回復
用途文字改了之後，系統可能再次詢問行事曆權限。未選定行事曆時不得觸發。回復方式是還原單一 commit。

### 驗收
- [ ] 全天行程不觸發
- [ ] 啟動 App 時已進行中的行程會觸發
- [ ] 未選定行事曆時不觸發
- [ ] 用途文字涵蓋依行程套用場景
- [ ] 程式碼中沒有 `Assertions.json`

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：`project.yml` 變更後，L02 若尚未開工，由 L02 再改藍牙用途。

---

## F03

- 階段：P2
- 角色：UI
- 風險：L1

### 範圍
觸發設定介面，以及自動場景進行中的選單列狀態與結束列。A-06 不核准時只做 Focus Filter 與結束列。A-08 不核准或 F01 取消且 F02 仍在時，只做行事曆與結束列。F01 與 F02 都取消時，本卡取消。

### 檔案範圍
- `Chorus/UI/TriggerSettingsSection.swift`（新）
- `Chorus/UI/SettingsView.swift`
- `Chorus/UI/MenuBarView.swift`
- 測試：`Tests/ChorusAppTests/TriggerSettingsSectionTests.swift`（新）
- 測試：`Tests/ChorusAppTests/MainMenuCompositionTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- `Chorus/UI/AwayLockSettingsSection.swift`（L04）

### 相依
F01、F02

### 閘門
無

### 風險與回復
結束列若沒接上還原，自動場景會留下視窗位置。回復方式是還原單一 commit。

### 驗收
- [ ] 可為仍存在的觸發選定場景
- [ ] A-06 核准時可選定行事曆與可選關鍵字
- [ ] 關閉後不再自動觸發
- [ ] 自動場景進行中，選單列看得到狀態與結束入口

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：若只做了其中一種觸發，在交接寫明。

---

## U32

- 階段：P2
- 角色：實作
- 風險：L1

### 範圍
32:9 邏輯切分。逐螢幕開啟。寬高比 ≥ 3.2 才提供。`displayUUID` 保持實體值。程式與單元測試可不待 A-09；在 M1 與 mini 量測必須先有 A-09。不再相依已擱置的會議卡。

### 檔案範圍
- `Chorus/WindowManagement/ScreenTopology.swift`
- `Chorus/WindowManagement/WindowManager.swift`
- `Chorus/WindowManagement/DragMonitor.swift`
- `Chorus/WindowManagement/WindowArrangementSettingsView.swift`
- `Chorus/WindowManagement/WindowArrangementMenuSection.swift`
- 測試：`Tests/ChorusAppTests/WindowManagerArrangeTests.swift`
- 測試：`Tests/ChorusAppTests/ScreenTopologySplitTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/WindowArrangementTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/LayoutTemplateTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 改既有 `displayUUID` 語意
- 對寬高比 < 3.2 的螢幕提供選項

### 相依
S02

### 閘門
A-09（兩台量測）

### 風險與回復
邏輯切分若改到實體 `displayUUID`，版型與還原會失效。回復方式是還原單一 commit。未取得 A-09 時不上兩台。

### 驗收
- [ ] 既有排列測試全數通過
- [ ] 關閉後與現況相同
- [ ] A-09 核准後：記錄 M1 與 mini 的實際解析度與寬高比
- [ ] 合格超寬螢幕上 ½ 落在所屬邏輯半區，拖曳不跨中線
- [ ] mini 若不達 3.2 則不出現選項
- [ ] 邏輯切分開啟時，移到螢幕的選單沒有重複的 `displayUUID` 列識別，單實體螢幕不因切分被當成多螢幕

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：實際解析度寫進交接，不沿用未確認的估計值。

---

## T20

- 階段：P2
- 角色：測試資料
- 風險：L0

### 範圍
補 P2 測試資料、英文翻譯、README。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`

### 不可碰的檔案
- 任何產品 Swift 檔

### 相依
T10、I01、F03、U32

### 閘門
無

### 風險與回復
漏翻會讓英文介面顯示中文。回復方式是還原本卡 commit。

### 驗收
- [ ] P2 新增 UI 字串有英文翻譯
- [ ] README 描述仍存在的 App Intents、Focus Filter、行事曆、32:9
- [ ] 未把會議模式或 P4 功能寫成已推出

### 測試指令
確認 xcstrings 可讀。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：列出本卡新增的字串鍵。

---

## V20

- 階段：P2
- 角色：研究
- 風險：L1

### 範圍
P2 上機驗收。含正式 App 的捷徑與 Spotlight、仲裁注入點的 Release 檢查、Focus Filter、行事曆與 32:9。U32 用 M1 與 mini。未取得 A-09 前不上這兩台。只記錄，不改產品碼。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T20

### 閘門
A-08、A-09

### 風險與回復
未取得安裝核准時，正式 App 項目標未驗證。不得把未上機項寫成通過。

### 驗收
- [ ] 主規格 §5.5、§5.6、§5.7 的上機可觀察項已記錄
- [ ] I01 未取消時，正式 App 是否被捷徑與 Spotlight 列出已記錄；未取得安裝用 A-08 時標未驗證
- [ ] Release 成品沒有仲裁注入點：檢查注入點都在 `#if DEBUG`，Release 沒有環境變數或隱藏手勢可注入仲裁狀態
- [ ] M1 與 mini 的解析度、寬高比、系統版本已記錄
- [ ] 未取得 A-09 時，兩台量測標未驗證
- [ ] F01 未取消時，正式 App 的 Focus Filter 已記錄；未取得安裝用 A-08 時標未驗證
- [ ] Release 成品沒有 P2 測試開關：檢查 Focus Filter 與行事曆觸發注入點都在 `#if DEBUG`

### 測試指令
上機紀錄。安裝依 A-08 與 A-09。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：不得把未上機項寫成通過。

---

## L00

- 階段：P3
- 角色：研究
- 風險：L3

### 範圍
靠離鎖定 Go/No-Go spike，上限兩天。獨立小工具，不進 App。條件見主規格 §5.8。

### 檔案範圍
- `scripts/spike-away-lock/README.md`（新；小工具說明；不加入 App 目標）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部 App 與 ChorusCore 產品碼
- `project.yml` 的產品 App 宣告
- `Chorus/Resources/Localizable.xcstrings`

### 相依
V10

### 閘門
A-04、A-05

### 風險與回復
兩天到期仍無結論視為 No-Go。小工具不做解鎖、不存密碼、不模擬打字。

### 驗收
- [ ] 條件 1 有 60 分鐘掃描紀錄；若走主動連線，30 分鐘播放中斷次數為 0
- [ ] 條件 2 有重開機、藍牙開關、睡醒三次辨識紀錄
- [ ] 條件 3 記錄鎖定方法名稱、是否成功、鎖定畫面是否出現，以及 assertion 存在與否時的睡眠喚醒結果
- [ ] 條件 4：離開 10 次都在 15 秒內鎖定（設計值），在座誤鎖 0 次
- [ ] 8 小時耗電已記錄，不作為 Go 門檻
- [ ] 兩天到期無結論則 No-Go
- [ ] 記錄產品 App 是否需要 Bluetooth entitlement；未確認就寫未確認

### 測試指令
小工具紀錄。不做產品測試。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：結論只寫 Go 或 No-Go，並附四條條件的原始紀錄。

---

## L01

- 階段：P4
- 角色：實作
- 風險：L3

### 範圍
presence 狀態機與鎖定決策。新建 `ContextSignals.swift`。只收自己的輸入型別。預設關閉。無解鎖路徑。會議 60 秒寬限隨會議模式擱置，只留 15 秒離開確認（設計值）。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/AwayLockPolicy.swift`（新）
- `Chorus/Automation/ContextSignals.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AwayLockPolicyTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/KeepAwakeSourcesTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 任何解鎖、密碼、模擬打字 API
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`（不得加入 presence）
- 會議或麥克風欄位

### 相依
L00、G01

### 閘門
L00 為 Go

### 風險與回復
狀態機錯誤可能誤鎖或該鎖不鎖。回復方式是還原單一 commit。測試注入點在 `#if DEBUG`。

### 驗收
- [ ] 預設關閉
- [ ] 離開確認為 15 秒（設計值），沒有會議延長寬限
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] 決策器不直接依賴其他決策器的內部狀態

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。`ContextSignals` 是新 App 檔，需要先 `xcodegen generate`。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：狀態機圖寫進交接。

---

## L02

- 階段：P4
- 角色：實作
- 風險：L3

### 範圍
BLE 讀取、鎖定執行、闔蓋暫停。不實作解鎖。A-04 的 App 選項或 A-05 的產品路徑未核准時本卡取消。

### 檔案範圍
- `Chorus/Proximity/ProximityReader.swift`（新）
- `Chorus/Proximity/AwayLockController.swift`（新）
- `project.yml`
- `Chorus/Support/Info.plist`（只同步已核准的用途文字）
- `Chorus/Support/Chorus.entitlements`（只在 L00 記錄需要 entitlement 時修改）
- 測試：`Tests/ChorusAppTests/ProximityReaderTests.swift`（新）
- 測試：`Tests/ChorusAppTests/AwayLockControllerTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 解鎖、密碼、模擬打字
- `Chorus/Display/DisplayManager.swift`（L03；本卡只在 `AppState.swift` 指派）

### 相依
L01、F02

### 閘門
A-04 的 App 選項、A-05 的產品路徑

### 風險與回復
未核准的鎖定方法不得進入產品碼。回復方式是還原單一 commit，並關閉功能。

### 驗收
- [ ] 預設關閉，開啟後才掃描
- [ ] 闔蓋時停止掃描
- [ ] 鎖定後 agent 任務持續
- [ ] 程式碼沒有解鎖、密碼或模擬打字路徑
- [ ] 未核准的鎖定方法不進入產品碼
- [ ] entitlement 只在 L00 記錄需要且 A-04 的 App 選項已核准時修改

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：所用鎖定方法必須與 L00 紀錄及 A-05 選擇一致。

---

## L03

- 階段：P4
- 角色：實作
- 風險：L3

### 範圍
鎖定後熄屏與閒置熄屏讓位。優先系統顯示器睡眠；備案才擴充 `DisplayManager` 持有者，且任何輸入都要亮回。`screenLocked` 時不再新熄屏，並交還自己熄掉的螢幕。不再相依已擱置的麥克風卡。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/AgentIdleBlank.swift`
- `Chorus/Display/AgentIdleBlanker.swift`
- `Chorus/Display/DisplayManager.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AgentIdleBlankTests.swift`
- 測試：`Tests/ChorusAppTests/AgentIdleBlankerTests.swift`
- 測試：`Tests/ChorusAppTests/DisplayOptimizationTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 只在解鎖時才亮回的路徑
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`

### 相依
L01、G01

### 閘門
無

### 風險與回復
備案若只等解鎖才亮回，使用者會看不到登入畫面。回復方式是還原單一 commit。

### 驗收
- [ ] 鎖定時不再新做閒置熄屏
- [ ] 交還自己先前熄掉的螢幕
- [ ] 使用者回來一動就看得到登入畫面
- [ ] 緊急復原仍優先於鎖定後的熄屏狀態

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：實際採用系統睡眠或備案，依 L00 條件 3 的紀錄，寫進交接。

---

## L04

- 階段：P4
- 角色：UI
- 風險：L2

### 範圍
設定頁與倒數提示。預設關閉。倒數最後 10 秒（設計值），可延後一次。L02 取消時本卡取消。多 Mac 開關不在本卡，由 L05 加在本卡建立的設定區塊。

### 檔案範圍
- `Chorus/UI/AwayLockSettingsSection.swift`（新）
- `Chorus/UI/AwayLockCountdown.swift`（新）
- `Chorus/UI/SettingsView.swift`
- 測試：`Tests/ChorusAppTests/AwayLockSettingsSectionTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 任何解鎖按鈕或密碼欄

### 相依
L02、L03、F03

### 閘門
無

### 風險與回復
倒數若沒有延後入口，使用者無法阻止即將到來的鎖定。回復方式是還原單一 commit。

### 驗收
- [ ] 預設關閉
- [ ] 倒數可見，且可延後一次
- [ ] 沒有解鎖或密碼 UI

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：倒數文案交給 T40 翻譯。

---

## L05

- 階段：P4
- 角色：實作
- 風險：L3

### 範圍
多 Mac 只傳 away/present。預設關閉。使用者可在設定開關。本機未開啟時收到即丟棄。收到後即使已開啟也不改變本機鎖定、熄屏或防睡，但要看得到對方狀態。`PeerOutbox` 必須處理新 case。A-07 不核准，或 L04 取消時，本卡取消。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/SyncMessage.swift`
- `Packages/ChorusCore/Sources/ChorusCore/PeerOutbox.swift`
- `Packages/ChorusCore/Sources/ChorusCore/PeerPermissionPolicy.swift`
- `Chorus/App/ControlCoordinator.swift`
- `Chorus/UI/AwayLockSettingsSection.swift`（L04 新增）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PeerOutboxTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PeerPermissionPolicyTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/EnvelopeTests.swift`
- 測試：`Tests/ChorusAppTests/SyncTransportTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PresenceMessageTests.swift`（新）
- 測試：`Tests/ChorusAppTests/AwayLockSettingsSectionTests.swift`（L04 新增）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T10、T20、T40 可提交）
- 遠端解鎖或遠端鎖定
- 把 presence 寫進 `KeepAwakeSourceKind`

### 相依
L04

### 閘門
A-07

### 風險與回復
未開啟仍處理 presence 會改變本機狀態。回復方式是還原單一 commit。

### 驗收
- [ ] 雙方都有能力且都開啟才傳送
- [ ] 本機未開啟時收到 presence 即丟棄，並有測試
- [ ] 本機已開啟時收到，只更新顯示與紀錄
- [ ] 可在設定開關，並看得到對方狀態
- [ ] 不改變本機鎖定、熄屏或防睡
- [ ] 舊版 peer 不斷線

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 xcresult 與結束碼判定。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：`admission` 對 presence 的分支寫進交接。能力字串 `presence.v1` 由共用接線寫入 `AppState.swift`。

---

## T40

- 階段：P4
- 角色：測試資料
- 風險：L0

### 範圍
補 P4 測試資料、英文翻譯、README。L00 No-Go，或產品路徑未核准而取消 L02 時，本卡取消。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`

### 不可碰的檔案
- 任何產品 Swift 檔

### 相依
T20、L04、L05

### 閘門
無

### 風險與回復
漏翻或把 presence 寫成防睡來源，會誤導使用者。回復方式是還原本卡 commit。

### 驗收
- [ ] P4 新增 UI 字串有英文翻譯
- [ ] README 寫明只鎖定不解鎖、預設關閉、多 Mac 只傳布林
- [ ] 不把 presence 寫成防睡來源

### 測試指令
確認 xcstrings 可讀。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：列出本卡新增的字串鍵。

---

## V40

- 階段：P4
- 角色：研究
- 風險：L3

### 範圍
P4 上機驗收與安全審查。含 Release 成品沒有 presence 與鎖定測試開關。L00 No-Go，或產品路徑未核准時，本卡取消。P1、P2 的 Release 檢查不依賴本卡。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T40

### 閘門
無

### 風險與回復
未取得安裝核准時，上機項目標未驗證。安全審查失敗不得寫成通過。

### 驗收
- [ ] 主規格 §5.9、§5.10 的上機可觀察項已記錄
- [ ] 程式碼沒有解鎖、密碼或模擬打字路徑
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] 本機未開啟時收到 presence 已丟棄
- [ ] Release 成品沒有 P4 測試開關：檢查 presence 與鎖定注入點都在 `#if DEBUG`
- [ ] 建置 Release 若需簽章，先取得 A-08

### 測試指令
上機紀錄與 Release 檢查。需要安裝時先取得 A-08。

### 交接
完成時只附加本卡段落，不要改其他卡。

#### 改了哪些檔案
（尚未開工）

#### 測試指令與結果
（尚未開工）

#### 驗收條件逐條打勾
（尚未開工）

#### 偏離 spec 的地方及理由
（尚未開工）

#### 給下游的注意事項
（尚未開工）

給下游的注意事項草稿：Release 檢查的指令與產物路徑寫進交接。

---

<!-- cards:end -->
