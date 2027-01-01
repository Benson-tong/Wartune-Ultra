# 星曲控制面板：立即執行、排程管理、手動模式（暫停排程）、執行紀錄與停止、每日儀表板
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Scripts   = $PSScriptRoot
$PromptDir = Join-Path $env:USERPROFILE 'xingqu\prompts'
$LogDir    = Join-Path $env:USERPROFILE 'xingqu\logs'
$StateDir  = Join-Path $env:USERPROFILE 'xingqu\state'
$RunDir    = Join-Path $StateDir 'running'
$PauseFile = Join-Path $StateDir 'pause.json'
$TaskPath  = '\xingqu\'
foreach ($d in $PromptDir, $LogDir, $RunDir) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

# ---------------- 項目與指示 ----------------
$Common = @"

注意事項：
- 這是從星曲控制面板觸發的任務，使用者已授權執行上面指定的項目。
- 除非技能規則明確要求，否則不要建立新的排程。
- 結束時用中文，以表格與條列回報結果。
"@
function New-AutoPlayPrompt([string]$what) {
  return "用 Skill 工具載入 xingqu-auto-play（用不帶 anthropic-skills: 前綴的本機版技能），執行「$what」，依技能規則操作並回報。" + $Common
}
function New-ModePrompt([string]$skill, [string]$what) {
  return "先用 Skill 工具載入 xingqu-core-rules（用不帶 anthropic-skills: 前綴的本機版技能），依第 10 條做開工檢查；再用 Skill 工具載入 $skill，執行$what。" + $Common
}

# 秘銀巡邏：用「新增排程」排每 50 分鐘或每 N 小時；輪與輪之間的現況寫在 state\mithril-patrol.md
$MithrilPrompt = @"
先用 Skill 工具載入 xingqu-core-rules（用不帶 anthropic-skills: 前綴的本機版技能），依第 10 條做開工檢查；再用 Skill 工具載入 xingqu-mode-mithril-mine，執行一輪「秘銀礦場巡邏」。
巡邏由使用者的固定排程觸發，**不要自己排下一輪，也不要建立或修改任何排程**。
開始時用 Read 讀 %USERPROFILE%\xingqu\state\mithril-patrol.md（上一輪留下的現況，沒有這個檔就當第一輪，先進場盤點）；礦脈現況一律以畫面為準。
結束前用 Write 覆寫同一個檔案，寫入本輪的現況總覽（依技能「回報格式」第 2 點），給下一輪參考。
結束時用中文，以表格與條列回報結果，並依規則複述現況。
"@

$Items = [ordered]@{
  'all'       = @{ Label = '星曲日常'; Prompt = (New-AutoPlayPrompt '星曲') }
  'solo'      = @{ Label = '單人競技';         Prompt = (New-AutoPlayPrompt '星曲 只跑單人競技') }
  'hero'      = @{ Label = '英靈競技';         Prompt = (New-AutoPlayPrompt '星曲 只跑英靈競技') }
  'secret'    = @{ Label = '祕境';             Prompt = (New-AutoPlayPrompt '星曲 只跑祕境') }
  'dungeon'   = @{ Label = '地下迷宮';         Prompt = (New-AutoPlayPrompt '星曲 只跑地下迷宮') }
  'mine'      = @{ Label = '紫晶礦場';         Prompt = (New-AutoPlayPrompt '星曲 只跑紫晶礦場') }
  'guard'     = @{ Label = '守衛遠征';         Prompt = (New-AutoPlayPrompt '星曲 只跑守衛遠征') }
  'levy'      = @{ Label = '徵收';             Prompt = (New-AutoPlayPrompt '星曲 只跑徵收') }
  'stargaze'  = @{ Label = '觀星';             Prompt = (New-AutoPlayPrompt '星曲 只跑觀星') }
  'outer'     = @{ Label = '外城打怪';         Prompt = (New-AutoPlayPrompt '星曲 只跑外城打怪') }
  'mithril'   = @{ Label = '秘銀巡邏';         Prompt = $MithrilPrompt }
  'spirit'    = @{ Label = '英靈島自動戰鬥';   Prompt = (New-ModePrompt 'xingqu-mode-spirit-island' '英靈島自動戰鬥（每日一輪 60/60）') }
  'defend'    = @{ Label = '保衛英靈島';       Prompt = (New-ModePrompt 'xingqu-mode-defend-island' '保衛英靈島（今天的配額）') }
  'voyage'    = @{ Label = '航海奇遇';         Prompt = (New-ModePrompt 'xingqu-mode-voyage' '航海奇遇（派五艘船出海，只用免費）') }
  'campaign'  = @{ Label = '英靈戰役';         Prompt = (New-ModePrompt 'xingqu-mode-hero-campaign' '英靈戰役（依設定的神殿與關卡掃蕩，把現有體力打完）') }
  'worldboss' = @{ Label = '世界BOSS';         Prompt = (New-ModePrompt 'xingqu-mode-world-boss' '世界BOSS（目前這一場或即將開始的一場）') }
}
$ChainName = 'mithril-patrol'   # 舊版巡邏鏈的工作名稱，只用來顯示名稱
# 星曲日常：一項一個工作階段，依序執行（run-xingqu.ps1 的 sequence 檔）
$AllKeys = @('solo', 'hero', 'secret', 'dungeon', 'mine', 'guard', 'levy', 'stargaze', 'outer')
$Presets = @(
  @{ Key = 'spirit';    Time = '05:30' },
  @{ Key = 'all';       Time = '06:10' },
  @{ Key = 'worldboss'; Time = '11:26' },
  @{ Key = 'worldboss'; Time = '20:56' }
)

# 專用瀏覽器（Edge 或 Chrome，在設定裡選）
. (Join-Path $Scripts 'browser.ps1')
$script:BrowserKey = Get-XqBrowserKey
$script:BrowserName = $XqBrowsers[$script:BrowserKey].Name

# 儀表板的資料（讀紀錄、判斷狀況）
. (Join-Path $Scripts 'dashboard.ps1')

# ---------------- 共用函式 ----------------
function Show-Error([string]$msg) { [void][System.Windows.Forms.MessageBox]::Show($msg, '星曲控制面板', 'OK', 'Error') }
function Confirm-Box([string]$msg) { return ([System.Windows.Forms.MessageBox]::Show($msg, '星曲控制面板', 'YesNo', 'Question') -eq 'Yes') }

function Save-Prompt([string]$name, [string]$text) {
  $f = Join-Path $PromptDir "$name.md"
  [IO.File]::WriteAllText($f, $text, (New-Object Text.UTF8Encoding($false)))
  return $f
}

