# Creates (or replaces) a Windows Task Scheduler task under \xingqu\ that runs
# run-xingqu.ps1 with the given prompt file.
#   -At "yyyy-MM-dd HH:mm"  local time (Taipei). With -Daily only HH:mm matters.
#   -Hourly [-EveryHours N]  repeat every N hours (default 1) from -At, indefinitely
#            (mithril patrol).
param(
  [Parameter(Mandatory=$true)][string]$At,
  [Parameter(Mandatory=$true)][string]$Name,
  [Parameter(Mandatory=$true)][string]$PromptFile,
  [switch]$Daily,
  [switch]$Hourly,
  [int]$EveryHours = 1
)
$ErrorActionPreference = 'Stop'
if ($Name -match '[\\/:*?"<>|]') { throw "Name contains invalid characters: $Name" }
$when = [datetime]::ParseExact($At, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
if (-not $Daily -and -not $Hourly -and $when -le (Get-Date)) { throw "Time is in the past: $At" }
$prompt = (Resolve-Path $PromptFile).Path
$runner = Join-Path $PSScriptRoot 'run-xingqu.ps1'
# Started through hidden.vbs so no console window appears (Windows Terminal
# ignores -WindowStyle Hidden).
$vbs = Join-Path $PSScriptRoot 'hidden.vbs'
$arg = "`"$vbs`" `"$runner`" -PromptFile `"$prompt`""
$action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument $arg
# The limit includes the time spent waiting for another job (up to 90 minutes). A stuck
# Claude session is stopped by watchdog.ps1 long before this. If the next start comes
# while a run is still going, IgnoreNew skips that start.
$isSequence = ([string](Get-Content -Encoding UTF8 -TotalCount 1 $prompt)).Trim() -like '#xingqu-sequence*'
$limit = if ($isSequence) { New-TimeSpan -Hours 6 } else { New-TimeSpan -Hours 3 }
if ($Daily) { $trigger = New-ScheduledTaskTrigger -Daily -At $when }
elseif ($Hourly) {
  # No RepetitionDuration = repeat indefinitely.
  $trigger = New-ScheduledTaskTrigger -Once -At $when -RepetitionInterval (New-TimeSpan -Hours ([Math]::Max(1, $EveryHours)))
}
else { $trigger = New-ScheduledTaskTrigger -Once -At $when }
# Windows does not run tasks on battery power by default, so allow it explicitly.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit $limit -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskPath '\xingqu\' -TaskName $Name -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
$kind = if ($Daily) { 'daily' } elseif ($Hourly) { "every $EveryHours h" } else { 'once' }
Write-Output ("SCHEDULED \xingqu\{0} {1} at {2}" -f $Name, $kind, $when.ToString('yyyy-MM-dd HH:mm'))
