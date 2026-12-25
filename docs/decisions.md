# Chorus 闔蓋防睡：重大決策紀錄

來源：`docs/plans/keepawake-approvals.md` §D。  
Fi 於 **2026-10-12 19:22（台北）** 核准 A1–A8，採納 Opus 與 Codex 的建議。  
原話：「A1–A8 照 Opus 和 Codex 的建議；接受當掉時手動還原的風險，README 寫上還原指令；用 M1 做闔蓋測試，但硬斷電測試先不做」。

> 注意：本 repo 的 `docs/` 被 `.gitignore` 忽略（見 A7），本檔只留本機，不進 git。

---

## A1 — 特權輔助程序（SMAppService.daemon）

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 核准以 `SMAppService.daemon` 安裝 root LaunchDaemon（`ChorusPowerHelper`）。`protocolVersion` 不符時自動 unregister／register；但 `holderCount>0` 或 restore 失敗時**阻止並提示**（保守）。安裝／註冊到任何 Mac 前仍須逐次詢問 Fi。 |
| **考慮過的替代方案** | (a) `sudoers.d`：沒有當機還原、安裝體驗差；(b) 不做闔蓋防睡，只提示使用 clamshell 條件。 |
| **理由** | 這是唯一能在當機後盡量自動還原的做法（Opus／Codex 建議）。 |
| **接受的風險** | helper 當掉、BTM 停用或 binary 被移除時，可能留下 `SleepDisabled=1`；以 README 手動還原指令補救。產品文案**不得**宣稱「一定還原」。 |

---

## A2 — 以 root 執行 `pmset -a disablesleep`

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 使用 `pmset -a`（全機）。外部殘留（非 Chorus 設的 SleepDisabled=1）：只提示＋手動指令，**不**自動覆寫。持有期間遇外部改 0：**釋放並提示**，不重寫競爭。`overrideForeign` 不做。執行 `sudo pmset` 前仍須逐次詢問 Fi。 |
| **考慮過的替代方案** | (a) 改用 `-b`（電池 profile，作用範圍未確認）；(b) 啟動時自動覆寫 foreign（與「外部值不碰／XPC 只有兩方法」衝突，需另開 spec）。 |
| **理由** | `-a` 是社群唯一有實測的做法；不碰 foreign 維持既定安全界線（Opus／Codex 建議）。 |
| **接受的風險** | 影響全機、所有使用者，且可能跨過電池保護；無法完全辨識 ownership；與其他闔蓋工具並用時可能互相干擾。 |

---

## A3 — 電池、溫度與時限預設值

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 總開關預設關；電池闔蓋底線 30%；thermal `.serious` 解除；最長 3 小時（AC 也套用）；helper 硬底線 critical／電池 <10%；Orca `permission` 算工作中；Grok Bot 預設否；通知 30 分鐘一次；無蓋機型**隱藏且禁止 arm**（含已存設定與自動化）；租約 TTL 600 s（30–3600，最多 32）。App restart／wake 不重置闔蓋時限（deadline 持久化）；電源／電量／thermal 未知時拒絕新 acquire 並解除（保守）。解除延遲上界以 M-16 實測後填入。 |
| **考慮過的替代方案** | 電池底線 40%／50%；時限 2h 或 4h；無蓋機型只防一般睡眠；Orca permission 預設不算工作中。 |
| **理由** | 在續航與長任務之間取折衷，並對未知狀態採保守拒絕（Opus／Codex 建議）。 |
| **接受的風險** | 解除有取樣延遲；permission 算工作中時，使用者不在也可能醒到時限；無蓋機若誤觸自動化需靠「禁止 arm」擋下。 |

---

## A4 — 偵測行為變更

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 新來源（Orca、桌面 App、租約、Grok Bot）也影響既有 IOPMAssertion。wire 分別提供 `assertionEffective`／`lidEffective`。離開 Agent 模式、停用 automation、token rotation 時**立即清除**租約、不延長 grace。Claude Team ID 未確認時**停用桌面 Claude 來源**。Orca permission 遮蔽問題等 R01 結果再定，暫以 worktree status 為準。 |
| **考慮過的替代方案** | 新來源只影響闔蓋防睡、不影響一般 assertion；租約保留至 TTL／給 grace；Claude 來源以路徑降級繼續使用。 |
| **理由** | 行為一致；wire 分開可避免 lidGuardOff 與 assertion active 矛盾；停止接收時不延長較保守（Opus／Codex 建議）。 |
| **接受的風險** | 闔蓋選項關著時，Orca working 仍可能擋住開蓋閒置睡眠；Claude 來源暫時不可用；permission 與 working terminal 的優先序可能漏判或遮住狀態。 |

