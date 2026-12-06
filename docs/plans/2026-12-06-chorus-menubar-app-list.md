# 修法計畫：選單列 App 名單缺漏與調度「選單列沒有空間」

- 需求：REQ-20261206-1（任務鍵 `chorus-menubar-app-list`）
- 基線 commit：`2437b4a60539dbade88a553198bf6cc18afef564`（1.16.1 b170）
- 分支／worktree：`gixiphy/menubar-app-list`，`/Volumes/Coding/orca/workspaces/Chorus/menubar-app-list`（M5）
- 風險等級：**L2**（會改寫使用者設定中的圖示證據 `chorus.menuBarTidy.menuBarIconBundleIDs`，並改動以 AX 按選單列圖示與暫時改 allowlist 的流程）
- UI：**不改 UI**。不新增、不移除畫面元件，不改版面、顏色、字級，也不新增在地化字串。清單只是多出原本就該有的列；調度失敗時沿用現有的 OSD 文字。
- 回滾點：`2437b4a60539dbade88a553198bf6cc18afef564`。資料面見 §7。

---

## 0. 三個問題的根因摘要

| # | 現象 | 根因（已查證到程式行） | 證據強度 |
|---|---|---|---|
| 1 | 曾隱藏又改回顯示的 App 從「僅選單列」清單消失 | 清單與調度面板共用同一道「證據門檻」：只有在 **圖示紀錄 ∪ 隱藏清單** 裡的列才會出現（`MenuBarAppClassifier.swift:283-295`）。App 被隱藏時靠「隱藏清單」撐著；它被藏的期間圖示不會畫出，掃描找不到，所以**從來沒進圖示紀錄**（`MenuBarTidyZonePolicy.swift:79-92` 只加入 found／folded）。使用者改回顯示時，`setHidden(false)`（`MenuBarTidyController.swift:187-198`）把它從隱藏清單拿掉，**唯一的證據沒了**，下一次重算清單就看不到它。之後也沒有任何流程主動補掃，因為設定頁只在進 Dock 分頁、第一次確認有輔助使用權限時掃一次（`MenuBarTidySettingsSection.swift:333-337`）。另外，就算掃到了，只要某次完整掃描時它「沒畫出、也不在 MenuBarAgent 的位置裡」，`updatedIconSet` 也會把它刪掉（`removable = evaluated − found − folded − hidden`），而選單列 App 正是最容易被瀏海擠掉的 | 程式路徑確定；M1 上的實際設定值**未確認**（不能讀 M1） |
| 2 | Box、Google Drive 正在跑，卻不在清單也不在調度面板 | 與 #1 同一道門檻：調度面板的選單列格（`DockCatalog.swift:172-200`）要求 `.listed`，也就是要有證據。Box 的圖示屬於子行程 `com.box.desktop.ui`（`/Applications/Box.app/Contents/Resources/Box UI.app`），Google Drive 屬於 `com.google.drivefs`。兩者以前被隱藏，調度失敗（見 #3）後被改回顯示，就照 #1 的機制失去證據，所以兩處**同時**消失。分類規則本身沒問題：有證據時 Box 會以 `com.box.desktop` 為列，成員包含 Box UI 和 Box Helper | 程式路徑確定；「Fi 曾把兩者改回顯示」是根據 Fi 原話與現象做的推論，**未確認** |
| 3 | 以前調度 Box／Google Drive 會出現「選單列沒有空間」 | 「選單列沒有空間」是 **Chorus 自己的 OSD 文字**（`AppState.swift:669`，對應 `.menuBarNoRoom`），不是 macOS 的警告。隱藏中的選單列 App 走 `MenuBarTidyOverlayRouter` → `revealAndPress`（`MenuBarTidyController.swift:425-477`）：**(a) Box**：調度格的 pid 是主行程 `com.box.desktop`，但圖示屬於 `com.box.desktop.ui`。`revealAndPress` 只把 `com.box.desktop` 加進 allowlist，Box UI 仍在隱藏清單，所以圖示永遠不會畫出；而且它到主行程的 pid 下找 `AXExtrasMenuBar`，那裡本來就沒有圖示。結果是 notDrawn → 做 roomFor 重試，還是畫不出 → `.menuBarNoRoom`。**這是必然失敗，跟選單列擠不擠無關。**（b）**Google Drive**：只有單一行程，路徑正確，但 roomFor 之後只等 `drawTimeout = 1.5 s`（`ItemPresser.swift:65`）。這段時間 MenuBarAgent 要重排整條選單列（有動畫），而且「在隱藏狀態下建立的圖示，要畫過一次才會發佈 AX 元件」（`Allowlist.swift:67-71`），1.5 秒內可能還沒出現 → `.menuBarNoRoom`。失敗後沒有任何備用做法，只跳 OSD。沒隱藏的選單列 App 走 `DockActionExecutor`：先 reopen 和 activate，再對**主行程** pid 按第一個 extras 項目（`DockActionExecutor.swift:279-297`）。這一步不檢查圖示有沒有真的畫在選單列，Box 也一樣按錯行程 | (a) 程式路徑確定；(b) 是推論，**未確認**；macOS 是否另外跳出自己的 HUD「資源耗盡 無法顯示區塊」也**未確認** |

