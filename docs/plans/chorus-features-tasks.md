# Chorus 功能路線圖任務卡

文件版本：1.1  
基線：`2e6342d4dce226ebd2979ec708dcee9e533c4af5`  
主規格：`docs/plans/chorus-features-roadmap.md`  
待核准：`docs/plans/chorus-features-approvals.md`

各卡只改自己「檔案範圍」列出的檔案。完成時在本卡「交接」填寫，格式比照 `docs/plans/keepawake-handoff.md`：改了哪些檔案、測試指令與結果、驗收條件逐條打勾、偏離 spec 的地方及理由、給下游的注意事項。發現主規格有錯，寫進交接，不自行改主規格。

`Chorus/App/AppState.swift` 與 `Chorus/Persistence/SettingsStore.swift` 是共用接線檔，需要時各卡只加自己的行，不列入互斥衝突。`Chorus/Resources/Localizable.xcstrings` 只有 T00、T10、T20、T40 可提交。

核准不成立時的取消與相依豁免，見主規格 §13。

## 總表

| 卡 | 階段 | 角色 | 風險 | 相依 | 閘門 |
|---|---|---|---|---|---|
| W01 | P0 | 實作 | L2 | 無 | 無 |
| W02 | P0 | 實作 | L1 | W01 | 無 |
| W03 | P0 | 實作 | L2 | W02 | 無 |
| W04 | P0 | 實作 | L2 | W03 | 無 |
| W05 | P0 | 實作 | L1 | W04 | 無 |
| S01 | P0 | UI | L1 | W04 | A-01 |
| T00 | P0 | 測試資料 | L0 | W05；S01 若取消則只相依 W05 | 無 |
| V00 | P0 | 研究 | L1 | T00 | 無 |
| M00 | P1 | 研究 | L1 | 無 | 無 |
| M01 | P1 | 實作 | L2 | M00、W03、M04 | A-03（僅 M00 證明需要 TCC 時） |
| M02 | P1 | 實作 | L2 | M01 | 無 |
| M03 | P1 | 實作 | L1 | M00、S01、W05 | 無 |
| M04 | P1 | 實作 | L2 | W04 | 無 |
| M05 | P1 | 實作 | L2 | M01、M03、M04 | 無 |
| M06 | P1 | UI | L1 | M05；A-03 取消 M05 時改相依 M03 | A-01 |
| I00 | P1 | 研究 | L1 | 無 | A-08 |
| I01 | P1 | 實作 | L1 | I00、S01 | 無 |
| T10 | P1 | 測試資料 | L0 | T00、M02、M06、I01；被取消的卡其相依視為滿足 | 無 |
| V10 | P1 | 研究 | L1 | T10 | 無 |
| F00 | P2 | 研究 | L1 | I00 | A-08 |
| F01 | P2 | 實作 | L2 | F00、M04、S01；M05 若未取消則再相依 M05 | 無 |
| F02 | P2 | 實作 | L2 | F01；F01 取消時改相依 M04，S01 未取消時再相依 S01，M01 未取消時再相依 M01，M05 未取消時再相依 M05 | A-06 |
| F03 | P2 | UI | L1 | F02、M06；A-06 取消 F02 時只相依 F01、M06；F01 取消且 F02 仍在時只相依 F02、M06 | 無 |
| U32 | P2 | 實作 | L1 | W05；M03 若未取消則再相依 M03 | A-09（兩台量測） |
| T20 | P2 | 測試資料 | L0 | T10、F03、U32；F03 取消時只相依 T10、U32 | 無 |
| V20 | P2 | 研究 | L1 | T20 | A-09 |
| L00 | P3 | 研究 | L3 | V10 | A-04、A-05 |
| L01 | P4 | 實作 | L3 | L00、M04；M01 若未取消則再相依 M01 | L00 為 Go |
| L02 | P4 | 實作 | L3 | L01；F02 若未取消則再相依 F02；F02 取消且 M01 未取消時再相依 M01 | A-04 的 App 選項、A-05 的產品路徑 |
| L03 | P4 | 實作 | L3 | L01；M02 若未取消則再相依 M02 | 無 |
| L04 | P4 | UI | L2 | L02、L03；F03 若未取消則再相依 F03 | 無 |
| L05 | P4 | 實作 | L3 | L04 | A-07 |
| T40 | P4 | 測試資料 | L0 | T20、L04、L05；L05 取消時只相依 T20、L04 | 無 |
| V40 | P4 | 研究 | L3 | T40 | 無 |

<!-- cards:start -->

## W01

- 階段：P0
- 角色：實作
- 風險：L2

### 範圍
新增三個 `ControlAction` 與參數文法、驗證、CLI 說明。`SceneStore` 與 `DeviceBackup.scenes` 改為逐筆解碼；解不開的原文另存，不得整份變空後覆寫。rawValue 定案後不改名。`ControlRequest` 不加欄位。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/Automation/ControlVerb.swift`
- `Packages/ChorusCore/Sources/ChorusCore/Automation/ControlRequest.swift`
- `Packages/ChorusCore/Sources/ChorusCore/Automation/WindowActionCoding.swift`（新）
- `Packages/ChorusCore/Sources/ChorusCore/DeviceBackup.swift`（只改 `scenes` 逐筆解碼）
- `Chorus/Automation/SceneStore.swift`
- `CLI/ChorusCLI.swift`
- `Chorus/Automation/AutomationExecutor.swift`（只加新動作的驗證入口所需分支；peer 先行拒絕留给 W03）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AutomationTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/ControlSceneTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/DeviceBackupTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/WindowActionCodingTests.swift`（新）
- 測試：`Tests/ChorusAppTests/CloudBackupTests.swift`
- 測試：`Tests/ChorusAppTests/SceneStoreDecodeTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/WindowManagement/WindowManager.swift`（W02）
- `Chorus/UI/SettingsView.swift`

