# Dock 設定切頁延遲實作計畫

**目標**　切到 Dock 分頁時，快捷鍵疊層與 Dock 預覽應迅速出現並可操作。選單列整理在分頁出現後更新，保留原有清單、操作、權限提示與外觀。

**架構**　選單列整理的 AX 掃描和 App 清單各有可取消的頁面工作。保留背景 AX 掃描，切開主執行緒上的 App 解析，並讓各列直接讀取已算好的家族成員。Dock 疊層的自動權限檢查在進頁後更新狀態。

**技術與依據**　Swift 6、SwiftUI、AppKit、ApplicationServices、ChorusCore 的 `MenuBarAppClassifier` 和現有 `MenuBarScanner`。以 REQ-20261204-1 任務理解卡、`AGENTS.md`、下列基線的程式及測試為準。Fi 試用候選版時切到 Dock 約停 2–3 秒，也在既有正式版遇到。此修正接在尚未合併的 `idle-budget` 線，風險 L1。

## 範圍、基線與回滾

- 分支 `gixiphy/idle-budget`，產品基線 `5bf03289de23aecca30f89f68381f1ac7f228613`。實作從含本計畫的 commit 接續。先用 `git merge-base --is-ancestor 5bf03289de23aecca30f89f68381f1ac7f228613 HEAD` 及 `git diff --name-only 5bf03289de23aecca30f89f68381f1ac7f228613..HEAD` 核對；上游已有產品差異時先讓協調者釐清。
- 權限到本機 commit 與受控驗證。發版、修改系統設定、安裝或註冊 helper、push、PR、merge 另依現行授權。範圍限 Dock 設定首屏與列表更新。沿用原 idle CPU／MEM 交件與閘門，這波驗證只看該頁的延遲和行為。維持原版面、字串、識別碼、macOS 版本判定，以及快捷鍵、持久化設定、AX 掃描策略和隱藏政策。`Localizable.xcstrings` 留給 A02，本計畫無字串改動。維持 `AGENTS.md` 的 helper 和 Release 安全界線。
- 產品變更做成一個獨立 commit。若延遲不改善或功能回歸，以 `git revert <Dock 修正的完整 SHA>` 回到基線產品內容，保留原 idle-budget 歷史及計畫 commit。沒有資料格式遷移。受控試用若改過應用程式偏好，由操作者依測試前保存的隔離測試 profile 還原，只回復本輪動過的測試設定。

## 檔案

| 檔案 | 改動 |
| --- | --- |
| `Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift` | 頁面範圍 AX 狀態與可取消的清單快照。切片解析 App，列的綁定讀已算出的家族成員。保留 `MenuBarTidyAppEntry` 供其他呼叫者使用。 |
| `Chorus/MenuBarTidy/MenuBarTidyController.swift` | 重用既有家族歸屬規則。簡化全量掃描的 PID 準備，避免取消後寫入掃描結果。保留既有的 App 啟動掃描及暫時顯示路徑。 |
| `Chorus/UI/DockOverlaySettingsSection.swift` | 讓 override-aware 的初始畫面及可見期間的自動權限檢查使用快照。保留正式的手動重查控制項。 |
| `Tests/ChorusAppTests/MenuBarTidyExtrasAndSettingsUITests.swift` | 沿用 scan、家族及 UI 測試夾具，補回歸案例。只允許把 `statusItemToggleRemovedFeatureStaysInDockSettings` 的 `active.contains("isFamilyHidden")` 改為驗證新的綁定讀取路徑，其餘既有斷言維持。 |
| `Tests/ChorusAppTests/DockOverlaySettingsSectionTests.swift` | 沿用實際掛載畫面、render probe 和權限 override，補自動及手動重查的回歸案例。 |

`Chorus/UI/DockSettingsView.swift` 和 `Chorus/UI/SettingsView.swift` 是確認正常入口用的讀取檔。清單、權限與掃描所需的測試接縫放在上述檔案內，真機的 Release 不加入測試開關。驗收 diff 另外預期包含此計畫檔。

## 步驟

### 1. 量基線，確認是哪一段佔用主執行緒