# 寫出執行用的指示檔。'all' 會寫成 sequence 檔：9 個項目各自一個指示檔，
# 名稱例如 manual-solo-seq、daily-solo-seq-0610（面板顯示仍是項目名稱）。
function Save-RunPrompt([string]$key, [string]$name) {
  if ($key -ne 'all') { return (Save-Prompt $name $Items[$key].Prompt) }
  $lines = @('#xingqu-sequence')
  foreach ($k in $AllKeys) {
    $itemName = $name -replace '-all', ('-' + $k + '-seq')
    $lines += (Save-Prompt $itemName $Items[$k].Prompt)
  }
  $f = Join-Path $PromptDir "$name.md"
  [IO.File]::WriteAllText($f, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
  return $f
}

# 紀錄檔的程序還在、而且真的是當初那個程序（比對啟動時間）才算執行中。
# 當機或斷電後，同一個程序編號可能已經被別的程式用走，不能誤關。
function Test-RunAlive($r) {
  $p = Get-Process -Id ([int]$r.pid) -ErrorAction SilentlyContinue
  if (-not $p -or -not $r.startTicks) { return $false }
  try { return ([string]$p.StartTime.ToUniversalTime().Ticks -eq [string]$r.startTicks) } catch { return $false }
}

function Get-Runs {
  $list = @()
  foreach ($f in (Get-ChildItem -Path $RunDir -Filter '*.json' -ErrorAction SilentlyContinue)) {
    try {
      $r = Get-Content -Raw -Encoding UTF8 $f.FullName | ConvertFrom-Json
      if (Test-RunAlive $r) { $list += $r }
      else { Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue }
    } catch {}
  }
  return $list
}

function Start-Run([string]$promptFile) {
  $running = @(Get-Runs)
  if ($running.Count -gt 0) {
    $names = ($running | ForEach-Object { Get-Label $_.name }) -join '、'
    if (-not (Confirm-Box "目前有工作在執行：$names`n新的工作會排隊，等它結束後才開始。要加入嗎？")) { return }
  }
  Start-Hidden 'run-xingqu.ps1' @('-PromptFile', $promptFile, '-Force')
}

# Start a script through hidden.vbs: no console window, even with Windows Terminal.
function Start-Hidden([string]$script, [string[]]$scriptArgs = @()) {
  $list = @("`"$(Join-Path $Scripts 'hidden.vbs')`"", "`"$(Join-Path $Scripts $script)`"")
  foreach ($x in $scriptArgs) { $list += "`"$x`"" }
  Start-Process -FilePath 'wscript.exe' -ArgumentList $list
}

function Stop-Run([int]$procId) {
  & taskkill.exe /T /F /PID $procId 2>&1 | Out-Null
  Remove-Item (Join-Path $RunDir "$procId.json") -Force -ErrorAction SilentlyContinue
}

function Stop-AllRuns {
  foreach ($r in @(Get-Runs)) { Stop-Run ([int]$r.pid) }
  Get-ScheduledTask -TaskPath $TaskPath -ErrorAction SilentlyContinue |
    Where-Object { $_.State -eq 'Running' } | Stop-ScheduledTask -ErrorAction SilentlyContinue
}

function Get-PauseState {
  if (-not (Test-Path $PauseFile)) { return $null }
  try { $p = Get-Content -Raw -Encoding UTF8 $PauseFile | ConvertFrom-Json } catch { return $null }
  if ($p.until -and (Get-Date) -ge [datetime]$p.until) {
    Remove-Item $PauseFile -Force -ErrorAction SilentlyContinue
    return $null
  }
  return $p
}

function Set-Pause([int]$minutes) {
  $until = $null
  if ($minutes -gt 0) { $until = (Get-Date).AddMinutes($minutes).ToString('s') }
  @{ since = (Get-Date).ToString('s'); until = $until } | ConvertTo-Json | Set-Content -Path $PauseFile -Encoding UTF8
}

function Get-Label([string]$name) {
  if ($name -eq $ChainName) { return '秘銀巡邏鏈' }
  if ($name -match '^(manual|daily|hourly)-([a-z]+)(-seq)?(-(\d+)([hm]))?') {
    $k = $Matches[2]
    if ($Items.Contains($k)) {
      $l = $Items[$k].Label
      if ($Matches[1] -eq 'daily') { return "$l（每日）" }
      if ($Matches[1] -eq 'hourly') {
        $unit = '小時'
        if ($Matches[6] -eq 'm') { $unit = '分鐘' }
        return "$l（每 $($Matches[5]) $unit）"
      }
      return $l
    }
  }
  return $name
}

function Invoke-Schedule([string]$at, [string]$name, [string]$promptFile, [switch]$Daily, [switch]$Hourly, [int]$EveryMinutes = 60) {
  $p = @{ At = $at; Name = $name; PromptFile = $promptFile }
  if ($Daily) { $p.Daily = $true }
  if ($Hourly) { $p.Hourly = $true; $p.EveryMinutes = $EveryMinutes }
  & (Join-Path $Scripts 'schedule-once.ps1') @p | Out-Null
}

function Get-TaskPromptFile($task) {
  $a = [string]$task.Actions[0].Arguments
  if ($a -match '-PromptFile "([^"]+)"') { return $Matches[1] }
  return $null
}

# ---------------- 紀錄顯示 ----------------
function Format-Log([string]$path) {
  try {
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
    $all = $sr.ReadToEnd()
    $sr.Close()
  } catch { return "（無法讀取紀錄：$($_.Exception.Message)）" }
  $sb = New-Object Text.StringBuilder
  foreach ($line in ($all -split "`r?`n")) {
    if (-not $line.Trim()) { continue }
    if (-not $line.TrimStart().StartsWith('{')) { [void]$sb.AppendLine($line); continue }
    try { $j = $line | ConvertFrom-Json } catch { [void]$sb.AppendLine($line); continue }
    if ($j.type -eq 'assistant') {
      foreach ($c in $j.message.content) {
        if ($c.type -eq 'text') { [void]$sb.AppendLine([string]$c.text) }
        elseif ($c.type -eq 'tool_use') {
          $n = ([string]$c.name) -replace '^mcp__playwright__', ''
          $in = ''
          if ($c.input) { $in = $c.input | ConvertTo-Json -Compress -Depth 5 }
          if ($in.Length -gt 160) { $in = $in.Substring(0, 160) + '…' }
          [void]$sb.AppendLine("  → $n $in")
        }
      }
    } elseif ($j.type -eq 'result') {
      [void]$sb.AppendLine('==== 結束 ====')
      if ($j.result) { [void]$sb.AppendLine([string]$j.result) }
    }
  }
  return ($sb.ToString() -replace "(?<!`r)`n", "`r`n")
}

# ---------------- 介面 ----------------
# 依螢幕 DPI 與大小自動調整：左欄（環境、手動模式、立即執行）＋右欄（排程、紀錄）
if (-not ('XqDpi' -as [type])) {
  Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class XqDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
}
[void][XqDpi]::SetProcessDPIAware()
$g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$DpiScale = $g0.DpiX / 96.0
$g0.Dispose()
function Px([double]$px) { return [int][Math]::Round($px * $DpiScale) }

$font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 10)
$fontBold = New-Object System.Drawing.Font('Microsoft JhengHei UI', 10.5, [System.Drawing.FontStyle]::Bold)
$form = New-Object System.Windows.Forms.Form
$form.Text = '星曲控制面板'
$form.AutoScaleMode = 'None'
$form.Font = $font
$form.StartPosition = 'CenterScreen'
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$fw = [int]($wa.Width * 0.82)
$fh = [int][Math]::Min($wa.Height * 0.88, $fw * 0.62)
$form.Size = New-Object System.Drawing.Size($fw, $fh)
$form.MinimumSize = New-Object System.Drawing.Size([Math]::Min((Px 980), $wa.Width), [Math]::Min((Px 620), $wa.Height))

function New-Button([string]$text, [int]$minWidth = 110) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.AutoSize = $true
  $b.MinimumSize = New-Object System.Drawing.Size((Px $minWidth), (Px 34))
  $b.Margin = New-Object System.Windows.Forms.Padding((Px 3))
  return $b
}
function New-Group([string]$text) {
  $g = New-Object System.Windows.Forms.GroupBox
  $g.Text = $text
  $g.Dock = 'Fill'
  $g.Padding = New-Object System.Windows.Forms.Padding((Px 8))
  $g.Margin = New-Object System.Windows.Forms.Padding((Px 4))
  return $g
}
function New-Table([int]$cols, [int]$rows) {
  $t = New-Object System.Windows.Forms.TableLayoutPanel
  $t.Dock = 'Fill'
  $t.ColumnCount = $cols
  $t.RowCount = $rows
  $t.Margin = New-Object System.Windows.Forms.Padding(0)
  return $t
}
function New-Flow {
  $f = New-Object System.Windows.Forms.FlowLayoutPanel
  $f.Dock = 'Fill'
  $f.WrapContents = $true
  $f.Margin = New-Object System.Windows.Forms.Padding(0)
  return $f
}
function New-StatusLabel {
  $l = New-Object System.Windows.Forms.Label
  $l.Dock = 'Fill'
  $l.Height = Px 30
  $l.TextAlign = 'MiddleLeft'
  $l.Font = $fontBold
  $l.AutoEllipsis = $true
  return $l
}
function Add-Row($table, $control, [string]$style = 'AutoSize', [float]$value = 0) {
  if ($style -eq 'Percent') { [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', $value))) }
  elseif ($style -eq 'Absolute') { [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', $value))) }
  else { [void]$table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize'))) }
  $table.Controls.Add($control)
}

# 版面骨架
$root = New-Table 2 1
$root.Padding = New-Object System.Windows.Forms.Padding((Px 6))
[void]$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 38)))
[void]$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 62)))
[void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$tabs.Padding = New-Object System.Drawing.Point((Px 16), (Px 5))
function New-Page([string]$text) {
  $pg = New-Object System.Windows.Forms.TabPage
  $pg.Text = $text
  $pg.UseVisualStyleBackColor = $false
  $pg.BackColor = [System.Drawing.SystemColors]::Control
  $tabs.TabPages.Add($pg)
  return $pg
}
$pageMain = New-Page '控制'
$pageDash = New-Page '儀表板'
$pageMain.Controls.Add($root)
$form.Controls.Add($tabs)
$left = New-Table 1 3
$right = New-Table 1 2
$root.Controls.Add($left, 0, 0)
$root.Controls.Add($right, 1, 0)

# -- 環境 --
$grpEnv = New-Group '環境'
$tEnv = New-Table 1 2
$lblEnv = New-StatusLabel
Add-Row $tEnv $lblEnv 'Absolute' (Px 32)
$fEnv = New-Flow
$fEnv.WrapContents = $false
$btnBrowser = New-Button "開啟專用 $script:BrowserName" 120
$btnCheck = New-Button '檢查環境' 100
# Gear-only settings button (Segoe UI Symbol has the gear glyph)
$btnSettings = New-Object System.Windows.Forms.Button
$btnSettings.Text = [string][char]0x2699
$btnSettings.Font = New-Object System.Drawing.Font('Segoe UI Symbol', 13)
$btnSettings.Size = New-Object System.Drawing.Size((Px 38), (Px 34))
$btnSettings.Margin = New-Object System.Windows.Forms.Padding((Px 3))
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnSettings, '設定（專用瀏覽器、角色名稱、伺服器、英靈競技許可名單、英靈戰役關卡、模型）')
$fEnv.Controls.AddRange(@($btnBrowser, $btnCheck, $btnSettings))
Add-Row $tEnv $fEnv 'Percent' 100
$grpEnv.Controls.Add($tEnv)
Add-Row $left $grpEnv 'Absolute' (Px 120)

# -- 手動模式 --
$grpPause = New-Group '手動模式（暫停排程）'
$tPause = New-Table 1 4
$lblPause = New-StatusLabel
Add-Row $tPause $lblPause 'Absolute' (Px 32)
$lblPauseHint = New-Object System.Windows.Forms.Label
$lblPauseHint.Text = '暫停時到點的排程（含秘銀巡邏）會略過'
$lblPauseHint.Dock = 'Fill'
$lblPauseHint.AutoEllipsis = $true
$lblPauseHint.TextAlign = 'MiddleLeft'
$lblPauseHint.ForeColor = [System.Drawing.Color]::DimGray
$lblPauseHint.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 9)
Add-Row $tPause $lblPauseHint 'Absolute' (Px 24)
$fPause1 = New-Flow
$cbDur = New-Object System.Windows.Forms.ComboBox
$cbDur.DropDownStyle = 'DropDownList'
$cbDur.Width = Px 130
$cbDur.Margin = New-Object System.Windows.Forms.Padding((Px 3), (Px 8), (Px 3), (Px 3))
$Durations = [ordered]@{ '30 分鐘' = 30; '1 小時' = 60; '2 小時' = 120; '3 小時' = 180; '直到我恢復' = 0 }
foreach ($d in $Durations.Keys) { [void]$cbDur.Items.Add($d) }
$cbDur.SelectedIndex = 1
$chkStop = New-Object System.Windows.Forms.CheckBox
$chkStop.Text = '同時停止正在執行的工作'
$chkStop.Checked = $true
$chkStop.AutoSize = $true
$chkStop.Margin = New-Object System.Windows.Forms.Padding((Px 6), (Px 9), (Px 3), (Px 3))
$fPause1.Controls.AddRange(@($cbDur, $chkStop))
Add-Row $tPause $fPause1 'Absolute' (Px 42)
$fPause2 = New-Flow
$btnPause = New-Button '我要手動玩：暫停排程' 190
$btnResume = New-Button '恢復排程' 110
$fPause2.Controls.AddRange(@($btnPause, $btnResume))
Add-Row $tPause $fPause2 'Percent' 100
$grpPause.Controls.Add($tPause)
Add-Row $left $grpPause 'Absolute' (Px 200)

# -- 立即執行 --
$grpRun = New-Group '立即執行（不受暫停影響）'
$flow = New-Object System.Windows.Forms.FlowLayoutPanel
$flow.Dock = 'Fill'
$flow.AutoScroll = $true
$flow.WrapContents = $true
$grpRun.Controls.Add($flow)
$RunButtons = @()
foreach ($k in $Items.Keys) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $Items[$k].Label
  $b.Tag = $k
  $b.Height = Px 40
  $b.Margin = New-Object System.Windows.Forms.Padding((Px 3))
  $b.Add_Click({
    $key = [string]$this.Tag
    if (-not (Confirm-Box "現在執行「$($Items[$key].Label)」？")) { return }
    $f = Save-RunPrompt $key "manual-$key"
    Start-Run $f
  })
  $flow.Controls.Add($b)
  $RunButtons += $b
}
# 按鈕寬度跟著欄寬變：兩欄排列
$flow.Add_Resize({
  $w = [int](($flow.ClientSize.Width - (Px 26)) / 2)
  if ($w -lt (Px 120)) { $w = $flow.ClientSize.Width - (Px 14) }
  foreach ($b in $RunButtons) { $b.Width = $w }
})
Add-Row $left $grpRun 'Percent' 100

# -- 排程 --
$grpTasks = New-Group '排程'
$tTasks = New-Table 1 2
$lvTasks = New-Object System.Windows.Forms.ListView
$lvTasks.View = 'Details'
$lvTasks.FullRowSelect = $true
$lvTasks.MultiSelect = $false
$lvTasks.HideSelection = $false
$lvTasks.Dock = 'Fill'
foreach ($c in @(@('項目', 190), @('工作名稱', 170), @('類型', 85), @('下次執行', 110), @('上次執行', 110), @('狀態', 65), @('上次結果', 80))) {
  [void]$lvTasks.Columns.Add($c[0], (Px $c[1]))
}
Add-Row $tTasks $lvTasks 'Percent' 100
$fTasks = New-Flow
$cbItem = New-Object System.Windows.Forms.ComboBox
$cbItem.DropDownStyle = 'DropDownList'
$cbItem.Width = Px 160
$cbItem.Margin = New-Object System.Windows.Forms.Padding((Px 3), (Px 8), (Px 3), (Px 3))
foreach ($k in $Items.Keys) { [void]$cbItem.Items.Add($Items[$k].Label) }
$cbItem.SelectedIndex = 0
# 頻率：每日（在選的時間）或每 N 分鐘／小時（從選的時間起算）；值是分鐘
$Freqs = [ordered]@{ '每日' = 0; '每 50 分鐘' = 50; '每 1 小時' = 60; '每 2 小時' = 120; '每 3 小時' = 180; '每 4 小時' = 240; '每 6 小時' = 360; '每 8 小時' = 480; '每 12 小時' = 720 }
$cbFreq = New-Object System.Windows.Forms.ComboBox
$cbFreq.DropDownStyle = 'DropDownList'
$cbFreq.Width = Px 100
$cbFreq.Margin = New-Object System.Windows.Forms.Padding((Px 3), (Px 8), (Px 3), (Px 3))
foreach ($k in $Freqs.Keys) { [void]$cbFreq.Items.Add($k) }
$cbFreq.SelectedIndex = 0
$dtp = New-Object System.Windows.Forms.DateTimePicker
$dtp.Format = 'Custom'
$dtp.CustomFormat = 'HH:mm'
$dtp.ShowUpDown = $true
$dtp.Width = Px 80
$dtp.Margin = New-Object System.Windows.Forms.Padding((Px 3), (Px 8), (Px 3), (Px 3))
$btnAdd     = New-Button '新增排程'
$btnPreset  = New-Button '建立建議排程'
$btnTaskRun = New-Button '立即執行' 90
$btnToggle  = New-Button '啟用／停用' 90
$btnDelete  = New-Button '刪除' 70
$btnRefresh = New-Button '重新整理' 90
$fTasks.Controls.AddRange(@($cbItem, $cbFreq, $dtp, $btnAdd, $btnPreset, $btnTaskRun, $btnToggle, $btnDelete, $btnRefresh))
Add-Row $tTasks $fTasks 'Absolute' (Px 88)
$grpTasks.Controls.Add($tTasks)
Add-Row $right $grpTasks 'Percent' 42

# -- 執行紀錄 --
$grpLogs = New-Group '執行中／最近紀錄'
$tLogs = New-Table 2 2
[void]$tLogs.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 36)))
[void]$tLogs.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 64)))
[void]$tLogs.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
[void]$tLogs.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', (Px 46))))
$lvRuns = New-Object System.Windows.Forms.ListView
$lvRuns.View = 'Details'
$lvRuns.FullRowSelect = $true
$lvRuns.MultiSelect = $false
$lvRuns.HideSelection = $false
$lvRuns.Dock = 'Fill'
foreach ($c in @(@('開始時間', 95), @('項目', 150), @('狀態', 65))) { [void]$lvRuns.Columns.Add($c[0], (Px $c[1])) }
$tLogs.Controls.Add($lvRuns, 0, 0)
$fLogBtns = New-Flow
$btnStop    = New-Button '停止選取的工作' 130
$btnStopAll = New-Button '全部停止' 100
$fLogBtns.Controls.AddRange(@($btnStop, $btnStopAll))
$tLogs.Controls.Add($fLogBtns, 0, 1)
$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = 'Vertical'
$txtLog.WordWrap = $true
$txtLog.Dock = 'Fill'
$txtLog.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 9.5)
$tLogs.Controls.Add($txtLog, 1, 0)
$tLogs.SetRowSpan($txtLog, 2)
$grpLogs.Controls.Add($tLogs)
Add-Row $right $grpLogs 'Percent' 58

# -- 儀表板分頁 --
$dash = New-Table 1 2
$dash.Padding = New-Object System.Windows.Forms.Padding((Px 6))
$pageDash.Controls.Add($dash)
$tDashTop = New-Table 5 1
[void]$tDashTop.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
foreach ($i in 1..4) { [void]$tDashTop.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize'))) }
[void]$tDashTop.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
$lblDash = New-StatusLabel
$lblDash.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 12, [System.Drawing.FontStyle]::Bold)
$btnDashRefresh = New-Button '重新整理' 90
$tDashTop.Controls.Add($lblDash, 0, 0)
$btnDayPrev = New-Button '◀ 前一天' 90
$btnDayNext = New-Button '後一天 ▶' 90
$cbDay = New-Object System.Windows.Forms.ComboBox
$cbDay.DropDownStyle = 'DropDownList'
$cbDay.Width = Px 130
$cbDay.Margin = New-Object System.Windows.Forms.Padding((Px 3), (Px 7), (Px 3), (Px 3))
$tip.SetToolTip($cbDay, '選日期看過去的紀錄（紀錄保留 14 天，05:00 換日）')
$tDashTop.Controls.Add($btnDayPrev, 1, 0)
$tDashTop.Controls.Add($cbDay, 2, 0)
$tDashTop.Controls.Add($btnDayNext, 3, 0)
$tDashTop.Controls.Add($btnDashRefresh, 4, 0)
Add-Row $dash $tDashTop 'Absolute' (Px 44)
$dashBody = New-Table 2 1
[void]$dashBody.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 64)))
[void]$dashBody.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 36)))
[void]$dashBody.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
Add-Row $dash $dashBody 'Percent' 100
$dashLeft = New-Table 1 2
$dashBody.Controls.Add($dashLeft, 0, 0)

function New-DashList($cols) {
  $lv = New-Object System.Windows.Forms.ListView
  $lv.View = 'Details'
  $lv.FullRowSelect = $true
  $lv.MultiSelect = $false
  $lv.HideSelection = $false
  $lv.ShowItemToolTips = $true
  $lv.Dock = 'Fill'
  foreach ($c in $cols) { [void]$lv.Columns.Add($c[0], (Px $c[1])) }
  return $lv
}
# 「說明」欄填滿剩下的寬度
function Set-FillColumn($lv, [int]$index) {
  $rest = $lv.ClientSize.Width - 2
  for ($i = 0; $i -lt $lv.Columns.Count; $i++) { if ($i -ne $index) { $rest -= $lv.Columns[$i].Width } }
  if ($rest -lt (Px 160)) { $rest = Px 160 }
  if ($lv.Columns[$index].Width -ne $rest) { $lv.Columns[$index].Width = $rest }
}
$grpAtt = New-Group '需要注意'
$tAtt = New-Table 1 2
$lvAtt = New-DashList @(@('項目', 150), @('狀況', 400))
$lvAtt.Add_Resize({ Set-FillColumn $lvAtt 1 })
Add-Row $tAtt $lvAtt 'Percent' 100
$fAtt = New-Flow
$btnAck = New-Button '標示已處理' 110
$btnAck.Enabled = $false
$tip.SetToolTip($btnAck, '看過或處理好了就按這個，這一則不再顯示')
$fAtt.Controls.Add($btnAck)
Add-Row $tAtt $fAtt 'Absolute' (Px 42)
$grpAtt.Controls.Add($tAtt)
Add-Row $dashLeft $grpAtt 'Percent' 36
$grpDay = New-Group '今日各項（05:00 換日）'
$lvDay = New-DashList @(@('項目', 150), @('狀態', 120), @('說明', 300), @('時間', 165))
$lvDay.Add_Resize({ Set-FillColumn $lvDay 2 })
$grpDay.Controls.Add($lvDay)
Add-Row $dashLeft $grpDay 'Percent' 64
$grpReport = New-Group '回報內容（點左邊的項目）'
$txtReport = New-Object System.Windows.Forms.TextBox
$txtReport.Multiline = $true
$txtReport.ReadOnly = $true
$txtReport.ScrollBars = 'Vertical'
$txtReport.Dock = 'Fill'
$txtReport.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 9.5)
$grpReport.Controls.Add($txtReport)
$dashBody.Controls.Add($grpReport, 1, 0)

# ---------------- 更新畫面 ----------------
# Only touch controls when something actually changed, and double-buffer the
# lists, so the 3-second refresh does not make the window flicker.
function Enable-DoubleBuffer($ctl) {
  try { $ctl.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($ctl, $true, $null) } catch {}
}
Enable-DoubleBuffer $lvTasks
Enable-DoubleBuffer $lvRuns
Enable-DoubleBuffer $lvAtt
Enable-DoubleBuffer $lvDay
function Set-Status($lbl, [string]$text, $color) {
  if ($lbl.Text -ne $text) { $lbl.Text = $text }
  if ($lbl.ForeColor -ne $color) { $lbl.ForeColor = $color }
}
$script:TasksSig = $null
$script:RunsSig = $null
$script:EdgeState = 'ok'   # 第一次檢查前不誤報
$script:DashTasks = @()
function Update-Env {
  $tabs = $null
  $want = $XqBrowsers[$script:BrowserKey].Name
  try { $tabs = Invoke-RestMethod 'http://127.0.0.1:9222/json/list' -TimeoutSec 2 } catch { $tabs = $null }
  if ($null -eq $tabs) {
    $script:BrowserName = $want
    $script:EdgeState = 'closed'
    Set-Status $lblEnv ("● 專用 $want 沒有開啟（按下面「開啟專用 $want」）") ([System.Drawing.Color]::Firebrick)
    return
  }
  # 顯示實際開著的那一個；和設定不同時提醒可以切換（兩個都能正常執行）
  $open = Get-XqOpenBrowser
  if ($open) { $script:BrowserName = $XqBrowsers[$open].Name }
  $now = $script:BrowserName
  $game = @($tabs | Where-Object { $_.type -eq 'page' -and ([string]$_.url) -like '*wan.com*' })
  if ($game.Count -gt 0) {
    $script:EdgeState = 'ok'
    Set-Status $lblEnv ("● 專用 $now 已開啟，遊戲分頁正常") ([System.Drawing.Color]::ForestGreen)
  } else {
    $script:EdgeState = 'notab'
    Set-Status $lblEnv ("● 專用 $now 已開啟，但沒有遊戲分頁（請在裡面打開遊戲並登入）") ([System.Drawing.Color]::DarkOrange)
  }
  if ($open -and $open -ne $script:BrowserKey) { Set-Status $lblEnv ("● 開著的是 $now，設定是 $want（按下面切換）") ([System.Drawing.Color]::DarkOrange) }
}

function Update-Pause {
  $p = Get-PauseState
  if ($null -eq $p) {
    Set-Status $lblPause ('● 排程正常執行中') ([System.Drawing.Color]::ForestGreen)
  } elseif ($p.until) {
    Set-Status $lblPause ('■ 排程暫停到 ' + ([datetime]$p.until).ToString('HH:mm')) ([System.Drawing.Color]::DarkOrange)
  } else {
    Set-Status $lblPause ('■ 排程暫停中（直到手動恢復）') ([System.Drawing.Color]::DarkOrange)
  }
}

function Update-Tasks {
  $rows = @()
  $dashTasks = @()
  foreach ($t in @(Get-ScheduledTask -TaskPath $TaskPath -ErrorAction SilentlyContinue)) {
    try { $dashTasks += ConvertTo-DashTask $t } catch {}
    $info = $t | Get-ScheduledTaskInfo
    $trig = $t.Triggers | Select-Object -First 1
    $kind = '單次'
    if ($trig -and $trig.CimClass.CimClassName -eq 'MSFT_TaskDailyTrigger') { $kind = '每日' }
    if ($trig -and $trig.Repetition -and $trig.Repetition.Interval) {
      try {
        $h = [System.Xml.XmlConvert]::ToTimeSpan([string]$trig.Repetition.Interval).TotalHours
        $kind = '每 {0} 小時' -f [math]::Round($h, 1)
        if ($h -ne [math]::Floor($h)) { $kind = '每 {0} 分鐘' -f [math]::Round($h * 60) }
      } catch { $kind = '重複' }
    }
    $next = '-'
    if ($info.NextRunTime) { $next = $info.NextRunTime.ToString('MM-dd HH:mm') }
    $last = '-'
    if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) { $last = $info.LastRunTime.ToString('MM-dd HH:mm') }
    $st = [string]$t.State
    $stText = $st
    if ($st -eq 'Ready') { $stText = '啟用' } elseif ($st -eq 'Disabled') { $stText = '停用' } elseif ($st -eq 'Running') { $stText = '執行中' }
    $res = '-'
    if ($last -ne '-') { $res = '0x{0:X}' -f [int64]$info.LastTaskResult; if ($info.LastTaskResult -eq 0) { $res = '成功' } }
    $rows += , @((Get-Label $t.TaskName), $t.TaskName, $kind, $next, $last, $stText, $res, $st)
  }
  $script:DashTasks = $dashTasks
  $sig = ($rows | ForEach-Object { $_ -join '|' }) -join "`n"
  if ($sig -eq $script:TasksSig) { return }
  $script:TasksSig = $sig
  $sel = $null
  if ($lvTasks.SelectedItems.Count -gt 0) { $sel = [string]$lvTasks.SelectedItems[0].Tag }
  $lvTasks.BeginUpdate()
  $lvTasks.Items.Clear()
  foreach ($r in $rows) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$r[0])
    for ($i = 1; $i -le 6; $i++) { [void]$it.SubItems.Add([string]$r[$i]) }
    $it.Tag = $r[1]
    if ($r[7] -eq 'Disabled') { $it.ForeColor = [System.Drawing.Color]::Gray }
    [void]$lvTasks.Items.Add($it)
    if ($sel -and $r[1] -eq $sel) { $it.Selected = $true }
  }
  $lvTasks.EndUpdate()
}

