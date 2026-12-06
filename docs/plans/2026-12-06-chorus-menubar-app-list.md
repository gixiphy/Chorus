# 修法計畫：選單列 App 名單缺漏與調度「選單列沒有空間」（修訂 r3）

- 需求：REQ-20261206-1（任務鍵 `chorus-menubar-app-list`）
- 版本：**r3**。r3 只補 H2 第 2 輪的驗收缺口（`.coord-evidence/REVIEW-plan-r2.md`，sha256 `200d086981fb7da8bdf99d3eb66fb1a01549a89c30027696608d8cbacd438392`）：讓既有測試也能取得擁有者，見 S5.3a 和 §11 的 r3 列；H1、H3、H4 不變。r2 的 commit 是 `1694cc38e5604b8711d0e1e5accf8c69cd72942a`。r2 依第一輪計畫審查 `.coord-evidence/REVIEW-plan.md`（sha256 `98fbb819c767d633177946f8eb7a356cbae69e1eb62251534e949043303d166c`）修訂。r1 的 commit 是 `e67bded5e149a0f5546db861c61ef7a1f24f3d12`，各條修訂對照見 §11。
- 基線 commit：`2437b4a60539dbade88a553198bf6cc18afef564`（1.16.1 b170）
- 分支／worktree：`gixiphy/menubar-app-list`，`/Volumes/Coding/orca/workspaces/Chorus/menubar-app-list`（M5）
- 風險等級：**L2**。理由：會寫入使用者設定 `chorus.menuBarTidy.menuBarIconBundleIDs` 與 `chorus.menuBarTidy.iconlessBundleIDs`，也會改動「用 AX 按選單列圖示、暫時改 allowlist」的流程。
- UI：**不改 UI**。不新增、不移除畫面元件，不改版面、顏色、字級，也不新增在地化字串。清單只會多出原本就該有的列；調度失敗時沿用現有的 OSD 文字（`AppState.swift:660-671`）。
- 回滾點：`2437b4a60539dbade88a553198bf6cc18afef564`（只回滾程式；資料見 §7）。

---

## 0. 三個問題的根因摘要

| # | 現象 | 根因（已查證到程式行） | 證據強度 |
|---|---|---|---|
| 1 | 曾隱藏又改回顯示的 App 從「僅選單列」清單消失 | 清單和調度面板共用同一道證據門檻：列要出現，必須在 **圖示紀錄 ∪ 隱藏清單** 裡（`MenuBarAppClassifier.swift:283-295`）。App 被隱藏時圖示不會畫出，所以**從來沒進圖示紀錄**，只靠隱藏清單撐著（`MenuBarTidyZonePolicy.swift:79-92` 只加入 found／folded）。`setHidden(false)`（`MenuBarTidyController.swift:187-198`）一拿掉隱藏清單，唯一的證據就沒了；之後也沒有任何流程補掃。另外，某次完整掃描時只要它沒畫出、也不在 MenuBarAgent 的 slot，就會被刪掉證據，而選單列 App 正是最容易被瀏海擠掉的 | 程式路徑確定；M1 的實際設定值**未確認** |
| 2 | Box、Google Drive 正在跑，卻不在清單也不在調度面板 | 與 #1 同一道門檻：調度面板的選單列格（`DockCatalog.swift:172-200`）要求 `.listed`。Box 的圖示屬於子行程 `com.box.desktop.ui`；Google Drive 的屬於 `com.google.drivefs`。兩者曾被隱藏，被改回顯示後就照 #1 的方式失去證據，所以清單和面板**同時**沒有它們。分類規則本身沒錯，只要有證據就會列出 | 程式路徑確定；「Fi 曾把兩者改回顯示」是推論，**未確認** |
| 3 | 以前調度 Box／Google Drive 會出現「選單列沒有空間」 | 這段文字是 **Chorus 自己的 OSD**（`AppState.swift:669`，對應 `.menuBarNoRoom`），不是 macOS 的警告。<br>**(a) Box**：調度格的 pid 是主行程，但圖示屬於 `com.box.desktop.ui`。`revealAndPress`（`MenuBarTidyController.swift:425-477`）只 reveal 主行程，也只到主行程的 pid 找 `AXExtrasMenuBar`，roomFor 同樣只留主行程，所以**必然**失敗並回 `.menuBarNoRoom`。<br>**(b) Google Drive**：只有一個行程；roomFor 之後只等 `drawTimeout = 1.5 s`（`ItemPresser.swift:65`），而在隱藏狀態下建立的圖示要畫過一次才會發佈 AX 元件（`Allowlist.swift:67-71`），可能來不及。<br>兩條路徑失敗後都沒有任何備用做法。非隱藏路徑（`DockActionExecutor.swift:350-372`）只對主行程按 extras，也不檢查圖示是否真的畫在選單列上，而且無論結果如何都回 `.activated` | (a) 確定；(b) 是推論，**未確認**；macOS 是否另外跳出自己的 HUD，**未確認** |

M5 唯讀觀察（佐證，不是 M1 的資料）：`.coord-evidence/m5-observations.txt`。重點如下：
- Box 有三個行程，只有 `com.box.desktop.ui` 有 extras 項目。
- Google Drive 只有 `com.google.drivefs` 一個主行程，兩個 FinderSync 是 `.appex`。
- AlDente、MyBatteries、Orca Menu Bar 沒被隱藏，卻沒畫出，只在 MenuBarAgent 的 slot 裡（folded），代表瀏海機上選單列擁擠是常態。

---

## 1. 修法總覽

| 修法 | 解決 | 摘要 |
|---|---|---|
| F0 **從零補回證據**（r2 新增，回應 H1） | #1 #2 | 掃描時，把「正在跑、accessory、位於 `/Applications`、通過結構規則 H1–H5、不在 iconless 名單」的列根寫進圖示紀錄。不需要 AX 或 slot，App 就能回到兩份名單。只有在「暫時顯示全部圖示」的完整版面下，MenuBarAgent 有回應、App 卻沒有 extras 也沒有 slot 時，才把它移到 iconless |
| F1 解除隱藏時保留證據 | #1 #2 | `setHidden(false)` 先把要解除的 ID 併入圖示紀錄，再改隱藏清單 |
| F2 accessory App 漏掃一次不刪 | #1 #2 | `updatedIconSet` 新增 `keepIfMissing`，regular App 的行為不變 |
| F3 開面板時節流補掃 | #2 | 補掃（含 F0）每 60 秒最多一次，不阻塞面板 |
| F4 以家族為單位找圖示擁有者 | #3(a) | 先 reveal 整個家族；擁有者依「AX 項目 → MenuBarAgent slot → 未定」的順序選 |
| F5 roomFor 保留整個家族，事後重新找擁有者（r2，回應 H2） | #3 | roomFor 的 allowlist 一定包含整個家族，所以不會把真正的擁有者擋在外面；套用後並行等每個家族成員發佈 AX 項目，誰先出現就按誰 |
| F6 非隱藏 App 按不到時改走騰出空間（r2 收緊，回應 H4） | #3 | 入口條件直接沿用 `evaluatePauseReason()`，只有 `.none`／`.nothingHiddenRunning` 可以走；`.temporarilyRevealed` 與所有暫停、安裝路徑條件都擋掉。不論成功或失敗，結束一律 `reevaluate`，把暫時限制還原 |
| F7 結果誠實（r2，回應 H3） | #3 | 只有「真的開出視窗」或「真的按到畫在選單列上的圖示」才算成功；所有備援都失敗時，回 `.menuBarNoRoom`／`.menuBarNotDrawn`，不回 `.activated` |
| F8 診斷 log | 全部 | 記錄每個階段的 owner、pid、slot、roomFor、fallback 與結果 |

