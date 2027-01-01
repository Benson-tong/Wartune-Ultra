# 星曲 skills：Claude Code ＋ Playwright MCP ＋ Edge／Chrome 安裝說明

## 架構

- **Claude Code**（你電腦上的終端機版 Claude）讀取 `~/.claude/skills/xingqu-*` 這些 skill。
- **Playwright MCP**（vision 模式）透過 CDP 埠 9222 控制一個 **xingqu 專用的瀏覽器視窗**（預設 Edge，可改用 Chrome），用截圖＋座標點擊操作遊戲。
- 排程用 **Windows 工作排程器**（工作放在 `\xingqu\` 資料夾），到時間用 `claude -p` 開新的工作階段執行。

## 需要先裝好

1. Claude Code（終端機輸入 `claude --version` 有回應）
2. Node.js LTS（`npx --version` 有回應）
3. Microsoft Edge（Windows 內建）或 Google Chrome

## 安裝步驟

1. 到 `xingqu` 資料夾，**雙擊 `安裝.cmd`**。安裝不會問任何資料。專用瀏覽器、角色名稱、伺服器、英靈競技許可名單、英靈戰役關卡都是**選填**，在控制面板按「設定」填寫，存在 `%USERPROFILE%\xingqu\config\settings.json`（只在這台電腦，不會放進 repo）。缺 Node.js 會自動安裝、Playwright MCP 會自動下載並註冊；結束時視窗會停住讓你看結果，按任意鍵關閉。
   （也可以在 PowerShell 執行 `powershell -ExecutionPolicy Bypass -File install.ps1`，效果相同。）
   會做三件事：把 17 個 `xingqu-*` 資料夾複製到 `%USERPROFILE%\.claude\skills\`；建立資料夾 `%USERPROFILE%\xingqu\`（底下有 config、logs、prompts、shots、state；舊版的 `xingqu-logs` 等資料夾會自動搬進來）；用 `claude mcp add` 註冊 Playwright MCP（固定版本，寫在 install.ps1；若你原本另有名為 `playwright` 的設定會被取代，舊設定存到 `config\playwright-previous.txt`；`--cdp-endpoint=http://127.0.0.1:9222 --caps=vision`）。
   之後每次改了 skill，再雙擊一次 `安裝.cmd` 就會更新。