$script:ShownLog = $null
$script:ShownStamp = $null
$script:Rebuilding = $false
function Update-Runs {
  $running = @{}
  foreach ($r in @(Get-Runs)) { $running[[string]$r.log] = [int]$r.pid }
  $logs = @(Get-ChildItem -Path $LogDir -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 30)
  $rows = @()
  foreach ($f in $logs) {
    $stamp = '-'; $nm = $f.BaseName
    if ($f.BaseName -match '^(\d{8})-(\d{6})-(.+)$') {
      $stamp = '{0}-{1} {2}:{3}' -f $Matches[1].Substring(4, 2), $Matches[1].Substring(6, 2), $Matches[2].Substring(0, 2), $Matches[2].Substring(2, 2)
      $nm = $Matches[3]
    }
    $isRun = $running.ContainsKey($f.FullName)
    $state = '結束'
    if ($isRun) { $state = '執行中' }
    $rows += , @($stamp, (Get-Label $nm), $state, $f.FullName)
  }
  $sig = ($rows | ForEach-Object { $_ -join '|' }) -join "`n"
  if ($sig -ne $script:RunsSig) {
    $script:RunsSig = $sig
    $sel = $null
    if ($lvRuns.SelectedItems.Count -gt 0) { $sel = [string]$lvRuns.SelectedItems[0].Tag }
    $script:Rebuilding = $true
    $lvRuns.BeginUpdate()
    $lvRuns.Items.Clear()
    foreach ($r in $rows) {
      $it = New-Object System.Windows.Forms.ListViewItem([string]$r[0])
      [void]$it.SubItems.Add([string]$r[1])
      [void]$it.SubItems.Add([string]$r[2])
      $it.Tag = $r[3]
      if ($r[2] -eq '執行中') { $it.ForeColor = [System.Drawing.Color]::Blue }
      [void]$lvRuns.Items.Add($it)
      if ($sel -and $r[3] -eq $sel) { $it.Selected = $true }
    }
    if ($lvRuns.SelectedItems.Count -eq 0 -and $lvRuns.Items.Count -gt 0) { $lvRuns.Items[0].Selected = $true }
    $lvRuns.EndUpdate()
    $script:Rebuilding = $false
  }
  Update-LogView
}

