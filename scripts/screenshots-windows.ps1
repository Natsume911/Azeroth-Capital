# Starts the built Windows app on the fictional demo market, page by page,
# and saves a picture of each (the CI runner's screen) in dist/screenshots.
#
#   pwsh scripts/screenshots-windows.ps1
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$exe = "desktop/src-tauri/target/release/azeroth-capital.exe"
if (-not (Test-Path $exe)) { throw "build the app first: scripts/build-windows-app.sh" }
New-Item -ItemType Directory -Force dist/screenshots | Out-Null
$pages = "today", "dashboard", "market", "markets", "demand", "crafting", "trading", "character", "portfolio", "accounting", "maps", "atlas", "settings"
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "screen $($screen.Width)x$($screen.Height)"
$w = [Math]::Min(1400, $screen.Width)
$h = [Math]::Min(880, $screen.Height - 40)
foreach ($p in $pages) {
  $proc = Start-Process -FilePath $exe -ArgumentList "--demo", "--page", $p, "--window", "${w}x${h}" -PassThru
  Start-Sleep -Seconds 8
  if ($proc.HasExited) { throw "the app closed on page ${p} (exit code $($proc.ExitCode))" }
  $bmp = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($screen.Location, [System.Drawing.Point]::Empty, $screen.Size)
  $bmp.Save("dist/screenshots/$p.png", [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose()
  $bmp.Dispose()
  Stop-Process -Id $proc.Id -Force
  Start-Sleep -Seconds 2
  Write-Host "page ${p}: ok"
}