不改 `Packages/MenuBarTidyKit`，只用它已公開的 API：`Allowlist.compute`、`Allowlist.makesRoom`、`MenuBarScanner.waitForItems`、`MenuBarScanner.hasSlot`、`MenuBarScanner.scan`。

---

## 2. 允許修改的檔案（範圍與 r1 相同）

產品程式：
1. `Packages/ChorusCore/Sources/ChorusCore/MenuBarTidy/MenuBarTidyZonePolicy.swift`
2. `Chorus/MenuBarTidy/MenuBarTidyController.swift`
3. `Chorus/MenuBarTidy/MenuBarTidyOverlayRouter.swift`
4. `Chorus/Dock/DockActionExecutor.swift`
5. `Chorus/Dock/DockCoordinator.swift`

測試：只新增測試，不改既有測試的預期值。
6. `Packages/ChorusCore/Tests/ChorusCoreTests/MenuBarTidyZonePolicyTests.swift`
7. `Packages/ChorusCore/Tests/ChorusCoreTests/MenuBarAppClassifierTests.swift`
8. `Tests/ChorusAppTests/MenuBarTidyControllerTests.swift`
9. `Tests/ChorusAppTests/DockCoordinatorMenuBarTidyRoutingTests.swift`
10. `Tests/ChorusAppTests/DockActionExecutorTests.swift`
11. `Tests/ChorusAppTests/MenuBarTidySettingsTests.swift`

**非目標（不可修改）**：
- `Packages/MenuBarTidyKit/**`
- `Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift`
- `Chorus/App/AppState.swift`
- `Chorus/Dock/DockCatalog.swift`
- `Chorus/Persistence/SettingsStore.swift`：`menuBarTidyIconlessBundleIDs` 這個屬性已經存在，直接用即可
- `MenuBarAppClassifier.swift` 的分類規則
- `*.xcstrings`、`project.yml`、release 與打包腳本

本次不新增檔案，所以不需要跑 `xcodegen generate`。

**F0 為什麼不必改設定頁或 DockCatalog**：補回的證據會寫進既有的 `menuBarIconBundleIDs`，而設定頁（`zonedKey.menuBarIcons`）和調度面板（`DockCoordinator` 的 evidence provider）本來就讀這個 key，兩邊會自動生效。

---

## 3. 步驟（依序；每步完成後跑對應測試）

### S1 — `updatedIconSet` 加 `keepIfMissing`（F2，純邏輯）
在 `MenuBarTidyZonePolicy.updatedIconSet(previous:found:folded:evaluated:hidden:)` 最後加一個參數 `keepIfMissing: Set<String> = []`：
```swift
let removable = evaluated.subtracting(found.union(folded)).subtracting(hidden).subtracting(keepIfMissing)
```
預設值是空集合，所以既有 9 個 `updatedIconSet*` 測試的結果不變。

### S2 — 解除隱藏時保留證據（F1）
1. 新增純函式 `MenuBarTidyZonePolicy.iconSetAfterUnhide(previous: Set<String>, unhidden: Set<String>) -> Set<String>`，回傳 `previous ∪ unhidden`。
2. 修改 `MenuBarTidyController.setHidden(_:hidden:)`。當 `hidden == false`：
   - 算出 `unhidden = targets ∩ 原本的隱藏清單`。
   - **先**把證據寫進 `menuBarTidyMenuBarIconBundleIDs`（排序後與原本相同就不寫）。
   - **再**改隱藏清單。
   - 同時把 `unhidden` 從 `menuBarTidyIconlessBundleIDs` 移除，因為使用者剛在清單上操作過它，它就是有圖示。
3. `hidden == true` 的路徑不變。

### S3 — 從零補回證據，並建立 iconless 名單（F0，回應 H1）
1. 在 `MenuBarTidyZonePolicy` 新增純函式：
   ```swift
   /// Running menu-bar-only row roots that need no AX/slot proof to be listed.
   public static func seededAccessoryIDs(
       running candidates: [MenuBarAppCandidate],
       iconless: Set<String>,
       ownBundleID: String
   ) -> Set<String>
   ```
   符合以下**全部**條件的才回傳：
   - `kind == .accessory`
   - `bundlePath` 是 `/Applications/<名稱>.app`，或 `/Applications/<一層子資料夾>/<名稱>.app`，而且不是巢狀 `.app`（呼叫 `DockAppDedupePolicy.isNestedAppBundle`）
   - `MenuBarAppClassifier.structuralExclusion(candidate, pool:)` 回傳 nil，pool 就是同一批 candidates，所以 H1–H5 都適用，名稱以 Helper／Agent 結尾的會被排除
   - 不在 `iconless` 裡，不是 `ownBundleID`，也不是 `com.apple.` 開頭

   補充：
   - 這不是「放寬分類器」。分類器仍然要求證據，F0 只是決定**哪些 ID 可以寫進證據**。
   - Box 會補上 `com.box.desktop`；巢狀的 Box UI 不會被補，但它本來就是列成員。Google Drive 會補上 `com.google.drivefs`。