---

## A5 — 不修改 Orca hook／設定

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 本輪**不**修改 Orca 的 hook、設定或 runtime DB。Orca 來源只用唯讀的 `orca worktree ps --json`。日後若要做 hook 整合，另開 spec。 |
| **考慮過的替代方案** | 在 Orca agent hooks 於 working／done 時呼叫 `chorus keepawake hold/release`，免輪詢。 |
| **理由** | 縮小本輪攻擊面與還原成本；輪詢已足夠驗證產品行為（Opus／Codex 建議）。 |
| **接受的風險** | 依賴輪詢，狀態可能有短暫延遲；CLI 缺失時需退回行程偵測（僅在可實測時）。 |

---

## A6 — 簽章、公證與 entitlements

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 可修改 `package.sh`／`project.yml`。Release helper **只接受 Developer ID、排除 get-task-allow**（保守），Debug 另行要求。建置、簽章、公證、安裝**分開核准**；公證與安裝本輪不做。App 與 helper 都不新增受限 entitlement。 |
| **考慮過的替代方案** | Release 也接受同 Team＋identifier 的 Apple Development client（利於開發互通）；一次核准整條 package／公證／安裝流程。 |
| **理由** | 正式 helper 簽章要求更嚴；拆步核准避免「只驗證」被當成全部已准（Opus／Codex 建議）。 |
| **接受的風險** | Debug／Release 驗證路徑分叉，建置腳本更複雜；本輪未公證，分發僅限受控本機。 |

---

## A7 — Git：push、PR、merge

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 單一 feature branch `gixiphy/chorus-keepawake`；本機 commit 允許。**push／PR／merge／release 都須 Fi 逐次核准。** `AGENTS.md` 納入追蹤；`docs/` 維持 ignored、只留本機。 |
| **考慮過的替代方案** | 每任務子分支／每任務一 PR；例外追蹤 `docs/spec.md`；允許 agent 在 review 後自行開 PR。 |
| **理由** | 特權與電源相關變更必須由 Fi 把關；內部規劃文件不必進公開 repo（Opus／Codex 建議）。 |
| **接受的風險** | `docs/`（含本檔與 spec）不會進 remote，換機或清 worktree 時需自行同步本機副本。 |

---

## A8 — Ledger、README 還原指令與測試硬體

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-12 19:22（台北） |
| **決策** | 移除 helper 時**保留** ledger。corrupt／missing ledger 且 SleepDisabled=1：保持原值、停止新 acquire、提示手動還原。README（中英）公開 `sudo pmset -a disablesleep 0` 疑難排解。闔蓋實測用 **MacBook Pro M1**（Orca env `mac-m1`）；**M-9a 硬斷電測試跳過**。M1 與 M5 共用 iCloud repo 時，不可同時在兩台開 Chorus worktree。 |
| **考慮過的替代方案** | 移除時刪掉 ledger；corrupt 時另設自動 recovery；硬斷電用可犧牲的 MacBook 實測。 |
| **理由** | ledger 很小、無副作用；硬斷電有資料毀損風險，本輪不做（Opus／Codex 建議＋Fi 原話）。 |
| **接受的風險** | 無法證明 ownership 時只能人工復原；硬斷電路徑未經實機驗證；雙機同開 worktree 有 git 衝突風險（靠流程約束）。 |

---

## D-2026-10-13 — 特權相關 PR 雙審

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-13（台北） |
| **決策** | 凡會動到**特權 helper**或 **`sudo pmset`** 的變更，開 PR **之前**須由 **Claude 與 Codex 各審一次**。push／開 PR／merge 仍須 **Fi 每次核准**（延續 A7）。 |
| **考慮過的替代方案** | 只由一家審；審完後允許 agent 自動開 PR／merge。 |
| **理由** | 特權與電源控制屬高風險；雙審可降低漏看；最終合併權仍留給 Fi（Fi 經 Ayame 於 2026-10-13 同意）。 |
| **接受的風險** | 多一輪審查會多花額度與時間；兩家意見不一致時仍須交 Fi 決定。 |

---

