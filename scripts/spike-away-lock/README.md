# L00 靠離鎖定 spike

獨立小工具，不進產品 App。只回答能不能穩定辨識同一支手機、能不能鎖定、鎖定後回來時螢幕能否亮起。沒有解除鎖定路徑，不存密碼，不模擬打字，不以管理者權限執行。

結論欄：**No-Go（紀錄未齊，暫定）；L01–L05、T40、V40 尚未取消**

期限：2026-12-26 13:01（台北）。到期前若從未請 Fi 操作，回報協調者，不自動取消 L01–L05、T40、V40。沒有原始紀錄不得寫 Go。

## 給 Fi 的操作步驟

代理不能代做、也不能代填下列步驟。請協調者轉達。合計約 2.6 小時在場操作，另加 60 分鐘靜置與一晚 8 小時耗電。時間由各指令秒數加總估算，沒有實測。

全部從 worktree 根目錄執行。`手機識別碼`、`校正T`、`校正W` 要換成實際值；忘記換時工具會拒絕。用 `open` 的步驟，錯誤訊息在 `/tmp/spike-away-lock.err`，每次都要查看。`scan` 與 `note` 分成兩個程式碼區塊，不要整段貼上。

| 順序 | 內容 | 所需時間 |
|---|---|---|
| 0 | 用驗收過的版本建置一次，之後不再重編 | 1 分鐘 |
| 1 | 首次執行時允許藍牙。用 `discover` 選手機，關閉手機藍牙 60 秒確認該識別碼消失，再開回來 | 約 10 分鐘 |
| 2 | 條件 3：先結束 Chorus。「無 assertion」與「有 assertion」兩種狀態，各用 `pmset displaysleepnow` 與 `SACLockScreenImmediate` 測 3 次。每次解鎖後才補記看到的畫面。記錄 Apple Watch 自動解鎖是否開啟 | 約 20 分鐘 |
| 3 | 條件 1：手機鎖屏放在 Mac 旁約 1 公尺，60 分鐘不碰。被動失敗再改 `--active` 重做 60 分鐘，並用 AirPods 播放 30 分鐘，中斷次數必須是 0 | 60 分鐘靜置；改主動連線再加 60 分鐘 |
| 4 | 條件 2：手機重開機、手機藍牙開關、Mac 藍牙開關、Mac 睡眠至少 60 秒再喚醒。過程中不得重新選擇手機 | 約 35 分鐘 |
| 5 | 先做在座校正與走到離開終點的校正，選定 T 與 W 並寫入本 README 後，才開始離開 10 次與在座 10 次 | 約 82 分鐘 |
| 6 | 拔電、螢幕熄滅、開蓋，跑帶 `--phone` 的 8 小時耗電掃描。工具會阻止系統閒置睡眠，避免睡著後量到的不是掃描期間耗電 | 開始與結束各數分鐘；中間 8 小時 |

任何會鎖定、熄屏或睡眠的測試，只在 Fi 在場並同意當下執行。睡眠測試會暫停這台 Mac 上的其他代理工作，要先排時間。

正式測試開始後不再重編。每份紀錄開頭有執行檔 SHA-256。停止：`pkill -x SpikeAwayLock`。

### 步驟 0、1

```sh
zsh scripts/spike-away-lock/build.sh
```

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args discover --seconds 20
```

```sh
cat /tmp/spike-away-lock.out
```

### 步驟 2（條件 3）

按 Enter 後手離開 5 秒，再碰觸控板。解鎖後才執行 `note`。`yes` 要依實際看到的改。同一編號測過就不能重做，重做改下一個 `--trial`。

`pmset`、無 assertion：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion none --trial 1 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion none --trial 1 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion none --trial 2 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion none --trial 2 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion none --trial 3 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion none --trial 3 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

`pmset`、有 assertion：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion hold --trial 1 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion hold --trial 1 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion hold --trial 2 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion hold --trial 2 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method pmset --assertion hold --trial 3 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method pmset --assertion hold --trial 3 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

`sac`、無 assertion：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion none --trial 1 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion none --trial 1 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion none --trial 2 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion none --trial 2 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion none --trial 3 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion none --trial 3 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

`sac`、有 assertion：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion hold --trial 1 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion hold --trial 1 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion hold --trial 2 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion hold --trial 2 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock locktest --fi-present --method sac --assertion hold --trial 3 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --method sac --assertion hold --trial 3 --fi-lock-screen yes --fi-login-visible yes --records "$PWD/scripts/spike-away-lock/records"
```

### 步驟 3（條件 1）

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond1 --seconds 3610 --records "$PWD/scripts/spike-away-lock/records"
```

被動失敗才重做：

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond1-active --active --seconds 3610 --records "$PWD/scripts/spike-away-lock/records"
```

`cond1-active` 即使機器部分符合，也要由人依本 README 填 AirPods 中斷次數，工具不會把它算成通過。

