# Runs headless Claude Code for the instructions in a prompt file.
# Started by Windows Task Scheduler (schedule-once.ps1) or by panel.ps1 (-Force).
#  - Sequence files (first line "#xingqu-sequence", then one prompt file path per
#    line) run each item in its own Claude session, one after another, so the
#    context does not keep growing (much lower usage). The sequence stops early on a
#    usage limit or sign-in problem, or when schedules get paused (scheduled runs).
#  - If schedules are paused (panel "manual mode"), scheduled runs are skipped.
#  - Model per run from %USERPROFILE%\xingqu\config\settings.json:
#    mithrilModel (default "sonnet") for mithril runs, defaultModel for the rest.
#  - One job at a time: runs wait for each other (state\run.lock); a watchdog stops a
#    Claude session that writes no output for 10 minutes.
#  - While running, state files in %USERPROFILE%\xingqu\state\running let the panel
#    show and stop the run.
param(
  [Parameter(Mandatory=$true)][string]$PromptFile,
  [switch]$Force
)
$ErrorActionPreference = 'Stop'
$base      = Join-Path $env:USERPROFILE 'xingqu'
$logDir    = Join-Path $base 'logs'
$stateDir  = Join-Path $base 'state'
$runDir    = Join-Path $stateDir 'running'
$pauseFile = Join-Path $stateDir 'pause.json'
$settingsFile = Join-Path $base 'config\settings.json'
foreach ($d in $logDir, $runDir) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

$PromptFile = (Resolve-Path $PromptFile).Path
$name = [IO.Path]::GetFileNameWithoutExtension($PromptFile)
$utf8 = New-Object Text.UTF8Encoding($false)
$stopPattern = 'session limit|usage limit|rate limit|Failed to authenticate|OAuth session expired'

