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
# The installer just built, not one of an earlier version.
$version = [regex]::Match((Get-Content Cargo.toml -Raw), '(?m)^version = "([0-9.]+)"').Groups[1].Value
$built = "$((Get-Item $setup).VersionInfo.ProductVersion)".Trim()
if ($built -ne $version) { throw "$setup is of version '$built', not $version" }
$app = Join-Path $env:LOCALAPPDATA "Azeroth Capital"
$exe = Join-Path $app "azeroth-capital.exe"
$data = Join-Path $env:APPDATA "AzerothCapital"
$run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$secrets = "battlenet.Azeroth Capital", "channels.Azeroth Capital"

# The saved keys, by the same calls the app and the uninstaller make: a
# generic credential of that name.
Add-Type -Namespace Ci -Name Keys -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
struct Credential {
  public uint Flags, Type; public string Target, Comment; public long Written;
  public uint Size; public IntPtr Blob; public uint Persist, Attributes; public IntPtr Attribute; public string Alias, User;
}
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
static extern bool CredWriteW(ref Credential c, uint flags);
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
static extern bool CredReadW(string target, uint type, uint flags, out IntPtr c);
[DllImport("advapi32.dll")]
static extern void CredFree(IntPtr c);
// 0, or the error Windows gives.
public static int Save(string target) {
  IntPtr blob = Marshal.StringToCoTaskMemUni("ci");
  var c = new Credential { Type = 1, Target = target, User = "ci", Blob = blob, Size = 4, Persist = 2 };
  int error = CredWriteW(ref c, 0) ? 0 : Marshal.GetLastWin32Error();
  Marshal.FreeCoTaskMem(blob);
  return error;
}
public static bool Has(string target) {
  IntPtr c;
  if (!CredReadW(target, 1, 0, out c)) return false;
  CredFree(c);
  return true;
}
'@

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
function Uninstall([string]$arguments) {
  Invoke-Setup (Join-Path $app "uninstall.exe") "$arguments _?=$app"
  if (Test-Path $exe) { throw "$arguments left the app in $app" }
}

function Save-Data {
  New-Item -ItemType Directory -Force (Join-Path $data "backups") | Out-Null
  Set-Content (Join-Path $data "backups\ci.txt") "the player's"
  foreach ($s in $secrets) {
    $failed = [Ci.Keys]::Save($s)
    if ($failed) { throw "this check could not save the key ${s}: error $failed" }
  }
}

function Assert-Data([bool]$there, [string]$after) {
  if ((Test-Path (Join-Path $data "backups\ci.txt")) -ne $there) { throw "${after}: the data is $(if ($there) { 'gone' } else { 'still there' })" }
  if (-not $there -and (Test-Path $data)) { throw "${after}: $data is still there" }
  foreach ($s in $secrets) {
    if ([Ci.Keys]::Has($s) -ne $there) { throw "${after}: the key $s is $(if ($there) { 'gone' } else { 'still there' })" }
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
