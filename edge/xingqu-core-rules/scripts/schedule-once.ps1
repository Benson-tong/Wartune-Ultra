# Creates (or replaces) a Windows Task Scheduler task under \xingqu\ that runs
# run-xingqu.ps1 with the given prompt file.
#   -At "yyyy-MM-dd HH:mm"  local time (Taipei). With -Daily only HH:mm matters.
#   -Hourly [-EveryHours N]  repeat every N hours (default 1) from -At, indefinitely
#            (mithril patrol).  -EveryMinutes N  the same in minutes (at least 10);
#            overrides -EveryHours. An interval that does not divide a day (e.g. 50)
#            restarts at the -At time every day, so the times are the same each day.
param(
  [Parameter(Mandatory=$true)][string]$At,
  [Parameter(Mandatory=$true)][string]$Name,
  [Parameter(Mandatory=$true)][string]$PromptFile,
  [switch]$Daily,
  [switch]$Hourly,
  [int]$EveryHours = 1,
  [int]$EveryMinutes = 0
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
if ($EveryMinutes -le 0) { $EveryMinutes = 60 * [Math]::Max(1, $EveryHours) }
$EveryMinutes = [Math]::Max(10, $EveryMinutes)
if ($Daily) { $trigger = New-ScheduledTaskTrigger -Daily -At $when }
elseif ($Hourly) {
  # No RepetitionDuration = repeat indefinitely.
  $trigger = New-ScheduledTaskTrigger -Once -At $when -RepetitionInterval (New-TimeSpan -Minutes $EveryMinutes)
  if (1440 % $EveryMinutes -ne 0) {
    while ($when -gt (Get-Date)) { $when = $when.AddDays(-1) }   # so today's remaining times count too
    $rep = (New-ScheduledTaskTrigger -Once -At $when -RepetitionInterval (New-TimeSpan -Minutes $EveryMinutes) -RepetitionDuration (New-TimeSpan -Minutes 1439)).Repetition
    $trigger = New-ScheduledTaskTrigger -Daily -At $when
    $trigger.Repetition = $rep
  }
}
else { $trigger = New-ScheduledTaskTrigger -Once -At $when }
# Windows does not run tasks on battery power by default, so allow it explicitly.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit $limit -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskPath '\xingqu\' -TaskName $Name -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
$kind = if ($Daily) { 'daily' } elseif ($Hourly) { "every $EveryMinutes min" } else { 'once' }
Write-Output ("SCHEDULED \xingqu\{0} {1} at {2}" -f $Name, $kind, $when.ToString('yyyy-MM-dd HH:mm'))
