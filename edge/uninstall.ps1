# 星曲 skills 解除安裝：移除 install.ps1 / start-browser.ps1 建立的東西。
# 不會移除 Node.js 與 Claude Code（其他程式也會用到）。
$ErrorActionPreference = 'Continue'

function Ask-YesNo([string]$question) {
  while ($true) {
    $a = (Read-Host "$question (Y/N)").Trim().ToUpper()
    if ($a -eq 'Y') { return $true }
    if ($a -eq 'N') { return $false }
  }
}
function Stop-ByCommandLine([string]$exe, [string]$pattern) {
  Get-CimInstance Win32_Process -Filter "Name='$exe'" -ErrorAction SilentlyContinue |
    Where-Object { ([string]$_.CommandLine) -like $pattern -and $_.ProcessId -ne $PID } |
    ForEach-Object { & taskkill.exe /T /F /PID $_.ProcessId 2>&1 | Out-Null }
}

Write-Output '=== 星曲 skills 解除安裝 ==='
Write-Output '會移除：星曲 skill、排程工作、桌面捷徑、Claude Code 裡的 Playwright 設定。'
Write-Output '不會移除：Node.js、Claude Code。'
if (-not (Ask-YesNo '確定要解除安裝嗎？')) { Write-Output '已取消。'; exit 0 }
$delData = Ask-YesNo '要一併刪除執行紀錄、截圖與設定嗎？（%USERPROFILE%\xingqu 整個資料夾）'
$delProfile = Ask-YesNo '要一併刪除專用瀏覽器（Edge／Chrome）的設定檔嗎？（會清掉遊戲登入狀態，之後要重新登入）'

$stateDir = Join-Path $env:USERPROFILE 'xingqu\state'
$browsers = @(
  @{ Exe = 'msedge.exe'; Data = (Join-Path $env:LOCALAPPDATA 'xingqu-edge') },
  @{ Exe = 'chrome.exe'; Data = (Join-Path $env:LOCALAPPDATA 'xingqu-chrome') }
)

# 1. 停止正在執行的工作與控制面板
foreach ($f in (Get-ChildItem -Path (Join-Path $stateDir 'running') -Filter '*.json' -ErrorAction SilentlyContinue)) {
  try {
    $r = Get-Content -Raw -Encoding UTF8 $f.FullName | ConvertFrom-Json
    # 啟動時間相符才停止，避免關到後來用了同一個程序編號的其他程式
    $p = Get-Process -Id ([int]$r.pid) -ErrorAction Stop
    if ($r.startTicks -and [string]$p.StartTime.ToUniversalTime().Ticks -eq [string]$r.startTicks) {
      & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null
    }
  } catch {}
}
Stop-ByCommandLine 'powershell.exe' '*xingqu-core-rules*panel.ps1*'
Stop-ByCommandLine 'powershell.exe' '*xingqu-core-rules*run-xingqu.ps1*'
Write-Output '[1/6] 已停止執行中的工作與控制面板'

# 2. 排程工作
$tasks = @(Get-ScheduledTask -TaskPath '\xingqu\' -ErrorAction SilentlyContinue)
foreach ($t in $tasks) { Unregister-ScheduledTask -TaskPath '\xingqu\' -TaskName $t.TaskName -Confirm:$false -ErrorAction SilentlyContinue }
try {
  $svc = New-Object -ComObject Schedule.Service
  $svc.Connect()
  $svc.GetFolder('\').DeleteFolder('xingqu', 0)
} catch {}
Write-Output ("[2/6] 已刪除排程工作 {0} 個" -f $tasks.Count)

# 3. 專用瀏覽器（關閉；選擇刪除時一併刪設定檔）。只認星曲自己的設定檔資料夾，不動平常用的視窗
foreach ($x in $browsers) { Stop-ByCommandLine $x.Exe "*--user-data-dir=*$($x.Data)*" }
Start-Sleep -Seconds 2
if ($delProfile) {
  $left = @()
  foreach ($x in $browsers) {
    if (Test-Path $x.Data) { Remove-Item -Recurse -Force $x.Data -ErrorAction SilentlyContinue }
    if (Test-Path $x.Data) { $left += $x.Data }
  }
  if ($left.Count -gt 0) { Write-Output ('[3/6] 專用瀏覽器設定檔有部分檔案無法刪除（可能還在使用中），請稍後手動刪除：' + ($left -join '、')) }
  else { Write-Output '[3/6] 已關閉專用瀏覽器並刪除設定檔' }
} else {
  Write-Output '[3/6] 已關閉專用瀏覽器（設定檔保留）'
}

# 4. Claude Code 裡的 Playwright 設定（只移除星曲用的那一組：連 9222）
$claudeCmd = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if ($claudeCmd) {
  $info = (& $claudeCmd mcp get playwright 2>&1 | ForEach-Object { "$_" }) -join "`n"
  if ($LASTEXITCODE -eq 0 -and $info -match '9222') {
    & $claudeCmd mcp remove playwright --scope user 2>&1 | Out-Null
    Write-Output '[4/6] 已移除 Playwright 設定'
    $prevPw = Join-Path $env:USERPROFILE 'xingqu\config\playwright-previous.txt'
    if (Test-Path $prevPw) {
      Write-Output '      安裝星曲前你另有一組 playwright 設定，需要的話請依下列內容自行加回：'
      Get-Content -Encoding UTF8 $prevPw | ForEach-Object { "      $_" }
    }
  } elseif ($LASTEXITCODE -eq 0) {
    Write-Output '[4/6] Playwright 設定不是星曲用的那一組，保留不動'
  } else {
    Write-Output '[4/6] 沒有 Playwright 設定，略過'
  }
} else {
  Write-Output '[4/6] 找不到 Claude Code，略過 Playwright 設定'
}

# 5. 星曲 skill
$skillsDir = Join-Path $env:USERPROFILE '.claude\skills'
$skills = @(Get-ChildItem -Path $skillsDir -Directory -Filter 'xingqu-*' -ErrorAction SilentlyContinue)
foreach ($s in $skills) { Remove-Item -Recurse -Force $s.FullName -ErrorAction SilentlyContinue }
Write-Output ("[5/6] 已移除星曲 skill {0} 個" -f $skills.Count)

# 6. 桌面捷徑與資料夾
$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Xingqu Panel.lnk'
if (Test-Path $lnk) { Remove-Item -Force $lnk }
if ($delData) {
  $base = Join-Path $env:USERPROFILE 'xingqu'
  if (Test-Path $base) { Remove-Item -Recurse -Force $base -ErrorAction SilentlyContinue }
  Write-Output '[6/6] 已刪除桌面捷徑、執行紀錄、截圖與設定'
} else {
  Remove-Item -Recurse -Force $stateDir -ErrorAction SilentlyContinue
  Write-Output '[6/6] 已刪除桌面捷徑（執行紀錄、截圖與設定保留）'
}

Write-Output ''
Write-Output '解除安裝完成。Node.js 與 Claude Code 沒有動；要重新安裝，雙擊「安裝.cmd」即可。'
