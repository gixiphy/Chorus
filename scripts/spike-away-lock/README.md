# L00 靠離鎖定 spike

獨立小工具，不進產品 App。只回答能不能穩定辨識同一支手機、能不能鎖定、鎖定後回來時螢幕能否亮起。沒有解除鎖定路徑，不存密碼，不模擬打字，不以管理者權限執行。

結論欄：**No-Go（紀錄未齊，暫定）；L01–L05、T40、V40 尚未取消**

期限：2026-12-26 13:01（台北）。到期前若從未請 Fi 操作，回報協調者，不自動取消 L01–L05、T40、V40。沒有原始紀錄不得寫 Go。

## 給 Fi 的操作步驟

代理不能代做、也不能代填下列步驟。請協調者轉達。合計約 2 小時在場操作，另加 60 分鐘靜置與一晚 8 小時耗電。

| 順序 | 內容 | 所需時間 |
|---|---|---|
| 1 | 首次執行時允許藍牙。用 `discover` 選手機，關閉手機藍牙 60 秒確認該識別碼消失，再開回來 | 約 10 分鐘 |
| 2 | 條件 3：先結束 Chorus。「無 assertion」與「有 assertion」兩種狀態，各用 `pmset displaysleepnow` 與 `SACLockScreenImmediate` 測 3 次。每次看鎖定畫面是否出現、碰觸控板後是否看得到登入畫面。記錄 Apple Watch 自動解鎖是否開啟 | 約 20 分鐘 |
| 3 | 條件 1：手機鎖屏放在 Mac 旁約 1 公尺，60 分鐘不碰。被動失敗再改 `--active` 重做 60 分鐘，並用 AirPods 播放 30 分鐘，中斷次數必須是 0 | 60 分鐘靜置；改主動連線再加 60 分鐘 |
| 4 | 條件 2：手機重開機、手機藍牙開關、Mac 藍牙開關、Mac 睡眠至少 60 秒再喚醒。過程中不得重新選擇手機 | 約 15 分鐘 |
| 5 | 先做在座 5 分鐘與走到離開終點 2 分鐘的校正，選定 T 與 W 並寫入本 README 後，才開始離開 10 次與在座 10 次 | 約 75 分鐘 |
| 6 | 拔電、螢幕熄滅、開蓋，跑 `scan --ticks-only --scenario power8h --seconds 28800`。工具會阻止系統閒置睡眠，避免睡著後量到的不是掃描期間耗電 | 開始與結束各數分鐘；中間 8 小時 |

任何會鎖定、熄屏或睡眠的測試，只在 Fi 在場並同意當下執行。睡眠測試會暫停這台 Mac 上的其他代理工作，要先排時間。

正式測試開始後不再重編。每份紀錄開頭有執行檔 SHA-256。

## 建置

在 worktree 根目錄：

```sh
zsh scripts/spike-away-lock/build.sh
```

產物：`build/spike-away-lock/SpikeAwayLock.app`。`swiftc -swift-version 6`，ad hoc 簽章，hardened runtime，不帶 entitlement。

藍牙相關子命令請用 `open`，讓授權歸屬小工具：

```sh
APP=build/spike-away-lock/SpikeAwayLock.app
RECORDS="$PWD/scripts/spike-away-lock/records"
open -n -W --stdout /tmp/spike-away-lock.out --stderr /tmp/spike-away-lock.err \
  "$APP" --args discover --seconds 20 --records "$RECORDS"
```

`selftest` 與 `check` 可直接跑執行檔：

```sh
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock selftest
build/spike-away-lock/SpikeAwayLock.app/Contents/MacOS/SpikeAwayLock check --records scripts/spike-away-lock/records
```

停止：`pkill -x SpikeAwayLock`。

## 子命令

| 子命令 | 用途 |
|---|---|
| `discover` | 列出附近裝置。名稱只顯示，不寫入 `records/` |
| `scan` | 被動掃描指定手機。`--active` 改為連線並每 2 秒讀 RSSI。`--ticks-only` 供 8 小時耗電 |
| `locktest` | 條件 3 單次測試。必須 `--fi-present` |
| `away` | 條件 4。必須 `--fi-present`、`--until` 或 `--seconds`，最多鎖定 10 次 |
| `check` | 從原始紀錄重算機器部分。缺紀錄就回報缺少 |
| `selftest` | 用固定資料檢查判斷函式 |

辨識只看 `CBPeripheral.identifier`。`lastNear` 是最近一次 RSSI 不低於 T 的時間。`now − lastNear ≥ W` 判定離開。RSSI 127 算收到封包，但不更新 `lastNear`。離開判斷不看鍵盤滑鼠。被動掃描開啟允許重複回報。

t0 只讀 `hidSystemState` 的實體輸入。離座時若誤碰桌面或滑鼠，該次要標註並重做。

鎖定狀態只讀：先看 IORegistry `IOConsoleUsers` 的 `CGSSessionScreenIsLocked`，未鎖定時這個鍵可能不存在，再讀 `com.apple.screenIsLocked` 的 notify state。這不是解除鎖定路徑。鎖定後是否讀得到，要等 Fi 做條件 3。

條件 3：同一種鎖定方法必須在有、無 assertion 兩種狀態各 3/3 鎖定且鎖定畫面出現，才算通過。喚醒結果只看同一種方法。螢幕沒熄滅記「未熄屏」，不可記成可喚醒。拒絕開始時只看 `PreventUserIdleDisplaySleep`，不算 `UserIsActive`。「無」這一欄測試前請先結束 Chorus。

條件 4：通過與否只看鎖定時間減最後輸入 ≤ 15 秒。另外列出鎖定時間減 `lastNear`。後者不得把 No-Go 改成 Go。

`scan` 與 `away` 會持有 `PreventUserIdleSystemSleep`，阻止系統閒置睡眠。8 小時耗電同樣阻止閒置睡眠，心跳與時鐘差要一併檢查。這是整機耗電，不能當成掃描單獨的耗電。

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