### M5 唯讀觀察（佐證，非 M1 資料）
證據檔 `.coord-evidence/m5-observations.txt`，在 M5 上用 macOS 27.2.1 觀察：
- Box 由三個行程組成：`com.box.desktop`（accessory，LSUIElement=1）、`com.box.desktop.ui`（accessory，位於 Box.app 裡的巢狀 .app）、`com.box.desktop.helper`（位於 `/Library/Application Support/Box/...`）。**只有 `com.box.desktop.ui` 有 `AXExtrasMenuBar` 項目**，主行程讀到的是 `kAXErrorNoValue`（-25212）。
- Google Drive：`com.google.drivefs`（accessory，LSUIElement=1），以及兩個 FinderSync `.appex`（prohibited）。它在 M5 處於隱藏狀態，讀到的是沒有 extras，也沒有 MenuBarAgent 位置。
- AlDente、MyBatteries、Orca Menu Bar 沒有被隱藏，卻沒畫出（沒有 extras），但在 MenuBarAgent 的位置裡（folded）。這表示瀏海機上的選單列確實很擠，「沒畫出」是常態。
- M5 的 Chorus 設定裡，Box 與 Google Drive 都在隱藏清單，也都在圖示紀錄裡，所以 M5 不會出現 #2。M1 的狀態不同，**未確認**。

---

## 1. 修法總覽

| 修法 | 解決 | 摘要 |
|---|---|---|
| F1 證據不會因「改回顯示」而消失 | #1 #2 | `setHidden(false)` 把要解除隱藏的 ID 先併入圖示紀錄，再從隱藏清單移除 |
| F2 選單列 App 不會因一次沒畫出就被刪掉 | #1 #2 | `updatedIconSet` 新增 `keepIfMissing` 參數，accessory（僅選單列）App 漏掉一次掃描時不刪除。regular App 的刪除行為維持原樣 |
| F3 調度面板打開時順手補掃（有節流） | #2 | 已經失去證據的使用者（例如 M1 現況），只要圖示畫出或 folded，下次開面板就會補回 |
| F4 以整個家族為單位叫出圖示，並找到真正擁有圖示的行程 | #3(a) | reveal 整個家族；從家族成員裡找出有 `AXExtrasMenuBar` 項目的行程來按；roomFor 指向該行程 |
| F5 roomFor 之後等圖示真的出現再按 | #3(b) | roomFor 套用後，先等擁有者的 extras 項目出現（最多 3 秒）再按 |
| F6 沒隱藏的選單列 App：圖示沒畫出時改走「騰出空間」 | #3 | 執行器只按真的畫在選單列上的家族項目；按不到且 tidy 可用時，交給 controller 走 reveal＋roomFor |
| F7 最後備用：仍按不到時打開 App 本身 | #3 | 對主行程送 reopen 並 activate。App 有視窗出現就算成功；仍什麼都沒有才回 `.menuBarNoRoom`（沿用現有文字） |
| F8 診斷 log | 全部 | 在 `DiagnosticLog` 的 `menuBarTidy` 分類記錄每個階段：owner、pid、drawn、slot、roomFor、fallback |

不改 `Packages/MenuBarTidyKit`（`Allowlist`、`ItemPresser`、`MenuBarScanner` 的公開 API 都已經夠用：`Allowlist.compute(roomFor:)`、`MenuBarScanner.waitForItems`、`MenuBarScanner.hasSlot`）。

---

## 2. 允許修改的檔案（範圍）

產品程式：
1. `Packages/ChorusCore/Sources/ChorusCore/MenuBarTidy/MenuBarTidyZonePolicy.swift`
2. `Chorus/MenuBarTidy/MenuBarTidyController.swift`
3. `Chorus/MenuBarTidy/MenuBarTidyOverlayRouter.swift`
4. `Chorus/Dock/DockActionExecutor.swift`
5. `Chorus/Dock/DockCoordinator.swift`