### 步驟 4（條件 2）

不加 `-W`，讓同一個終端機可以執行 `note`。手機重開機後，第一次解鎖的當下才執行 `note`。

```sh
open -n --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond2-reboot --seconds 600 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --scenario cond2-reboot --records "$PWD/scripts/spike-away-lock/records"
```

在「設定 > 藍牙」關閉 70 秒，重開的當下才執行 `note`。不要用控制中心，它不會完全關閉藍牙。

```sh
open -n --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond2-bt-phone --seconds 420 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock note --fi-present --scenario cond2-bt-phone --records "$PWD/scripts/spike-away-lock/records"
```

關閉 Mac 藍牙 70 秒再開。這一步由工具自動記錄，不必 `note`。

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond2-bt-mac --seconds 420 --records "$PWD/scripts/spike-away-lock/records"
```

從蘋果選單睡眠，90 秒後喚醒。這一步由工具自動記錄，不必 `note`。

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario cond2-sleep --seconds 420 --records "$PWD/scripts/spike-away-lock/records"
```

| scenario | 秒數 | 操作 | 需要 `note` |
|---|---|---|---|
| `cond2-reboot` | 600 | 手機重開機，第一次解鎖的當下執行 `note` | 是 |
| `cond2-bt-phone` | 420 | 在「設定 > 藍牙」關閉 70 秒，重開的當下執行 `note` | 是 |
| `cond2-bt-mac` | 420 | 關閉 Mac 藍牙 70 秒再開 | 否，工具自動記錄 |
| `cond2-sleep` | 420 | 從蘋果選單睡眠，90 秒後喚醒 | 否，工具自動記錄 |

條件 2 從喚醒或藍牙恢復起算，不把睡眠時間算進斷訊。恢復後 120 秒內要再收到同一識別碼。`note` 比手機晚超過 10 秒，這次不算，請重做。`note` 之前若有任何一段夠長的靜默（重開機 30 秒、手機藍牙 60 秒）已結束超過 10 秒，也不算。掃描開始後保持手機亮屏，並在 30 秒內開始操作。

### 步驟 5（條件 4）