## D-2026-10-13b — 螢幕長亮合併「有 agent 在工作時」與「高負載時」

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-13（台北） |
| **決策** | 兩個選項合併成「有 agent 工作或高負載時」，條件是 agent busy **OR** 負載 busy。計畫 `docs/plans/keepawake-merge-agent-load.md` §7 的五題都照建議：**Q1** 持有期間一律擋螢幕＋系統待機（Agent 語意，不看「連系統待機一起擋」開關）；**Q2** 負載**不**觸發闔蓋不睡，Lid Guard 的 busy 只看 agent 來源；**Q3** 閒置熄屏在整個合併模式都適用，不分觸發來源；**Q4** 新模式沿用 `keepAwakeAgentMode`，**隨備份跨機搬**（portable），legacy `keepAwakeSystemLoadMode` 在 restore 時吸收；**Q5** 本次不提供只開單一偵測，合併模式一律 OR。 |
| **考慮過的替代方案** | Q1：依觸發來源分別決定，或一律看開關；Q2：負載也觸發 SleepDisabled（要改 spec §1.3 並雙審）；Q3：只在 agent 觸發時熄屏；Q4：新模式改成綁機；Q5：加「高負載也算」開關，讓舊 Agent 使用者升級後行為不變。 |
| **理由** | 規則最簡單，assertion 與 Lid／helper 路徑的程式都不用改，符合 spec §1.3，也不必走 D-2026-10-13 雙審（仍建議 Codex 審一輪）。Agent 設定原本就是「這個人怎麼跑 agent」，所以可攜（Fi 核准）。 |
| **接受的風險** | 原「高負載」使用者如果關著系統待機開關，現在會多擋系統待機；原 Agent 使用者升級後，高負載也會讓螢幕常亮，並多出每 5 秒一次的負載取樣（耗電影響未確認），要在升級說明中註明；原本只用負載模式的人匯入到另一台 Mac 時，那台也會開啟新模式。 |

---

## D-2026-10-13c — build 139：XPC 回呼 MainActor crash

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-13 21:05（台北）；公證更正 21:19 |
| **決策** | Fi 核准 **build 139**：修 App 端 XPC 回呼的 MainActor 隔離 crash（`RealPowerHelperXPCProxy`／`PowerHelperClient` 的 error／reply／invalidation／interruption handlers）。此即 **M1 上 b138 一啟動就 crash** 的根因。不動 helper 本體、pmset、`ChorusPowerHelperXPC`；Debug-only test seam 不得進 Release。**流程**：Opus 寫計畫 → Cursor 實作 → **Claude＋Codex 雙審**（延續 D-2026-10-13）→ 再請 Fi 准 push／PR／merge。**Developer ID 簽名＋公證（chorus profile）並 staple**（Fi **21:19** 同意）；**不 push、不發布**。push／PR／merge／對外發布仍須 Fi 逐次核准（A7／A6）。 |
| **考慮過的替代方案** | (a) 拿掉 `@MainActor` 整顆 proxy（變更面更大）；(b) 只 hop 不改回呼型別（C8-1 已證明 hop 寫在 closure 內、prologue 仍會 trap）；(c) 簽名但不公證（21:05 初版；21:19 改為可公證）。 |
| **理由** | M1 實機：b138 啟動即 `EXC_BREAKPOINT`（`_dispatch_assert_queue_fail` ← `swift_task_isCurrentExecutor` ← NSXPC 背景 queue 呼叫 MainActor 隔離 closure）。修回呼隔離後才能繼續驗證闔蓋不睡；本機驗證可用公證＋staple，但仍不進 remote。 |
| **接受的風險** | 動到 helper client 的 reply／逾時／連線事件語意；靠雙審、自動化測試與手動 M1–M3 控管。公證後仍不 push／不發布，避免未審完的變更進公開分發。 |

---