測試（只新增 `@Test`／測試方法，不改既有測試的預期值）：
6. `Packages/ChorusCore/Tests/ChorusCoreTests/MenuBarTidyZonePolicyTests.swift`
7. `Packages/ChorusCore/Tests/ChorusCoreTests/MenuBarAppClassifierTests.swift`
8. `Tests/ChorusAppTests/MenuBarTidyControllerTests.swift`
9. `Tests/ChorusAppTests/DockCoordinatorMenuBarTidyRoutingTests.swift`
10. `Tests/ChorusAppTests/DockActionExecutorTests.swift`
11. `Tests/ChorusAppTests/MenuBarTidySettingsTests.swift`

**非目標（不可修改）**：`Packages/MenuBarTidyKit/**`、`Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift`（不改 UI）、`Chorus/App/AppState.swift`（不改 OSD 文字）、`Chorus/Dock/DockCatalog.swift`、`MenuBarAppClassifier.swift` 的分類規則（H1–H5、P1／P2）、`*.xcstrings`、`project.yml`、任何 release 或打包腳本。這次不新增檔案，所以不需要跑 `xcodegen generate`。真的必須新增檔案時，先回報協調者。

---

## 3. 步驟（依序；每步完成後跑對應的測試）

### S1 — `updatedIconSet` 加 `keepIfMissing`（F2，純邏輯）
`MenuBarTidyZonePolicy.updatedIconSet(previous:found:folded:evaluated:hidden:)` 新增最後一個參數 `keepIfMissing: Set<String> = []`：
```swift
let removable = evaluated.subtracting(found.union(folded)).subtracting(hidden).subtracting(keepIfMissing)
```
- 預設值是空集合，既有的 9 個 `updatedIconSet*` 測試不用改，行為也一樣。
- `folded == nil` 的分支不變（只會加，不會刪）。

### S2 — 解除隱藏時保留證據（F1，純邏輯＋controller）
1. 在 `MenuBarTidyZonePolicy` 新增純函式：
   ```swift
   /// IDs leaving the hidden list keep the evidence the hidden list gave them.
   public static func iconSetAfterUnhide(previous: Set<String>, unhidden: Set<String>) -> Set<String> {
       previous.union(unhidden)
   }
   ```
2. 修改 `MenuBarTidyController.setHidden(_:hidden:)`：`hidden == false` 時，先算 `unhidden = targets ∩ 原本的隱藏清單`，用 `iconSetAfterUnhide` 寫回 `settings.menuBarTidyMenuBarIconBundleIDs`（排序後與原值相同就不寫，與 `refreshMenuBarIcons` 的 equal-skip 一致），**再**改隱藏清單。順序很重要：先寫證據，`zonedKey` 重算時才不會出現「列消失一下」的空窗。
3. `hidden == true` 的路徑不變。

### S3 — 掃描時把 accessory App 當作「沒畫出也保留」（F2 接線）
修改 `MenuBarTidyController.refreshMenuBarIcons(only:)`：
- 完整掃描時，從 `runningApplicationsSnapshot()` 的同一份快照，額外收集 `activationPolicy == .accessory` 的 bundle ID（在建快照的迴圈裡一起記，不要再列一次 runningApplications）。`keepIfMissing = evaluated ∩ accessoryIDs`。
- 只掃單一剛啟動的 App（`only:`）時，用該 App 的 `NSRunningApplication.activationPolicy` 判斷。
- 測試替身：新增 `var accessoryBundleIDsForTesting: Set<String>?`。不是 nil 時直接拿它當 accessory 集合。
- 呼叫 `updatedIconSet(..., keepIfMissing: keepIfMissing)`。
- 理由：`Allowlist.missingIcon` 已經寫明「選單列 App 本來就是為了圖示而存在，找不到多半是慢，不是沒有圖示」，只有 Dock App 會被判成無圖示。S3 把同一個判斷套用到證據的刪除上。

### S4 — 面板打開時節流補掃（F3）
1. `MenuBarTidyController` 新增 `func requestBackgroundIconRefresh()`：
   - 以下任一條件不成立就直接 return：`settings.menuBarTidyEnabled`、OS 支援、主要實例、AX 已授權。
   - 節流：距離上次**開始**的補掃不到 60 秒就 return（時間用 `ContinuousClock`；新增 test seam `backgroundRefreshMinIntervalForTesting: Duration?`）。
   - 已有 `backgroundRefreshTask` 在跑就 return。否則啟動 `Task { await refreshMenuBarIcons() }`。`shutdown()` 時取消它。
2. `MenuBarTidyOverlayRouter` 新增轉呼叫 `func requestIconRefresh()`。
3. `DockCoordinator.reloadCatalog()` 在 `catalog.reload()` **之後**呼叫 `menuBarTidyRouter?.requestIconRefresh()`。這一輪的面板仍顯示 reload 當下的快照，補掃結果在下一次開面板時生效，不阻塞面板。