### 相依
無

### 閘門
無

### 驗收
- [ ] 三個動作可被 CLI 辨識，錯誤參數回 `badValue` 或對應錯誤
- [ ] `target` 不是 `system` 時回 `badValue`
- [ ] `ControlAction` 不含 quit
- [ ] 場景陣列含一筆壞資料時，其餘場景仍在
- [ ] 備份 `scenes` 含一筆壞資料時，整份備份仍可解碼，其餘場景仍在
- [ ] 舊格式場景與備份仍可解碼

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：新動作的 rawValue 交給 W03、W04、I01、T00。逐筆解碼的另存 key 名稱寫進交接。

---

## W02

- 階段：P0
- 角色：實作
- 風險：L1

### 範圍
`arrange`／還原改為有回傳值。支援指定主視窗與螢幕。新增隱藏 App。提早失敗時不得回上一次的 `lastReport`。

### 檔案範圍
- `Chorus/WindowManagement/WindowManager.swift`
- `Chorus/WindowManagement/AppHider.swift`（新）
- 測試：`Tests/ChorusAppTests/WindowManagerArrangeTests.swift`
- 測試：`Tests/ChorusAppTests/WindowManagerRestoreTests.swift`
- 測試：`Tests/ChorusAppTests/WindowManagerAutoArrangeTests.swift`
- 測試：`Tests/ChorusAppTests/AppHiderTests.swift`（新）
- 測試：`Tests/ChorusAppTests/FakeWindowBackend.swift`（只加本卡需要的替身）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Automation/AutomationExecutor.swift`（W03）
- `Packages/ChorusCore/Sources/ChorusCore/Automation/ControlVerb.swift`（W01）

### 相依
W01

### 閘門
無

### 驗收
- [ ] 成功與失敗都有回傳值
- [ ] 未啟用、未授權、沒有視窗時回明確錯誤，不是上一次結果
- [ ] 可指定主視窗與螢幕
- [ ] 隱藏永遠排除 Chorus 自己
- [ ] 本來就隱藏的 App 可被辨識，供 W04 使用

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：回傳型別與錯誤列舉寫進交接，W03 依此接線。

---

## W03

- 階段：P0
- 角色：實作
- 風險：L2

### 範圍
執行器接上三個視窗動作。帶 `peer` 時在 `resolvePeer` 之前回 `unsupported`。場景白名單加入三個動作。視窗動作排在 `trialDisplayMode` 之後時預檢報錯。自動化觸發不顯示預覽、不搶焦點。

### 檔案範圍
- `Chorus/Automation/AutomationExecutor.swift`
- 測試：`Tests/ChorusAppTests/FocusSessionControllerTests.swift`
- 測試：`Tests/ChorusAppTests/AutomationExecutorWindowActionTests.swift`（新）
- 測試：`Tests/ChorusAppTests/HTTPRequestParserTests.swift`（只加本卡需要的案例）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/WindowManagement/WindowManager.swift`（W02 已完成；本卡不改）
- `Packages/ChorusCore/Sources/ChorusCore/SyncMessage.swift`
- LAN 遠端視窗動作（A-02，本版不派卡）

### 相依
W02

### 閘門
無

### 驗收
- [ ] CLI 與 HTTP 對三個動作回結構化結果
- [ ] peer 已連線、離線、不存在都回 `unsupported`
- [ ] 場景可執三個視窗動作，`runScene` 仍不可巢狀
- [ ] 視窗動作排在 `trialDisplayMode` 之後時預檢失敗
- [ ] 場景執行不顯示預覽疊層

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：peer 先行拒絕的插入點寫進交接。

---

## W04

- 階段：P0
- 角色：實作
- 風險：L2

### 範圍
限時或自動場景期間寫入視窗日誌。結束時依日誌還原視窗與本場景隱藏的 App。找不到日誌時在 `failed` 明列無法還原。`FocusSnapshot` 只加 optional 日誌識別碼。一般 `runScene` 不自動還原。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/FocusSession.swift`
- `Chorus/Automation/FocusSessionController.swift`
- `Chorus/WindowManagement/WindowSceneJournal.swift`（新）
- `Chorus/WindowManagement/WindowManager.swift`
- `Chorus/Automation/AutomationExecutor.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/FocusSessionTests.swift`
- 測試：`Tests/ChorusAppTests/FocusSessionControllerTests.swift`
- 測試：`Tests/ChorusAppTests/WindowSceneJournalTests.swift`（新）
- 測試：`Tests/ChorusAppTests/WindowManagerRestoreTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Packages/ChorusCore/Sources/ChorusCore/WindowLayout/RestoreStore.swift`（不得改 original 語意）
- `Chorus/UI/SettingsView.swift`

### 相依
W03

### 閘門
無

### 驗收
- [ ] 先排到 B，再跑限時場景排到 C，結束後回到 B
- [ ] 使用者中途移動的視窗不動
- [ ] 原本就隱藏的 App 仍隱藏
- [ ] 模擬重啟後結果明列無法還原
- [ ] 舊格式 session 檔可解碼

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：日誌識別碼欄位名稱與重啟後的 failed 字串寫進交接。

---

## W05

- 階段：P0
- 角色：實作
- 風險：L1

### 範圍
四個半屏快捷鍵循環 ½→⅔→⅓→½。條件：同視窗、同指令、2 秒內（設計值）、讀回值相符。選單與自動化維持 ½。設定開關預設開啟。同一按住期間的重複事件無條件忽略，不等 V00。現行快捷鍵控制器只處理按下事件；要辨識一次按住的結束，本卡處理放開事件。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/WindowLayout/SnapCycle.swift`（新）
- `Chorus/WindowManagement/WindowManager.swift`
- `Chorus/WindowManagement/WindowShortcutController.swift`（處理放開事件，用來結束一次按住）
- `Chorus/WindowManagement/WindowShortcutSettingsSection.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/SnapCycleTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/WindowShortcutsTests.swift`
- 測試：`Tests/ChorusAppTests/WindowManagerArrangeTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/WindowManagement/WindowArrangementSettingsView.swift`（U32）
- `Chorus/Automation/AutomationExecutor.swift`

