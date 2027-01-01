# Installs the xingqu-* skills for Claude Code and sets up Playwright MCP.
# Missing pieces are installed automatically:
#   - Node.js LTS (needed for npx / Playwright MCP), via winget
#   - Playwright MCP package (downloaded ahead of time), registered in Claude Code
# Optional settings (character name etc.) are edited in Xingqu Panel > 設定 and
# stored in %USERPROFILE%\xingqu\config\settings.json (kept out of the repo).
$ErrorActionPreference = 'Stop'

function Update-SessionPath {
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = "$machine;$user"
}
function Find-App([string]$name) {
  return (Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}

# ---------------- Node.js ----------------
if (-not (Find-App 'npx')) {
  Write-Output 'Node.js not found. Installing Node.js LTS with winget (Windows may ask for permission)...'
  if (-not (Find-App 'winget')) {
    Write-Warning 'winget is not available on this PC. Install Node.js LTS from https://nodejs.org, then run this script again.'
    Start-Process 'https://nodejs.org/'
    exit 1
  }
  $ErrorActionPreference = 'Continue'
  & winget install --exact --id OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { "$_" }
  $ErrorActionPreference = 'Stop'
  Update-SessionPath
  foreach ($p in @("$env:ProgramFiles\nodejs", "$env:LOCALAPPDATA\Programs\nodejs")) {
    if ((Test-Path (Join-Path $p 'npx.cmd')) -and ($env:Path -notlike "*$p*")) { $env:Path = "$p;$env:Path" }
  }
  if (-not (Find-App 'npx')) {
    Write-Warning 'Node.js install did not finish or npx is not on PATH yet. Close this window, open a new PowerShell and run install.ps1 again.'
    exit 1
  }
  Write-Output 'Node.js installed.'
} else {
  Write-Output 'Node.js: OK'
}
$npx = Find-App 'npx'

# ---------------- Skills ----------------
$skillsDir = Join-Path $env:USERPROFILE '.claude\skills'
New-Item -ItemType Directory -Force -Path $skillsDir | Out-Null
# Remove installed xingqu-* skills that no longer exist here (renamed or split).
$current = @(Get-ChildItem -Path $PSScriptRoot -Directory -Filter 'xingqu-*' | ForEach-Object { $_.Name })
Get-ChildItem -Path $skillsDir -Directory -Filter 'xingqu-*' -ErrorAction SilentlyContinue |
  Where-Object { $current -notcontains $_.Name } |
  ForEach-Object { Remove-Item -Recurse -Force $_.FullName; Write-Output "Removed old skill: $($_.Name)" }
Get-ChildItem -Path $PSScriptRoot -Directory -Filter 'xingqu-*' | ForEach-Object {
  $dest = Join-Path $skillsDir $_.Name
  if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
  Copy-Item -Recurse -Path $_.FullName -Destination $dest
  Write-Output "Installed skill: $($_.Name)"
}
# All runtime data lives under %USERPROFILE%\xingqu\ (config, logs, prompts, shots, state).
$base = Join-Path $env:USERPROFILE 'xingqu'
# Move the old layout (%USERPROFILE%\xingqu\logs etc.) into the new folder.
foreach ($n in 'config', 'logs', 'prompts', 'shots', 'state') {
  $old = Join-Path $env:USERPROFILE "xingqu-$n"
  if (Test-Path $old) {
    $new = Join-Path $base $n
    New-Item -ItemType Directory -Force -Path $new | Out-Null
    Copy-Item -Path (Join-Path $old '*') -Destination $new -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Recurse -Force $old -ErrorAction SilentlyContinue
    Write-Output "Moved $old -> $new"
  }
}
foreach ($n in 'config', 'logs', 'prompts', 'shots', 'state') {
  New-Item -ItemType Directory -Force -Path (Join-Path $base $n) | Out-Null
}
# Point existing scheduled tasks at the new prompts folder.
Get-ScheduledTask -TaskPath '\xingqu\' -ErrorAction SilentlyContinue | ForEach-Object {
  $act = $_.Actions[0]
  if ([string]$act.Arguments -like ('*\xingqu' + '-prompts\*')) {
    $newArgs = ([string]$act.Arguments).Replace(('\xingqu' + '-prompts\'), '\xingqu\prompts\')
    $newAct = New-ScheduledTaskAction -Execute $act.Execute -Argument $newArgs
    Set-ScheduledTask -TaskPath '\xingqu\' -TaskName $_.TaskName -Action $newAct | Out-Null
    Write-Output "Updated schedule: $($_.TaskName)"
  }
}
# Tasks made by older versions do not run on battery power and stop after 2 hours: fix them.
Get-ScheduledTask -TaskPath '\xingqu\' -ErrorAction SilentlyContinue | ForEach-Object {
  if ($_.Settings.DisallowStartIfOnBatteries -or $_.Settings.StopIfGoingOnBatteries) {
    $_.Settings.DisallowStartIfOnBatteries = $false
    $_.Settings.StopIfGoingOnBatteries = $false
    $_.Settings.ExecutionTimeLimit = $(if ($_.TaskName -match '-all-') { 'PT6H' } else { 'PT3H' })
    Set-ScheduledTask -InputObject $_ | Out-Null
    Write-Output "Updated schedule settings (battery, time limit): $($_.TaskName)"
  }
}
# The mithril patrol used to reschedule itself every round (one-time task). It is now an
# hourly task created by the panel, so remove an old one-time chain task; press
# use "新增排程" in the panel (item 秘銀巡邏, every N hours) instead.
$chain = Get-ScheduledTask -TaskPath '\xingqu\' -TaskName 'mithril-patrol' -ErrorAction SilentlyContinue
if ($chain) {
  $rep = $chain.Triggers | Where-Object { $_.Repetition -and $_.Repetition.Interval }
  if (-not $rep) {
    Unregister-ScheduledTask -TaskPath '\xingqu\' -TaskName 'mithril-patrol' -Confirm:$false
    Write-Output 'Removed the old self-rescheduling mithril patrol. Schedule it again in the panel: item 秘銀巡邏, every N hours.'
  }
}

# ---------------- Optional settings (local only, never in the repo) ----------------
# Edited in Xingqu Panel > 設定. An older account.md (Notepad version) is converted once.
$cfgDir = Join-Path $base 'config'
$settings = Join-Path $cfgDir 'settings.json'
$oldCfg = Join-Path $cfgDir 'account.md'
if (Test-Path $oldCfg) {
  if (-not (Test-Path $settings)) {
    $txt = Get-Content -Raw -Encoding UTF8 $oldCfg
    $get = {
      param($label)
      if ($txt -match ('(?m)^- ' + $label + '[^：]*：(.*)$')) {
        $v = $Matches[1].Trim()
        if ($v -and $v -ne '（請填入）') { return $v }
      }
      return ''
    }
    $allow = @(((& $get '英靈競技許可名單') -split '[、,，]') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $obj = [ordered]@{ character = (& $get '角色'); server = (& $get '伺服器'); heroAllowList = $allow }
    [IO.File]::WriteAllText($settings, ($obj | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding($false)))
    Write-Output "已把舊的帳號設定檔轉成：$settings"
  }
  Remove-Item -Force $oldCfg -ErrorAction SilentlyContinue
}
if (Test-Path $settings) { Write-Output '設定：已建立（可在控制面板「設定」修改）' }
else { Write-Output '設定：尚未設定（選填，可在控制面板「設定」填寫）' }

# ---------------- Desktop shortcut ----------------
$panel = Join-Path $skillsDir 'xingqu-core-rules\scripts\panel.ps1'
$vbs = Join-Path $skillsDir 'xingqu-core-rules\scripts\hidden.vbs'
$ws = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Xingqu Panel.lnk'))
$lnk.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
$lnk.Arguments = "`"$vbs`" `"$panel`""
$lnk.IconLocation = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') + ',0'
$lnk.WorkingDirectory = $env:USERPROFILE
$lnk.Save()
Write-Output 'Created desktop shortcut: Xingqu Panel'

# ---------------- Claude Code (checked only) ----------------
# Use claude.cmd / claude.exe, not the npm PowerShell shim (claude.ps1):
# PowerShell drops the "--" separator when calling a .ps1 script.
$claudeCmd = Find-App 'claude'
if (-not $claudeCmd) {
  Write-Warning 'Claude Code (claude) not found. Install it with:  irm https://claude.ai/install.ps1 | iex   then run this script again.'
  exit 1
}

# ---------------- Playwright MCP ----------------
# Native commands write to stderr; in Windows PowerShell 5.1 that must not abort
# the script, so exit codes are checked instead.
$ErrorActionPreference = 'Continue'
# Fixed version, so a new release cannot break the skills. To upgrade: change it here,
# run this script again and try one item.
$pwPkg = '@playwright/mcp@0.0.88'
Write-Output "Downloading Playwright MCP ($pwPkg, first time can take a minute)..."
# --help downloads the package into the npx cache and exits (it does not start the server).
$out = & $npx -y $pwPkg --help 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) {
  $out | Select-Object -Last 15
  Write-Warning "Playwright MCP could not be downloaded (exit code $LASTEXITCODE). Check the network and run this script again."
  exit 1
}
Write-Output 'Playwright MCP: downloaded'

$shots = Join-Path $env:USERPROFILE 'xingqu\shots'
$info = (& $claudeCmd mcp get playwright 2>&1 | ForEach-Object { "$_" }) -join "`n"
$exists = ($LASTEXITCODE -eq 0)
if ($exists -and $info -match '9222' -and $info -match 'vision' -and $info -like "*$shots*" -and $info -like "*$pwPkg*") {
  Write-Output 'Playwright MCP: already registered (port 9222, vision mode)'
} else {
  if ($exists) {
    if ($info -notmatch '9222') {
      $prevPw = Join-Path $cfgDir 'playwright-previous.txt'
      [IO.File]::WriteAllText($prevPw, $info, (New-Object Text.UTF8Encoding($false)))
      Write-Warning "You already had another 'playwright' MCP. It is replaced for xingqu; the old settings are saved in $prevPw"
    }
    Write-Output 'Playwright MCP is registered with other settings; registering it again for xingqu.'
    & $claudeCmd mcp remove playwright --scope user 2>&1 | ForEach-Object { "$_" }
  }
  & $claudeCmd mcp add playwright --scope user -- npx -y $pwPkg '--cdp-endpoint=http://127.0.0.1:9222' '--caps=vision' "--output-dir=$shots" 2>&1 | ForEach-Object { "$_" }
  if ($LASTEXITCODE -ne 0) { Write-Warning "claude mcp add failed (exit code $LASTEXITCODE)."; exit 1 }
  Write-Output 'Playwright MCP: registered'
}
$ErrorActionPreference = 'Stop'
Write-Output 'Done. Next: open Xingqu Panel on the desktop, press the button that opens the dedicated browser (Edge by default, Chrome can be chosen in the settings) and log in to the game.'