2. 新增純函式 `MenuBarTidyZonePolicy.demotedAccessoryIDs(seeded:evaluated:found:folded:hidden:) -> Set<String>`。`folded == nil` 時回傳空集合；否則回傳 `(seeded ∩ evaluated) − found − folded − hidden`。
3. 修改 `MenuBarTidyController.refreshMenuBarIcons(only:)`。新增參數 `demoteMissingAccessory: Bool = false`：
   - **完整掃描**時，從同一份 `runningApplicationsSnapshot()` 取得每個執行中行程的 `bundleURL`、`activationPolicy` 和名稱。在快照迴圈裡順便記下來，不要再列一次 `runningApplications`。用這些資料組出 `MenuBarAppCandidate`，路徑是巢狀時，`enclosingApp` 用 `MenuBarTidyAppEntry.enclosingApp(for:)` 補上。
   - **只掃單一剛啟動的 App** 時，只用該 App 本身的資料組 candidate。
   - 測試替身：新增 `runningCandidatesForTesting: [MenuBarAppCandidate]?`。
   - `accessoryIDs` 取所有 `kind == .accessory` 的 candidate（包含 Box UI 這類巢狀子行程）；`keepIfMissing = evaluated ∩ accessoryIDs`（S1）。
   - `seeded = seededAccessoryIDs(running:iconless:ownBundleID:)`。
   - 寫入新的圖示紀錄：`updatedIconSet(..., keepIfMissing:) ∪ seeded`。
   - 讀到的 `found ∪ folded` 會從 iconless 名單移除，表示它其實有圖示。
   - 只有在 `demoteMissingAccessory == true`、`self.isTemporarilyRevealed == true`，而且 `folded != nil` 時：算出 `demoted = demotedAccessoryIDs(...)`，把它們加進 iconless，同時從圖示紀錄移除。
   - iconless 寫回時，排序後與原值相同就不寫。新增 `iconlessWriteCountForTesting`。
4. `setTemporarilyRevealed(true)` 的掃描 task（`MenuBarTidyController.swift:165-183`）改成 `refreshMenuBarIcons(demoteMissingAccessory: true)`。只有這個「全部圖示都已解除限制、版面已穩定」的掃描會做降級。一般掃描永遠不降級（F2）。
5. **從零恢復的流程**（H1 的審查情境：iconIDs 與 hiddenIDs 都沒有該家族、App 正在跑、沒有 extras、也沒有 slot）：
   1. 下一次完整掃描時，`seeded` 包含 `com.box.desktop` 和 `com.google.drivefs`，它們被寫進圖示紀錄。完整掃描的時機：設定頁進入 Dock 分頁、S4 的面板補掃、暫時顯示全部。
   2. 設定頁的 `zonedKey` 跟著改變並重算，兩個 App 列進「僅選單列」。
   3. 下一次開調度面板時，`DockCatalog.reload` 讀到新的證據，兩個 App 出現在選單列格。
   4. 之後調度時，F4–F7 負責把圖示叫出來。

### S4 — 開面板時節流補掃（F3）
1. 在 `MenuBarTidyController` 新增 `func requestBackgroundIconRefresh()`：
   - 以下條件都成立才往下走，否則直接 return：`settings.menuBarTidyEnabled`、作業系統支援、這是主要實例、已取得輔助使用權限（`accessibilityTrustedForTesting ?? AXIsProcessTrusted()`）。
   - 已有 `backgroundRefreshTask` 在跑時，直接 return（**去重**）。
   - 距離上一次補掃**完成**還不到 `backgroundRefreshMinIntervalForTesting ?? .seconds(60)` 時，直接 return（**節流**）。時間用 `ContinuousClock` 量。
   - 否則把 `backgroundRefreshStartCountForTesting` 加一，啟動 `backgroundRefreshTask = Task { await refreshMenuBarIcons(); 記錄完成時間; backgroundRefreshCompletedCountForTesting += 1; backgroundRefreshTask = nil }`。
   - `shutdown()` 時取消這個 task。
2. `MenuBarTidyOverlayRouter` 新增 `requestIconRefresh()`，直接轉呼叫上面的函式。
3. `DockCoordinator.reloadCatalog()` 在 `catalog.reload()` **之後**呼叫 `menuBarTidyRouter?.requestIconRefresh()`。這個函式是同步的，只負責啟動 Task，不等待結果。

### S5 — 隱藏中 App 的調度：家族 reveal、選擇擁有者、roomFor 保留整個家族（F4、F5，回應 H2）
改寫 `MenuBarTidyController.revealAndPress(bundleID:pid:preferred:)`，以下 `root` 指的是傳入的 `bundleID` 與 `pid`。

1. 取得家族成員：`family = relatedBundleIDs(for: bundleID)`。用 `pressingRevealedBundleIDs: Set<String>` 取代原本的單一 ID，讓 `reevaluate` 的 `revealed` 帶上整個家族。
2. 第一階段 reveal：`applyAllowlist(revealed: family, roomFor: nil)`。
3. 選擇擁有者 `resolveMenuBarOwner(family:rootPID:)`，回傳 `Owner?`，其中 `Owner = (bundleID: String, pid: pid_t, source: .axItems | .slot)`。這段在 detached task 裡跑：
   - 候選：家族中正在跑的每個 bundle ID，各取第一個沒有結束的 pid。
   - 第一優先（`.axItems`）：在 1.5 秒的總預算內，**並行**對每個候選呼叫 `MenuBarScanner.waitForItems(pid:bundleID:timeout:)`。第一個拿到非空結果的就是擁有者。
   - 第二優先（`.slot`）：如果都沒拿到，對每個候選呼叫 `MenuBarScanner.hasSlot(pid:)`，取第一個回 true 的。這就是「Box UI 已經有 slot、但 AX 項目還沒發佈」的情況，擁有者會是 Box UI，不會是主行程。
   - 都沒有就回 nil。這時**不要**退回主行程當擁有者。
   - 測試替身：`menuBarOwnerResolverForTesting: ((Set<String>, _ phase: OwnerPhase) async -> Owner?)?`，其中 `OwnerPhase` 是 `.initial` 或 `.afterRoom`。