- [ ] 以「開設定的一般分頁 → 點 Dock」重現；另跑 Dock 選單直接開設定。先記錄 Fi 重現時的 OS、Tidy 開關及 AX 狀態。取得可重現的基線後，用 Instruments Time Profiler 主執行緒 stack 和錄影分辨點擊至首屏、首屏可操作至清單穩定。使用下方測試矩陣，記錄熱／冷樣本。
- [ ] 分別看 `refreshMenuBarIcons()` 準備 PID、`recomputeZoned()`／`buildEntries()`、`MenuBarTidyAppEntry.init`、列綁定的 `isFamilyHidden`／`relatedBundleIDs`、兩處 `AXIsProcessTrusted()`、以及 `DockOverlayLayout`。基線的 `MenuBarScanner.scan` 已在 `Task.detached`，其總耗時不能直接當成主執行緒停住的時間。基線每列 getter 可重做整批 metadata 和分類，這是從靜態程式發現的另一個嫌疑。若能重現但 trace 指向白名單外的程式，回報證據交協調者更新計畫。

### 2. 先補能抓到回歸的測試

- [ ] `preparedRowsKeepFamilyHiddenSemantics` 使用既有 `familyMembersForTesting` 建 fixture，涵蓋 P1 合成父列、H4 子 app、同名家族，以及無路徑的獨立 app。驗證新列表成員集合與既有 `relatedBundleIDs(for:)` 等價，當只隱藏子 app 時父列顯示已隱藏，解除時以既有 `setHidden` 寫回原範圍。以同一 fixture 呼叫列的 getter 多次，確認取得 metadata／分類的次數只隨快照建立增長。
- [ ] `cancelledRefreshDoesNotWriteIconEvidence` 用可暫停後交回結果的 scan 注入，從開啟且已授權狀態起掃描。取消 task 或停用功能後放回結果，驗證原 `menuBarTidyMenuBarIconBundleIDs` 與 hidden IDs 等值。加一個有效空結果和已有相同證據的案例，分別保留原政策和略過等值寫入。沿用 `lastScanRequestForTesting` 檢查全量／單 App 範圍。
- [ ] `automaticPermissionRefreshHonorsOverride` 用既有 hosting fixture，驗證主畫面子控制及 override 初值正確、override 路徑的 `realAccessibilityReadCount` 維持 0、可見期間權限改變後提示更新。用正式 `重新檢查權限` 按鈕驗證重查仍更新 `lastPermissionDecision` 及輸入監控提示。沿用 `DockOverlaySettingsEffectTests` 的相關行為覆蓋。
- [ ] 先跑對應的 focused suite，記下可編譯案例的預期失敗。需要新介面的測試與最小接縫在同一開發循環完成。

### 3. 讓選單列整理在分頁出現後更新

- [ ] 將 view 中的 AX 計算屬性換成 `@State` 的最近結果。使用 view-scoped `.task(id:)` 在支援且啟用時做首次檢查，並用 `NSApplication.didBecomeActiveNotification` 在應用程式重新成為 active 時重查，覆蓋從系統設定切回的路徑。合併到同一 task 的更新鍵，避免初次進頁及 activation 各啟動一次全量掃描。純 `AXIsProcessTrusted()` 放背景，只傳回 `Bool`；使用 controller 既有測試 override 時直接用測試值。未知權限期間暫緩顯示已授權或等待提示，結果回來沿用現有 UI。未授權仍呈現從既有紀錄推得的清單。
- [ ] 首次掃描與清單工作進入後先用可取消的 `Task.sleep(for: .milliseconds(50))` 讓首屏排入渲染並吸收快速進出；以錄影和 trace 驗證效果。清單使用現有 `ZonedKey` 的 enabled、hidden、known、scanned、icon 記錄捕捉輸入，並檢查 macOS 支援情形。停用時不解析 App，清空清單。逐 App 的 AppKit 解析留在 MainActor：每批最多 4 個、處理到 8 ms 即結束當批（單一系統呼叫無法切斷），批間正時間暫停並檢查取消。同步更新 UI 前比對捕捉的鍵與目前值，避免快速換頁、停用／重開或新掃描結果覆蓋較新的狀態。保留同一次可見期間的上一份有效快照至新結果提交，離開分頁及關窗時取消。實測確認工具列切走時 `.task` 確實取消，若 TabView 保留該內容的 task，就在 Dock 分頁用 `settingsSelectedTab` 作啟停條件。
- [ ] 保留既有 family 規則並抽出共用的成員計算，讓 `relatedBundleIDs(for:)`、`setHidden` 和頁面快照共同使用。在 controller 新增 `relatedBundleIDs(for bundleID: String, members: [FamilyMember], verdicts: [String: MenuBarAppVerdict]) -> Set<String>` 共用既有比對條件。清單從該次已解析的 App 建 `FamilyMember` 與 verdict，推導每列成員集合。原流程會把當前列 ID union 進 pool；若列是 P1 合成父列且不在原 pool，先沿用普通 resolver 補入此父列，再為該列重算 verdict，保留現行家族規則。保存 `zoned` 和 `[String: Set<String>]` 在同一份快照，分類、家族去重、排序、App 名稱與圖示維持原邏輯。列的 getter 只讀成員集合與最新 hidden IDs 是否交集，setter 仍用 `setHidden`；別的呼叫者繼續用原 API。
- [ ] View 取得 AX 已授權才發起首次全掃描，回到 App 時若權限剛轉為已授權則補掃。`refreshMenuBarIcons(only:)` 的全量分支由一次 running app 快照取有效 PID 與 bundle ID，按既有 pool 和排除規則建立有序清單；保留 `scannedBundleIDs` 的更新及單 App 掃描行為。跨背景邊界只傳掃描資料及 Sendable 結果。先檢查取消，再開始掃描；掃描返回後在 MainActor 檢查 `Task.isCancelled` 和功能仍啟用才處理結果。已進入同步 AX 呼叫的 worker 可完成，舊 UI task 不接收結果。保留既有 nil／folded 語意，以比較略過等值的 UserDefaults 寫入。