## D-2026-10-14 — Keepawake 效能與閒置熄屏修正

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-14（台北） |
| **決策** | Fi 核准 keepawake 效能／熄屏修正計畫（`docs/plans/2026-10-14-keepawake-perf-idleblank-plan.md`）的決策 **1–6**：**(1)** 閒置熄屏維持預設**關閉＋5 分鐘**、**保留 3 分鐘選項**、**不覆蓋已存設定**；**(2)** 媒體偵測不可靠時，採保守行為：**前景全螢幕即不熄屏**；**(3)** agent busy→idle 的 **grace 維持 300 秒**；**(4)** 遠端／Universal Control／螢幕共享輸入抓不到時，**連線期間一律不熄屏**（**已由 D-2026-10-14b 修訂**：不偵測遠端，只依 idle）；**(5)** CPU 若達不到平均小於 5%（及計畫暫定持續門檻），改以**同條件相對降幅＋已定位 call tree**驗收；**(6)** 決策寫入本檔。另記：**實作與驗收改在 M5**（計畫中「Mac mini 前後量測／控制畫面」一律改在 M5 做；**mini 只做 P3 定位**）。 |
| **考慮過的替代方案** | (1) 改新使用者預設為 3 分鐘或強制遷移已存值；(2) 僅在能確認媒體播放時才保護，或依 app 名稱白名單；(3) 縮短／取消 grace；(4) 僅依賴 CG idle，遠端抓不到時仍照常熄屏；(5) 硬性堅持 ≤5% 平均否則不算通過；(6) 決策只留在計畫檔、量測仍以 mini 為主。 |
| **理由** | 維持既有使用者設定與 300 秒 grace，避免行為突變；媒體與遠端訊號不確定時保守維持螢幕開啟，符合計畫「未知即不熄」；CPU 數字受硬體噪音影響時，用相對降幅與 call tree 仍能證明熱點已除；M5 本機完成實作與控制畫面／前後量測，mini 專責背景 workqueue 定位，避免兩機熱點混為一談。 |
| **接受的風險** | 前景全螢幕誤保護（非媒體全螢幕也不熄）；遠端連線期間可能長時間不熄；相對降幅門檻需驗證者記錄完整序列，不能只寫「通過」。不放寬 spec §11（helper XPC、簽章、pmset、foreign SleepDisabled、Release 無測試開關）。 |

---

## D-2026-10-14b — P4 不偵測 Universal Control

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-14 15:36（台北） |
| **決策** | Fi 決定 P4 遠端偵測**不處理 Universal Control**。閒置熄屏只依 idle time，並保留既有的媒體 assertion／前景全螢幕保護；接受遠端會話可能偵測不到，不新增任何「遠端期間一律不熄」分支。此決策修訂同日 D-2026-10-14 決策 **#4**。 |
| **考慮過的替代方案** | 以 `com.apple.universalcontrol`、`com.apple.ScreenSharing`、Continuity Capture 等行程存在判定遠端連線；或保留沒有實測證據的遠端例外。 |
| **理由** | 行程存在不等於連線中；Universal Control 可長期常駐，檢視端 Screen Sharing／Continuity Capture 也不代表本機正被連入，會讓閒置熄屏永久失效。 |
| **接受的風險** | 遠端或螢幕共享輸入若沒有更新 CG／HID idle，可能仍被判定為閒置而熄屏；本輪接受此漏判。 |

---

## D-2026-10-27 — 來電接手時 Podcast 不要進 Screen Output

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-10-27 16:16（台北）；16:24 曾改為暫停／恢復；16:48 改回只無聲 |
| **決策** | iPhone 來電把 AirPods 帶走時，當時走這副耳機的 Podcast 維持無聲，不要送進 Chorus Screen Output，也不暫停、也不在耳機回來後代按播放。同一輸出 UID 回來後，把可聽見的 playthrough 接回該 UID；Podcast 若一直在播，聲音就恢復。不改寫存檔路由，不改系統預設輸出，不改虛擬裝置轉送目標。另一副耳機接上不算回來。不送媒體鍵，不採用 MediaRemote。 |
| **考慮過的替代方案** | 16:24 曾要暫停並自動播放。16:48 公開 API 無法指定 Podcast： (a) 媒體鍵，可能按到別的 App；(b) 只無聲；(c) 這輪只無聲，另開私有 MediaRemote 評估。拍板者選 (b)。 |
| **理由** | Podcasts 不支援 AppleScript。媒體鍵是切換鍵，作用在 Now Playing，不看 bundle。只無聲能挡住 Screen Output，又不會按錯 App。 |
| **接受的風險** | 通話期間 Podcast 繼續播放，只是聽不到，使用者會錯過內容。原耳機沒回來之前維持無聲。一般拔除（沒有語音取樣率）仍退回系統預設。2026-10-27 16:54 拍板者另接受：靜音保護建不起來、而且原耳機 UID 已經消失、系統又停掉舊 tap 的 IO 時，聲音仍可能進 Chorus Screen Output。先看到語音取樣率並成功裝上保護的路徑仍須無聲。這條殘留不另做新機制，實機再量。 |

---

## D-2026-12-08 — REQ-20261208-1 一次豁免 App 全套測試 exit 65（既有 SIGSEGV）