3a. **擁有者解析的選用順序，以及既有測試的相容規則**（r3，回應 H2 第 2 輪）。實作一個私有函式 `ownerFor(phase:family:rootBundleID:rootPID:)`，依下列順序決定由誰解析擁有者，三條互斥：
   1. `menuBarOwnerResolverForTesting != nil`：直接用這個替身的回傳值。新增的 H2 測試（4.2 #11、#12）用這條。
   2. `menuBarOwnerResolverForTesting == nil` 但 `pressHandlerForTesting != nil`（**舊測試模式**）：`.initial` 和 `.afterRoom` 兩個階段都回傳 `Owner(bundleID: rootBundleID, pid: rootPID, source: .axItems)`。這條不碰 AX，也不呼叫 `waitForItems`、`hasSlot`、`roomForSettleForTesting`。它的效果和 r1 以前的行為一樣：按的是傳入的 root。
   3. 兩個替身都是 nil：正式流程，也就是步驟 3 的 AX → slot → nil。

   這三條保證以下既有測試**不必修改任何一行**，原本的斷言照樣成立（`familyMembersForTesting` 是 nil 時，家族會用真實的 AppKit 查詢：虛構的 bundle ID 解析出來的顯示名稱是 bundle ID 的最後一段，例如 `icon`、`a`、`b`、`folded`、`other`、`outside`、`visible`，彼此的 familyKey 都不同，所以 `family == [target]`，併入家族不會改變 allowlist）：
   - `revealAndPressRetriesWithRoomForWhenNotDrawn`（`MenuBarTidyControllerTests.swift:138-178`）：`.initial` 回傳 root 的 `.axItems` → 第 1 次按回 `.notDrawn` → `makesRoom` 成立（resolvedCopy 和 sameApp 都是 true）→ roomFor allowlist 是 `compute(roomFor: target) ∪ {target}`，也就是 `{target, com.hermes.Chorus, com.apple.controlcenter}`，與原斷言的集合相等 → `.afterRoom` 回傳 root → 第 2 次按回 `.finished` → `.activated`。`pressCount == 2`，`activations >= 2` 也成立。
   - `revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn`（同檔 180-197）：兩次按都回 `.notDrawn`。fallback 依 S5.7 的相容規則（`fallbackOpenForTesting == nil` 且設有 `pressHandlerForTesting`，就當作沒有開出視窗），結果是 `.menuBarNoRoom`。allowlist 會包含 `{target, com.hermes.Chorus}`。
   - `revealAndPressSkipsRoomForOutsideApplications`（同檔 199-224）：第 1 次按回 `.notDrawn` → `resolvedApplicationsCopyForTesting = false`，所以 `makesRoom` 不成立，不做 roomFor → fallback 也當作沒有開出視窗，加上沒做過 roomFor，結果是 `.menuBarNotDrawn`。`pressCount == 1`；allowlist 從來沒有縮成 `{target, own}`，而且包含 clutter。
   - 實作時，如果發現某個舊測試的 `family` 不是 `[target]`，這不是可以順手改測試的理由。只能把 `familyMembersForTesting` 為 nil 時家族的算法回報協調者，**不准改舊測試**。
4. 擁有者的 `source` 是 `.axItems` 時，按 `MenuBarItem(bundleID: owner.bundleID, pid: owner.pid, index: 0, label: nil)`。按的結果是 `.finished` 或 `.noResponse` 時，直接跳到步驟 7。
5. 擁有者是 nil、是 `.slot`，或第一次按的結果是 `.notDrawn` 時，進入 roomFor。先判斷是否該騰空間：`Allowlist.makesRoom(after: .notDrawn, isSameApp: root 的 pid 仍屬於 root 的 bundle ID, isResolvedCopy: root 位於 /Applications, madeRoom: false)`。判斷成立就做：
   - `roomTarget = owner?.bundleID ?? bundleID`。
   - `allow = Allowlist.compute(running:known:hidden:revealed:roomFor: roomTarget, ownBundleID:)` **∪ family**。這一步在 controller 裡另外併入家族，所以不用改 Kit。即使 roomTarget 選錯，Box UI 也一定在 allowlist 裡。
   - 用 `restriction.apply(allowing: allow, force: true)` 套用。把原本的 `applyAllowlist(revealed:roomFor:)` 擴充成可以帶入額外 ID 的版本。
   - 再選一次擁有者：用 `.afterRoom` 階段，對**每個**家族成員並行呼叫 `waitForItems`，總預算 3 秒，誰先發佈 AX 項目就選誰。測試時可用 `roomForSettleForTesting` 跳過等待。
   - 選到擁有者就按它；選不到，結果就是 `.notDrawn`。
6. 每個出口都要記一筆 F8 的 log。
7. 結果對應：
   - `.finished` → `.activated`
   - `.noResponse` → `.menuBarNoResponse`
   - `.notDrawn` → 呼叫 `fallbackOpen(bundleID:pid:family:)`：對 root 送 reopen 並 activate（用 `NSWorkspace.openApplication(at:configuration:)` 和 `activate()`），等 300 ms 後檢查家族中任何一個 pid 有沒有 layer 0 的螢幕視窗。**有**就回 `.activated`；**沒有**時，做過 roomFor 就回 `.menuBarNoRoom`，否則回 `.menuBarNotDrawn`。測試替身是 `fallbackOpenForTesting: ((String, pid_t) async -> Bool)?`。為了讓既有測試 `revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn` 不必修改：沒有設定這個替身、但有設定 `pressHandlerForTesting` 時，視為「沒有開出視窗」。
8. **還原**（回應 H4）：用 `defer` 確保無論從哪個出口離開，都會先清空 `pressingRevealedBundleIDs`，再**無條件**呼叫 `reevaluate(reason: "press-finished")`，不再用 `previousRevealed` 判斷要不要跳過。`reevaluate` 會依當下狀態決定要不要持有限制：
   - `.none`：重新套用一般 allowlist。
   - `.nothingHiddenRunning`、`.temporarilyRevealed`、所有暫停原因：`clearRestriction`。

   因此 roomFor 留下的縮小 allowlist 一定會被清除或覆蓋。

### S6 — Router 與新入口的條件（F6，回應 H4）
1. `shouldRouteHiddenMenuBarOnly(_:)` 改成 `settings.menuBarTidyEnabled && isHoldingAssertion && isFamilyHidden(bundleID)`，也就是用 `isFamilyHidden` 取代原本的 `hiddenBundleIDs.contains`。
2. 新增 `func canMakeRoom(for bundleID: String) -> Bool`，以下**全部**成立才回 true：
   - `bundleID != ownBundleID`，而且不是 Apple 行程。
   - `evaluatePauseReason()` 的結果是 `.none` 或 `.nothingHiddenRunning`。這個函式已經依序檢查：已啟用（`.disabled`）、主要實例（`.notPrimaryInstance`）、作業系統（`.unsupportedOS`）、私有 API（`.privateAPIUnavailable`）、**安裝位置**（`.installLocation`，透過 `installProblem()`）、輔助使用權限（`.accessibilityMissing`）、CapyBar（`.upstreamCapyBar`）、**暫時顯示**（`.temporarilyRevealed`）。只要其中任何一項成立，就回 false。
   - `pauseReason != .clockTapFailed`，而且 `armClockIfNeeded()` 之後 `clockArmed == true`。這樣在騰出空間、選單打開的期間，點時鐘仍然能暫時解除限制，與既有持有路徑的行為一致。
3. `MenuBarTidyOverlayRouter.makeRoomAndPress(_:)` 與 `perform` 共用 busy 旗標與 pid 檢查。它在進入時**再呼叫一次** `canMakeRoom`，因為條件可能在兩次呼叫之間改變；不成立就回 `nil`。成立才呼叫 `controller.revealAndPress`。回傳型別是 `DockActionResult?`，nil 代表「沒有走」。

