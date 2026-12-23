# Azeroth Capital for Windows: installs the background companion.
#
# What it does: copies capital.exe and the addon to
# %LOCALAPPDATA%\AzerothCapital, asks your market once, installs the addon
# into the game, and starts "capital sync" now and at every Windows login
# (minimized). The companion downloads prices every hour and, each time the
# game saves (/reload or logout), imports your data and writes the addon's
# prices and lists. Nothing else runs, and nothing about you is sent unless
# you say yes to sharing your results in the app.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$dest = Join-Path $env:LOCALAPPDATA 'AzerothCapital'

Write-Host ''
Write-Host 'Azeroth Capital for Windows'
Write-Host '==========================='

# A running companion would lock the program file: only ours is stopped,
# not another program that happens to be called "capital".
$ours = Join-Path $dest 'capital.exe'
Get-Process -Name 'capital' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $ours } | Stop-Process -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Copy-Item -Path (Join-Path $here '*') -Destination $dest -Recurse -Force
$exe = Join-Path $dest 'capital.exe'

function Ask($question, $default) {
    $answer = Read-Host "$question [$default]"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
    return $answer.Trim().ToLower()
}

$region = Ask 'Region (eu, us, kr, tw)' 'eu'
$ruleset = Ask 'Ruleset (normal, pvp, rp, rp-pvp)' 'normal'
$house = Ask 'Faction (alliance, horde)' 'alliance'
$language = Ask 'Language of the addon (en, it)' 'en'
$game = Read-Host 'Path of the _forever_ folder (leave empty to find it)'

$setup = @('--market', "$region/$ruleset/$house", 'setup', '--language', $language)
# Without a trailing backslash: Windows PowerShell would pass "C:\...\_forever_\" with the
# closing quote escaped.
if (-not [string]::IsNullOrWhiteSpace($game)) { $setup += @('--game', $game.Trim().Trim('"').TrimEnd('\')) }
& $exe @setup
if ($LASTEXITCODE -ne 0) {
    Write-Host ''
    Write-Host 'Setup did not finish: see the message above, then run install.cmd again.'
    Read-Host 'Press Enter to close'
    exit 1
}

# Start with Windows, minimized.
$startup = [Environment]::GetFolderPath('Startup')
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut((Join-Path $startup 'Azeroth Capital sync.lnk'))
$link.TargetPath = $exe
$link.Arguments = 'sync'
$link.WorkingDirectory = $dest
$link.WindowStyle = 7
$link.Description = 'Azeroth Capital: keeps WoW Forever prices and lists up to date'
$link.Save()

Start-Process -FilePath $exe -ArgumentList 'sync' -WorkingDirectory $dest -WindowStyle Minimized

Write-Host ''
Write-Host 'Done. The companion runs minimized and starts with Windows.'
Write-Host 'In game: enable Azeroth Capital under AddOns, then /reload after logging in.'
Write-Host 'To stop it: close its window. To remove it: delete the shortcut in your Startup folder and the folder above.'
Write-Host "Installed in: $dest"
Read-Host 'Press Enter to close'