### 4. 將 Dock 疊層的自動權限讀取移出首屏

- [ ] 初始 `@State` 只讀 `accessibilityTrustedOverride`，正式狀態在首次自動檢查後填入。權限快照未知時，暫緩依 AX 結果才成立的提示。疊層啟用且快捷鍵需要 AX 或 tap 建立失敗時，在首次掛載後檢查，沿用每 3 秒的可見期輪詢。以 enabled、hotkey 和 tap failure 為 task key，切換鍵種、停用或離開時取消。自動檢查先讀 override，再以背景只讀的 AX 查詢取得 `Bool`。回 MainActor 確認 task 仍有效且本次檢查開始後沒有手動重查，再依最新輸入套用 `DockOverlayPermissionPolicy.decide`，狀態等值時略過寫入。手動重查沿用正式按鈕及 override-aware 行為，和自動路徑共用套用結果的邏輯。
- [ ] 跑 focused suite、完整驗證及受控 smoke。比對兩版 trace，確認首屏與清單載入期間都可操作。若單次 metadata 讀取仍造成長 stall，先帶前後 stack 證據回報；留在目前檔案範圍內請協調者審查下一個取捨。驗證後只提交白名單產品檔。

### 驗收退回步驟 6：修正掃描 task 自我取消（L1）

依原計畫 `0c6e1c26b1392b02a9f89f4c10beeec0ee624250` 與 `.coord-evidence/acceptance-dock-lag.md`（SHA-256 `750f08abd976ed8586e5a457f46e88d63772755105e2628eb47465d83d8c174e`）。產品比較基線仍是 `5bf03289de23aecca30f89f68381f1ac7f228613`。從驗收退回的候選 `0c58bc77c0520f1dfdb7d9f9afdb6ffeff6121ea` 接續，在本補充計畫之後提交單一修正 commit。若需回滾，revert 該修正 commit 即可恢復原候選的產品內容。

沿用「檔案」一節的五檔白名單。本輪只需修改 `Chorus/MenuBarTidy/MenuBarTidySettingsSection.swift` 與 `Tests/ChorusAppTests/MenuBarTidyExtrasAndSettingsUITests.swift`，保留既有測試斷言。權限到本機 commit 及原計畫授權的驗證。

- [ ] **HIGH，先補掛載回歸測試。** 在 `MenuBarTidyExtrasAndSettingsUITests` 加入 `hostedTidySectionWritesIconsOnFirstEntry` 及 `hostedTidySectionWritesIconsWhenAccessibilityBecomesTrusted`。在 macOS 27+ 以隔離的 `AppState` 將 `Form { MenuBarTidySettingsSection() }.environment(state)` 掛到 `NSHostingView` 與測試視窗，結束時關窗。使用 `.dock`、Tidy 啟用、已知且執行中的 `com.example.a` 和空的 `menuBarTidyMenuBarIconBundleIDs`。以 `accessibilityTrustedForTesting` 控制權限，並用 `menuBarScanHandlerForTesting` 暫停掃描，讓掛載的 view 有機會套用權限更新後，再放回 `found: ["com.example.a"], folded: []`。以有期限的等待確認 view 更新和結果寫入，避免只靠固定等待。
  - 首次進頁從未知權限讀到 `true`，掃描回傳後，圖示 ID 必須寫為 `["com.example.a"]`。
  - 補掃在同一個掛載畫面先等到未授權提示出現，確認未起掃描且圖示 ID 仍為空，再將 override 改為 `true` 並送出 `NSApplication.didBecomeActiveNotification`。掃描回傳後，圖示 ID 必須寫為 `["com.example.a"]`。兩個案例都走 view 的 `.task(id:)`，並在修改 key 前各跑一次，確認失敗原因為掃描結果未寫入。