| 欄位 | 內容 |
|---|---|
| **日期** | 2026-12-08 11:09（台北）；管理員噶嗚·古拉於 11:11 轉達 |
| **決策** | Fi 選 **A**：對「這一次、這一個測試」`xcodebuild test -scheme Chorus` 在候選 `ce9f318cd630efe509bbe23de48bb516a6caf006` 上因 test-host **SIGSEGV／exit 65**（約 5 個 `Crash: Chorus`）失敗予以**一次豁免**。基線 `879ccfd6df8b96b3977289c58478c1e420290ac1` 同樣重現，非本次刪桌面小工具引入。豁免後修正 `verify.*` 證據（須記錄真實 exit 65，不得僅依 xcsift success）並重派驗收。**同時另開**修 test-host SIGSEGV 的待辦／REQ（需求卡）。 |
| **原話** | 「Chorus 驗收選 A」（經噶嗚·古拉轉達；通知鍵 `chorus-widgets-fans-20261208`）。 |
| **核准範圍** | 只到上述豁免＋開 crash 待辦；**只在本機**。push／合併／公證仍須 Fi 另准。風扇控制階段 1 若有面板版面失敗、**即使**證實為同一崩潰，**不**在本次自動豁免，須另回報。 |
| **考慮過的替代方案** | (B) 不豁免、先修 crash 再重驗；(C) 僅豁免不開 crash REQ。 |
| **理由** | 刪小工具範圍與 Core／Release 已通過；App 崩潰為基線既有不穩。先放行本任務驗收路徑，crash 另追。 |
| **接受的風險** | 已知 App 測試宿主不穩仍可能掩蓋其他回歸；靠範圍 diff、Core 全測、Release 建置與後續 crash REQ 補。之後驗證**以 xcodebuild 結束碼／xcresult 為準**，不得只信 xcsift 對 crash-restart 的 success。 |

## D-2026-12-08 — Fan G3 r2-priv FAIL (root F0Tg readback 0)

- Context: Fi interactive sudo after UID501 NotPrivileged on F0md.
- Result: F0md write kernReturn=0 as root; F0Tg write returned readbackMismatch expected float Mn=2317 (`00d01045`) actual `00000000`; emergency F0md restore; postread mode=0 Ac=0 Tg=0.
- Evidence: `fan-verify-tool/.coord-evidence/fan-verify-gate/20261208T040359Z-ee7510ed5ff1/write/r2-priv/`
- Decision pending Fi gate `gate_f9471dfddcb3`: A stop G3 / B research encoding / C other. No second write round without Fi.

## D-2026-12-08 — Fan G3 B2 GitHub F0Tg research

- Commit `1aa213f0f0b6a390a05719b4dd46afabf6c0d440`；note sha256 `d01aa046ecd3ed0198678d2378c6102e2c503f8a27d2b8a93c2842f067a7f150`.
- Public LE float packing supported; top hypothesis: immediate readback + restore too fast; Mac17,2/this firmware lacks full public timing traces.
- Pending Fi `gate_2f008b8b0ba2`: A stop / B offline harden (recommended) / C other. No live write without new approval.

## D-2026-12-08 — Fan G3 B2 offline harden landed

- Feature `8970f8ec4cfffe63216e24a43fc0545c91cedd55`；note tip `1d6b82d89e6de51e36bb3b8b010997926332ee8f`.
- Scheduled F0Tg readbacks + three-way classify; soft immediate readback default; swift test 38 PASS; SMC writes 0.
- Pending Fi `gate_30389a013de7`: A stop / B approve one live timing round / C other. Live NOT run.

## D-2026-12-08 — Fan r3 bake-in review FAIL / NO-GO

- Feature `0eb9072` + tip `1a5f965`; review `7f9d9a0`; report sha256 `b96d8207…`.
- FAIL: 5500ms Ac slot unreachable under approved 5s settle; restore timing origin/order/clear latch defects.
- Pending Fi gate: A offline fix+re-review / B stop / C other. No live write/push.

## D-2026-12-08 — Fan r3 bake-in re-review PASS WITH FOLLOW-UP

- Fix `03e474e` / tip `925834f`; re-review `3e66dbb`; report sha256 `c6fc181f…`.
- Four prior FAIL findings closed; Low residual: early clear during handoff/confirmRestore not in measureClearTimings.
- Pending Fi gate: A accept/stop / B fix Low / C live restore-readback / D other. No push.

## D-2026-12-08 — Fan r3 Low early-clear re-review FAIL

- Tip `147dc35`; review `07e04c9`; report sha256 `364b164b…`.
- FAIL: confirmRestore can succeed after Tg/Ac read failure; handoff single-key throw suppresses later keys.
- Pending Fi gate: A offline fix+re-review / B stop / C other.

## D-2026-12-08 — Fan r3 Low FAIL-fix re-review PASS

- Fix `f254ebe` / tip `dd77c0e`; review `7b67a0e`; report sha256 `945804a0…`.
- PASS: confirmRestore throw + independent handoff reads closed; 52 tests; residuals 0.
- Pending Fi gate: A accept/stop / B live restore-readback / C other. No push.

