# Takes a screenshot of the game tab straight from the dedicated browser over CDP, without a
# clip rectangle. (Playwright's browser_take_screenshot always passes a clip,
# which makes headed Chromium re-emulate the view and flicker.)
# The image is resized to the page's CSS size, so a position in the image is
# the same x,y that browser_mouse_click_xy expects.
#   Output: OUT=<file>  SIZE=<width>x<height>
param(
  [string]$Out = (Join-Path $env:USERPROFILE 'xingqu\shots\shot.png'),
  [int]$Port = 9222,
  [string]$Match = '*wan.com*',
  [switch]$Native   # keep device pixels (no resize)
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force -Path (Split-Path $Out) | Out-Null

$tabs = Invoke-RestMethod "http://127.0.0.1:$Port/json/list" -TimeoutSec 3
$tab = @($tabs | Where-Object { $_.type -eq 'page' -and ([string]$_.url) -like $Match }) | Select-Object -First 1
if (-not $tab) { throw "No game tab matching $Match on port $Port." }

$ct = [Threading.CancellationToken]::None
$ws = New-Object System.Net.WebSockets.ClientWebSocket
$ws.ConnectAsync([Uri]$tab.webSocketDebuggerUrl, $ct).Wait()
$buf = New-Object byte[] 1048576

function Invoke-Cdp([int]$id, [string]$json) {
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $ws.SendAsync((New-Object 'System.ArraySegment[byte]' -ArgumentList (, $bytes)), 'Text', $true, $ct).Wait()
  while ($true) {
    $ms = New-Object IO.MemoryStream
    do {
      $r = $ws.ReceiveAsync((New-Object 'System.ArraySegment[byte]' -ArgumentList (, $buf)), $ct).Result
      $ms.Write($buf, 0, $r.Count)
    } while (-not $r.EndOfMessage)
    $text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
    $ms.Dispose()
    if ($text -match ('^\{"id":' + $id + '[,}]')) {
      if ($text -match '"error":\{[^}]*"message":"([^"]*)"') { throw "CDP error: $($Matches[1])" }
      return $text
    }
  }
}

try {
  $m = Invoke-Cdp 1 '{"id":1,"method":"Runtime.evaluate","params":{"expression":"JSON.stringify([innerWidth,innerHeight,devicePixelRatio])","returnByValue":true}}'
  if ($m -notmatch '"value":"\[([0-9.]+),([0-9.]+),([0-9.]+)\]"') { throw "Could not read page size: $m" }
  $cssW = [int][double]$Matches[1]; $cssH = [int][double]$Matches[2]; $dpr = [double]$Matches[3]

  $s = Invoke-Cdp 2 '{"id":2,"method":"Page.captureScreenshot","params":{"format":"png"}}'
  $i = $s.IndexOf('"data":"')
  if ($i -lt 0) { throw 'No image data in the reply.' }
  $i += 8
  $data = $s.Substring($i, $s.IndexOf('"', $i) - $i)
} finally {
  try { $ws.CloseAsync('NormalClosure', '', $ct).Wait() } catch {}
  $ws.Dispose()
}

$png = [Convert]::FromBase64String($data)
$msIn = New-Object IO.MemoryStream(, $png)
$img = [System.Drawing.Image]::FromStream($msIn)
try {
  if ($Native -or ($img.Width -eq $cssW -and $img.Height -eq $cssH)) {
    $img.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
    $w = $img.Width; $h = $img.Height
  } else {
    $bmp = New-Object System.Drawing.Bitmap $cssW, $cssH
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.DrawImage($img, 0, 0, $cssW, $cssH)
    $g.Dispose()
    $bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $w = $cssW; $h = $cssH
  }
} finally { $img.Dispose(); $msIn.Dispose() }
Write-Output ("OUT={0}" -f $Out)
Write-Output ("SIZE={0}x{1} (page CSS px, devicePixelRatio {2}); image x,y = click x,y" -f $w, $h, $dpr)
