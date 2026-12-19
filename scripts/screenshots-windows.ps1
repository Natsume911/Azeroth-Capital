# Starts the built Windows app on the fictional demo market, tab by tab of
# each section and Settings, and saves a picture of each (the CI runner's
# screen) in dist/screenshots. A tab is named by its page's id (`--page
# trading`: Trade › Bargains; a section's id opens its first tab).
#
#   pwsh scripts/screenshots-windows.ps1
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$exe = "desktop/src-tauri/target/release/azeroth-capital.exe"
if (-not (Test-Path $exe)) { throw "build the app first: scripts/build-windows-app.sh" }
New-Item -ItemType Directory -Force dist/screenshots | Out-Null
# Today; Market: Prices, Cross-market, Demand; Professions; Trade: Bargains,
# Vendor flipping, Services; Explore: Atlas, Maps; Wealth: Overview,
# Portfolio, Accounting, Character; Settings.
$pages = "today", "market", "markets", "demand", "crafting", "trading", "vendor", "services", "atlas", "maps", "dashboard", "portfolio", "accounting", "character", "settings"
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "screen $($screen.Width)x$($screen.Height)"
$w = [Math]::Min(1400, $screen.Width)
$h = [Math]::Min(880, $screen.Height - 40)
foreach ($p in $pages) {
  # The app runs as a single instance: one started while the last is still
  # closing hands over to it and exits at once with code 0. Start again
  # once when that happens.
  for ($start = 1; $start -le 2; $start++) {
    $proc = Start-Process -FilePath $exe -ArgumentList "--demo", "--page", $p, "--window", "${w}x${h}" -PassThru
    Start-Sleep -Seconds 8
    if (-not ($proc.HasExited -and $proc.ExitCode -eq 0)) { break }
    Write-Host "page ${p}: the app handed over to one still closing, starting again"
    Get-Process -Name "azeroth-capital" -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 4
  }
  # A cold WebView2 can still show the loading screen, a nearly blank
  # picture that compresses to a few kilobytes: wait and take it again.
  for ($try = 1; $try -le 5; $try++) {
    if ($proc.HasExited) { throw "the app closed on page ${p} (exit code $($proc.ExitCode))" }
    $bmp = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($screen.Location, [System.Drawing.Point]::Empty, $screen.Size)
    $bmp.Save("dist/screenshots/$p.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
    if ((Get-Item "dist/screenshots/$p.png").Length -gt 45000) { break }
    Write-Host "page ${p}: still loading, again in 4 s"
    Start-Sleep -Seconds 4
  }
  Stop-Process -Id $proc.Id -Force
  # Wait until it has really gone before the next page starts.
  Wait-Process -Id $proc.Id -Timeout 15 -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  Write-Host "page ${p}: ok"
}