- [ ] **HIGH，修正 `ScanKey`。** 從 `ScanKey` 及其建構式移除 `axTrusted`，只保留 `enabled`、`selectedTab`、`activationEpoch`。保留 `runAccessibilityAndScan(controller:)` 的權限快照及首次／補掃判斷。寫入 `accessibilityTrusted` 時掃描 key 維持穩定，讓已進行的 `refreshMenuBarIcons()` 提交有效結果。保留切頁、關窗、停用等生命週期取消，以及 controller 對取消或停用後結果的防護。
- [ ] **LOW，修正 `ZonedKey`。** 從 `ZonedKey` 和 `zonedKey` 的建構式移除未被 `recomputeZonedAsync()` 使用的 `axTrusted`，讓權限提示更新時清單工作繼續執行。保留其餘 key 欄位及快照寫入前的比對。
- **LOW，follow-up。** `preparedRowsKeepFamilyHiddenSemantics` 的 P1 合成父列 fixture 留待後續。補測時讓父列 ID 缺席原始 pool、子 app 帶有 `enclosingApp`，確認實際走合成父列分支，並驗證快照家族成員、隱藏與恢復。原計畫的真機家族操作驗收仍適用。
- [ ] **重跑與交件。** 依下節指令，在指定 Apple Silicon Mac 用修正候選 SHA 的獨立 DerivedData／SPM scratch 跑三個既有 focused suites（`MenuBarTidyExtrasAndSettingsUITests` 含上述兩個掛載案例、`DockOverlaySettingsSectionTests`、`DockSettingsEffectTests`）、ChorusCore、Release build，以及原計畫的完整 App 測試。每個命令將 stdout/stderr 併流，經 `tee` 保留原始 log，再接 `xcsift -f toon -w -E` 保存摘要。使用 `pipefail` 並記錄各段退出碼，保留原始命令、測試數、SHA 和 log SHA-256。兩個掛載案例須在 macOS 27+ 實際執行通過，原 focused 與 Core 須全過，Release 須 exit 0。完整 App 測試若重現 `SystemMonitor` SIGSEGV，照實記錄並由驗收者比對既有證據。檢查修正 commit 只含本輪兩個檔案，產品基線到候選的累積 diff 只含原計畫檔及五檔白名單。提交後交獨立驗收，再按原計畫取得真機 Time Profiler 與 Fi smoke 證據。

## 測試

### 自動化與建置

使用已派定的 Apple Silicon Mac，基線與候選各自輸出到 `.coord-evidence/dock-settings-tab-lag/<完整 SHA>/`，不提交證據。以下在 worktree 根執行，缺專案時先跑 `xcodegen generate`。對基線與候選使用各自的 DerivedData；現有測試的預期如需範圍外調整，先交協調者修計畫。

```sh
CHORUS_DOCK_SHA=$(git rev-parse HEAD)
CHORUS_DOCK_CACHE="$HOME/Library/Caches/DevBuild/Chorus_idle-budget_Dock_$CHORUS_DOCK_SHA"
CHORUS_DOCK_EVIDENCE=".coord-evidence/dock-settings-tab-lag/$CHORUS_DOCK_SHA"
mkdir -p "$CHORUS_DOCK_EVIDENCE"
xcodebuild test -scheme Chorus -derivedDataPath "$CHORUS_DOCK_CACHE" \
  -only-testing:ChorusAppTests/MenuBarTidyExtrasAndSettingsUITests \
  -only-testing:ChorusAppTests/DockOverlaySettingsSectionTests \
  -only-testing:ChorusAppTests/DockSettingsEffectTests > "$CHORUS_DOCK_EVIDENCE/focused.log" 2>&1
xcodebuild test -scheme Chorus -derivedDataPath "$CHORUS_DOCK_CACHE" \
  > "$CHORUS_DOCK_EVIDENCE/app-test.log" 2>&1
swift test --package-path Packages/ChorusCore --scratch-path "${CHORUS_DOCK_CACHE}_SPM" \
  > "$CHORUS_DOCK_EVIDENCE/core-test.log" 2>&1
xcodebuild build -scheme Chorus -configuration Release -derivedDataPath "$CHORUS_DOCK_CACHE" \
  > "$CHORUS_DOCK_EVIDENCE/release-build.log" 2>&1
```