### S7 — 非隱藏 App 的調度：只把真正成功的結果算成成功（F6、F7，回應 H3）
1. `DockWorkspaceLaunching` 新增 `familyPIDs: (DockRunningAppRef) -> [pid_t]`：
   - 正式實作會從 `runningApplications()` 找出以下任一種行程：bundle ID 與目標相同、bundle ID 以「目標 ID + `.`」開頭，或 `bundleURL.path` 以「目標 `appURL.path` + `/`」開頭。主 pid 排在最前面。
   - 兩個初始化器都給預設值 `{ [$0.processIdentifier] }`，所以既有測試不受影響。
2. 正式的 `pressExtrasMenuBar` 只按 frame 落在選單列裡的項目，判斷規則和 `ItemPresser.isInMenuBar` 一樣：寬、高都大於 0，最大 400×48，頂端距離螢幕上緣 8 pt 以內。沒畫出的項目不按。
3. 新增 `enum MenuBarOnlyOutcome { case shownWindow, pressed, notPressed }`，以及 `func performMenuBarOnly(_ entry: DockAppEntry) async -> MenuBarOnlyOutcome?`：
   - 只處理「App 正在跑，而且 `isMenuBarOnly` 或 accessory」的分支，其餘回 nil。
   - 流程：reopen → bringToFront → 等 300 ms → 家族中任一 pid 有螢幕視窗就回 `.shownWindow` → 否則依 `familyPIDs` 的順序呼叫 `pressExtrasMenuBar`，第一個成功的回 `.pressed` → 全部失敗回 `.notPressed`。
   - 既有的 `perform(_:)` 完全不動，所以既有測試（例如 `DockActionExecutorTests.swift:161-162`）不受影響。正式的調度只會經過 `DockCoordinator`，唯一的呼叫點是 `AppState.swift:287`。
4. 改寫 `DockCoordinator.perform(_:)`：
   ```text
   if router?.shouldHandle(entry) == true        → return await router.perform(entry)        // 隱藏中，走 S5
   if let outcome = await actionExecutor.performMenuBarOnly(entry) {
       switch outcome {
       case .shownWindow, .pressed:              → return .activated                         // 確認過才算成功
       case .notPressed:
           if let r = await router?.makeRoomAndPress(entry) { return r }                     // S5 的結果照實回傳
           return .menuBarNotDrawn                                                            // 不能騰空間，也沒開出東西
       }
   }
   return await actionExecutor.perform(entry)                                                // 沒在跑的 App：走原本的流程
   ```
   `makeRoomAndPress` 走的是 S5 的完整流程，包含最後的 fallbackOpen，所以它回 `.activated` 時，一定是真的按到了圖示或開出了視窗；其餘結果照實回傳，**不再改寫成 `.activated`**。

### S8 — 診斷 log（F8）
在 S5、S6、S7 的每個階段，用既有的 `log(_:)` 或 `DiagnosticLog.shared.write(category: "menuBarTidy")` 寫一行，欄位包括 `bundle=`、`owner=`、`ownerSource=`、`ownerPID=`、`familyCount=`、`firstPress=`、`roomFor=`、`secondPress=`、`fallback=`、`result=`、`seeded=`、`demoted=`。不要記錄視窗標題或檔名。

---

## 4. 測試

ChorusCore 用 Swift Testing。app 測試沿用各檔案原本的 `@Suite`／`@Test`。

### 4.1 ChorusCore（`swift test --package-path Packages/ChorusCore`）
`MenuBarTidyZonePolicyTests.swift` 新增：
1. `keepIfMissingKeepsMenuBarOnlyApp`
2. `keepIfMissingDoesNotProtectRegularApp`
3. `keepIfMissingStillAddsFound`
4. `iconSetAfterUnhideKeepsEvidence`
5. `seedsRunningAccessoryRootFromZeroEvidence`：用 M5 的真實路徑建立 Box 三件組與 Google Drive 的 candidates，`iconless=[]` → 結果是 `{com.box.desktop, com.google.drivefs}`。Box UI（巢狀）、Box Helper（Application Support）、FinderSync（`.appex`）都不在結果裡。
6. `seedSkipsIconlessRegularHelperAndOwn`：iconless 裡的 ID、regular App、名稱以 Helper 結尾的、自己、`com.apple.*` 都不會被補上。
7. `seedSkipsNonApplicationsPath`：`~/.grokbot/.../Grok Bot Computer Use.app` 這類路徑不會被補上。
8. `demotesOnlyWhenAgentAnswered`：`folded == nil` 時結果是空集合；`folded = []`、`found = []` 時，seeded 裡的 ID 會被降級；hidden 裡的不會。

`MenuBarAppClassifierTests.swift` 新增：
9. `boxFamilyListedFromUIChildEvidence`
10. `boxFamilyListedFromSeededRootEvidence`：iconIDs 只有 `com.box.desktop` → 列為 `.listed(.menuBarOnly)`，成員包含 ui 和 helper。
11. `boxFamilyDisappearsWithoutEvidence`：這是 #2 的回歸基準。
12. `googleDriveListedWithOwnEvidence`

### 4.2 App 測試
`MenuBarTidyControllerTests.swift`：
1. `unhideKeepsIconEvidence`（同時檢查 iconless 被移除）
2. `hideDoesNotTouchIconEvidence`
3. `fullScanKeepsAccessoryAppNotDrawn`
4. `fullScanStillDropsRegularAppNotDrawn`
5. **`zeroEvidenceRunningFamilyRecoversAfterScan`**（H1）：
   - 初始狀態：iconIDs 和 hiddenIDs 都是空的；`runningCandidatesForTesting` 放入 Box 三件組與 drivefs；`menuBarScanForTesting` 回傳 `found = []`、`folded = []`（沒有 extras，也沒有 slot）。
   - 掃描**前**：用 `MenuBarTidyListPreparation.makeSnapshot` 建立快照，確認 `.menuBarOnly` 裡沒有 Box 和 Google Drive。
   - 執行 `await refreshMenuBarIcons()`。
   - 掃描**後**：圖示紀錄包含 `com.box.desktop` 和 `com.google.drivefs`；再建一次快照，`.menuBarOnly` 裡有這兩列。
6. **`zeroEvidenceRecoveryReachesDockOverlay`**（H1，在 `DockCoordinatorMenuBarTidyRoutingTests.swift`）：
   - 用同一個 `SettingsStore` 建立 `DockCoordinator(menuBarTidySettingsStore:)`。
   - 掃描前：`catalog.reload(records:)`，records 裡有 Box 三件組（accessory）與 drivefs → `snapshot.menuBarOnly` 不包含它們。
   - 執行 controller 的 `refreshMenuBarIcons()` 後，再 reload 一次 → `menuBarOnly` 包含 `com.box.desktop` 和 `com.google.drivefs`。