校正後，由代理從兩份紀錄整理 RSSI 與封包間隔，提出 T、W，Fi 確認後寫入本 README。`--method` 用條件 3 通過的方法。

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario calib-seat --seconds 300 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --scenario calib-leave --seconds 120 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args away --fi-present --phone 手機識別碼 --T 校正T --W 校正W --method pmset --scenario leave --seconds 3600 --records "$PWD/scripts/spike-away-lock/records"
```

在座每次 240 秒。沒有 footer、沒有近距離封包、未滿 180 秒，或期間螢幕鎖定，這次無效。無效的那次可用新的 `seat-` 編號補做，例如 `seat-11`。

```sh
for n in {1..10}; do open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args away --fi-present --phone 手機識別碼 --T 校正T --W 校正W --method pmset --scenario seat-$n --seconds 240 --records "$PWD/scripts/spike-away-lock/records"; done
```

### 步驟 6（耗電）與最後檢查

晚上正式開始前，先用同一指令跑 30 秒，紀錄放到 `/tmp`，確認封包數大於 0。

```sh
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err build/spike-away-lock/SpikeAwayLock.app --args scan --phone 手機識別碼 --ticks-only --scenario power8h --seconds 28800 --records "$PWD/scripts/spike-away-lock/records"
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock check --records "$PWD/scripts/spike-away-lock/records"
```

## 建置

產物：`build/spike-away-lock/SpikeAwayLock.app`。`swiftc -swift-version 6`，ad hoc 簽章，hardened runtime，不帶 entitlement。

`selftest` 與 `check` 可直接跑執行檔：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock selftest
```

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock check --records scripts/spike-away-lock/records
```

## 子命令

| 子命令 | 用途 |
|---|---|
| `discover` | 列出附近裝置。名稱只顯示，不寫入 `records/` |
| `scan` | 被動掃描指定手機。必須有合法 `--phone`。`--active` 改為連線並每 2 秒讀 RSSI。`--ticks-only` 仍掃描，但不逐筆寫封包，只在心跳記累計封包數 |
| `locktest` | 條件 3 單次測試。必須 `--fi-present`。不接受鎖定畫面與登入畫面參數 |
| `note` | 測試結束後補記。不啟動藍牙，也不鎖定。條件 2 只接受最後一筆心跳仍在 3 秒內的掃描 |
| `away` | 條件 4。必須 `--fi-present`、`--until` 或 `--seconds`，最多鎖定 10 次。送出後要確認已鎖定 |
| `check` | 從原始紀錄重算機器部分。缺紀錄就回報缺少 |
| `selftest` | 用固定資料檢查判斷函式 |

辨識只看 `CBPeripheral.identifier`。`lastNear` 是最近一次 RSSI 不低於 T 的時間。`now − lastNear ≥ W` 判定離開。RSSI 127 算收到封包，但不更新 `lastNear`。離開判斷不看鍵盤滑鼠。被動掃描開啟允許重複回報。

t0 只讀 `hidSystemState` 的實體輸入。離座時若誤碰桌面或滑鼠，該次要標註並重做。

鎖定狀態只讀：先看 IORegistry `IOConsoleUsers` 的 `CGSSessionScreenIsLocked`，未鎖定時這個鍵可能不存在，再讀 `com.apple.screenIsLocked` 的 notify state。這不是解除鎖定路徑。鎖定後是否讀得到，要等 Fi 做條件 3。

條件 3：同一種鎖定方法必須在有、無 assertion 兩種狀態各 3/3 鎖定且鎖定畫面出現，才算通過。鎖定畫面與登入畫面只採用測試之後的 `note`。喚醒結果只看同一種方法。螢幕沒熄滅記「未熄屏」，不計入喚醒次數，也不可記成可喚醒。90 秒內沒有輸入記「未記錄」。每種狀態至少要有 3 次喚醒結果。拒絕開始時只看 `PreventUserIdleDisplaySleep`，不算 `UserIsActive`。「無」這一欄測試前請先結束 Chorus。

條件 4：通過與否只看確認鎖定的時間減最後輸入 ≤ 15 秒，而且送出前必須未鎖定。另外列出鎖定時間減 `lastNear`。後者不得把 No-Go 改成 Go。在座紀錄要有 footer，從第一次近距離封包起滿 180 秒，而且心跳全程未鎖定。

`scan` 與 `away` 會持有 `PreventUserIdleSystemSleep`，阻止系統閒置睡眠。8 小時耗電同樣阻止閒置睡眠，心跳與時鐘差要一併檢查。這是整機耗電，不能當成掃描單獨的耗電。不足 28800 秒或期間睡過，會標出來。不設耗電門檻。

紀錄檔已存在時拒絕覆寫。

## 人工紀錄表

代理不得代填。沒填就維持「未測」。

### 目標手機

- 識別碼：
- 關閉藍牙 60 秒後消失：未測
- 重開藍牙後回來：未測

### 條件 1

- 被動 60 分鐘：未測
- 若改主動：60 分鐘：未測；AirPods 30 分鐘中斷次數：未測

### 條件 2

識別依據：`CBPeripheral.identifier`

| 情況 | 結果 |
|---|---|
| 手機重開機 | 未測 |
| 手機藍牙開關 | 未測 |
| Mac 藍牙開關 | 未測 |
| Mac 睡醒 | 未測 |

### 條件 3

Apple Watch 自動解鎖：未測

| 方法 | assertion | 次數 | session 鎖定 | 鎖定畫面出現 | 螢幕熄滅 | 喚醒 |
|---|---|---|---|---|---|---|
| pmset displaysleepnow | 無 | 1 | 未測 | 未測 | 未測 | 未測 |
| pmset displaysleepnow | 無 | 2 | 未測 | 未測 | 未測 | 未測 |
| pmset displaysleepnow | 無 | 3 | 未測 | 未測 | 未測 | 未測 |
| pmset displaysleepnow | 有 | 1 | 未測 | 未測 | 未測 | 未測 |
| pmset displaysleepnow | 有 | 2 | 未測 | 未測 | 未測 | 未測 |
| pmset displaysleepnow | 有 | 3 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 無 | 1 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 無 | 2 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 無 | 3 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 有 | 1 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 有 | 2 | 未測 | 未測 | 未測 | 未測 |
| SACLockScreenImmediate | 有 | 3 | 未測 | 未測 | 未測 | 未測 |

### 條件 4

- 校正後 T：未定
- 校正後 W：未定
- 離開路線距離與隔牆：未測
- 離開 10 次（鎖定減最後輸入）：未測
- 離開 10 次（鎖定減 lastNear，只供對照）：未測
- 在座 10 次誤鎖：未測

### 8 小時耗電

- 工具是否阻止閒置睡眠：是（`PreventUserIdleSystemSleep`）
- Mac 起訖電量：未測
- 工具 CPU 時間：未測
- 手機起訖電量：未測
- 當時執行中的 App：未測
- 心跳缺口：未測
- 是否睡過：未測

### entitlement

- 未沙箱、hardened runtime、無 entitlement 的小工具能否取得授權並收到封包：未測
- Developer ID 公證後的產品 App 是否需要 Bluetooth entitlement：未確認

## 四條條件結果

| 條件 | 結果 |
|---|---|
| 1. 60 分鐘斷訊 | 未測 |
| 2. 三種情況後仍認得 | 未測 |
| 3. 鎖定與亮起 | 未測 |
| 4. 離開 10 次、在座 10 次 | 未測 |

## 結論

**No-Go（紀錄未齊，暫定）；L01–L05、T40、V40 尚未取消**

## 回復

刪除 `scripts/spike-away-lock/` 與 `build/spike-away-lock/` 即可。藍牙授權可由 Fi 在系統設定中移除。