function Update-LogView {
  if ($lvRuns.SelectedItems.Count -eq 0) {
    if ($txtLog.TextLength -gt 0) { $txtLog.Clear() }
    $script:ShownLog = $null
    return
  }
  $path = [string]$lvRuns.SelectedItems[0].Tag
  if (-not (Test-Path $path)) { return }
  $stamp = (Get-Item $path).LastWriteTimeUtc.Ticks
  if ($path -eq $script:ShownLog -and $stamp -eq $script:ShownStamp) { return }
  $new = Format-Log $path
  $old = $txtLog.Text
  if ($path -eq $script:ShownLog -and $new.Length -ge $old.Length -and $new.StartsWith($old)) {
    # same log, only new lines: append them (keeps the view steady)
    if ($new.Length -gt $old.Length) { $txtLog.AppendText($new.Substring($old.Length)) }
  } else {
    $txtLog.Text = $new
    $txtLog.SelectionStart = $txtLog.TextLength
    $txtLog.ScrollToCaret()
  }
  $script:ShownLog = $path
  $script:ShownStamp = $stamp
}

# ---- 儀表板 ----
$AckFile = Join-Path $StateDir 'dashboard-ack.json'
$ImportFile = Join-Path $StateDir 'dashboard-import.json'   # 選填：從別處匯入的紀錄
$script:DashData = $null
$script:DashSig = $null
$script:DashFilling = $false
$script:DashDay = $null    # 正在看的過去遊戲日；$null 是今天
$script:DashDays = @()
# 符號＋文字＋顏色一起標示，不只靠顏色分辨
$DashMark = @{ good = '✔'; info = '●'; wait = '…'; warn = '▲'; bad = '✖'; off = '－' }
$DashColor = @{
  good = [System.Drawing.Color]::FromArgb(22, 110, 50);  info = [System.Drawing.Color]::FromArgb(40, 80, 150)
  wait = [System.Drawing.Color]::FromArgb(70, 70, 70);   warn = [System.Drawing.Color]::FromArgb(160, 85, 0)
  bad  = [System.Drawing.Color]::FromArgb(180, 25, 25);  off  = [System.Drawing.Color]::Gray
}
# 日期選單：第一個是今天。清單有變才重填；正在看的日子已被清掉就回到今天
function Update-DashDays {
  $days = @(Get-DashDays (Get-Date) $LogDir $ImportFile)
  if ((@($days | ForEach-Object { $_.Ticks }) -join ',') -ne (@($script:DashDays | ForEach-Object { $_.Ticks }) -join ',')) {
    $script:DashDays = $days
    $script:DashFilling = $true
    $cbDay.BeginUpdate(); $cbDay.Items.Clear()
    for ($i = 0; $i -lt $days.Count; $i++) {
      $t = $days[$i].ToString('MM-dd')
      if ($i -eq 0) { $t += '（今天）' }
      [void]$cbDay.Items.Add($t)
    }
    $cbDay.EndUpdate()
    $script:DashFilling = $false
  }
  $at = 0
  if ($null -ne $script:DashDay) { $at = [Array]::IndexOf($script:DashDays, $script:DashDay) }
  if ($at -le 0) { $at = 0; $script:DashDay = $null }
  if ($cbDay.SelectedIndex -ne $at) { $script:DashFilling = $true; $cbDay.SelectedIndex = $at; $script:DashFilling = $false }
  $btnDayPrev.Enabled = ($at -lt $script:DashDays.Count - 1)
  $btnDayNext.Enabled = ($at -gt 0)
}
function Select-DashDay([int]$index) {
  if ($index -lt 0 -or $index -ge $script:DashDays.Count) { return }
  $script:DashDay = $null
  if ($index -gt 0) { $script:DashDay = $script:DashDays[$index] }
  $lvAtt.SelectedItems.Clear(); $lvDay.SelectedItems.Clear()
  $txtReport.Text = ''
  Update-Dash
}
function Update-Dash {
  $running = @{}
  foreach ($r in @(Get-Runs)) { $running[[string]$r.log] = [string]$r.name }
  $old = $null
  try {
    Update-DashDays
    $acks = Get-DashAcks $AckFile
    $d = Get-DashboardData (Get-Date) $LogDir $script:DashTasks $running $script:EdgeState ($null -ne (Get-PauseState)) $acks $ImportFile
    if ($null -ne $script:DashDay) { $old = Get-DashboardData $script:DashDay.AddDays(1).AddSeconds(-1) $LogDir @() @{} '' $false $acks $ImportFile $true }
  } catch {
    Set-Status $lblDash "儀表板讀取失敗：$($_.Exception.Message)" $DashColor.bad
    return
  }
  $n = $d.Attention.Count
  $title = '儀表板'
  if ($n -gt 0) { $title = "儀表板（$n）" }
  if ($pageDash.Text -ne $title) { $pageDash.Text = $title }
  # 分頁標題一直是今天的件數；下面的內容是選到的那一天
  $attTitle = '需要注意'; $dayTitle = '今日各項（05:00 換日）'; $none = '目前沒有需要注意的事'
  if ($old) {
    $d = $old
    $n = $d.Attention.Count
    $md = $d.Day.ToString('MM-dd')
    $attTitle = "$md 當天的提醒"; $dayTitle = "$md 各項（05:00 換日）"; $none = '那天沒有提醒'
  }
  if ($grpAtt.Text -ne $attTitle) { $grpAtt.Text = $attTitle }
  if ($grpDay.Text -ne $dayTitle) { $grpDay.Text = $dayTitle }
  $script:DashData = $d
  $head = '{0} 遊戲日　已完成 {1}／{2}　' -f $d.Day.ToString('MM-dd'), $d.Done, $d.Total
  if ($old) { Set-Status $lblDash ($head + "過去紀錄，$n 則提醒") $DashColor.info }
  elseif ($n -eq 0) { Set-Status $lblDash ($head + '✔ 沒有需要注意的事') $DashColor.good }
  elseif ($d.Attention[0].Level -eq 'bad') { Set-Status $lblDash ($head + "✖ 有 $n 件需要注意") $DashColor.bad }
  else { Set-Status $lblDash ($head + "▲ 有 $n 件需要注意") $DashColor.warn }
  $sig = $d.Day.ToString('yyyyMMdd') + '#' + (@($d.Attention | ForEach-Object { $_.Level, $_.Item, $_.Text, $_.Id -join '|' }) + '##' +
          @($d.Rows | ForEach-Object { $_.Key, $_.State, $_.Level, $_.Note, $_.When -join '|' })) -join "`n"
  if ($sig -eq $script:DashSig) { return }
  $script:DashSig = $sig
  $selAtt = $null; $selDay = $null
  if ($lvAtt.SelectedItems.Count -gt 0 -and $lvAtt.SelectedItems[0].Tag) { $selAtt = $lvAtt.SelectedItems[0].Tag.Item + $lvAtt.SelectedItems[0].Tag.Text }
  if ($lvDay.SelectedItems.Count -gt 0) { $selDay = $lvDay.SelectedItems[0].Tag.Key }
  $script:DashFilling = $true
  $lvAtt.BeginUpdate(); $lvDay.BeginUpdate()
  $lvAtt.Items.Clear(); $lvDay.Items.Clear()
  foreach ($a in $d.Attention) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]($DashMark[$a.Level] + ' ' + $a.Item))
    [void]$it.SubItems.Add([string]$a.Text)
    $it.ForeColor = $DashColor[$a.Level]
    $it.ToolTipText = [string]$a.Text
    $it.Tag = $a
    [void]$lvAtt.Items.Add($it)
    if ($selAtt -and ($a.Item + $a.Text) -eq $selAtt) { $it.Selected = $true }
  }
  if ($n -eq 0) {
    $it = New-Object System.Windows.Forms.ListViewItem('✔ 沒有')
    [void]$it.SubItems.Add($none)
    $it.ForeColor = $DashColor.good
    [void]$lvAtt.Items.Add($it)
  }
  foreach ($r in $d.Rows) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$r.Label)
    $it.UseItemStyleForSubItems = $false
    $st = $it.SubItems.Add([string]($DashMark[$r.Level] + ' ' + $r.State))
    $st.ForeColor = $DashColor[$r.Level]
    $st.Font = $fontBold
    [void]$it.SubItems.Add([string]$r.Note)
    [void]$it.SubItems.Add([string]$r.When)
    $it.ToolTipText = [string]$r.Note
    $it.Tag = $r
    [void]$lvDay.Items.Add($it)
    if ($selDay -and $r.Key -eq $selDay) { $it.Selected = $true }
  }
  $lvAtt.EndUpdate(); $lvDay.EndUpdate()
  $script:DashFilling = $false
  $btnAck.Enabled = ($lvAtt.SelectedItems.Count -gt 0 -and $lvAtt.SelectedItems[0].Tag -and [bool]$lvAtt.SelectedItems[0].Tag.Id)
}