## D-2026-12-08 — Fan #14 accept offline tip / stop

- Fi:「風扇 #14 選 A：接受離線版先停」gate_738a40b23290.
- Accepted `f254ebe` + `dd77c0e`; re-review PASS `7b67a0e`; 52 tests; no live/push/merge.
- Live restore-readback deferred to a later Fi decision.

## D-2026-12-08 — Fan G3 r4-restore-priv live PASS

- Tip `f254ebe`; live uid=0; classification delayedApply.
- Tg≈107ms apply; Ac≈5050ms rise; after restore Tg clear≈120ms, Ac clear≈278ms; postread mode=0.
- Evidence: `…/write/r4-restore-priv/`. Pending Fi gate #15.

## D-2026-12-08 — Fan r4 live authorization (Fi 14:44)

- Quotes: 「實機可以執行」是本人在 Orca 打的；「風扇實機選 A：我在 M5 旁自己跑 sudo 單輪加事後讀回」.
- Coordinator never sudo / sudo -S; one round only; cite quote+time for any future live write.
- r4-restore-priv already PASS delayedApply; clear timings measured; postread mode=0.

## D-2026-12-08 — Fan #17 accept plan eb6aa975 / no mockups yet

- Fi（古拉轉達，2026-12-08 15:17 Asia/Taipei）原話：「風扇 #17 選 B：接受計畫，先不出設計圖」。gate_d501cda96640。
- Accepted plan: `docs/plans/chorus-fan-control.md` @ `eb6aa97588e1a0203f1a05d0b8997d4c07f5737a`（sha256 `d81c921309dc071d9b89a8504ea112ad9490dc30095100642bd65461d72f0f29`）.
- Scoped re-review PASS WITH FOLLOW-UP（go）: `08bd0db0c562b10753e9ba73a51dd1a7b3e368f0`；report sha256 `8c25a180a0862ef65ced29db0da38295b4ed9dd5bce02062c14b80cb461f54db`. M1–M3 closed; F1 handled; FU1–FU3 left for candidate calibration.
- Deferred until separate Fi approval each: §5 dark/light mockups; product code; live SMC write; sudo; push; raising the 2500 RPM first-candidate safety cap.
- Worktree: `/Volumes/Coding/orca/workspaces/Chorus/fan-verify-tool` branch `gixiphy/fan-verify-tool`. Run `run_f8155ea27a0e` idle on this item.

## D-2026-12-08 — Fan control UI uses percent (0–100%), not RPM

- Fi（古拉轉達，2026-12-08 15:22 Asia/Taipei）原話：「我覺得應該是運轉% 我看這類工具都是0~100% 不看RPM」；選「風扇 % 選 A：計畫改成用 %，上限數字等實機量」。
- Product settings express fan as 0–100%: 0% = reported min RPM for that fan, 100% = reported max RPM; convert proportionally to RPM for writes. Min/max read from machine, not hard-coded.
- Safety cap becomes % with numeric value TBD pending live measure + Fi approval; 2500 RPM transitional only.
- Re-check rules such as +150 RPM for % vs RPM; document rationale.
- Scope this round: plan file only; no mockups, product code, live write, sudo, push.

## D-2026-12-08 — Fan #18 accept percent plan ed0cebda (supersedes #17)

- Fi 回覆問題 #18（gate_e484bfc00bbf）：選 **A**。
- Accepted plan: `docs/plans/chorus-fan-control.md` @ `ed0cebda7d3dbcc6b54b924b3e5489c5584af483`（sha256 `f7d7885b302102b968064f638ae1aa77b823a11f508e6adf3141e5cfdc3476d0`）. Supersedes #17 accepted `eb6aa975…` for product setting semantics.
- Scoped re-review PASS WITH FOLLOW-UP（go）: `cb6d01dffc71b8611f73d71f5f3046c1f9903d84`；report sha256 `f37f9c92d0e1087be3c77e61efadfc8e5e5cb941693a66052b7678698e796aa3`. Four percent items conform; low FU×2 deferred to mockup / calibration (toggle-only first UI; attach % equivalents when RPM ranges go to Fi).
- Product safety cap % remains TBD pending live measure + Fi approval; 2500 RPM transitional only.
- Still require separate Fi approval each: §5 mockups, product code, live write, sudo, push, filling the % safety cap.
- Worktree: `/Volumes/Coding/orca/workspaces/Chorus/fan-verify-tool`. Run idle on this item.

## D-2026-12-08 — Fan product safety cap = 100%; complete feature