### S5 — 以家族為單位 reveal，按真正擁有圖示的行程（F4、F5）
修改 `MenuBarTidyController.revealAndPress(bundleID:pid:preferred:)`：
1. `family = relatedBundleIDs(for: bundleID)`（已經包含 P1／P2 子行程與 familyKey 成員，Box 時是 desktop、desktop.ui、desktop.helper）。
2. 第一階段 reveal：`applyAllowlist(revealed: family, roomFor: nil)`。`pressingRevealedBundleID` 改成 `pressingRevealedBundleIDs: Set<String>`，`reevaluate` 中的 `revealed` 用整個集合，避免 workspace 事件把家族成員又藏回去。
3. 找出擁有者 `resolveMenuBarOwner(family:preferredPID:)`，回傳 `(bundleID, pid)?`：
   - 候選：家族中正在跑的行程（每個 bundle ID 取第一個沒有結束的 pid），排序規則：在圖示紀錄裡的優先 → 傳入的 `pid` → 其餘依 bundle ID 字母序。
   - 對每個候選呼叫 `MenuBarScanner.waitForItems(pid:bundleID:timeout:)`，在 detached task 裡跑，不佔主執行緒。總預算 1.5 秒，平均分給候選。第一個拿到非空項目的就是擁有者。
   - 都拿不到時，退回 `(bundleID, pid)`，也就是現在的行為。
   - test seam：`var menuBarOwnerResolverForTesting: ((Set<String>, pid_t) async -> (bundleID: String, pid: pid_t)?)?`。
4. `item = MenuBarItem(bundleID: owner.bundleID, pid: owner.pid, index: 0, label: nil)`。`isSameApp` 與 `isResolvedCopy` 改用 owner 的 bundle ID 和 pid 判斷（`/Applications/Box.app/Contents/Resources/Box UI.app` 會通過 `InstallLocation.isInApplications`）。
5. 第一次 `pressItem` 得到 `.notDrawn` 且 `Allowlist.makesRoom(...)` 為真時：`applyAllowlist(revealed: family, roomFor: owner.bundleID)`，然後**等圖示出現**（F5）：在 detached task 裡跑 `MenuBarScanner.waitForItems(pid: owner.pid, bundleID: owner.bundleID, timeout: 3)`（test seam `roomForSettleForTesting: (() async -> Void)?`，測試時直接 return），之後再 `pressItem`。
6. 結果對應：`.finished` → `.activated`；`.noResponse` → `.menuBarNoResponse`；`.notDrawn` → 進 S7 的最後備用（**不**直接回 `.menuBarNoRoom`）。
7. `defer` 或在所有出口：`pressingRevealedBundleIDs = []`，`previousRevealed == false` 時呼叫 `reevaluate(reason: "press-finished")`（與現在相同）。

### S6 — Router：家族隱藏判定，並開放「騰出空間」入口（F4、F6）
1. `MenuBarTidyController.shouldRouteHiddenMenuBarOnly(_:)`：把 `hiddenBundleIDs.contains(bundleID)` 改成 `isFamilyHidden(bundleID)`。原因是 Box 可能只有 `com.box.desktop.ui` 在隱藏清單裡（M5 現況就是兩個 ID 都在）。
2. 新增 `func canMakeRoom(for bundleID: String) -> Bool`：`settings.menuBarTidyEnabled`、主要實例、OS 支援、`restriction.isAvailable`（或 `privateAPIAvailableForTesting`）、AX 已授權、沒有 upstream CapyBar 在跑，而且 `bundleID != ownBundleID`、不是 Apple 行程。**不**要求 `isHoldingAssertion`，因為什麼都沒隱藏時本來就不會持有 assertion。
3. `MenuBarTidyOverlayRouter` 新增 `func makeRoomAndPress(_ entry: DockAppEntry) async -> DockActionResult`：與 `perform` 共用 busy 與 pid 檢查，然後呼叫 `controller.revealAndPress`。現有的 `perform` 不變。