7. `revealAllScanDemotesIconlessAccessory`：設 `setTemporarilyRevealed(true)`，`revealSettleDelayForTesting = .zero`，掃描回傳 `folded = []`、`found = []` → 被補上的 ID 進入 iconless，也從圖示紀錄移除；之後的一般掃描不會再補它。
8. `normalScanNeverDemotes`：條件相同，但沒有暫時顯示 → 不會降級。
9. `foundClearsIconless`
10. `revealAndPressRevealsWholeFamilyAndPressesAXOwner`
11. **`slotOnlyOwnerGetsRoomForWithWholeFamily`**（H2）：
    - 替身設定：`.initial` 階段回傳 `(com.box.desktop.ui, 1913, .slot)`；`.afterRoom` 階段回傳 `(com.box.desktop.ui, 1913, .axItems)`；`pressHandlerForTesting` 記錄收到的 item，回傳 `.finished`。
    - 預期：roomFor 那一份 allowlist 包含 `com.box.desktop.ui` **和** `com.box.desktop`；實際按到的 item 是 pid 1913、bundle `com.box.desktop.ui`；結果是 `.activated`。
12. **`noAXNoSlotFirstThenUIAppearsAfterRoom`**（H2）：
    - 替身設定：`.initial` 回傳 nil（沒有 extras，也沒有 slot）；`.afterRoom` 回傳 Box UI 的 `.axItems`。
    - 預期：roomFor 那一份 allowlist 包含整個家族；按到的是 Box UI；主行程 pid 從來沒有被按過。
13. `notDrawnAfterRoomForFallsBackToOpen`：替身回 true → `.activated`；回 false → `.menuBarNoRoom`。
14. **`canMakeRoomRespectsPauseReasons`**（H4）：用既有的 test seam 逐一設定以下狀態，每一種都要得到 `canMakeRoom == false`：停用、`isPrimaryInstance=false`、`osSupportsForTesting=false`、`privateAPIAvailableForTesting=false`、`installLocationOKForTesting=false`、`accessibilityTrustedForTesting=false`、`setTemporarilyRevealed(true)`、`clockTapOKForTesting=false`。條件全部正常而且沒有隱藏任何 App（`.nothingHiddenRunning`）時，得到 true。CapyBar 那一項沒有 seam，靠同一個 `evaluatePauseReason()` 函式涵蓋，在交接說明裡註明。
15. **`makeRoomRestoresNoAssertionAfterSuccess`**（H4）：
    - 前提：沒有隱藏任何 App，所以沒有持有限制。
    - 經 router 的 `makeRoomAndPress`，替身回 `.finished`。
    - 預期：過程中 backend 收到 roomFor allowlist；結束後 `isHoldingAssertion == false`，`restriction.allowed == nil`，也就是已經 clear。
16. **`makeRoomRestoresNoAssertionAfterFailure`**（H4）：與上一條相同，但兩次按都回 `.notDrawn`，fallback 也回 false → 結果是 `.menuBarNoRoom`，結束後限制同樣已經 clear。
17. **`temporarilyRevealedBlocksMakeRoom`**（H4）：
    - 先 `setTemporarilyRevealed(true)`，記下 backend 收到的 allowlist 數量。
    - 經 coordinator 調度一個非隱藏、而且 `.notPressed` 的 entry。
    - 預期：`makeRoomAndPress` 回 nil；backend 沒有收到新的 allowlist；結果是 `.menuBarNotDrawn`；暫時顯示的狀態維持不變。
18. **`backgroundRefreshThrottlesAfterCompletion`**（M1）：
    - 設定 `backgroundRefreshMinIntervalForTesting = .seconds(60)`，掃描替身會立即完成。
    - 第一次請求，`await` 等它完成 → `completedCount == 1`。
    - 第二次請求（已經完成，但還在 60 秒內）→ `startCount` 仍然是 1，證明這是**節流**擋下的。
    - 把間隔改成 `.zero` 再請求一次 → `startCount == 2`。
19. **`backgroundRefreshDedupesWhileRunning`**（M1）：
    - 用 `menuBarScanHandlerForTesting` 掛住一個 continuation，讓掃描停在半途。
    - 第一次請求後，`startCount == 1`。
    - 在 continuation 還沒放行時再請求一次 → `startCount` 仍然是 1，證明這是**去重**擋下的。
    - 放行之後 → `completedCount == 1`。

`DockCoordinatorMenuBarTidyRoutingTests.swift`：
20. `routesWhenOnlyUIChildHidden`
21. `nonHiddenPressedIsActivatedWithoutMakeRoom`
22. `nonHiddenWindowShownIsActivated`
23. `nonHiddenNotPressedUsesMakeRoomAndReturnsItsResult`：makeRoom 替身回 `.activated` → `.activated`；回 `.menuBarNoRoom` → **`.menuBarNoRoom`**。
24. **`nonHiddenAllFallbacksFailIsNotActivated`**（H3）：
    - 執行器：沒有視窗，`pressExtrasMenuBar` 對所有家族 pid 都回 false。
    - 情況 1，`canMakeRoom` 為 false → 結果是 `.menuBarNotDrawn`。
    - 情況 2，`canMakeRoom` 為 true，而 S5 的兩次按都是 `.notDrawn`、fallback 也回 false → 結果是 `.menuBarNoRoom`。
    - 兩種情況都要有 `result != .activated` 的斷言。
25. **`reloadCatalogDoesNotBlockOnRefresh`**（M1）：
    - 掃描替身掛住不放。
    - 呼叫 `coordinator.reloadCatalog()`。它是同步函式，能回到下一行就證明沒有被掃描阻塞。
    - 此時 `startCount == 1`、`completedCount == 0`。
    - 放行掃描後 → `completedCount == 1`。

`DockActionExecutorTests.swift`：
26. `menuBarOnlyPressesFamilyOwnerPID`
27. `menuBarOnlyNotPressedWhenNoFamilyItem`：檢查 outcome 是 `.notPressed`；舊的 `perform` 回什麼不在這條驗。
28. `menuBarOnlyWindowShownSkipsPress`
29. `performMenuBarOnlyNilForNotRunning`