function Show-DashReport([string]$title, [string]$note, $run) {
  $text = $title + "`r`n"
  if ($note) { $text += $note + "`r`n" }
  if ($run) {
    if ($run.When) { $text += "時間：$($run.When)" }
    else { $text += '執行時間：{0} → {1}' -f $run.Start.ToString('MM-dd HH:mm'), $run.End.ToString('HH:mm') }
    $text += "`r`n`r`n"
    if ($run.Report) { $text += ($run.Report -replace "(?<!`r)`n", "`r`n") } else { $text += '（這次沒有留下回報，過程請看「控制」分頁的紀錄）' }
  } else { $text += "`r`n（沒有對應的執行紀錄）" }
  if ($txtReport.Text -ne $text) { $txtReport.Text = $text; $txtReport.SelectionStart = 0; $txtReport.ScrollToCaret() }
}

# ---------------- 設定（選填） ----------------
$SettingsFile = Join-Path $env:USERPROFILE 'xingqu\config\settings.json'
$CampaignTemples = @('風暴神殿', '裏斯神廟')   # 英靈戰役的兩個神殿，各 56 關
function Get-Settings {
  $o = @{ browser = 'edge'; character = ''; server = ''; heroAllowList = @(); campaignTemple = ''; campaignStage = 0; campaignStamina = 90; campaignUseToken = $true; mithrilModel = 'sonnet'; defaultModel = 'default' }
  if (Test-Path $SettingsFile) {
    try {
      $j = Get-Content -Raw -Encoding UTF8 $SettingsFile | ConvertFrom-Json
      if ($j.browser -and $XqBrowsers.Contains([string]$j.browser)) { $o.browser = ([string]$j.browser).ToLower() }
      if ($j.character) { $o.character = [string]$j.character }
      if ($j.server) { $o.server = [string]$j.server }
      if ($j.heroAllowList) { $o.heroAllowList = @($j.heroAllowList | ForEach-Object { [string]$_ } | Where-Object { $_ }) }
      if ($CampaignTemples -contains [string]$j.campaignTemple) { $o.campaignTemple = [string]$j.campaignTemple }
      $n = 0
      if ([int]::TryParse([string]$j.campaignStage, [ref]$n) -and $n -ge 1 -and $n -le 56) { $o.campaignStage = $n }
      if ([int]::TryParse([string]$j.campaignStamina, [ref]$n) -and $n -ge 1 -and $n -le 200) { $o.campaignStamina = $n }
      if ($null -ne $j.campaignUseToken) { $o.campaignUseToken = ([string]$j.campaignUseToken -ne 'False') }   # 沒寫過就當作要補
      if ($j.mithrilModel) { $o.mithrilModel = [string]$j.mithrilModel }
      if ($j.defaultModel) { $o.defaultModel = [string]$j.defaultModel }
    } catch {}
  }
  return $o
}
function Save-Settings($o) {
  New-Item -ItemType Directory -Force -Path (Split-Path $SettingsFile) | Out-Null
  $obj = [ordered]@{ browser = $o.browser; character = $o.character; server = $o.server; heroAllowList = @($o.heroAllowList); campaignTemple = $o.campaignTemple; campaignStage = $o.campaignStage; campaignStamina = $o.campaignStamina; campaignUseToken = [bool]$o.campaignUseToken; mithrilModel = $o.mithrilModel; defaultModel = $o.defaultModel }
  # 保留這一版不認識的欄位（較新版本寫的設定），避免存檔時清掉
  if (Test-Path $SettingsFile) {
    try { foreach ($q in (Get-Content -Raw -Encoding UTF8 $SettingsFile | ConvertFrom-Json).PSObject.Properties) { if (-not $obj.Contains($q.Name)) { $obj[$q.Name] = $q.Value } } } catch {}
  }
  [IO.File]::WriteAllText($SettingsFile, ($obj | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding($false)))
}
function Show-SettingsDialog {
  $s = Get-Settings
  $d = New-Object System.Windows.Forms.Form
  $d.Text = '設定（全部選填）'
  $d.AutoScaleMode = 'None'
  $d.Font = $font
  $d.FormBorderStyle = 'FixedDialog'
  $d.MaximizeBox = $false
  $d.MinimizeBox = $false
  $d.StartPosition = 'CenterParent'
  $d.ClientSize = New-Object System.Drawing.Size((Px 560), (Px 770))
  $t = New-Table 1 21
  $t.Padding = New-Object System.Windows.Forms.Padding((Px 14))
  $d.Controls.Add($t)
  function New-Lbl([string]$text, [bool]$hint = $false) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Dock = 'Fill'
    $l.TextAlign = 'BottomLeft'
    if ($hint) { $l.ForeColor = [System.Drawing.Color]::DimGray; $l.Font = New-Object System.Drawing.Font('Microsoft JhengHei UI', 9); $l.TextAlign = 'TopLeft' }
    else { $l.Font = $fontBold }
    return $l
  }
  $cbBrowser = New-Object System.Windows.Forms.ComboBox
  $cbBrowser.DropDownStyle = 'DropDownList'
  $cbBrowser.Dock = 'Fill'
  foreach ($k in $XqBrowsers.Keys) {
    $text = $XqBrowsers[$k].Name
    if (-not (Get-XqBrowserExe $k)) { $text += '（這台電腦沒有安裝）' }
    [void]$cbBrowser.Items.Add($text)
  }
  $cbBrowser.SelectedIndex = [array]::IndexOf(@($XqBrowsers.Keys), $s.browser)
  $tbChar = New-Object System.Windows.Forms.TextBox; $tbChar.Dock = 'Fill'; $tbChar.Text = $s.character
  $tbServer = New-Object System.Windows.Forms.TextBox; $tbServer.Dock = 'Fill'; $tbServer.Text = $s.server
  $tbAllow = New-Object System.Windows.Forms.TextBox; $tbAllow.Dock = 'Fill'; $tbAllow.Multiline = $true; $tbAllow.ScrollBars = 'Vertical'
  $tbAllow.Text = (@($s.heroAllowList) -join "`r`n")
  # 英靈戰役：神殿、關卡、每次體力排在同一列
  $fCamp = New-Object System.Windows.Forms.FlowLayoutPanel
  $fCamp.Dock = 'Fill'; $fCamp.WrapContents = $false; $fCamp.Margin = New-Object System.Windows.Forms.Padding(0)
  $cbTemple = New-Object System.Windows.Forms.ComboBox
  $cbTemple.DropDownStyle = 'DropDownList'; $cbTemple.Width = Px 150
  foreach ($x in @('（不設定）') + $CampaignTemples) { [void]$cbTemple.Items.Add($x) }
  $cbTemple.SelectedIndex = [array]::IndexOf($CampaignTemples, $s.campaignTemple) + 1
  function New-Num([int]$min, [int]$max, [int]$value) {
    $n = New-Object System.Windows.Forms.NumericUpDown
    $n.Minimum = $min; $n.Maximum = $max; $n.Value = [Math]::Max($min, [Math]::Min($max, $value)); $n.Width = Px 60
    return $n
  }
  function New-Word([string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $true; $l.Margin = New-Object System.Windows.Forms.Padding((Px 6), (Px 7), 0, 0)
    return $l
  }
  $numStage = New-Num 1 56 $s.campaignStage
  $numStam = New-Num 1 200 $s.campaignStamina
  $fCamp.Controls.AddRange(@($cbTemple, (New-Word '第'), $numStage, (New-Word '關，每次體力'), $numStam))
  $chkToken = New-Object System.Windows.Forms.CheckBox
  $chkToken.Text = '收益次數不夠時，用背包裡的「古戰場討伐令」補（1 個補 1 次）'
  $chkToken.Dock = 'Fill'; $chkToken.Checked = [bool]$s.campaignUseToken
  # 模型：顯示文字 -> claude --model 的值（default = 不指定，用帳號預設）
  $ModelChoices = [ordered]@{ '預設（帳號預設模型）' = 'default'; 'Sonnet（較省）' = 'sonnet'; 'Opus（較強、較耗用量）' = 'opus'; 'Haiku（最省，可能不夠穩）' = 'haiku' }
  function New-ModelBox([string]$value) {
    $cb = New-Object System.Windows.Forms.ComboBox
    $cb.DropDownStyle = 'DropDownList'
    $cb.Dock = 'Fill'
    foreach ($k in $ModelChoices.Keys) { [void]$cb.Items.Add($k) }
    $idx = [array]::IndexOf(@($ModelChoices.Values), $value)
    if ($idx -lt 0) { $idx = 0 }
    $cb.SelectedIndex = $idx
    return $cb
  }
  $cbMithril = New-ModelBox $s.mithrilModel
  $cbDefault = New-ModelBox $s.defaultModel
  Add-Row $t (New-Lbl '專用瀏覽器') 'Absolute' (Px 28)
  Add-Row $t $cbBrowser 'Absolute' (Px 32)
  Add-Row $t (New-Lbl '和平常用的視窗分開，第一次要登入遊戲。一次只開一個；儲存後按「開啟專用…」切換。' $true) 'Absolute' (Px 26)
  Add-Row $t (New-Lbl '角色名稱') 'Absolute' (Px 28)
  Add-Row $t $tbChar 'Absolute' (Px 32)
  Add-Row $t (New-Lbl '秘銀礦場斷線時用來核對並自動重新登入、在房間裡找自己的礦。沒填：斷線會停下回報。' $true) 'Absolute' (Px 40)
  Add-Row $t (New-Lbl '伺服器（登入頁顯示的名稱）') 'Absolute' (Px 28)
  Add-Row $t $tbServer 'Absolute' (Px 32)
  Add-Row $t (New-Lbl '填了的話，自動重新登入時多核對伺服器名稱。' $true) 'Absolute' (Px 26)
  Add-Row $t (New-Lbl '英靈競技許可名單（一行一位，依優先順序）') 'Absolute' (Px 28)
  Add-Row $t $tbAllow 'Percent' 100
  Add-Row $t (New-Lbl '戰力略高於你時仍允許挑戰的玩家，名字要完全一致。沒填：只打戰力比你低的對手。' $true) 'Absolute' (Px 40)
  Add-Row $t (New-Lbl '英靈戰役') 'Absolute' (Px 28)
  Add-Row $t $fCamp 'Absolute' (Px 36)
  Add-Row $t $chkToken 'Absolute' (Px 30)
  Add-Row $t (New-Lbl '只掃蕩已通關的關卡，不花鑽石、不用藥水。秘銀巡邏後體力夠就打；不設定就不打。' $true) 'Absolute' (Px 26)
  Add-Row $t (New-Lbl '秘銀巡邏使用的模型') 'Absolute' (Px 28)
  Add-Row $t $cbMithril 'Absolute' (Px 32)
  Add-Row $t (New-Lbl '其他項目使用的模型') 'Absolute' (Px 28)
  Add-Row $t $cbDefault 'Absolute' (Px 32)
  $fb = New-Object System.Windows.Forms.FlowLayoutPanel
  $fb.Dock = 'Fill'
  $fb.FlowDirection = 'RightToLeft'
  $btnCancel = New-Button '取消' 90
  $btnSave = New-Button '儲存' 90
  $fb.Controls.AddRange(@($btnCancel, $btnSave))
  Add-Row $t $fb 'Absolute' (Px 48)
  $d.CancelButton = $btnCancel
  $btnCancel.Add_Click({ $d.Close() })
  $btnSave.Add_Click({
    $pick = @($XqBrowsers.Keys)[$cbBrowser.SelectedIndex]
    if ($pick -ne $s.browser -and -not (Get-XqBrowserExe $pick)) { Show-Error "這台電腦沒有安裝 $($XqBrowsers[$pick].Name)，請先安裝或選另一個。"; return }
    $o = @{
      browser       = $pick
      character     = $tbChar.Text.Trim()
      server        = $tbServer.Text.Trim()
      heroAllowList = @($tbAllow.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ })
      campaignTemple  = ''
      campaignStage   = 0
      campaignStamina = [int]$numStam.Value
      campaignUseToken = $chkToken.Checked
      mithrilModel  = @($ModelChoices.Values)[$cbMithril.SelectedIndex]
      defaultModel  = @($ModelChoices.Values)[$cbDefault.SelectedIndex]
    }
    if ($cbTemple.SelectedIndex -gt 0) { $o.campaignTemple = $CampaignTemples[$cbTemple.SelectedIndex - 1]; $o.campaignStage = [int]$numStage.Value }
    try {
      Save-Settings $o
      $script:BrowserKey = $pick
      $btnBrowser.Text = "開啟專用 $($XqBrowsers[$pick].Name)"
      Update-Env
      $done = '已儲存設定。'
      if ($pick -ne $s.browser) { $done += "`n要換成 $($XqBrowsers[$pick].Name)，請按「開啟專用 $($XqBrowsers[$pick].Name)」，並在新視窗登入遊戲。" }
      [void][System.Windows.Forms.MessageBox]::Show($done, '星曲控制面板', 'OK', 'Information')
      $d.Close()
    } catch { Show-Error "儲存失敗：$($_.Exception.Message)" }
  })
  [void]$d.ShowDialog($form)
  $d.Dispose()
}

