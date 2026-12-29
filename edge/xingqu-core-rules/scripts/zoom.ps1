# Crop and enlarge part of a Playwright screenshot so small text can be read.
# Coordinates are page coordinates (1214x667 frame). Mapping back:
#   x = X0 + zx / Scale ; y = Y0 + zy / Scale
param(
  [Parameter(Mandatory=$true)][double]$X0,
  [Parameter(Mandatory=$true)][double]$Y0,
  [Parameter(Mandatory=$true)][double]$X1,
  [Parameter(Mandatory=$true)][double]$Y1,
  [double]$Scale = 2,
  [string]$In = (Join-Path $env:USERPROFILE 'xingqu\shots\zoom-src.png'),
  [string]$Out = (Join-Path $env:USERPROFILE 'xingqu\shots\zoom-out.png'),
  [int]$PageWidth = 1214
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (-not (Test-Path $In)) { Write-Error "Screenshot not found: $In"; exit 1 }
$src = [System.Drawing.Image]::FromFile((Resolve-Path $In).Path)
try {
  $r = $src.Width / $PageWidth
  $sx = [int][Math]::Round($X0 * $r); $sy = [int][Math]::Round($Y0 * $r)
  $sw = [int][Math]::Round(($X1 - $X0) * $r); $sh = [int][Math]::Round(($Y1 - $Y0) * $r)
  $ow = [int][Math]::Round(($X1 - $X0) * $Scale); $oh = [int][Math]::Round(($Y1 - $Y0) * $Scale)
  $bmp = New-Object System.Drawing.Bitmap $ow, $oh
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $dst = New-Object System.Drawing.Rectangle 0, 0, $ow, $oh
  $srcRect = New-Object System.Drawing.Rectangle $sx, $sy, $sw, $sh
  $g.DrawImage($src, $dst, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
  $g.Dispose()
  $bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  $pageH = [Math]::Round($src.Height / $r)
  Write-Output ("OUT={0}" -f $Out)
  Write-Output ("SCREENSHOT={0}x{1} pixels, page={2}x{3} (ratio {4:N3})" -f $src.Width, $src.Height, $PageWidth, $pageH, $r)
  Write-Output ("MAP: x = {0} + zx / {2} ; y = {1} + zy / {2}" -f $X0, $Y0, $Scale)
} finally { $src.Dispose() }