`MenuBarTidySettingsTests.swift`：
30. `unhiddenMenuBarOnlyRowStaysListed`
31. **`legacyPressHandlerDefaultsOwnerToRoot`**（r3，H2）：只設 `pressHandlerForTesting`，不設 `menuBarOwnerResolverForTesting`，用的 bundle ID 和 pid 與家族無關。檢查：兩次按收到的 `item.bundleID` 和 `item.pid` 都是傳入的 root；過程中沒有呼叫 `roomForSettleForTesting`。另外，同時設定兩個替身時，以 resolver 的回傳值為準，也就是規則 1 優先於規則 2。

合計：ChorusCore 新增 12 條（§4.1），app 新增 31 條（§4.2 #1–#31；#6 寫在 `DockCoordinatorMenuBarTidyRoutingTests.swift`）。

### 4.3 指令（在 M5 上，一次只跑一個 xcodebuild；遵守 CLAUDE.md §6、§7）
```sh
{ swift test --package-path Packages/ChorusCore ; } 2>&1 | xcsift -f toon -w -E
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_menubar-app-list_DerivedData \
    -only-testing:ChorusAppTests/MenuBarTidyControllerTests \
    -only-testing:ChorusAppTests/DockCoordinatorMenuBarTidyRoutingTests \
    -only-testing:ChorusAppTests/DockActionExecutorTests \
    -only-testing:ChorusAppTests/MenuBarTidySettingsTests \
    -only-testing:ChorusAppTests/MenuBarTidyExtrasAndSettingsUITests \
    -only-testing:ChorusAppTests/DockCoordinatorTests ; } 2>&1 | xcsift -f toon -w -E
# 合併前，跑完整 app 測試：
{ xcodebuild test -scheme Chorus -destination 'platform=macOS' \
    -derivedDataPath ~/Library/Caches/DevBuild/Chorus_menubar-app-list_DerivedData ; } 2>&1 | xcsift -f toon -w -E
```
- 完整輸出導向 `.coord-evidence/`。判斷結果以 TOON 的 `status:` 為準，並附測試數量。
- 不跑 release.sh 或 package.sh，不安裝，不碰 `/Applications/Chorus.app`。

---

## 5. 驗收條件

| # | 條件 | 證據 |
|---|---|---|
| A1 | `git diff --name-only 2437b4a..<候選>` 只包含 §2 的 11 個檔案、本計畫和交接檔 | diff 輸出 |
| A2 | ChorusCore 全部通過，包含新增的 12 條；既有 `updatedIconSet*` 測試函式內容沒有變動 | xcsift 結果與測試數量；`git diff` |
| A3 | §4.2 指定的類別全部通過，包含新增的 31 條。**既有的** `revealAndPressRetriesWithRoomForWhenNotDrawn`、`revealAndPressReturnsNoRoomWhenRoomForStillNotDrawn`、`revealAndPressSkipsRoomForOutsideApplications` 也要通過，而且 `git diff 2437b4a..<候選> -- Tests/ChorusAppTests/MenuBarTidyControllerTests.swift` 只能有新增的行，不能刪改舊的行 | xcsift 結果與測試數量 |
| A4 | 解除隱藏後，App 仍在圖示紀錄與清單裡 | 4.2 #1、#30 |
| A5 | accessory App 漏掃不刪；regular App 的行為不變；一般掃描不降級 | 4.2 #3、#4、#8 |
| **A6（H1）** | **零證據、沒有 extras、也沒有 slot，但正在跑的 Box 與 Google Drive，在補掃後回到「僅選單列」清單和調度面板；補掃前兩份名單都沒有它們（前後對照）** | 4.2 #5、#6；4.1 #5、#10 |
| A6b | 只有在「暫時顯示全部」的完整版面下確認沒有圖示，被補上的 App 才會降級；之後找到圖示時會從 iconless 移除 | 4.2 #7、#9；4.1 #8 |
| **A7（H2）** | **Box UI 只有 slot、或首輪沒有任何 AX 項目時，roomFor 的 allowlist 一定包含整個家族，最後按的是 Box UI，主行程從來沒被按過** | 4.2 #10、#11、#12、#31；既有的三個 `revealAndPress*` 測試照原斷言通過（S5.3a） |
| **A8（H3）** | **非隱藏調度只有在「開出視窗」或「按到畫出的圖示」時才回 `.activated`；所有備援都失敗時，回 `.menuBarNotDrawn` 或 `.menuBarNoRoom`** | 4.2 #21–#24、#13 |
| **A9（H4）** | **新入口在每一種暫停原因、安裝位置問題、暫時顯示，以及時鐘監聽失敗時都不會動 allowlist；原本沒有持有限制時，操作成功或失敗後都會回到 clear** | 4.2 #14–#17 |
| A10（M1） | 補掃的節流與去重可以分開驗證；`reloadCatalog` 不會被掃描阻塞 | 4.2 #18、#19、#25 |
| A11 | 不改 UI：`MenuBarTidySettingsSection.swift`、`AppState.swift`、`DockCatalog.swift`、`SettingsStore.swift`、`*.xcstrings` 都不在 diff 裡 | A1 的輸出 |
| A12（需人工） | 在 M5 實機確認：Box 和 Google Drive 出現在清單與面板；選單列擠滿時，調度能叫出選單或開出視窗，或照實顯示錯誤 | **未驗證，需要 need-fi**：選單列整理要求 App 從 `/Applications` 執行，實機驗證必須安裝測試版，而本卡禁止安裝 |

---

## 6. 假設與理由

1. **列在「僅選單列」的是 accessory 列根。** M5 上 Box 與 Google Drive 的主行程都是 accessory（LSUIElement=1），假設 M1 也一樣。
2. **Fi 以前曾把 Box 與 Google Drive 設為隱藏**（推論，未確認）。F0 不依賴這個假設：不論過去發生什麼，只要它們正在跑，都能補回。
3. **F0 的補證據條件**：正在跑、accessory、位於 `/Applications` 的最上層、通過 H1–H5。依據是在 M5 實測，符合條件的行程（AdGuard、AlDente、Box、Google Drive、CodexBar、Switchbar、Tailscale、Sill）全部都有選單列圖示；沒有圖示的 accessory 行程，則都被路徑規則（巢狀、Application Support、`~/.grokbot`）或名稱規則（Helper）排除。偶爾補錯一個沒有圖示的 App 時，影響只是多出一列無害的開關，調度它也會照實回報錯誤（F7）；使用者按一次「暫時顯示全部圖示」，就會把它降級。
4. **只在「暫時顯示全部」時降級**：這時所有圖示都已解除限制，而且等了 1.5 秒讓版面穩定，MenuBarAgent 有回應，App 卻沒有 extras 也沒有 slot，這是最強的「沒有圖示」證據。一般掃描不降級，避免 #1 的誤刪再次發生。
5. **roomFor 一定併入整個家族**：圖示擁有者可能還沒發佈 AX 項目，誰是擁有者在當下不一定能判斷。把整個家族都放進 allowlist，比猜一個 pid 安全；代價是 allowlist 多出 2～3 個家族 ID，但同一個家族的其他行程本來就沒有圖示，不會佔選單列空間。
6. **錯誤訊息的取捨**：照實回報錯誤，比回一個假的 `.activated` 好。目標卡要求的「不能只跳錯」，由回報前一定先跑完的備援鏈負責：reopen 與 activate、按家族的圖示、騰出空間、最後再 reopen。
7. **不改 MenuBarTidyKit**：controller 檔頭註明這個套件不在修改範圍內，而且它已公開的 API 足夠使用。