- Fi（2026-12-08）原話：「完成功能 上限就100%」。
- Product profile 運轉百分比安全上限定為 **100%**（對應該扇機器回報 Mx；寫入仍受 Mn／Mx、原生需求、租約／交還等既有界線約束）。取代計畫中的 TBD。
- 授權方向：在定案計畫（現 `ed0cebda…`，本輪將修上限後再定案）上完成正式功能；本輪不要求先出 §5 新設計圖（首版仍可為 opt-in Toggle、無可調 % 滑桿，除非實作必須新增可見 UI）。
- 仍禁止：未經另准的實機 SMC 寫入探測、sudo、push、合併、公證；提高超過 100% 或改寫死 RPM 上限。

## D-2026-12-08 — Fan #19B plan f251dbf4 GO → offline stage-2 implement

- Fi #19 選 B（先修 M1／L1 再複審再實作）。M1／L1 scoped 複審 **GO**（`6cace07148256cb7559bbc72e8c7d6b189b1ff81`；報告 sha256 `de3fde39b6688251f6609f8a17d78ec7d373ce3bff9d320815471f67fdab0f93`）。
- Canonical plan: `docs/plans/chorus-fan-control.md` @ `f251dbf467f94a05969f43b35ed4a6f882f39ef0`（sha256 `5a89c0cde72111c06641b2026ffa2c3d37f361ce86a6fcff49eaad10e43528ed`）. Includes 0–100%、安全上限 100%、最高可寫 % 證據規則。
- Next: offline stage-2 product implement on `fan-control-research` (base stage-2A `af81d57`／plan tip `df2e93d`) against that plan. Product allowlist stays empty. No live SMC write, sudo, push, merge, notarize. §5 new mockups waived for toggle-first（Fi「完成功能」＋#17 暫不出圖）；若實作必須新增可見狀態 UI 再 need-fi。

## D-2026-12-08 — Fan offline implement post-authorized; stop after dual review

- Fi（古拉轉達，2026-12-08 15:46 Asia/Taipei）原話：「風扇實作選 B：准許離線實作，做完雙審再問我」。
- Correction: **#19 選 B 僅授權「先修 M1／L1 → scoped 複審」**，**未**授權立刻拆產品實作。協調者在複審 GO 後自行開工離線階段 2（`task_17092df4745c`／`ctx_ae75814d4e8f`）屬程序偏差。
- Fi 事後准許：**可繼續本次離線實作**。限制不變：allowlist 空、不上實機、不用 sudo、不 push、不合併。
- 實作 `worker_done` 後必須做**雙審**（兩家、互為不同模型家族、皆 ≠ 實作者 Grok），再 `need-fi` 問 Fi；**之後每一步都先問 Fi**，協調者不得自行推進下一階段（含真機、allowlist 納入、mockup、合併、公證）。

## D-2026-12-08 — Fan #20A fix Codex highs + Claude M1–M3 then dual re-review

- Fi 回覆問題 #20（gate_8ea6b89b4451）：選 **A**。
- Offline fix on `d563bce`／`e33e767`：Codex 3 high + Claude M1–M3；then dual review again; then need-fi.
- Constraints unchanged: empty allowlist; no live SMC; no sudo; no push/merge.

## D-2026-12-08 — Fan #21A fix residual highs then dual re-review

- Fi 回覆問題 #21（gate_d268c6de4ffe）：選 **A**。
- Offline fix residual highs on `2d46347`（Float 上界、cmd5 截止／讀回、交還驗 Tg／Ac、寫前讀裝置、NH1 prior）；then dual review; then need-fi.
- Empty allowlist; no live/sudo/push.

## D-2026-12-08 #21A（Fi 16:17）
- 選項：A（離線修殘餘 high 再雙審）
- Fi 原話時間：2026-12-08 16:17 Asia/Taipei（古拉轉達）
- 範圍：H1 Float／編碼上界；H3 加速判定＋交還 Tg／Ac／mode；NH1 prior；寫前讀裝置
- 限制：空 allowlist；不上實機；無 sudo；不 push；不合併
- 後續：修完雙審 → need-fi；不自行再修

## D-2026-12-08 #22（已選 A → 見 #22A）
- 候選：`5918aa5036b9e8e9f8c201e3f46adab4d2cae0c6`（空 allowlist）
- 雙審：Codex FAIL `ab1eba2`／`cccf96fb…`；Claude FAIL `69c1b11`／`a08fde76…`
- 殘餘擋項：H1 新鮮 Mx；H3 逾期 Ac／單段跳升；NH1-R ledger 旁路；H3-R 升速
- 閘門：`gate_beb94f740d51`／`task_8f3dc35cd762`
- 選項：A 再修後雙審／B 空 allowlist 先停／C 停／其他
- 限制：不上實機；無 sudo；不 push；不合併；不自行再修