# ---------------- 事件 ----------------
$btnSettings.Add_Click({ Show-SettingsDialog })
$btnPause.Add_Click({
  $min = $Durations[[string]$cbDur.SelectedItem]
  Set-Pause $min
  if ($chkStop.Checked) { Stop-AllRuns }
  Update-Pause; Update-Runs; Update-Tasks
})
$btnResume.Add_Click({
  Remove-Item $PauseFile -Force -ErrorAction SilentlyContinue
  Update-Pause
})

$btnAdd.Add_Click({
  $key = @($Items.Keys)[$cbItem.SelectedIndex]
  $every = [int]@($Freqs.Values)[$cbFreq.SelectedIndex]
  $hhmm = $dtp.Value.ToString('HH:mm')
  try {
    if ($every -eq 0) {
      $name = 'daily-{0}-{1}' -f $key, $dtp.Value.ToString('HHmm')
      $f = Save-RunPrompt $key $name
      Invoke-Schedule ((Get-Date).ToString('yyyy-MM-dd') + ' ' + $hhmm) $name $f -Daily
    } else {
      $now = Get-Date
      $at = $now.Date.AddHours($dtp.Value.Hour).AddMinutes($dtp.Value.Minute)
      if ($every % 60 -eq 0) {
        # 第一次執行：選的時間；已經過了就往後加，直到未來
        while ($at -le $now.AddMinutes(1)) { $at = $at.AddMinutes($every) }
        $size = '{0}h' -f ($every / 60)
        $ask = '「{0}」從 {1} 起每 {2} 小時執行一次？' -f $Items[$key].Label, $at.ToString('MM-dd HH:mm'), ($every / 60)
      } else {
        # 50 分鐘除不盡一天：每天從選的時間重新起算，時間表每天相同
        $size = "${every}m"
        $ask = '「{0}」每天從 {1} 起每 {2} 分鐘執行一次（每天同樣的時間）？' -f $Items[$key].Label, $hhmm, $every
        if ($key -eq 'mithril') { $ask += "`n`n建議從 06:05 起算，可以避開 05:30～06:00 的英靈島自動戰鬥。" }
      }
      $name = 'hourly-{0}-{1}-{2}' -f $key, $size, $dtp.Value.ToString('HHmm')
      if (-not (Confirm-Box $ask)) { return }
      $f = Save-RunPrompt $key $name
      Invoke-Schedule $at.ToString('yyyy-MM-dd HH:mm') $name $f -Hourly -EveryMinutes $every
    }
  } catch { Show-Error "建立排程失敗：$($_.Exception.Message)" }
  Update-Tasks
})