---

## 7. 回滾（回應 M2）

- **程式**：退回 `2437b4a60539dbade88a553198bf6cc18afef564`，或對本卡的實作 commit 做 `git revert`。
- **資料：本卡只回滾程式，不回滾設定。** 候選版本執行之後，下列設定會保留它當時的結果，回到基線後也不會自動恢復：
  - `chorus.menuBarTidy.menuBarIconBundleIDs`：F0、F1 新增的 ID 會留著。另外，regular App 依照既有規則被刪掉的 ID，基線本來就可能刪掉，所以無法救回。
  - `chorus.menuBarTidy.iconlessBundleIDs`：基線完全不讀這個 key，留著也沒有任何作用。
  - `hiddenBundleIDs`、`knownBundleIDs`：寫入的語意和寫入時機都與基線相同。

  回到基線後，這些多出來的證據只會讓清單或面板多出幾列可以切換的 App，**不會**改變隱藏的結果。基線的完整掃描會依照它自己的規則，刪掉目前正在跑、卻沒畫出的 ID。
- **自動測試**用的是測試自己建立的 `SettingsStore`、`UserDefaults` suite，不會碰到使用者的 `com.hermes.Chorus`，所以測試這一層不需要回滾資料。
- **實機（A12，需要 Fi 核准才會發生）**：要求在安裝測試版之前，先執行 `defaults export com.hermes.Chorus <備份檔>`；要回到原本的資料時，先結束 Chorus，再執行 `defaults import com.hermes.Chorus <備份檔>`。這會還原**整個 domain**，不只選單列整理的 key。這段只寫成給 Fi 的步驟，本卡不執行。
- 不再建議使用 `defaults delete` 清掉單一 key，因為它也會一併刪掉不相關的舊證據（r1 的寫法已移除）。

---

## 8. 風險

| 風險 | 影響 | 緩解 |
|---|---|---|
| F0 補到沒有圖示的 accessory App | 低：清單多一列無害的開關 | 路徑與名稱規則排除；按「暫時顯示全部」會降級；調度它時照實回報錯誤 |
| reveal 與 roomFor 併入整個家族 | 低 | 只在使用者主動調度時發生，結束後一律 `reevaluate` |
| 擁有者選擇加 roomFor 的等待，最壞可能慢約 4.5 秒 | 中 | 在 detached task 中進行；設有時間上限；router 用 busy 旗標防止重入 |
| 非隱藏 App 改為照實回報錯誤 | 低到中：使用者會看到以前看不到的 OSD | 只在所有備援都失敗後才出現，而且文字是既有的 |
| 背景補掃增加 AX 流量 | 低 | 60 秒節流加上去重；需要 tidy 已啟用、AX 已授權才會跑 |
| 實機差異（瀏海、MenuBarAgent 版本） | 中 | A12 交給 need-fi；F8 的 log 可供追查 |

---

## 9. 與任務理解卡的差異

1. 「選單列沒有空間」是 Chorus 自己的 OSD，不是 macOS 的警告。
2. #1 和 #2 是同一個根因。Box 另外還有「圖示在子行程」的問題。
3. 實機驗收必須安裝測試版，所以需要 need-fi（A12）。
4. （r2）非隱藏調度在全部失敗時，現在會照實顯示既有的錯誤 OSD，不再回報「已啟用」。這對應理解卡的「不能只跳錯」：先跑完備援鏈，才報錯。

---

## 10. 給實作者的注意事項

- 開工前確認 `git rev-parse HEAD` 是本計畫（r2）的 commit，而且 `git status` 乾淨（`.coord-evidence/` 是未追蹤的證據，不屬於異常）。
- 只修改 §2 列出的檔案，不改既有測試的預期值；新的參數一律給預設值，以保持相容。
- `Localizable.xcstrings` 如果被自動修改，提交前用 `git checkout` 還原。
- commit 使用雙語 conventional commit。不 push、不開 PR、不合併、不跑 release.sh 或 package.sh、不安裝。

---

## 11. r2 修訂對照（第一輪審查）

| 審查 | 修訂位置 | 摘要 |
|---|---|---|
| H1 零證據無法補回 | F0；S3.1–S3.5；4.1 #5–#8、#10；4.2 #5–#9；A6、A6b | 新增「正在跑的 accessory 列根」作為證據來源；只在「暫時顯示全部」時降級；用前後對照驗證兩份名單 |
| H2 slot 有、AX 沒有時打錯行程 | F5；S5.3、S5.5；4.2 #10–#12；A7 | 擁有者依 AX → slot → nil 選擇，不再退回主行程；roomFor allowlist 一定併入整個家族；騰出空間後，對全家族重新找擁有者 |
| H3 全部失敗仍回報 `.activated` | F7；S7.3–S7.4；S5.7；4.2 #13、#21–#24；A8 | 只有開出視窗或按到圖示才算成功；全部失敗時回 `.menuBarNotDrawn` 或 `.menuBarNoRoom` |
| H4 新入口繞過暫停條件、沒有還原 | F6；S6.2–S6.3；S5.8；4.2 #14–#17；A9 | 條件改為 `evaluatePauseReason() ∈ {.none, .nothingHiddenRunning}` 加上時鐘監聽；進入時再檢查一次；結束時無條件 `reevaluate` |
| M1 節流測法 | S4.1；4.2 #18、#19、#25；A10 | 分開「已完成」與「已開始」的計數；用掛住的掃描分別證明去重與不阻塞 |
| H2 第 2 輪（r3）：新的擁有者解析會讓兩個既有測試按不到 | S5.3a；4.2 #31；A3、A7 | 擁有者解析的三條互斥規則：有 resolver 替身就用替身；只有 press 替身的舊測試，root 就是擁有者；兩者都沒有才走正式的 AX → slot。三個既有測試不必修改，原斷言逐條推導成立；允許修改的檔案清單不變 |
| M2 資料回滾 | §7 | 明確寫出只回滾程式、各 key 的去留、測試已隔離，以及實機用 export／import 備份整個 domain |
