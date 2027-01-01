# 星曲（Wartune Ultra）自動化 Skills：Edge 版

> ⚠️ **帳號風險自行承擔**：多數網頁遊戲禁止以程式代打，使用本技能可能導致帳號被警告、停權或封號。這是個人分享的自動化設定，不是官方工具。

> 這是 Windows 專用、用 Claude Code 在背景排程執行的版本。想用平常的 Chrome 加 Claude 對話操作，請看 [Chrome 版](../README.md)。兩版的技能名稱相同，**請擇一使用**，也不要同時開著同一個角色。

透過 Claude Code＋Playwright MCP（控制專用 Edge 或 Chrome 視窗，在控制面板「設定」選，預設 Edge）代打 7road《星曲》每日項目。說「星曲」觸發主流程，或直接指名單一項目。

| Skill | 角色 | 說明 |
|---|---|---|
| [xingqu-auto-play](xingqu-auto-play/SKILL.md) | 主流程 | 依預設順序呼叫各子技能，最後彙整回報 |
| [xingqu-core-rules](xingqu-core-rules/SKILL.md) | 共用規則 | 操作安全、禁點清單、對手選擇、連線檢查（各子技能前置） |
| [xingqu-mode-arena-solo](xingqu-mode-arena-solo/SKILL.md) | 子技能 | 單人競技 |
| [xingqu-mode-arena-hero](xingqu-mode-arena-hero/SKILL.md) | 子技能 | 英靈競技（含許可名單、連敗跳過規則） |
| [xingqu-mode-secret](xingqu-mode-secret/SKILL.md) | 子技能 | 祕境（最後一個已通關的關卡掃蕩） |
| [xingqu-mode-dungeon](xingqu-mode-dungeon/SKILL.md) | 子技能 | 地下迷宮（雙倍收益掃蕩） |
| [xingqu-mode-mine](xingqu-mode-mine/SKILL.md) | 子技能 | 紫晶礦場 |
| [xingqu-mode-guard](xingqu-mode-guard/SKILL.md) | 子技能 | 守衛遠征一鍵掃蕩 |
| [xingqu-mode-levy](xingqu-mode-levy/SKILL.md) | 子技能 | 內政廳每日 5 次免費徵收 |
| [xingqu-mode-stargaze](xingqu-mode-stargaze/SKILL.md) | 子技能 | 觀星 |
| [xingqu-mode-outer](xingqu-mode-outer/SKILL.md) | 子技能 | 外城打怪（不打 BOSS） |
| [xingqu-mode-mithril-mine](xingqu-mode-mithril-mine/SKILL.md) | 獨立 | 秘銀礦場巡邏，由外部排程觸發，不在主流程內 |
| [xingqu-mode-spirit-island](xingqu-mode-spirit-island/SKILL.md) | 獨立 | 英靈島自動戰鬥，每日一輪 60/60，由使用者指名或排程觸發 |
| [xingqu-mode-defend-island](xingqu-mode-defend-island/SKILL.md) | 獨立 | 保衛英靈島（英靈島 Boss 活動），每天打一次，由使用者指名或排程觸發，會自己排最接近的下一場 |
| [xingqu-mode-voyage](xingqu-mode-voyage/SKILL.md) | 獨立 | 航海奇遇，派五艘船出海捕撈約 12 小時，只用免費，由使用者指名或排程觸發 |
| [xingqu-mode-world-boss](xingqu-mode-world-boss/SKILL.md) | 獨立 | 世界BOSS，每日台北 11:30 與 21:00，每場兩輪，由使用者指名或排程觸發 |
| [xingqu-mode-hero-campaign](xingqu-mode-hero-campaign/SKILL.md) | 獨立 | 英靈戰役，依設定的神殿與關卡掃蕩、把體力打完；秘銀礦場巡邏收尾時體力夠會接著打，也可以指名執行 |

## 安裝

雙擊 `安裝.cmd`（解除安裝：`解除安裝.cmd`），詳細步驟見 [SETUP.md](SETUP.md)。

第一次使用請在旁邊看著跑完一兩個項目。瀏覽器、角色名稱、伺服器、英靈競技許可名單、英靈戰役關卡都在控制面板的「設定」填，不用改技能檔。

> **英靈戰役會用到道具**：收益次數不夠時，會用背包裡的「古戰場討伐令」補到剛好把體力打完（1 個補 1 次），不花鑽石、不用體力藥水。不想用討伐令，在「設定」取消勾選就好；把神殿選成「（不設定）」，就完全不會打英靈戰役。