### 相依
W04

### 閘門
無

### 驗收
- [ ] 連按四次為 ½、⅔、⅓、½
- [ ] 換視窗、逾時、手動拖動後回到 ½
- [ ] 有最小寬度的視窗不會卡住
- [ ] 選單連按維持 ½
- [ ] 關閉開關後快捷鍵永遠是 ½
- [ ] 同一按住期間即使重複送出，循環只前進一次

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：按住期間的忽略規則寫進交接。V00 只補記系統是否重複送出，不回頭改本卡規則。

---

## S01

- 階段：P0
- 角色：UI
- 風險：L1

### 範圍
A-01 選 a：設定頁新增精簡場景區塊，可建立、保存、列出場景。不恢復選單上已移除的兩列。本卡不做選單列的進行中狀態與結束列，該入口由 M06 負責。A-01 選 b：改做 CLI 匯入，不改設定頁；CLI 只改用戶端不夠，必須同時改 App 端寫入路徑。A-01 選 c：本卡取消。

### 檔案範圍
- `Chorus/UI/SceneSettingsSection.swift`（新；選 b 時不新增）
- `Chorus/UI/SettingsView.swift`（選 b 時不改）
- `CLI/ChorusCLI.swift`（只在選 b 時新增匯入）
- `Chorus/Automation/AutomationHTTPTransport.swift`（只在選 b 時新增寫入場景的本機路由）
- `Chorus/Automation/AutomationExecutor.swift`（只在選 b 時把匯入接到 `SceneStore`）
- 測試：`Tests/ChorusAppTests/SceneSettingsSectionTests.swift`（新；選 b 時不新增）
- 測試：`Tests/ChorusAppTests/SettingsDeepLinkTests.swift`（只加本卡入口；選 b 時不改）
- 測試：`Tests/ChorusAppTests/SceneImportHTTPTests.swift`（新；只在選 b 時新增）
- 測試：`Tests/ChorusAppTests/HTTPRequestParserTests.swift`（只在選 b 時加本卡路由案例）
- 測試：`Tests/ChorusAppTests/AutomationExecutorWindowActionTests.swift`（只在選 b 時加匯入案例）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/App/TestHooks.swift`（不得把 DEBUG 寫入帶進 Release）
- `Chorus/UI/MenuBarView.swift`（M06 才加自動場景的進行中狀態與結束列）

### 相依
W04

### 閘門
A-01

### 驗收
- [ ] 非 DEBUG 路徑可新增或匯入場景，重開後仍在
- [ ] 選 b 時，CLI 匯入經 App 端寫進 `SceneStore`，不是只改 CLI 行程
- [ ] 選單不恢復已移除的兩列建立入口
- [ ] 本卡不改 `MenuBarView.swift`
- [ ] 失敗時不覆寫既有場景
- [ ] A-01 未核准前不開工

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：實際採用的 A-01 選項寫進交接。選 b 時寫明本機路由與失敗碼。

---

## T00

- 階段：P0
- 角色：測試資料
- 風險：L0

### 範圍
補 P0 測試資料、英文翻譯、README。不改產品邏輯。A-01 選 c 時不等 S01。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`
- 測試：`Tests/ChorusAppTests/KeepAwakeMergedLocalizationTests.swift`（只在需要時補新鍵的存在檢查；不改 keepawake 行為）

### 不可碰的檔案
- 任何產品 Swift 檔
- 其他階段的翻譯鍵（留给 T10 之後）

### 相依
W05；S01 若取消則只相依 W05

### 閘門
無

### 驗收
- [ ] P0 新增 UI 字串有英文翻譯
- [ ] README 描述視窗動作、場景還原、snap 循環與場景入口（若 S01 有做）
- [ ] 未把未完成的 P1 功能寫成已推出

### 測試指令
本卡不強制跑完整 App 測試。若改了 xcstrings，確認檔案可被建置讀取。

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

## V00

- 階段：P0
- 角色：研究
- 風險：L1

### 範圍
P0 上機驗收。只記錄，不改產品碼。回答主規格 §8 的 V00 題。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T00

### 閘門
無

### 驗收
- [ ] 主規格 §6.1、§6.2、§6.3 的上機可觀察項已記錄
- [ ] `hide()` 在全螢幕 Space 與 Stage Manager 的行為已記錄
- [ ] 按住快捷鍵是否重複送出已記錄
- [ ] HTTP 批次排列是否讓主執行緒超過既有 10 秒期限已記錄
- [ ] 格點尺寸 App 的讀回誤差已記錄
- [ ] Release 成品沒有 P0 測試開關：檢查 Release 組態產物與原始碼，確認場景崩潰還原與視窗日誌注入點都在 `#if DEBUG`，Release 沒有環境變數或隱藏手勢可注入這些狀態