### S7 — 執行器：只按真的畫出來的家族圖示；按不到就交回（F6、F7）
修改 `DockActionExecutor`（`DockWorkspaceLaunching` 的 `pressExtrasMenuBar` 簽名不改，以免既有測試失效）：
1. 新增 `var familyPIDs: (DockRunningAppRef) -> [pid_t]`。正式實作：從 `runningApplications()` 中挑出同家族的行程，條件是 `bundleIdentifier == ref.bundleIdentifier`，或 bundle ID 以 `ref.bundleIdentifier + "."` 開頭，或 `bundleURL.path` 以 `ref.appURL.path + "/"` 開頭（巢狀 .app）。主 pid 排第一。兩個初始化器都給預設值 `{ [$0.processIdentifier] }`，既有測試的行為不變。
2. 正式的 `pressExtrasMenuBar` 加一道防線：只按 frame 在選單列內的項目（用 `kAXPosition`／`kAXSize`，與 `ItemPresser.isInMenuBar` 同樣的幾何規則：寬高大於 0、不超過 400×48、頂端距螢幕上緣 8 pt 以內）。**沒畫出的項目一律不按**，避免觸發 macOS 自己的「沒有空間」HUD（這條原因未確認，但不按也沒有壞處）。
3. 新增 `enum MenuBarOnlyOutcome { case shownWindow, pressed, notPressed }` 與 `func performMenuBarOnly(_ entry:) async -> (DockActionResult, MenuBarOnlyOutcome)`。`perform(_:)` 遇到選單列分支時呼叫它，只回傳 `.0`，所以 `perform` 對外的結果與現在完全一樣（仍是 `.activated`）。
   - 流程：reopen → bringToFront → 等 300 ms → 有 on-screen 視窗就是 `.shownWindow`；否則依 `familyPIDs` 的順序呼叫 `pressExtrasMenuBar`，第一個成功就是 `.pressed`；全部失敗就是 `.notPressed`。
4. `DockCoordinator.perform(_:)` 的新順序：
   ```text
   if router.shouldHandle(entry)            → result = await router.perform(entry)   // 隱藏中：S5
   else if entry.isMenuBarOnly             → (r, o) = await actionExecutor.performMenuBarOnly(entry)
        if o == .notPressed, router.canMakeRoom(entry)  → result = await router.makeRoomAndPress(entry)
        else result = r
   else                                     → result = await actionExecutor.perform(entry)
   ```
   `makeRoomAndPress` 回 `.menuBarNoRoom` 或 `.menuBarNotDrawn` 時，因為執行器已經 reopen 並 activate 過 App，改回 `.activated`，**不跳錯**。
5. 隱藏中的 App 經 S5 仍然 `.notDrawn` 時（S7 最後備用）：controller 回傳前，呼叫 `fallbackOpen(bundleID:pid:)`。這個函式送 reopen 並 activate 主行程，用的是與執行器同一組 `NSWorkspace.openApplication(at:configuration:)` 與 `activate()`（test seam `fallbackOpenForTesting: ((String, pid_t) async -> Bool)?`），等 300 ms 後檢查主行程或家族有沒有 on-screen 視窗：有就回 `.activated`；沒有才回 `.menuBarNoRoom`（若做過 roomFor）或 `.menuBarNotDrawn`。

### S8 — 診斷 log（F8）
在 `revealAndPress`、`makeRoomAndPress` 與執行器選單列分支的每個階段，用既有的 `log(_:)`（30 秒內同一句只寫一次）或 `DiagnosticLog.shared.write(category: "menuBarTidy")`，記錄 `bundle=`、`owner=`、`ownerPID=`、`familyCount=`、`firstPress=`、`roomFor=`、`secondPress=`、`fallback=`、`result=`。不記錄視窗標題或檔名（Box 視窗可能含個人檔名）。

---

## 4. 測試（Swift Testing `@Test`／`#expect`；app 測試沿用檔案原本的框架）

### 4.1 ChorusCore（`swift test --package-path Packages/ChorusCore`）
`MenuBarTidyZonePolicyTests.swift` 新增：
- `keepIfMissingKeepsMenuBarOnlyApp`：previous 有 `drivefs`，evaluated 有，found 與 folded 都沒有，`keepIfMissing=[drivefs]` → 保留。
- `keepIfMissingDoesNotProtectRegularApp`：同樣條件，但 keepIfMissing 是空集合 → 刪除（同現有 `updatedIconSetRemovesEvaluatedNotFound`）。
- `keepIfMissingStillAddsFound`：keepIfMissing 不影響新增。
- `iconSetAfterUnhideKeepsEvidence`：previous 為空，unhidden=[box.desktop, box.desktop.ui] → 結果包含兩者。

`MenuBarAppClassifierTests.swift` 新增（使用 M5 觀察到的真實路徑當 fixture）：
- `boxFamilyListedFromUIChildEvidence`：pool 有 `com.box.desktop`（accessory，`/Applications/Box.app`）、`com.box.desktop.ui`（accessory，`/Applications/Box.app/Contents/Resources/Box UI.app`，enclosingApp=Box），以及 `com.box.desktop.helper`（accessory，`/Library/Application Support/Box/Box/Autoupdater/Box Helper.app`）。evidence 的 iconIDs=[box.desktop.ui]、hidden=[] → `com.box.desktop` 為 `.listed(.menuBarOnly)`，members 包含 ui 與 helper。
- `boxFamilyDisappearsWithoutEvidence`：同一個 pool，evidence 全空 → `com.box.desktop` 為 `.excluded(.noEvidence)`。這是把 #2 現象固定下來的回歸基準。
- `googleDriveListedWithOwnEvidence`：`com.google.drivefs`（accessory），兩個 findersync `.appex`（prohibited），iconIDs=[drivefs] → listed；appex 被排除。

