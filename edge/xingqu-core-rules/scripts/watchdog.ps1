# Started by run-xingqu.ps1 for each Claude session. While the flag file exists, checks
# every 30 seconds when the session log was last written. If nothing was written for
# -IdleMinutes minutes, the Claude process tree under run-xingqu.ps1 is stopped and a
# "<flag>.killed" marker is left so run-xingqu.ps1 can note it in the log.
param(
  [Parameter(Mandatory=$true)][int]$ParentPid,
  [Parameter(Mandatory=$true)][string]$Log,
  [Parameter(Mandatory=$true)][string]$Flag,
  [int]$IdleMinutes = 10
)
$ErrorActionPreference = 'SilentlyContinue'
while (Test-Path $Flag) {
  Start-Sleep -Seconds 30
  if (-not (Test-Path $Flag)) { break }
  if (-not (Get-Process -Id $ParentPid)) { break }
  $item = Get-Item $Log
  if (-not $item) { continue }
  if (((Get-Date) - $item.LastWriteTime).TotalMinutes -lt $IdleMinutes) { continue }
  # Children of run-xingqu.ps1: claude.cmd (cmd.exe) / claude.exe / node.exe. Skip
  # PowerShell processes (this watchdog) and console hosts.
  $kids = Get-CimInstance Win32_Process -Filter "ParentProcessId=$ParentPid" |
    Where-Object { $_.ProcessId -ne $PID -and $_.Name -notmatch '^(powershell|pwsh|conhost)' }
  Set-Content -Path "$Flag.killed" -Value (Get-Date).ToString('s')
  foreach ($k in $kids) { & taskkill.exe /T /F /PID $k.ProcessId 2>&1 | Out-Null }
  break
}