### 測試指令
上機紀錄。需要安裝時先取得 A-08。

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

給下游的注意事項草稿：未確認項保持未確認，不補猜。

---

## M00

- 階段：P1
- 角色：研究
- 風險：L1

### 範圍
實測麥克風屬性是否觸發 TCC、是否需要 entitlement，以及會議 App 在開會、靜音、離開時的值。獨立腳本，不進 App。

### 檔案範圍
- `scripts/spike-mic-usage.swift`（新）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部 App 與 ChorusCore 產品碼
- `project.yml`（不得在本卡加用途宣告）
- `Chorus/Resources/Localizable.xcstrings`

### 相依
無

### 閘門
無

### 驗收
- [ ] 記錄 `kAudioProcessPropertyIsRunningInput` 與 `IsRunningSomewhere` 是否跳 TCC 或出現橘點
- [ ] 記錄是否需要 entitlement；未確認就寫未確認
- [ ] 記錄 Zoom、Teams、Meet、FaceTime、Slack 在開會、靜音、離開時的值
- [ ] 記錄聽寫與 Siri 的持續時間，以及它們是否寫入 HFP 記憶
- [ ] 記錄會議 App 是否持有顯示器 assertion
- [ ] 記錄 Chorus 的 tap 是否被算成輸入
- [ ] 結論寫明 M01 是否需要 A-03，以及是否需要改 entitlement

### 測試指令
腳本輸出與觀察紀錄。不上產品路徑。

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

給下游的注意事項草稿：需要 TCC 時明確寫「需要 A-03」；不需要時寫「A-03 不適用」。entitlement 需要、不需要或未確認，三選一寫進交接。

---

## M01

- 階段：P1
- 角色：實作
- 風險：L2

### 範圍
麥克風監看。把麥克風狀態寫入 M04 已建立的 `ContextSignals`。Doctor 顯示狀態與來源 App。Chorus 自己不算。不建立 `ContextSignals` 骨架。A-03 不核准且需要 TCC 時本卡取消。只有 A-03 選 b 時，才加入 Microphone 用途宣告。

### 檔案範圍
- `Chorus/Audio/MicrophoneUsageMonitor.swift`（新）
- `Chorus/Automation/ContextSignals.swift`（M04 已新增；本卡只擴充麥克風欄位）
- `Chorus/Audio/Taps/TapEngine.swift`（只加本卡需要的唯讀狀態；不改 HFP 記憶語意）
- `Chorus/Support/DoctorInputsCollector.swift`
- `Packages/ChorusCore/Sources/ChorusCore/Diagnostics/Doctor.swift`
- `Packages/ChorusCore/Sources/ChorusCore/Diagnostics/DoctorRules.swift`
- 測試：`Tests/ChorusAppTests/MicrophoneUsageMonitorTests.swift`（新）
- 測試：`Tests/ChorusAppTests/DoctorInputsCollectorTests.swift`
- 測試：`Tests/ChorusAppTests/TapEngineTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/DoctorTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/DoctorFailureTests.swift`
- `project.yml`（只在 A-03 選 b 時加入已核准的 Microphone 用途宣告；M00 記錄需要 entitlement 時，一併改 entitlements 設定）
- `Chorus/Support/Info.plist`（只在 A-03 選 b 時同步用途文字；若由 xcodegen 產生，以產生結果為準並在交接說明）
- `Chorus/Support/Chorus.entitlements`（只在 A-03 選 b 且 M00 記錄需要 entitlement 時修改）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Packages/ChorusCore/Sources/ChorusCore/AgentIdleBlank.swift`（M02）
- A-03 不是選 b 時的 `project.yml`、`Chorus/Support/Info.plist`、`Chorus/Support/Chorus.entitlements`

### 相依
M00、W03、M04

### 閘門
A-03（僅 M00 證明需要 TCC 時）

### 驗收
- [ ] 讀取失敗回 `unknown`
- [ ] Chorus 自己不算
- [ ] Doctor 顯示狀態與來源 App
- [ ] 不需要 TCC，或 A-03 已核准，才開工
- [ ] A-03 選 b 時，用途宣告已寫入 `project.yml` 與 Info 用途字串
- [ ] entitlement 只在 M00 記錄需要且 A-03 選 b 時修改
- [ ] `KeepAwakeSourceKind` 仍是五種

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：麥克風欄位名稱寫進交接。若改了 `project.yml`，F02 與 L02 依相依順序再改自己的宣告。

---

## M02

- 階段：P1
- 角色：實作
- 風險：L2

### 範圍
閒置熄屏加入第三保護訊號。`active` 與 `unknown` 都不新熄屏；已熄屏時 `active` 立即恢復。A-03 路徑取消 M01 時本卡取消。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/AgentIdleBlank.swift`
- `Chorus/Display/AgentIdleBlanker.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AgentIdleBlankTests.swift`
- 測試：`Tests/ChorusAppTests/AgentIdleBlankerTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Display/DisplayManager.swift`（L03）
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`

### 相依
M01

### 閘門
無

### 驗收
- [ ] `active` 與 `unknown` 都不熄屏
- [ ] 已熄屏時 `active` 立即恢復
- [ ] 既有媒體／全螢幕與外部 assertion 保護仍有效
- [ ] 會議場景進行中也可擋住熄屏（讀 M04／M05 提供的狀態；M05 取消時只看麥克風）

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：新欄位名稱寫進交接。

---

## M03

- 階段：P1
- 角色：實作
- 風險：L1

### 範圍
手動會議場景與 bundle id 白名單。提示音 0、音樂 20%（設計值）、通話視窗置於內建鏡頭下的中欄。不看視窗標題。A-01 選 c 時本卡取消。

### 檔案範圍
- `Chorus/Automation/MeetingApps.swift`（新）
- `Chorus/Automation/MeetingSceneTemplate.swift`（新）
- `Chorus/WindowManagement/WindowManager.swift`
- 測試：`Tests/ChorusAppTests/MeetingSceneTemplateTests.swift`（新）
- 測試：`Tests/ChorusAppTests/WindowManagerArrangeTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Automation/MeetingTrigger.swift`（M05）
- `Chorus/UI/MeetingSettingsSection.swift`（M06）

### 相依
M00、S01、W05

### 閘門
無

### 驗收
- [ ] 手動執行後提示音為 0
- [ ] 已啟用 App 音訊時音樂降到 20%；未啟用時逐項回報
- [ ] 通話視窗在中欄；沒有內建螢幕時不擅自選外接螢幕
- [ ] 只靠 bundle id 辨識
- [ ] 結束後還原場景前狀態

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：白名單初值寫進交接，T10 再寫進 README。

---

## M04

- 階段：P1
- 角色：實作
- 風險：L2

### 範圍
觸發仲裁純函式。建立 `ContextSignals` 唯讀骨架（F1，不受 A-03 影響）。建立 `SceneTriggerController` 骨架（F1）。`FocusSession` 加 optional `origin`。8 小時上限（設計值）。`KeepAwakeSourceKind` 測試鎖定五種。在 `DisplayManager.swift` 只新增後續控制器需要的 `AppStateRegistry` 可選欄位，不改熄屏行為。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/SceneTriggerArbiter.swift`（新）
- `Chorus/Automation/ContextSignals.swift`（新）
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
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Audio/MicrophoneUsageMonitor.swift`（M01）
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`（不得新增 presence）
- `Chorus/Display/AgentIdleBlanker.swift`