2. 開啟專用瀏覽器（或在控制面板按「開啟專用 Edge」）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File $env:USERPROFILE\.claude\skills\xingqu-core-rules\scripts\start-browser.ps1
   ```
   第一次會是一個全新的設定檔，**請自己登入遊戲**並進入角色，進到遊戲畫面。之後這個設定檔會記住登入。
   這個視窗不要關；要跑星曲時它必須開著。
3. 開 Claude Code：在終端機輸入 `claude`，先輸入 `/mcp` 確認 `playwright` 是 connected。
4. 說「星曲」或「星曲 只跑徵收」開始。第一次建議只跑一兩個簡單項目，確認座標正確。

### 改用 Chrome

1. 控制面板按齒輪「設定」，「專用瀏覽器」選 Chrome，儲存。
2. 按「開啟專用 Chrome」。面板會先關掉專用 Edge（一次只開一個），再開 Chrome。
3. 在新視窗登入遊戲、進入角色。Edge 和 Chrome 的登入各自保存，之後切換不必重新登入。

- 這是獨立的視窗，和平常用的 Chrome 分開：書籤、擴充功能、登入都不共用。Chrome 不開放用這種方式控制平常的設定檔。
- 兩種瀏覽器的速度和準確度相同。圖示和平常的 Chrome 很像，注意不要誤關。
- 第一次換瀏覽器後，先跑一個簡單項目（例如徵收）確認畫面正常，再交給排程。

## 控制面板

install.ps1 會在桌面建立 **Xingqu Panel** 捷徑，雙擊開啟（也可以直接執行 `xingqu-core-rules\scripts\panel.ps1`）。

| 區塊 | 功能 |
|---|---|
| 立即執行 | 每個項目一顆按鈕，點了就在背景跑，不受暫停影響 |
| 手動模式 | 「我要手動玩：暫停排程」可選 30 分鐘／1～3 小時／直到恢復，可勾選同時停止正在跑的工作；「恢復排程」立即恢復。暫停時到點的排程（含秘銀巡邏）會被略過 |
| 排程 | 列出 `\xingqu\` 下所有排程；可新增排程（每日、每 50 分鐘或每 N 小時）、一鍵建立建議排程（05:30 英靈島、06:10 星曲、11:26／20:56 世界BOSS）、立即執行、啟用／停用、刪除 |
| 執行中／最近紀錄 | 最近 30 筆紀錄，藍色是正在執行；右邊即時顯示 Claude 的操作與最後回報；可停止選取或全部停止 |

### 儀表板分頁

一眼看今天（05:00 換日）各項的狀況，分頁標題會顯示需要注意的件數，例如「儀表板（2）」。約每 15 秒更新一次，不耗用 Claude 用量。

- **需要注意**：沒做成、只做一部分、時間到了沒執行、專用瀏覽器沒開、排程暫停中，以及 Claude 回報要你處理的事。處理好了選取它按「標示已處理」；瀏覽器沒開這類現況會在排除後自己消失。
- **今日各項**：每日 13 項的狀態與時間，加上秘銀巡邏（持有的礦、保護與獎勵到期）和航海（捕撈中、閒置、回港時間）。點任一項，右邊顯示那次的完整回報。
- **看前幾天**：右上角按「◀ 前一天」「後一天 ▶」或直接選日期。會列出那天各項的結果、當時的提醒（處理過的會註明），以及每一輪秘銀巡邏，點了可以看完整回報。執行紀錄保留 14 天，更早的看不到。看過去的日子時，分頁標題的件數仍是今天的。
- 結果取自每次回報最後一行的 `STATUS: {…}`。沒有這一行的紀錄只會顯示「已執行」，請看回報內容。
- 英靈島開打後就結束回報，所以先顯示「進行中」；之後的項目看到 60/60 才改成「完成」。超過 35 分鐘都沒有項目看到，會顯示「已開打，未確認」。
- 提醒會掛在真正有關的項目下；由別的項目發現的，會註明「由○○回報」。

注意：面板只是開關，關掉面板不會影響排程；排程本身還是由 Windows 工作排程器執行。

## 解除安裝

雙擊 `xingqu` 資料夾裡的 **`解除安裝.cmd`**。它會先確認一次，再逐項詢問：

- 要不要刪除執行紀錄、截圖與設定（`%USERPROFILE%\xingqu` 整個資料夾）
- 要不要刪除專用瀏覽器（Edge／Chrome）的設定檔（會清掉遊戲登入狀態）

一定會移除：星曲 skill、`\xingqu\` 排程工作、桌面捷徑、Claude Code 裡星曲用的 Playwright 設定（連 9222 的那一組；設定不同就保留），並停止正在執行的工作、控制面板與專用瀏覽器。
不會移除：Node.js、Claude Code。之後要重新安裝，雙擊 `安裝.cmd` 即可。

## 權限（免得每一步都要按允許）

排程與控制面板執行時，`run-xingqu.ps1` 會自動帶入 `xingqu-core-rules\scripts\run-permissions.json`，並用 `--permission-mode dontAsk`：只開放星曲用到的 Playwright 工具、三支腳本（shot、zoom、schedule-once）、`date`，以及 `%USERPROFILE%\xingqu` 底下需要讀寫的檔案，沒列到的會直接被拒絕而不是卡住。
互動模式第一次會逐項詢問。不想逐項按的話，開 Claude Code 時帶同一份權限檔，只對那次有效：
```powershell
claude --settings "$env:USERPROFILE\.claude\skills\xingqu-core-rules\scripts\run-permissions.json"
```
**不要**把 `Bash(powershell *)` 加進全域的 `settings.json`：那等於讓 Claude 在你所有專案都能不經詢問執行任何 PowerShell 指令。

## 排程

- 最簡單的方式是用控制面板：「建立建議排程」一次建好每日排程；秘銀巡邏用「新增排程」選「秘銀巡邏」與頻率自己排。礦脈保護是 1 小時，建議選「每 50 分鐘」、時間填 06:05（每天同樣的時間表，避開 05:30 的英靈島），才來得及在到期前重置；選 1 小時以上會有空窗。
- 「星曲日常」會一項一個工作階段依序執行（每項各自一份紀錄），比一個工作階段跑完 9 項省很多用量；遇到用量上限或登入失效會停止剩下的項目。
- 秘銀巡邏由你排的固定排程觸發，輪與輪之間的現況寫在 `%USERPROFILE%\xingqu\state\mithril-patrol.md`；Claude 不會自己排下一輪。
- 同一時間只跑一個工作：時間重疊的排程或面板觸發會排隊等前一個結束（最多等 90 分鐘）；星曲日常在兩項之間會讓排隊中的工作（例如秘銀巡邏）先跑。某個工作 10 分鐘沒有任何輸出會被自動停止，不會卡住後面的排程。
- 英靈戰役：在面板齒輪「設定」選神殿、關卡與每次體力就好，不用另外排程：每輪秘銀巡邏收尾時會看體力，夠打一次就接著掃蕩，不夠就略過；選「（不設定）」就不打。也可以按「立即執行」的「英靈戰役」自己跑。只掃蕩已通關的關卡，不用體力藥水、不花鑽石；收益次數不夠時，會用背包裡的「古戰場討伐令」補到剛好打完體力（1 個補 1 次），不想用就在「設定」取消勾選；儀表板會顯示用了幾個、還剩幾個。沒有排秘銀巡邏的話，可以用「新增排程」排「每 6 小時」（體力每小時 +20、上限 200）。
- 模型：面板齒輪「設定」可分別選秘銀巡邏（預設 Sonnet）和其他項目使用的模型。
- 一次性排程只有保衛英靈島（排最接近的下一場，`defend-island-next`）會由 Claude 自己建立（core-rules 第 13 條）。秘銀巡邏進不了場時不補巡，等下一輪。
- 也可以手動建立每日排程：
  ```powershell
  powershell -ExecutionPolicy Bypass -File $env:USERPROFILE\.claude\skills\xingqu-core-rules\scripts\schedule-once.ps1 -At "2026-12-14 06:10" -Name daily-xingqu -PromptFile <指示檔路徑> -Daily
  ```
- 排程工作要在你登入 Windows 時才會跑，電腦睡眠時不會跑；筆電用電池時照常執行。
- 專用瀏覽器沒開或沒有遊戲分頁時，不會啟動 Claude（不耗用量），紀錄會寫 `BROWSER: …`。
- 單項工作最長 3 小時、星曲日常最長 6 小時（含排隊時間）。
- 執行紀錄在 `%USERPROFILE%\xingqu\logs`；工作排程器裡的 `\xingqu\` 資料夾可以看到、停用或刪除所有排程。

## 和舊版（Claude in Chrome）的差異

- 工具名稱對照、放大檢視（zoom）做法、連線健康檢查都寫在 `xingqu-core-rules` 開頭。
- 專用瀏覽器以最大化視窗開啟，並依螢幕自動放大，讓網頁高度約 667（和舊座標相同），寬度通常較寬，Claude 會依實際大小換算並以截圖確認；不會再強制縮小頁面（那會跑版）。換螢幕或改解析度後，用面板「開啟專用…」重開一次即可重新計算放大比例。想要 F11 全螢幕可在 start-browser.ps1 加 `-Fullscreen`。
- 舊版的 send_later／create_trigger 排程已改成工作排程器。
- 座標表標「推算」或「由舊框架換算」的**尚未實測**，第一次跑各項目時請在旁邊看，有偏差就讓 Claude 更新該子技能的座標。