每條跑完即記錄真實 exit code、測試數量、機器與 macOS/Xcode 版本、展開後的命令、log 路徑和 `shasum -a 256`。完整重驗由不同於實作者的人執行。macOS 建置在指定 Mac 跑，box 專用 Linux test-gate 不適用。候選的 `verify.command` 記完整 App 測試實際命令，Core 測試和 Release build 各附證據。送 Fi 試用前由協調者照 §9 用 `check-sha-evidence.sh` 對帳；逾時、未跑與環境不符按實記錄。

### 真機延遲與功能 smoke

- 在獲核准的測試 Mac／隔離測試 profile 順序跑兩版 Release，一次只啟動一版。兩版使用相同 macOS、桌面 session、顯示器、相同的已安裝／執行中 App、同一套 Dock 偏好、同等的 AX 與 Tidy 條件。現有安裝位置或簽章前提無法滿足時只回報診斷結果。涉及 TCC 或安裝的操作由 Fi 或獲核准的驗證者人工完成。
- 主情境用能重現的 profile，含 macOS 27+、Tidy 啟用與 AX 已授權的一組。每版錄 5 次冷切（每次啟動後第一次由「一般」點 Dock）、10 次暖切（在同一設定視窗內來回）；另外錄一次 Dock 入口直接開啟。用同一種含點擊標記或按鍵可見的至少 30 fps 錄影。從輸入至 Dock「快捷鍵疊層／對應預覽」完整顯示記首屏延遲；另錄冷、暖各至少一次，首屏出現後立即操作 Dock 預覽或切回「一般」，驗證後台工作期間能回應。用獨立的 Time Profiler trace 佐證原因，錄影和 profiler 的樣本分開記。
- 再跑 Tidy 關、macOS 26 的不支援狀態、macOS 27+ 上 AX 拒絕及人工授權返回、使用 `fn` 的疊層快捷鍵與不需 AX 的一般快捷鍵。核對重新檢查、輸入監控提示、熱鍵預覽、重新讀取 Dock。AX 回傳 nil、folded 探測逾時時用現有注入和真機可重現條件確認舊證據的保留規則，頁面仍能操作。
- 至少一輪掃描未返回就切到其他分頁、關設定重開、Tidy 關再開；有正在啟動的 App 時驗證單 App 掃描及現有暫時顯示／恢復隱藏。保留錄影、樣本 CSV（版、SHA、條件、起迄影格、ms）、設定輪廓和 trace。沒有等價條件的案例標未確認，並留下待補的具體條件。

## 驗收條件

- [ ] 相同真機條件下基線可重現原延遲；候選主情境冷切／暖切各組的首屏中位數 ≤250 ms、最慢 ≤500 ms，另一路 Dock 正常入口正常開啟。整理清單更新期間 UI 可操作，並附 trace 證明原主執行緒長段已消除。記錄首屏與列表完成各自的時間。
- [ ] 穩定後清單的分區、排序、名稱、圖示、開關與同一基線資料相符。隱藏／恢復可操作，包含合成父列、子 App 與同名家族，設好後重開設定仍正確。
- [ ] Tidy 關閉或 OS 不支援時不啟動該頁的 AX 掃描與 App 清單解析。未授權、授權後切回、掃描取消／部分結果均有對應證據。切頁／關窗及快速停用後沒有舊快照或過期掃描寫回，暫時顯示及 App 啟動掃描仍按現行規則運作。
- [ ] 疊層原快捷鍵、預覽、權限提示、手動重查、Dock reload 均正常。候選含完整 App 和 Core 測試數量、Release build exit 0、smoke 證據，且 `git diff --name-only 5bf03289de23aecca30f89f68381f1ac7f228613..<候選SHA>` 只含計畫及白名單。由不同家的驗收者獨立驗一輪，再交 Fi 試切頁、看清單更新並試一個開關、試疊層預覽或快捷鍵。

## 假設與待確認

- 首屏 ≤250 ms 中位數／≤500 ms 最慢、50 ms 的可取消起始延遲與 AppKit 批次上限是本計畫的起始值，Fi 的具體數字門檻未確認。用同條件前後證據與 Fi 體感驗證取捨。
- 靜態已確認 AX 掃描本體在背景，而清單 AppKit 解析與每列家族判定在主執行緒。Fi 重現時的 OS、Tidy／AX 條件及各段耗時未確認，步驟 1 記錄。正式版的口述重現不作為候選與基線的量測資料。
- 授權提示需要等待首次 AX 結果，清單可在首屏之後到達。使用者見到的穩定畫面、文字與工作方式依原版。這是效能修正，沒有介面設計圖。
