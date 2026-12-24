# Installs the built Windows app on the CI's machine, updates it as the app
# does and removes it: an update keeps "Start with Windows", the data and the
# saved keys; so does an uninstall; only "Delete the application data"
# (/DELETEAPPDATA) takes the data and the keys away, and never in an update.
#
#   pwsh scripts/check-installer-windows.ps1     (after build-windows-app.sh)
#
# It deletes the data of the app installed here: only for a CI's machine.
$ErrorActionPreference = "Stop"
if (-not $env:CI) { throw "only for a CI's machine: this deletes Azeroth Capital's data" }
$setup = (Resolve-Path "dist/AzerothCapital-Windows-Setup.exe").Path
$app = Join-Path $env:LOCALAPPDATA "Azeroth Capital"
$exe = Join-Path $app "azeroth-capital.exe"
$data = Join-Path $env:APPDATA "AzerothCapital"
$run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$secrets = "battlenet.Azeroth Capital", "channels.Azeroth Capital"

# Waits for the installer itself, not for the app it may open.
function Invoke-Setup([string]$file, [string]$arguments) {
  $p = Start-Process -FilePath $file -ArgumentList $arguments -PassThru
  $null = $p.Handle # (kept open, or the exit code is lost)
  if (-not $p.WaitForExit(300000)) { $p.Kill(); throw "$arguments did not end in five minutes" }
  if ($p.ExitCode -ne 0) { throw "$arguments ended with $($p.ExitCode)" }
}

function Install([string]$arguments) {
  Invoke-Setup $setup $arguments
  if (-not (Test-Path $exe)) { throw "$arguments installed nothing in $app" }
}

# (`_?=`: the uninstaller runs in place, so its end can be waited for. It
# goes last, and without quotes.)
function Uninstall([string]$arguments) { Invoke-Setup (Join-Path $app "uninstall.exe") "$arguments _?=$app" }

function Save-Data {
  New-Item -ItemType Directory -Force (Join-Path $data "backups") | Out-Null
  Set-Content (Join-Path $data "backups\ci.txt") "the player's"
  foreach ($s in $secrets) { cmdkey "/generic:$s" /user:ci /pass:ci | Out-Null }
}

function Assert-Data([bool]$there, [string]$after) {
  if ((Test-Path (Join-Path $data "backups\ci.txt")) -ne $there) { throw "${after}: the data is $(if ($there) { 'gone' } else { 'still there' })" }
  if (-not $there -and (Test-Path $data)) { throw "${after}: $data is still there" }
  $saved = (cmdkey /list) -join "`n"
  foreach ($s in $secrets) {
    if ($saved.Contains($s) -ne $there) { throw "${after}: the key $s is $(if ($there) { 'gone' } else { 'still there' })" }
  }
  Write-Host "${after}: ok"
}

Install "/S"
Save-Data
Set-ItemProperty $run "Azeroth Capital" "`"$exe`" --minimized"

# As the app starts it (crates/capital-desktop/src/shell.rs).
Install "/P /R /UPDATE"
if (-not (Get-ItemProperty $run).PSObject.Properties["Azeroth Capital"]) { throw "the update turned Start with Windows off" }
Assert-Data $true "an update"
for ($i = 0; $i -lt 20 -and -not (Get-Process "azeroth-capital" -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Seconds 1 }
if (Get-Process "azeroth-capital" -ErrorAction SilentlyContinue) { Write-Host "the app opened again" } else { Write-Host "::warning::the app was not opened again after the update" }
Get-Process "azeroth-capital" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3

Uninstall "/S"
Assert-Data $true "an uninstall"

Install "/S"
Uninstall "/S /UPDATE /DELETEAPPDATA"
Assert-Data $true "an uninstall that is part of an update"

Install "/S"
Uninstall "/S /DELETEAPPDATA"
Assert-Data $false "an uninstall with the data"
