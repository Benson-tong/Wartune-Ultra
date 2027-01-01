# Which dedicated browser is used: Edge (default) or Chrome. Chosen in the panel
# settings ("browser" in %USERPROFILE%\xingqu\config\settings.json). Both listen on
# the same debugging port, so only one is open at a time and everything else
# (Playwright MCP, shot.ps1, run-xingqu.ps1) works the same with either.
# Dot-sourced by panel.ps1 and start-browser.ps1.
$XqBrowsers = [ordered]@{
  edge   = @{ Name = 'Edge';   Process = 'msedge.exe'; Data = (Join-Path $env:LOCALAPPDATA 'xingqu-edge')
              Paths = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") }
  chrome = @{ Name = 'Chrome'; Process = 'chrome.exe'; Data = (Join-Path $env:LOCALAPPDATA 'xingqu-chrome')
              Paths = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") }
}

# 'edge' or 'chrome' from the settings file; anything else counts as edge
function Get-XqBrowserKey([string]$settingsFile = (Join-Path $env:USERPROFILE 'xingqu\config\settings.json')) {
  try {
    $v = [string](Get-Content -Raw -Encoding UTF8 $settingsFile -ErrorAction Stop | ConvertFrom-Json).browser
    if ($v -and $XqBrowsers.Contains($v)) { return $v.ToLower() }
  } catch {}
  return 'edge'
}

# Full path of the browser, or $null when it is not installed
function Get-XqBrowserExe([string]$key) {
  return ($XqBrowsers[$key].Paths | Where-Object { Test-Path $_ } | Select-Object -First 1)
}

# The browser that is open on the port now: 'edge', 'chrome', or '' when none answers
function Get-XqOpenBrowser([int]$port = 9222) {
  try { $v = [string](Invoke-RestMethod "http://127.0.0.1:$port/json/version" -TimeoutSec 2).Browser } catch { return '' }
  if ($v -like 'Edg*') { return 'edge' }
  return 'chrome'
}

# Closes the dedicated browsers only: matched by their own profile folder, so the
# everyday Edge / Chrome windows are never touched.
function Stop-XqBrowsers {
  foreach ($x in $XqBrowsers.Values) {
    $pattern = '*--user-data-dir=*' + $x.Data + '*'
    Get-CimInstance Win32_Process -Filter "Name='$($x.Process)'" -ErrorAction SilentlyContinue |
      Where-Object { ([string]$_.CommandLine) -like $pattern } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  }
}