### 相依
W04

### 閘門
無

### 驗收
- [ ] 優先序：手動＞會議＞Focus Filter＞行事曆
- [ ] 自動觸發不取代手動場景
- [ ] 手動結束後同一訊號須先消失才能再觸發
- [ ] 舊格式 session 檔可解碼
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] `ContextSignals` 與 `SceneTriggerController` 骨架可被後續卡擴充

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：骨架型別與 registry 欄位名稱寫進交接。測試注入點必須在 `#if DEBUG`。

---

## M05

- 階段：P1
- 角色：實作
- 風險：L2

### 範圍
會議自動觸發。進入：麥克風持續 active 滿 5 秒，或麥克風為 unknown 時 HFP 進入事件本身持續滿 5 秒（設計值）。不得用 60 秒記憶窗把已結束的短暫藍牙語音算成持續 5 秒。HFP 只作為進入訊號。離開：麥克風在曾經 active 之後 inactive 滿 30 秒（設計值）；不得因 HFP 記憶到期而離開。麥克風可讀但本次從未 active 時，只在使用者結束或 8 小時上限離開。擴充 M04 的 `SceneTriggerController`，不重新新增該檔。A-01 選 c 或 A-03 取消路徑成立時本卡取消。

### 檔案範圍
- `Chorus/Automation/MeetingTrigger.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`
- 測試：`Tests/ChorusAppTests/MeetingTriggerTests.swift`（新）
- 測試：`Tests/ChorusAppTests/SceneTriggerControllerTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Audio/Taps/TapEngine.swift`（不得把 HFP 改成離開訊號）
- `Packages/ChorusCore/Sources/ChorusCore/CallHandoff.swift`（不得改 60 秒窗來假裝長通話仍在）

### 相依
M01、M03、M04

### 閘門
無

### 驗收
- [ ] 5 秒內的短暫使用不觸發
- [ ] 短暫藍牙語音不得只因 60 秒 HFP 記憶仍有效就進入
- [ ] 手動場景進行中不被取代
- [ ] 麥克風停止 30 秒後還原
- [ ] 麥克風可讀但本次從未 active 時，不因 30 秒 inactive 離開
- [ ] HFP 通話超過 3 分鐘，會議場景不中斷
- [ ] 僅 HFP 進入且麥克風全程 unknown 時，不因 60 秒記憶到期而結束

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：進入／離開狀態機寫進交接。

---

## M06

- 階段：P1
- 角色：UI
- 風險：L1

### 範圍
會議設定、自動場景進行中的選單列狀態與結束入口。A-01 選 c 時本卡取消。A-03 取消自動觸發時，本卡只做手動會議設定與結束入口。本卡負責選單列狀態與結束列，S01 不負責。

### 檔案範圍
- `Chorus/UI/MeetingSettingsSection.swift`（新）
- `Chorus/UI/SettingsView.swift`
- `Chorus/UI/MenuBarView.swift`
- 測試：`Tests/ChorusAppTests/MeetingSettingsSectionTests.swift`（新）
- 測試：`Tests/ChorusAppTests/MainMenuCompositionTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/UI/TriggerSettingsSection.swift`（F03）
- `Chorus/Automation/MeetingTrigger.swift`

### 相依
M05；A-03 取消 M05 時改相依 M03