$btnPreset.Add_Click({
  $lines = ($Presets | ForEach-Object { '{0}  {1}' -f $_.Time, $Items[$_.Key].Label }) -join "`n"
  if (-not (Confirm-Box "建立以下每日排程（已存在的同名排程會被覆蓋）：`n$lines")) { return }
  foreach ($p in $Presets) {
    $name = 'daily-{0}-{1}' -f $p.Key, ($p.Time -replace ':', '')
    try {
      $f = Save-RunPrompt $p.Key $name
      Invoke-Schedule ((Get-Date).ToString('yyyy-MM-dd') + ' ' + $p.Time) $name $f -Daily
    } catch { Show-Error "建立 $name 失敗：$($_.Exception.Message)" }
  }
  Update-Tasks
})

$btnTaskRun.Add_Click({
  if ($lvTasks.SelectedItems.Count -eq 0) { return }
  $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName ([string]$lvTasks.SelectedItems[0].Tag) -ErrorAction SilentlyContinue
  if (-not $t) { return }
  $f = Get-TaskPromptFile $t
  if (-not $f -or -not (Test-Path $f)) { Show-Error '找不到這個排程的指示檔。'; return }
  if (-not (Confirm-Box "現在執行「$(Get-Label $t.TaskName)」？")) { return }
  Start-Run $f
})