### 4.2 App 測試（`xcodebuild test -scheme Chorus -only-testing:...`）
`MenuBarTidyControllerTests.swift`：
- `unhideKeepsIconEvidence`：hidden=[box.desktop, box.desktop.ui]、icon=[]，執行 `setHidden("com.box.desktop", hidden: false)` → icon 包含兩者，hidden 不再包含兩者。
- `hideDoesNotTouchIconEvidence`：`hidden: true` 時 icon 不變。
- `fullScanKeepsAccessoryAppNotDrawn`：`accessoryBundleIDsForTesting=[drivefs]`，`menuBarScanForTesting` 的 found 與 folded 都是空集合 → drivefs 仍在 icon 裡。
- `fullScanStillDropsRegularAppNotDrawn`：regular App 的條件相同 → 被刪除（行為不變）。
- `revealAndPressRevealsWholeFamilyAndPressesOwner`：familyMembersForTesting=Box 三件組，`menuBarOwnerResolverForTesting` 回傳 `(box.desktop.ui, 1913)`，`pressHandlerForTesting` 記下收到的 item → item 是 bundleID ui、pid 1913；第一份 allowlist 包含 desktop 與 ui。
- `roomForTargetsOwnerBundleID`：第一次按回 `.notDrawn`、第二次回 `.finished` → roomFor 那份 allowlist 包含 `com.box.desktop.ui`、自己，以及 Apple 項目；結果是 `.activated`。
- `notDrawnAfterRoomForFallsBackToOpen`：兩次都 `.notDrawn`，`fallbackOpenForTesting` 回 true → `.activated`；回 false → `.menuBarNoRoom`（保留現有 `revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn` 的語意：fallback 失敗時仍是 noRoom）。
  - 注意：既有測試 `revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn` 沒設定 `fallbackOpenForTesting`。實作時，`fallbackOpenForTesting == nil` 而且有設定 `pressHandlerForTesting` 的情況，fallback 視同失敗，讓既有測試不需要改。
- `requestBackgroundIconRefreshThrottles`：60 秒內連呼叫兩次只掃一次（用 `lastScanRequestForTesting` 或計數器確認）。

`DockCoordinatorMenuBarTidyRoutingTests.swift`：
- `routesWhenOnlyUIChildHidden`：hidden=[box.desktop.ui]，entry 是 box.desktop 且 isMenuBarOnly → `shouldHandle == true`。
- `nonHiddenNotPressedUsesMakeRoom`：執行器回 `.notPressed`，`canMakeRoom` 為真 → 呼叫 router 的 `makeRoomAndPress`。
- `nonHiddenMakeRoomFailureStillActivated`：makeRoom 回 `.menuBarNoRoom` → coordinator 回 `.activated`。
- `nonHiddenPressedSkipsMakeRoom`：執行器回 `.pressed` → 不呼叫 router。
- `reloadCatalogRequestsIconRefresh`：`reloadCatalog()` 之後 controller 的補掃計數加一。

`DockActionExecutorTests.swift`：
- `menuBarOnlyPressesFamilyOwnerPID`：`familyPIDs` 回 `[1450, 1913]`，`pressExtrasMenuBar` 只對 1913 回 true → outcome 為 `.pressed`，而且 1913 有被呼叫。
- `menuBarOnlyNotPressedWhenNoFamilyItem`：全部回 false → `.notPressed`，`perform` 仍回 `.activated`。
- `menuBarOnlyWindowShownSkipsPress`：`hasOnScreenWindow` 為 true → `.shownWindow`，不呼叫 press。

`MenuBarTidySettingsTests.swift`：
- `unhiddenMenuBarOnlyRowStaysListed`：用 `MenuBarTidyListPreparation.makeSnapshot`。先以 hidden=[X]、icon=[] 確認 X 出現；呼叫 controller `setHidden(X, false)` 後，再用新的 hidden 與 icon 重算 → X 仍在 `.menuBarOnly`，而且 `isFamilyHidden == false`。

