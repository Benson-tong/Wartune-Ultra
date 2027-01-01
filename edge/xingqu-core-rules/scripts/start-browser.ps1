# Opens the dedicated browser window, Edge or Chrome as chosen in the panel settings
# (browser.ps1), with its own profile and remote debugging on port 9222,
# maximized and zoomed in: the device scale factor is chosen so the page is
# about 667 CSS pixels high (the height of the recorded 1214x667 frame), so the
# game fills the window and the recorded coordinates stay close. Log in once.
#   -Browser     edge or chrome; leave out to use the panel setting
#   -Restart     close the running dedicated browser first (to switch or apply new settings)
#   -Fullscreen  start in F11 full screen instead of a maximized window
param(
  [ValidateSet('', 'edge', 'chrome')][string]$Browser = '',
  [int]$Port = 9222,
  [string]$Url = 'https://wartunelite.wan.com/',
  [switch]$Restart,
  [switch]$Fullscreen,
  [int]$ToolbarHeight = 88,
  [int]$FrameWidth = 1214,
  [int]$FrameHeight = 667
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'browser.ps1')
if (-not $Browser) { $Browser = Get-XqBrowserKey }
$info = $XqBrowsers[$Browser]
$userData = $info.Data
$exe = Get-XqBrowserExe $Browser
if (-not $exe) { throw "$($info.Name) is not installed." }
function Test-Port {
  try { Invoke-RestMethod "http://127.0.0.1:$Port/json/version" -TimeoutSec 2 | Out-Null; return $true } catch { return $false }
}
if (Test-Port) {
  if (-not $Restart) { Write-Output "A browser is already listening on port $Port. Use -Restart to reopen it."; exit 0 }
  Stop-XqBrowsers
  for ($i = 0; $i -lt 20 -and (Test-Port); $i++) { Start-Sleep -Milliseconds 500 }
}
if (Test-Port) { throw "Port $Port is still in use by another program." }

# Physical screen size (make this process DPI aware so Windows scaling is ignored)
if (-not ('XqDpi' -as [type])) {
  Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class XqDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
}
[void][XqDpi]::SetProcessDPIAware()
Add-Type -AssemblyName System.Windows.Forms
# Maximized: usable height = work area minus the browser's tab strip and toolbar
# (ToolbarHeight is in CSS pixels, so it grows with the scale factor).
if ($Fullscreen) { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $extra = 0 }
else { $b = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $extra = $ToolbarHeight }
$scale = [Math]::Round($b.Height / ($FrameHeight + $extra), 3)
if ($scale -lt 1) { $scale = 1 }
$scaleText = $scale.ToString([Globalization.CultureInfo]::InvariantCulture)

$argList = @("--remote-debugging-port=$Port", "--user-data-dir=`"$userData`"", '--no-first-run', '--no-default-browser-check',
             "--force-device-scale-factor=$scaleText",
             # keep the game rendering when the window is covered or in the background
             '--disable-backgrounding-occluded-windows', '--disable-renderer-backgrounding',
             '--disable-background-timer-throttling', '--disable-features=CalculateNativeWinOcclusion')
if ($Fullscreen) { $argList += '--start-fullscreen' } else { $argList += '--start-maximized' }
$argList += $Url
Start-Process -FilePath $exe -ArgumentList $argList
Write-Output ("Started {7} (profile {0}, port {1}) on a {2}x{3} area, scale {4}, page about {5}x{6} CSS px." -f `
  $userData, $Port, $b.Width, $b.Height, $scaleText, [Math]::Round($b.Width / $scale), [Math]::Round($b.Height / $scale - $extra), $info.Name)