### 閘門
A-01

### 驗收
- [ ] 可開關手動會議場景
- [ ] 自動場景進行中，選單列看得到狀態與結束入口
- [ ] 結束後狀態列消失
- [ ] 沒有內建螢幕時可指定螢幕

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：選單列只在進行中顯示結束列。

---

## I00

- 階段：P1
- 角色：研究
- 風險：L1

### 範圍
用獨立的選單列測試小 App，實測同型態 App 以 Developer ID 簽署後，測試 intent 能否在捷徑與 Spotlight 出現，以及測試 App 未執行時的啟動行為。不改產品碼，不把測試 App 加入產品目標。A-08 不核准時本卡取消，見主規格 §13.7。

### 檔案範圍
- `scripts/spike-app-intents/`（新；獨立選單列測試小 App 與一個測試 intent；不加入產品目標）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼
- `project.yml`（不得把測試 App 加進產品目標）
- `Chorus/Resources/Localizable.xcstrings`

### 相依
無

### 閘門
A-08

### 驗收
- [ ] 已記錄捷徑是否列出同型態的簽署測試 App
- [ ] 已記錄 Spotlight 是否列出同型態的簽署測試 App
- [ ] 已記錄測試 App 未執行時的啟動行為
- [ ] 測試 App 沒有加入產品目標
- [ ] 未取得 A-08 前不安裝、不簽章
- [ ] 正式 App 的結果不在本卡判定，留給 V10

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

給下游的注意事項草稿：結論只寫測試 App 的觀察。否定時依主規格 §13.7 取消 I01。F00 沿用本目錄。

---

## I01

- 階段：P1
- 角色：實作
- 風險：L1

### 範圍
三個 App Intents：執行場景、排列視窗、隱藏 App。全部呼叫 `AutomationExecutor.executeAsync`。使用 `supportedModes`。`AppEnum` rawValue 用測試鎖定。A-01 選 c、A-08 不核准或 I00 否定時本卡取消。

### 檔案範圍
- `Chorus/Intents/ChorusIntents.swift`（新）
- 測試：`Tests/ChorusAppTests/ChorusIntentsTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/Automation/AutomationExecutor.swift`（只呼叫，不改）
- 不加結束場景或 quit 的 intent

### 相依
I00、S01

### 閘門
無

### 驗收
- [ ] 三個 intent 與同參數 CLI 結果一致
- [ ] 執行時不跳出主視窗
- [ ] 錯誤文字含 hint
- [ ] `AppEnum` rawValue 被測試鎖定

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：Intent 名稱與參數寫進交接，T10 翻譯。

---

## T10

- 階段：P1
- 角色：測試資料
- 風險：L0

### 範圍
補 P1 測試資料、英文翻譯、README。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`

### 不可碰的檔案
- 任何產品 Swift 檔

### 相依
T00、M02、M06、I01；被取消的卡其相依視為滿足

### 閘門
無

### 驗收
- [ ] P1 新增 UI 字串有英文翻譯
- [ ] README 描述麥克風保護（若有做）、會議模式、App Intents
- [ ] 未把未完成的 P2 功能寫成已推出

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

## V10

- 階段：P1
- 角色：研究
- 風險：L1

### 範圍
P1 上機驗收。含 HFP 通話超過 3 分鐘場景不中斷，以及正式 App 的 App Intents 是否被捷徑與 Spotlight 列出。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T10

### 閘門
無

### 驗收
- [ ] 主規格 §6.4、§6.5、§6.6 的上機可觀察項已記錄
- [ ] HFP 通話超過 3 分鐘，會議場景不中斷
- [ ] I01 未取消時，正式 App 是否被捷徑與 Spotlight 列出已記錄；未取得安裝用 A-08 時標未驗證
- [ ] Release 成品沒有 P1 測試開關：檢查仲裁與會議觸發注入點都在 `#if DEBUG`，Release 沒有環境變數或隱藏手勢可注入這些狀態
- [ ] 被取消的卡不假裝已驗收

### 測試指令
上機紀錄。需要安裝時先取得 A-08。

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

給下游的注意事項草稿：L00 相依本卡完成。

---

## F00

- 階段：P2
- 角色：研究
- 風險：L1

### 範圍
在 I00 的同型態簽署測試 App 上加測試用 Focus Filter，實測系統設定是否列出篩選條件，以及進入、離開、切換時的呼叫次數與參數。不改產品碼。A-01 選 c 或 A-08 不核准時本卡取消。

### 檔案範圍
- `scripts/spike-app-intents/`（I00 已建立；本卡只加測試用 Focus Filter）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼
- `project.yml`
- `Chorus/Resources/Localizable.xcstrings`

### 相依
I00

### 閘門
A-08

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
Focus Filter。進入套用場景，離開還原。使用 M04 已建立的 `SceneTriggerController`。A-01 選 c、A-08 不核准或 F00 否定時本卡取消。

### 檔案範圍
- `Chorus/Intents/ChorusFocusFilter.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`
- 測試：`Tests/ChorusAppTests/ChorusFocusFilterTests.swift`（新）
- 測試：`Tests/ChorusAppTests/SceneTriggerControllerTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/MenuBarClock/MenuBarCalendarEventsStore.swift`（F02）
- 讀取 `Assertions.json`

### 相依
F00、M04、S01；M05 若未取消則再相依 M05

### 閘門
無