### 4.3 指令（M5；一次只跑一個 xcodebuild；遵守 CLAUDE.md §6、§7）
```sh
# 建置快取不進 iCloud（worktree 不在 ~/Documents，仍照規則在 ~/Library/Caches）
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_menubar-app-list_DerivedData \
    -only-testing:ChorusAppTests/MenuBarTidyControllerTests \
    -only-testing:ChorusAppTests/DockCoordinatorMenuBarTidyRoutingTests \
    -only-testing:ChorusAppTests/DockActionExecutorTests \
    -only-testing:ChorusAppTests/MenuBarTidySettingsTests \
    -only-testing:ChorusAppTests/MenuBarTidyExtrasAndSettingsUITests \
    -only-testing:ChorusAppTests/DockCoordinatorTests ; } 2>&1 | xcsift -f toon -w -E
# 完整 app 測試（合併前）：
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_menubar-app-list_DerivedData ; } 2>&1 | xcsift -f toon -w -E
```
- 輸出導向 `.coord-evidence/`。判斷結果以 TOON 的 `status:` 為準，並附測試數量。
- `MenuBarTidyKit` 沒有改，不需要跑；要跑也只是佐證。
- 不跑 `release.sh` 和 `package.sh`，不安裝，不碰 `/Applications/Chorus.app`。

---

## 5. 驗收條件（逐條可檢查）

| # | 條件 | 證據 |
|---|---|---|
| A1 | `git diff --name-only 2437b4a..<候選>` 只包含 §2 列出的 11 個檔案，以及本計畫檔、交接檔 | diff 輸出 |
| A2 | ChorusCore `swift test` 全部通過，含 §4.1 新增的 7 個測試；既有的 `updatedIconSet*` 測試沒有被改動 | xcsift `status: success`、測試數、`git diff` 沒有改到既有測試函式 |
| A3 | §4.2 指定的 app 測試類別全部通過，含新增的 17 個測試 | xcsift 摘要與數量 |
| A4 | 解除隱藏後，該 App（含家族成員）仍在圖示紀錄裡，清單快照仍然列出它 | `unhideKeepsIconEvidence`、`unhiddenMenuBarOnlyRowStaysListed` |
| A5 | accessory App 一次沒畫出不會失去證據；regular App 的刪除行為不變 | `fullScanKeepsAccessoryAppNotDrawn`、`fullScanStillDropsRegularAppNotDrawn` |
| A6 | Box 家族有 Box UI 的證據時，在清單與面板都會出現；沒有證據時固定為消失（回歸基準） | 兩個 `boxFamily*` 測試；面板與清單共用 classifier（`DockCatalog.swift:141-143`） |
| A7 | 隱藏的 Box 被調度時，reveal 整個家族、按 Box UI 的 pid，roomFor 指向 Box UI | `revealAndPressRevealsWholeFamilyAndPressesOwner`、`roomForTargetsOwnerBundleID` |
| A8 | 圖示畫不出來時有備用做法：沒隱藏的走騰出空間，最後 reopen 並 activate；只有全部失敗而且 App 沒有任何視窗時，才出現「選單列沒有空間」 | `notDrawnAfterRoomForFallsBackToOpen`、`nonHidden*` 三個測試 |
| A9 | 不改 UI：`MenuBarTidySettingsSection.swift`、`AppState.swift`、`*.xcstrings` 沒有出現在 diff 裡 | A1 的 diff |
| A10 | 面板打開會觸發補掃，60 秒內最多一次，而且不阻塞面板 | `requestBackgroundIconRefreshThrottles`、`reloadCatalogRequestsIconRefresh` |
| A11（需人工） | 在 M5 用本分支 build 實機確認：Box 與 Google Drive 在跑時出現在「僅選單列」清單與調度面板；在選單列擠滿時調度能叫出（或至少打開 App），不會只跳 OSD | **未驗證，需 Fi 核准**：選單列整理要求 App 在 `/Applications`（`installProblem()`），實機驗證必須安裝測試版。本卡禁止安裝，依目標卡要 `need-fi` |

---

## 6. 假設與理由