$btnToggle.Add_Click({
  if ($lvTasks.SelectedItems.Count -eq 0) { return }
  $n = [string]$lvTasks.SelectedItems[0].Tag
  $t = Get-ScheduledTask -TaskPath $TaskPath -TaskName $n -ErrorAction SilentlyContinue
  if (-not $t) { return }
  try {
    if ($t.State -eq 'Disabled') { Enable-ScheduledTask -TaskPath $TaskPath -TaskName $n | Out-Null }
    else { Disable-ScheduledTask -TaskPath $TaskPath -TaskName $n | Out-Null }
  } catch { Show-Error $_.Exception.Message }
  Update-Tasks
})

$btnDelete.Add_Click({
  if ($lvTasks.SelectedItems.Count -eq 0) { return }
  $n = [string]$lvTasks.SelectedItems[0].Tag
  if (-not (Confirm-Box "刪除排程「$(Get-Label $n)」（$n）？")) { return }
  try { Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $n -Confirm:$false } catch { Show-Error $_.Exception.Message }
  Update-Tasks
})

$btnBrowser.Add_Click({
  $a = @()
  $want = $XqBrowsers[$script:BrowserKey].Name
  if (-not (Get-XqBrowserExe $script:BrowserKey)) { Show-Error "這台電腦沒有安裝 $want，請先安裝，或到設定改選另一個瀏覽器。"; return }
  $open = Get-XqOpenBrowser
  if ($open -and $open -ne $script:BrowserKey) {
    $now = $XqBrowsers[$open].Name
    if (-not (Confirm-Box "目前開著的是專用 $now。`n要關掉它，改開專用 $want 嗎？（正在執行的工作會中斷；第一次用 $want 要重新登入遊戲，兩邊的登入各自保存）")) { return }
    Stop-AllRuns
    $a += '-Restart'
  } elseif ($open) {
    if (-not (Confirm-Box "專用 $want 已經開著。`n要關掉重開嗎？（重開才會套用最大化視窗與自動放大；正在執行的工作會中斷，遊戲需要重新進入）")) { return }
    Stop-AllRuns
    $a += '-Restart'
  }
  Start-Hidden 'start-browser.ps1' $a
  [void][System.Windows.Forms.MessageBox]::Show("正在開啟專用 $want。`n第一次使用請在那個視窗登入遊戲並進入角色；之後不要關掉它。", '星曲控制面板', 'OK', 'Information')
})

$btnCheck.Add_Click({
  $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
  $msg = @()
  $cl = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $cl) { $msg += '✗ 找不到 Claude Code（claude）' }
  else {
    $msg += '✓ Claude Code 已安裝'
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $out = (& $cl mcp get playwright 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $ok = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $prev
    if ($ok -and $out -match '9222' -and $out -match 'vision') { $msg += '✓ Playwright MCP 已註冊（連 9222、vision 模式）' }
    elseif ($ok) { $msg += '△ Playwright MCP 已註冊，但設定看起來不是 9222＋vision，請重跑 install.ps1 或回報' }
    else { $msg += '✗ Playwright MCP 沒有註冊，請重跑 install.ps1' }
  }
  $skills = Join-Path $env:USERPROFILE '.claude\skills'
  $n = @(Get-ChildItem -Path $skills -Directory -Filter 'xingqu-*' -ErrorAction SilentlyContinue).Count
  if ($n -ge 16) { $msg += "✓ 星曲 skill 已安裝（$n 個）" } else { $msg += "✗ 星曲 skill 只有 $n 個，請重跑 install.ps1" }
  $st = Get-Settings
  if ($st.character) { $msg += '✓ 已設定角色名稱（秘銀礦場斷線可自動重新登入）' }
  else { $msg += '• 未設定角色名稱（選填；秘銀礦場斷線會停下回報）' }
  $tabs = $null
  try { $tabs = Invoke-RestMethod 'http://127.0.0.1:9222/json/list' -TimeoutSec 2 } catch {}
  if ($null -eq $tabs) { $msg += "✗ 專用 $($XqBrowsers[$script:BrowserKey].Name) 沒有開啟" }
  elseif (@($tabs | Where-Object { ([string]$_.url) -like '*wan.com*' }).Count -gt 0) { $msg += "✓ 專用 $($XqBrowsers[(Get-XqOpenBrowser)].Name) 已開啟，有遊戲分頁" }
  else { $msg += "△ 專用 $($XqBrowsers[(Get-XqOpenBrowser)].Name) 已開啟，但沒有遊戲分頁" }
  $form.Cursor = [System.Windows.Forms.Cursors]::Default
  [void][System.Windows.Forms.MessageBox]::Show(($msg -join "`n"), '星曲控制面板：環境檢查', 'OK', 'Information')
})

$btnRefresh.Add_Click({ Update-Tasks; Update-Runs; Update-Pause })
$btnDashRefresh.Add_Click({ Update-Env; Update-Tasks; Update-Dash })
$tabs.Add_SelectedIndexChanged({ if ($tabs.SelectedTab -eq $pageDash) { Update-Dash } })
$cbDay.Add_SelectedIndexChanged({ if (-not $script:DashFilling) { Select-DashDay $cbDay.SelectedIndex } })
$btnDayPrev.Add_Click({ Select-DashDay ($cbDay.SelectedIndex + 1) })
$btnDayNext.Add_Click({ Select-DashDay ($cbDay.SelectedIndex - 1) })
$lvAtt.Add_SelectedIndexChanged({
  if ($script:DashFilling -or $lvAtt.SelectedItems.Count -eq 0) { return }
  $a = $lvAtt.SelectedItems[0].Tag
  $btnAck.Enabled = ($a -and [bool]$a.Id)
  if (-not $a) { return }
  $lvDay.SelectedItems.Clear()
  Show-DashReport $a.Item $a.Text $a.Run
})
$lvDay.Add_SelectedIndexChanged({
  if ($script:DashFilling -or $lvDay.SelectedItems.Count -eq 0) { return }
  $r = $lvDay.SelectedItems[0].Tag
  $lvAtt.SelectedItems.Clear()
  $btnAck.Enabled = $false
  Show-DashReport ($r.Label + '：' + $r.State) $r.Note $r.Run
})
$btnAck.Add_Click({
  if ($lvAtt.SelectedItems.Count -eq 0) { return }
  $a = $lvAtt.SelectedItems[0].Tag
  if (-not $a -or -not $a.Id) { return }
  try {
    $acks = Get-DashAcks $AckFile
    $acks[[string]$a.Id] = (Get-Date).ToString('s')
    Save-DashAcks $AckFile $acks
  } catch { Show-Error "無法儲存：$($_.Exception.Message)" }
  Update-Dash
})

$btnStop.Add_Click({
  if ($lvRuns.SelectedItems.Count -eq 0) { return }
  $path = [string]$lvRuns.SelectedItems[0].Tag
  $r = @(Get-Runs) | Where-Object { [string]$_.log -eq $path } | Select-Object -First 1
  if (-not $r) { Show-Error '這個工作已經結束了。'; return }
  if (-not (Confirm-Box "停止「$(Get-Label $r.name)」？")) { return }
  Stop-Run ([int]$r.pid)
  Update-Runs; Update-Tasks
})

$btnStopAll.Add_Click({
  if (-not (Confirm-Box '停止所有正在執行的工作？')) { return }
  Stop-AllRuns
  Update-Runs; Update-Tasks
})

$lvRuns.Add_SelectedIndexChanged({ if (-not $script:Rebuilding) { Update-LogView } })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$script:Tick = 0
$timer.Add_Tick({
  $script:Tick++
  if ($script:Tick % 2 -eq 0) { Update-Env }
  Update-Pause
  Update-Runs
  if ($script:Tick % 10 -eq 0) { Update-Tasks }
  if ($script:Tick % 5 -eq 0) { Update-Dash }
})

$form.Add_Shown({ Update-Env; Update-Pause; Update-Tasks; Update-Runs; Update-Dash; $timer.Start() })
$form.Add_FormClosed({ $timer.Stop() })
[void]$form.ShowDialog()