### 驗收
- [ ] 進入套用、離開還原
- [ ] 不取代進行中的手動場景
- [ ] 程式碼中沒有 `Assertions.json`

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
行事曆觸發。新增與現在重疊的行程查詢，排除全天。使用者先選定行事曆。啟動時已進行中的行程要觸發。同步用途文字。本卡不依賴 App Intents；F01 取消時仍可獨立保留。

### 檔案範圍
- `Chorus/MenuBarClock/MenuBarCalendarEventsStore.swift`
- `Chorus/Automation/CalendarTriggerRule.swift`（新）
- `Chorus/Automation/SceneTriggerController.swift`
- `project.yml`
- `Chorus/Support/Info.plist`（只同步用途文字；若由 xcodegen 產生，以產生結果為準並在交接說明）
- 測試：`Tests/ChorusAppTests/MenuBarCalendarEventsTests.swift`
- 測試：`Tests/ChorusAppTests/CalendarTriggerRuleTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 要求完整磁碟取用權限
- 讀取 `Assertions.json`

### 相依
F01；F01 取消時改相依 M04，S01 未取消時再相依 S01，M01 未取消時再相依 M01，M05 未取消時再相依 M05

### 閘門
A-06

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
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
觸發設定介面。A-06 不核准時只做 Focus Filter 部分。F01 取消且 F02 仍在時只做行事曆部分。F01 與 F02 都取消，或 A-01 選 c 時，本卡取消。

### 檔案範圍
- `Chorus/UI/TriggerSettingsSection.swift`（新）
- `Chorus/UI/SettingsView.swift`
- 測試：`Tests/ChorusAppTests/TriggerSettingsSectionTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- `Chorus/UI/AwayLockSettingsSection.swift`（L04）

### 相依
F02、M06；A-06 取消 F02 時只相依 F01、M06；F01 取消且 F02 仍在時只相依 F02、M06

### 閘門
無

### 驗收
- [ ] 可為 Focus Filter 選定場景
- [ ] A-06 核准時可選定行事曆與可選關鍵字
- [ ] 關閉後不再自動觸發

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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

給下游的注意事項草稿：A-06 未核准時在交接寫明只做了 Focus Filter。

---

## U32

- 階段：P2
- 角色：實作
- 風險：L1

### 範圍
32:9 邏輯切分。逐螢幕開啟。寬高比 ≥ 3.2 才提供。`displayUUID` 保持實體值。程式與單元測試可不待 A-09；在 M1 與 mini 量測必須先有 A-09。

### 檔案範圍
- `Chorus/WindowManagement/ScreenTopology.swift`
- `Chorus/WindowManagement/WindowManager.swift`
- `Chorus/WindowManagement/DragMonitor.swift`
- `Chorus/WindowManagement/WindowArrangementSettingsView.swift`
- `Chorus/WindowManagement/WindowArrangementMenuSection.swift`（避免邏輯切分後 `displayUUID` 重複 id，並保持以實體螢幕判斷多螢幕）
- 測試：`Tests/ChorusAppTests/WindowManagerArrangeTests.swift`
- 測試：`Tests/ChorusAppTests/ScreenTopologySplitTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/WindowArrangementTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/LayoutTemplateTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 改既有 `displayUUID` 語意
- 對寬高比 < 3.2 的螢幕提供選項

### 相依
W05；M03 若未取消則再相依 M03

### 閘門
A-09（兩台量測）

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
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
T10、F03、U32；F03 取消時只相依 T10、U32

### 閘門
無

### 驗收
- [ ] P2 新增 UI 字串有英文翻譯
- [ ] README 描述仍存在的 Focus Filter、行事曆、32:9
- [ ] 未把 P4 功能寫成已推出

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
P2 上機驗收。U32 用 M1 與 mini。未取得 A-09 前不上這兩台，對應項目標未驗證。含正式 App 的 Focus Filter 結果。

### 檔案範圍
- 不改產品碼
- 證據寫在本卡交接

### 不可碰的檔案
- 全部產品碼與測試碼
- `Chorus/Resources/Localizable.xcstrings`

### 相依
T20

### 閘門
A-09

### 驗收
- [ ] 主規格 §6.7、§6.8 的上機可觀察項已記錄
- [ ] M1 與 mini 的解析度、寬高比、系統版本已記錄
- [ ] 未取得 A-09 時，兩台量測標未驗證
- [ ] F01 未取消時，正式 App 的 Focus Filter 已記錄；未取得安裝用 A-08 時標未驗證
- [ ] Release 成品沒有 P2 測試開關：檢查 Focus Filter 與行事曆觸發注入點都在 `#if DEBUG`，Release 沒有環境變數或隱藏手勢可注入這些狀態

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
靠離鎖定 Go/No-Go spike，上限兩天。獨立小工具，不進 App。條件見主規格 §6.9。

### 檔案範圍
- 小工具原始碼放在 `scripts/spike-away-lock/`（新目錄；不加入 App 目標）
- 證據寫在本卡交接

### 不可碰的檔案
- 全部 App 與 ChorusCore 產品碼
- `project.yml` 的產品 App 宣告（spike 用獨立小工具自己的宣告，且須符合已核准的 A-04／A-05）
- `Chorus/Resources/Localizable.xcstrings`

### 相依
V10

### 閘門
A-04、A-05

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
presence 狀態機與鎖定決策。只收自己的輸入型別。預設關閉。無解鎖路徑。M01 若有做，可讀麥克風是否 unknown 來選擇 15 秒或 60 秒寬限；M01 取消時會議寬限只看會議場景是否進行中。`ContextSignals` 若已被 M01 擴充，本卡排在 M01 之後。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/AwayLockPolicy.swift`（新）
- `Chorus/Automation/ContextSignals.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AwayLockPolicyTests.swift`（新）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/KeepAwakeSourcesTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 任何解鎖、密碼、模擬打字 API
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`（不得加入 presence）