1. **「僅選單列」清單＝accessory 列**：zone 是以列根的 kind 決定（`root.kind == .regular ? .regular : .menuBarOnly`）。Box 與 Google Drive 的主行程在 M5 都是 accessory（LSUIElement=1），假設 M1 相同。
2. **Fi 以前隱藏過 Box／Google Drive**：Fi 說「之前調度他們會出沒有空間的錯誤」。隱藏中的 App 才會走 router，而 router 是唯一會回 `.menuBarNoRoom` 的路徑（`MenuBarTidyController.swift:473`），所以推論它們當時是隱藏的；之後又不在清單裡，與 #1 的「改回顯示就失去證據」吻合。**未確認**（沒有 M1 設定值）。
3. **把「解除隱藏」當作有圖示的證據**：只有清單或面板上出現過、而且使用者主動切換過的 App 才會在隱藏清單裡，代表它曾被判定有選單列圖示（或是使用者明確選擇過）。保留這份證據不會讓沒有圖示的 App 冒出來：沒有圖示的 regular App 下一次掃描時仍會被刪除（S3 只保護 accessory）。
4. **accessory App 漏掃不刪**：理由同 `Allowlist.missingIcon` 的既有設計。副作用是：accessory App 如果真的把圖示永久關掉，仍會留在清單裡（開關仍然可用、無害），等使用者結束它之後，因為它不在 running 裡，自然不會出現在面板。理論上可以改成「連續 N 次漏掃才刪」，但需要新增持久化狀態，這裡不做（§4.2 極少見邊緣狀況先問再加）。
5. **#3(b) Google Drive 的失敗原因**（1.5 秒等太短，或圖示在隱藏狀態下建立）是推論。F5（多等 3 秒）與 F7（最後 reopen）不論真正原因是哪一個都有效，F8 的 log 可以在實機上確認。
6. **「選單列沒有空間」是 Chorus 的 OSD**：文字與 `AppState.swift:669` 一字不差。macOS 是否也跳出自己的 HUD，**未確認**；S7.2 不按沒畫出的項目，可以避免這種可能。
7. **不改 MenuBarTidyKit**：controller 檔頭註記這個套件的範圍不能改，現有公開 API 也夠用。

---

## 7. 回滾

- 程式：回到 `2437b4a60539dbade88a553198bf6cc18afef564`（或 `git revert` 本卡的實作 commit）。
- 資料：本修法只會讓 `chorus.menuBarTidy.menuBarIconBundleIDs` **多出** ID（S2、S3 只加不刪），不改隱藏清單的語意。回滾後，舊版第一次完整掃描會照舊規則刪除沒畫出的 ID，不需要手動還原。真的要清，可以用 `defaults delete com.hermes.Chorus chorus.menuBarTidy.menuBarIconBundleIDs`；這一步只能寫成給 Fi 的步驟，本卡不執行。
- `knownBundleIDs`、`hiddenBundleIDs` 的寫入時機與現在相同（`revealAndPress` 既有的 known 插入保留）。

---

## 8. 風險

| 風險 | 影響 | 緩解 |
|---|---|---|
| reveal 整個家族會讓 allowlist 一次多出幾個 ID，MenuBarAgent 多做一次重排動畫 | 低：只在使用者主動調度時發生 | 只在 `revealAndPress` 期間生效，結束時 `reevaluate` 還原 |
| `waitForItems` 會逐一輪詢候選，最壞情況多等約 1.5 秒加 3 秒 | 中：隱藏中的 App 調度變慢 | 在 detached task 裡跑，不佔主執行緒；有時間上限；router 的 busy 防止重入 |
| 背景補掃增加 AX 流量 | 低 | 60 秒節流；只在 AX 已授權而且 tidy 啟用時才跑；掃描本身已有 0.25 秒逾時與 8 條平行 lane |
| accessory App 的證據只增不減 | 低：已經沒有圖示的選單列 App 仍可能留在清單 | 列出的條件仍要求它在 known 或 running；寫進交接，之後再評估「連續 N 次漏掃」 |
| 實機行為（瀏海、MenuBarAgent 版本差異）無法在不安裝的前提下驗證 | 中 | A11 標成需人工；靠 F8 的 log 讓實機問題可以追查 |

---

## 9. 與任務理解卡的差異

1. 理解卡寫「macOS『選單列沒有空間』警告」。查證後，這段文字是 **Chorus 自己的 OSD**（`.menuBarNoRoom`）。修法的重點因此是 Chorus 的調度流程（找錯行程、等太短、沒有備用做法），而不是避開 macOS 的系統警告；仍順手加上「不按沒畫出的項目」的防線。
2. 理解卡把問題 2 當成獨立問題。查證後，#1 與 #2 是**同一個根因**（解除隱藏時證據被移除，加上漏掃一次就被刪），Box 另外多一個「圖示在子行程」的調度問題（#3a）。
3. 理解卡要求「實機上完整出現並可調度」。這必須安裝測試版（選單列整理要求從 `/Applications` 執行），本卡禁止安裝，所以 A11 列為 need-fi。

---

## 10. 給實作者的注意事項

- 開工前確認 `git rev-parse HEAD` 是本計畫的 commit，而且 `git status` 乾淨。
- 只改 §2 的檔案；不要改既有測試的預期值。如果某個既有測試因為簽名改變而編譯不過，代表簽名改錯了：S1 和 S7 都要求用預設值保持相容。
- `Localizable.xcstrings` 若被 Xcode 自動改動，提交前用 `git checkout` 還原。
- commit 使用雙語 conventional commit，例如 `fix: keep menu-bar app evidence on unhide` ／ `修復：解除隱藏時保留選單列 App 證據`。
- 不 push、不開 PR、不合併、不跑 release.sh 或 package.sh、不安裝。