## D-2026-12-08 #22A
- 選項：A（再離線修殘餘 high 後雙審）
- 來源：Fi「使用 /multi-ai-coord 方式修正這問題」（2026-12-08 16:32）；Fi 本人 16:35 確認「風扇 #22 的 A 是我本人回的，照 A 繼續」（古拉轉達）
- 基線：`5918aa5036b9e8e9f8c201e3f46adab4d2cae0c6`
- 範圍：H1 新鮮 Mx；H3 逾期 Ac／連續上升＋同輪 mode／Tg；NH1-R ledger；H3-R 升速
- Task／dispatch：`task_a1b25351cee2`／`ctx_516036453da4`
- 限制：空 allowlist；不上實機；無 sudo；不 push；不合併；修完雙審再 need-fi

## D-2026-12-08 #23（已選 A → 見 #23A）
- 候選：`f3cfe371b9d50b0626634658bdfbb709c0257abb`（空 allowlist）
- 雙審：Codex FAIL `39bec9d`／`c35d93c2…`；Claude PASS+FU `0283acb`／`14d4953a…`
- 殘餘：Codex H3 末輪 Ac cmd9 一致性；Claude FU-1 既有假 restored
- 閘門：`gate_f6d502ea2db3`／`task_41dc269edbef`
- 選項：A 修末輪可含 FU-1／B 只修末輪／C 空 allowlist 先停／D 停／其他
- 限制：不上實機；無 sudo；不 push；不合併；不自行再修

## D-2026-12-08 #23A
- 選項：A（離線修 Codex H3 末輪＋Claude FU-1 後雙審）
- Fi 原話：2026-12-08 16:45 Asia/Taipei「使用multi-ai-coord方式修正問題」（古拉轉達）
- 基線：`f3cfe371b9d50b0626634658bdfbb709c0257abb`
- 範圍：H3 末輪 Ac cmd9 期間 mode／Tg 察覺；FU-1 假 restored
- Task／dispatch：`task_c9be1d563ef8`／`ctx_ddbe8f3110c9`
- 限制：空 allowlist；不上實機；無 sudo；不 push；不合併；修完雙審再 need-fi；下一步先問 Fi

## D-2026-12-08 #24（未決 → Fi 換協調者，見 HANDOFF-NEW-COORD）
- 候選：`32585a5973bb4f3c15609f8f51a51cea414c97f3`（空 allowlist）
- 雙審：Codex FAIL `83f3853`／`b2231fd3…`；Claude PASS+FU `de5f0e2`／`5fea729f…`
- 已關：H3 末筆三種變動；FU-1
- 分歧：Codex High 觀察時限回退 vs Claude L-4 Low
- 閘門：`gate_a7f43b0095b7`／`task_885acfeabb62`
- 選項：A 修時限後雙審／B 接受 L-4 延後先停／C 停／其他
- 限制：不上實機；無 sudo；不 push；不合併；不自行再修

## D-2026-12-08 換協調者（風扇離線階段 2）
- Fi 16:58：「交給接給新的協調者」（古拉轉達）
- 原因：未照 multi-ai-coord §5 於同一項連三輪不過後改走步驟 3（H3／觀察時限已四輪直接修）
- 交接檔：`fan-control-research/HANDOFF-NEW-COORD.md`；主工作區副本同名
- #24 `gate_a7f43b0095b7` 未 resolve；候選 `32585a5`；空 allowlist
- 新協調者：從步驟 3 完整流程接手；不上實機／無 sudo／不 push／不合併

## D-2026-12-09 · REQ-20261209-2 切片 1 App 測試 exit 65 豁免

- 日期：2026-12-09
- 候選：`b3672b5f4d2b7455947c88e4dc0da12b7458ce9a`
- 事實：獨立驗收 Core 1182 PASS；App 全套／focused 皆 exit 65（Crash: Chorus）；基線 `6e547f2` 同樣 exit 65 → 非本切片引入。xcsift 對 crash-restart 假綠。
- 拍板：Fi 選 **A** — 這一次視為通過（PASS WITH FOLLOW-UP）；驗證程式／test-host SIGSEGV 另修，併既有待辦 REQ-20261208-3。
- 仍追蹤：驗收 medium F1（5m 歷史在 2s 採樣畫不出線）、F2（warmup 保留舊核值）；真機深淺色／en smoke。