### 相依
L00、M04；M01 若未取消則再相依 M01

### 閘門
L00 為 Go

### 驗收
- [ ] 預設關閉
- [ ] 會議不豁免鎖定；寬限與倒數符合主規格設計值
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] 決策器不直接依賴其他決策器的內部狀態

### 測試指令
```
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。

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

給下游的注意事項草稿：狀態機圖寫進交接。測試注入點在 `#if DEBUG`。

---

## L02

- 階段：P4
- 角色：實作
- 風險：L3

### 範圍
BLE 讀取、鎖定執行、闔蓋暫停。不實作解鎖。A-04 的 App 選項或 A-05 的產品路徑未核准時本卡取消，見主規格 §13.7。

### 檔案範圍
- `Chorus/Proximity/ProximityReader.swift`（新）
- `Chorus/Proximity/AwayLockController.swift`（新）
- `project.yml`
- `Chorus/Support/Info.plist`（只同步已核准的用途文字）
- `Chorus/Support/Chorus.entitlements`（只在 L00 記錄需要 entitlement 時修改）
- 測試：`Tests/ChorusAppTests/ProximityReaderTests.swift`（新）
- 測試：`Tests/ChorusAppTests/AwayLockControllerTests.swift`（新）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 解鎖、密碼、模擬打字
- `Chorus/Display/DisplayManager.swift`（L03；本卡只在 `AppState.swift` 指派）

### 相依
L01；F02 若未取消則再相依 F02；F02 取消且 M01 未取消時再相依 M01

### 閘門
A-04 的 App 選項、A-05 的產品路徑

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
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
鎖定後熄屏與閒置熄屏讓位。優先系統顯示器睡眠；備案才擴充 `DisplayManager` 持有者，且任何輸入都要亮回。`screenLocked` 時不再新熄屏，並交還自己熄掉的螢幕。

### 檔案範圍
- `Packages/ChorusCore/Sources/ChorusCore/AgentIdleBlank.swift`
- `Chorus/Display/AgentIdleBlanker.swift`
- `Chorus/Display/DisplayManager.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/AgentIdleBlankTests.swift`
- 測試：`Tests/ChorusAppTests/AgentIdleBlankerTests.swift`
- 測試：`Tests/ChorusAppTests/DisplayOptimizationTests.swift`

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 只在解鎖時才亮回的路徑
- `Packages/ChorusCore/Sources/ChorusCore/KeepAwakeSources.swift`

### 相依
L01；M02 若未取消則再相依 M02

### 閘門
無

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
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 任何解鎖按鈕或密碼欄

### 相依
L02、L03；F03 若未取消則再相依 F03

### 閘門
無

### 驗收
- [ ] 預設關閉
- [ ] 倒數可見，且可延後一次
- [ ] 沒有解鎖或密碼 UI

### 測試指令
```
xcodegen generate
{ xcodebuild test -scheme Chorus ; } 2>&1 | xcsift -f toon -w -E
```
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
- `Chorus/UI/AwayLockSettingsSection.swift`（L04 已新增；本卡只加多 Mac 開關與對方狀態）
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PeerOutboxTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PeerPermissionPolicyTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/EnvelopeTests.swift`
- 測試：`Tests/ChorusAppTests/SyncTransportTests.swift`
- 測試：`Packages/ChorusCore/Tests/ChorusCoreTests/PresenceMessageTests.swift`（新）
- 測試：`Tests/ChorusAppTests/AwayLockSettingsSectionTests.swift`（L04 已新增；本卡只加開關與對方狀態案例）

### 不可碰的檔案
- `Chorus/Resources/Localizable.xcstrings`（只有 T00、T10、T20、T40 可提交）
- `AGENTS.md`、`docs/decisions.md`、其他任務卡未列在本卡範圍的產品碼
- 其他卡的交接段落
- 遠端解鎖或遠端鎖定
- 把 presence 寫進 `KeepAwakeSourceKind`

### 相依
L04

### 閘門
A-07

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
以 TOON 的 `status:` 判定。新增檔案後必須先 `xcodegen generate`。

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
補 P4 測試資料、英文翻譯、README。L00 No-Go，或 §13.7 取消 L02 時，本卡取消。

### 檔案範圍
- `Chorus/Resources/Localizable.xcstrings`
- `README.md`
- `README.en.md`

### 不可碰的檔案
- 任何產品 Swift 檔

### 相依
T20、L04、L05；L05 取消時只相依 T20、L04

### 閘門
無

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
P4 上機驗收與安全審查。含 Release 成品沒有 presence 與鎖定測試開關。L00 No-Go，或 §13.7 取消本卡時，本卡取消。P0–P2 的 Release 檢查不依賴本卡。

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

### 驗收
- [ ] 主規格 §6.10、§6.11 的上機可觀察項已記錄
- [ ] 程式碼沒有解鎖、密碼或模擬打字路徑
- [ ] `KeepAwakeSourceKind` 仍是五種
- [ ] 本機未開啟時收到 presence 已丟棄
- [ ] Release 成品沒有 P4 測試開關：檢查 presence 與鎖定注入點都在 `#if DEBUG`，Release 沒有環境變數或隱藏手勢可注入這些狀態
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