# Process start time: lets the panel tell this run from another program that later gets
# the same process id (after a crash or power loss).
$myTicks = [string](Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks

function New-Stamp { return (Get-Date -Format 'yyyyMMdd-HHmmss') }
function Write-Line($writer, [string]$msg) {
  $writer.WriteLine(("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg))
  $writer.Flush()
}

function Test-Paused {
  if (-not (Test-Path $pauseFile)) { return $false }
  try {
    $p = Get-Content -Raw -Encoding UTF8 $pauseFile | ConvertFrom-Json
    if ($p.until -and (Get-Date) -ge [datetime]$p.until) {
      Remove-Item $pauseFile -Force -ErrorAction SilentlyContinue
      return $false
    }
  } catch {}
  return $true
}

function Get-ModelFor([string]$runName) {
  $mithril = 'sonnet'; $other = 'default'
  if (Test-Path $settingsFile) {
    try {
      $s = Get-Content -Raw -Encoding UTF8 $settingsFile | ConvertFrom-Json
      if ($s.PSObject.Properties.Name -contains 'mithrilModel' -and $s.mithrilModel) { $mithril = [string]$s.mithrilModel }
      if ($s.PSObject.Properties.Name -contains 'defaultModel' -and $s.defaultModel) { $other = [string]$s.defaultModel }
    } catch {}
  }
  $m = $other
  if ($runName -match 'mithril') { $m = $mithril }
  if ($m -eq 'default') { return '' }
  return $m
}

# Use claude.cmd / claude.exe, not the npm PowerShell shim (claude.ps1):
# PowerShell drops the "--" separator when calling a .ps1 script.
$claudeCmd = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
# Only the tools and scripts the skills need (everything else is denied by dontAsk).
$permFile = Join-Path $PSScriptRoot 'run-permissions.json'

# ---- one job at a time ----
# Every run takes an exclusive lock on state\run.lock while Claude is working, so two
# jobs never drive the game screen together. Others wait (up to $maxWaitMin minutes);
# a sequence (9 items) gives way between items when another job is waiting.
$lockFile = Join-Path $stateDir 'run.lock'
$waitDir  = Join-Path $stateDir 'waiting'
New-Item -ItemType Directory -Force -Path $waitDir | Out-Null
$maxWaitMin = 90
$idleMinutes = 10   # watchdog: stop Claude after this long without any output

function Test-OthersWaiting {
  foreach ($f in (Get-ChildItem -Path $waitDir -File -ErrorAction SilentlyContinue)) {
    $p = 0
    if ([int]::TryParse($f.BaseName, [ref]$p) -and $p -ne $PID) {
      if (Get-Process -Id $p -ErrorAction SilentlyContinue) { return $true }
      Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
    }
  }
  return $false
}

function Get-RunLock($w, [bool]$canPause) {
  $start = Get-Date
  $mark = Join-Path $waitDir "$PID"
  $noted = $false
  try {
    while ($true) {
      try { return [IO.File]::Open($lockFile, 'OpenOrCreate', 'ReadWrite', 'None') } catch {}
      if (-not $noted) {
        Write-Line $w 'WAIT: another xingqu job is running; this one starts when it finishes'
        Set-Content -Path $mark -Value '' -ErrorAction SilentlyContinue
        $noted = $true
      }
      if ($canPause -and (Test-Paused)) { Write-Line $w 'PAUSED while waiting: skipped'; return $null }
      if (((Get-Date) - $start).TotalMinutes -ge $maxWaitMin) {
        Write-Line $w ("BUSY: waited {0} minutes, skipped" -f $maxWaitMin); return $null
      }
      Start-Sleep -Seconds 15
    }
  } finally { Remove-Item $mark -Force -ErrorAction SilentlyContinue }
}

# True when the dedicated browser (Edge or Chrome, CDP port 9222) has a game tab open.
function Test-GameTab {
  for ($i = 0; $i -lt 2; $i++) {
    try {
      $tabs = Invoke-RestMethod 'http://127.0.0.1:9222/json/list' -TimeoutSec 5
      if (@($tabs | Where-Object { $_.type -eq 'page' -and ([string]$_.url) -like '*wan.com*' }).Count -gt 0) { return $true }
    } catch {}
    Start-Sleep -Seconds 2
  }
  return $false
}

# Runs one Claude session; returns @{ Code; Result; Log; Skipped }.
function Invoke-Claude([string]$promptPath, [string]$runName, [string]$note, [bool]$canPause, [bool]$yieldFirst) {
  $log = Join-Path $logDir ("{0}-{1}.log" -f (New-Stamp), $runName)
  $w = New-Object IO.StreamWriter($log, $true, $utf8)
  $runFile = Join-Path $runDir "$PID.json"
  # Unique per session: a sequence runs several sessions in the same process, and an
  # older watchdog must never see a newer session's flag as its own.
  $flag = Join-Path $stateDir ("watchdog-{0}-{1}.flag" -f $PID, [DateTime]::Now.Ticks)
  $state = @{ result = '' }
  $code = -1
  $lock = $null
  try {
    @{ pid = $PID; startTicks = $myTicks; name = $runName; start = (Get-Date).ToString('s'); log = $log } |
      ConvertTo-Json | Set-Content -Path $runFile -Encoding UTF8
    Write-Line $w ("START: {0}{1}" -f $runName, $note)
    # A sequence lets a waiting job (e.g. the mithril patrol) go first between items.
    if ($yieldFirst -and (Test-OthersWaiting)) {
      Write-Line $w 'YIELD: letting a waiting job run first'
      Start-Sleep -Seconds 40
    }
    $lock = Get-RunLock $w $canPause
    if (-not $lock) { return @{ Code = -2; Result = ''; Log = $log; Skipped = $true } }
    if (-not $claudeCmd) { Write-Line $w 'ERROR: claude not found in PATH'; return @{ Code = 1; Result = 'claude not found'; Log = $log; Skipped = $false } }
    if (-not (Test-GameTab)) {
      Write-Line $w 'BROWSER: the dedicated browser is not open or has no game tab. Claude was not started (no usage). Open it from the panel and enter the game.'
      return @{ Code = -3; Result = ''; Log = $log; Skipped = $true }
    }
    $cliArgs = @('-p', 'Follow the instructions given on stdin exactly.', '--output-format', 'stream-json', '--verbose', '--permission-mode', 'dontAsk')
    $model = Get-ModelFor $runName
    if ($model) { $cliArgs += @('--model', $model); Write-Line $w ("MODEL: {0}" -f $model) }
    $cliArgs += @('--settings', $permFile)
    # Watchdog: a separate hidden process stops Claude when the log gets no output
    # for $idleMinutes minutes (a stuck session would otherwise block later jobs).
    Set-Content -Path $flag -Value '' -ErrorAction SilentlyContinue
    $wd = Join-Path $PSScriptRoot 'watchdog.ps1'
    Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$wd`"",
      '-ParentPid', $PID, '-Log', "`"$log`"", '-Flag', "`"$flag`"", '-IdleMinutes', $idleMinutes) | Out-Null
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # native stderr must not abort the run
    Get-Content -Raw -Encoding UTF8 $promptPath |
      & $claudeCmd @cliArgs 2>&1 |
      ForEach-Object {
        $line = [string]$_
        $w.WriteLine($line); $w.Flush()
        # The key order differs between Claude Code versions, so look anywhere in the line.
        if ($line.StartsWith('{') -and $line.Contains('"type":"result"')) { $state.result = $line }
      }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if (Test-Path "$flag.killed") {
      Write-Line $w ("WATCHDOG: no output for {0} minutes, Claude was stopped" -f $idleMinutes)
      Remove-Item "$flag.killed" -Force -ErrorAction SilentlyContinue
    }
    Write-Line $w ("END: exit code {0}" -f $code)
  } finally {
    Remove-Item $flag -Force -ErrorAction SilentlyContinue
    if ($lock) { $lock.Close() }
    Remove-Item $runFile -Force -ErrorAction SilentlyContinue
    $w.Close()
  }
  return @{ Code = $code; Result = $state.result; Log = $log; Skipped = $false }
}

# Claude may read its working folder without asking, so use the xingqu data folder,
# not the whole user profile.
Set-Location $base
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = [Text.Encoding]::UTF8
# The automation only needs Playwright: do not load claude.ai connectors (e.g. Google
# Drive) in these runs, so no connector sign-in notices and a faster start.
$env:ENABLE_CLAUDEAI_MCP_SERVERS = 'false'

# ---- housekeeping: old screenshots (>1 day) and logs (>14 days) ----
$shots = Join-Path $base 'shots'
Get-ChildItem -Path $shots -File -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } | Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem -Path $logDir -Filter '*.log' -File -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -Force -ErrorAction SilentlyContinue

$firstLine = [string](Get-Content -Encoding UTF8 -TotalCount 1 $PromptFile)
$manual = $(if ($Force) { ' (manual)' } else { '' })

if ($firstLine.Trim() -like '#xingqu-sequence*') {
  # ---- sequence: one Claude session per item ----
  $items = @(Get-Content -Encoding UTF8 $PromptFile | Select-Object -Skip 1 |
             ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
  $seqLog = Join-Path $logDir ("{0}-{1}.log" -f (New-Stamp), $name)
  $sw = New-Object IO.StreamWriter($seqLog, $true, $utf8)
  $seqRun = Join-Path $runDir "$PID-seq.json"
  try {
    if (-not $Force -and (Test-Paused)) { Write-Line $sw ("PAUSED: skipped '{0}'" -f $name); return }
    @{ pid = $PID; startTicks = $myTicks; name = $name; start = (Get-Date).ToString('s'); log = $seqLog } |
      ConvertTo-Json | Set-Content -Path $seqRun -Encoding UTF8
    Write-Line $sw ("START: {0}{1}, {2} items, one session each" -f $name, $manual, $items.Count)
    $i = 0
    foreach ($item in $items) {
      $i++
      if (-not $Force -and (Test-Paused)) { Write-Line $sw ("PAUSED: stopped before item {0}/{1}" -f $i, $items.Count); break }
      if (-not (Test-Path $item)) { Write-Line $sw ("MISSING: {0}" -f $item); continue }
      $itemName = [IO.Path]::GetFileNameWithoutExtension($item)
      Write-Line $sw ("ITEM {0}/{1}: {2}" -f $i, $items.Count, $itemName)
      $r = Invoke-Claude $item $itemName (" (item {0}/{1} of {2})" -f $i, $items.Count, $name) (-not $Force) ($i -gt 1)
      Write-Line $sw ("ITEM {0}/{1} done: exit code {2}, log {3}" -f $i, $items.Count, $r.Code, [IO.Path]::GetFileName($r.Log))
      if ($r.Code -eq -3) {
        Write-Line $sw 'STOP: no game tab; the remaining items were not run.'
        break
      }
      if ($r.Result -match $stopPattern) {
        Write-Line $sw 'STOP: usage limit or sign-in problem; the remaining items were not run.'
        break
      }
    }
    Write-Line $sw 'END'
  } finally {
    Remove-Item $seqRun -Force -ErrorAction SilentlyContinue
    $sw.Close()
  }
} else {
  # ---- single run ----
  if (-not $Force -and (Test-Paused)) {
    $log = Join-Path $logDir ("{0}-{1}.log" -f (New-Stamp), $name)
    [IO.File]::AppendAllText($log, ("[{0}] PAUSED: skipped '{1}'`r`n" -f (Get-Date -Format 'HH:mm:ss'), $name), $utf8)
    return
  }
  [void](Invoke-Claude $PromptFile $name $manual (-not $Force) $false)
}
