# Signs the Windows app's files with Authenticode, on a GitHub runner, from
# the repository's secrets (docs/SIGNING.md). The Release workflow runs the
# setup only when the secrets of one of the two ways exist; without them the
# files stay unsigned, as always.
#
#   sign-windows.ps1 -Setup         prepare the signing of this run
#   sign-windows.ps1 -Path FILE     sign FILE and check its signature (Tauri
#                                   calls this for the app and its installer,
#                                   bundle > windows > signCommand)
#   sign-windows.ps1 -Verify FILE   check FILE's signature only
#   sign-windows.ps1 -Cleanup       remove the certificate from this runner
#
# The two ways, the first whose secrets are set:
#
# 1. Azure Trusted Signing (Microsoft's signing service, the certificate
#    never leaves it): AZURE_TENANT_ID, AZURE_CLIENT_ID, AZURE_CLIENT_SECRET
#    (an app registration with the "Trusted Signing Certificate Profile
#    Signer" role on the certificate profile), AZURE_SIGNING_ENDPOINT
#    (https://<region>.codesigning.azure.net/), AZURE_SIGNING_ACCOUNT and
#    AZURE_SIGNING_PROFILE. Signed with Microsoft's signtool and Microsoft's
#    own signing client (NuGet package Microsoft.Trusted.Signing.Client);
#    the three AZURE_ credentials are read from the environment of the step
#    that signs, never written anywhere.
# 2. A code signing certificate as a .pfx file: WINDOWS_CERTIFICATE_PFX (the
#    file in base64) and WINDOWS_CERTIFICATE_PASSWORD; it goes into this
#    runner's certificate store for the run, and -Cleanup removes it.
#
# The setup passes the next steps names only ($GITHUB_ENV): AC_WINDOWS_SIGN,
# AC_SIGNTOOL, AC_SIGN_TIMESTAMP and AC_SIGN_DLIB + AC_SIGN_METADATA (way 1)
# or AC_SIGN_THUMBPRINT (way 2). WINDOWS_TIMESTAMP_URL overrides the
# timestamp server of way 2 (default DigiCert's).
param(
  [switch]$Setup,
  [string]$Path,
  [string]$Verify,
  [switch]$Cleanup
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Find-SignTool {
  $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
  $tool = Get-ChildItem -Path $kits -Filter signtool.exe -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\signtool\.exe$' } |
    Sort-Object { $v = $_.Directory.Parent.Name; if ($v -match '^\d+(\.\d+)+$') { [version]$v } else { [version]'0.0' } } -Descending |
    Select-Object -First 1
  if (-not $tool) { throw 'signtool.exe not found (Windows SDK).' }
  return $tool.FullName
}

function Add-Env([string]$Name, [string]$Value) {
  Add-Content -Path $env:GITHUB_ENV -Value "$Name=$Value" -Encoding utf8
}

function Test-Signature([string]$File) {
  $tool = if ($env:AC_SIGNTOOL) { $env:AC_SIGNTOOL } else { Find-SignTool }
  & $tool verify /pa /v $File
  if ($LASTEXITCODE -ne 0) { throw "The signature of $File is not valid." }
}

if ($Setup) {
  if (-not $env:GITHUB_ENV -or -not $env:RUNNER_TEMP) { throw 'Not a GitHub runner (GITHUB_ENV, RUNNER_TEMP).' }
  $signtool = Find-SignTool
  if ($env:AZURE_CLIENT_SECRET) {
    foreach ($name in 'AZURE_TENANT_ID', 'AZURE_CLIENT_ID', 'AZURE_SIGNING_ENDPOINT', 'AZURE_SIGNING_ACCOUNT', 'AZURE_SIGNING_PROFILE') {
      if (-not [Environment]::GetEnvironmentVariable($name)) { throw "$name is not set (docs/SIGNING.md)." }
    }
    # Microsoft's signing client for signtool, from NuGet: the newest
    # version, or AZURE_SIGNING_CLIENT_VERSION.
    $package = 'microsoft.trusted.signing.client'
    $version = $env:AZURE_SIGNING_CLIENT_VERSION
    if (-not $version) {
      $index = Invoke-RestMethod -Uri "https://api.nuget.org/v3-flatcontainer/$package/index.json"
      $version = @($index.versions | Where-Object { $_ -notmatch '-' })[-1]
    }
    $dir = Join-Path $env:RUNNER_TEMP 'trusted-signing'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $zip = Join-Path $dir 'client.zip'
    Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/$package/$version/$package.$version.nupkg" -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath (Join-Path $dir 'client') -Force
    $dlib = Get-ChildItem -Path (Join-Path $dir 'client') -Filter Azure.CodeSigning.Dlib.dll -Recurse |
      Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1
    if (-not $dlib) { throw "Azure.CodeSigning.Dlib.dll (x64) not found in $package $version." }
    $metadata = Join-Path $dir 'metadata.json'
    @{
      Endpoint = $env:AZURE_SIGNING_ENDPOINT
      CodeSigningAccountName = $env:AZURE_SIGNING_ACCOUNT
      CertificateProfileName = $env:AZURE_SIGNING_PROFILE
    } | ConvertTo-Json | Set-Content -Path $metadata -Encoding utf8
    Add-Env AC_SIGN_DLIB $dlib.FullName
    Add-Env AC_SIGN_METADATA $metadata
    Add-Env AC_SIGN_TIMESTAMP 'http://timestamp.acs.microsoft.com'
    Write-Host "Azure Trusted Signing ready (signing client $version)."
  } elseif ($env:WINDOWS_CERTIFICATE_PFX) {
    if (-not $env:WINDOWS_CERTIFICATE_PASSWORD) { throw 'WINDOWS_CERTIFICATE_PASSWORD is not set (docs/SIGNING.md).' }
    $pfx = Join-Path $env:RUNNER_TEMP 'certificate.pfx'
    try {
      [IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($env:WINDOWS_CERTIFICATE_PFX))
      $password = ConvertTo-SecureString -String $env:WINDOWS_CERTIFICATE_PASSWORD -AsPlainText -Force
      $cert = Import-PfxCertificate -FilePath $pfx -CertStoreLocation Cert:\CurrentUser\My -Password $password
    } finally {
      Remove-Item -Force -ErrorAction SilentlyContinue $pfx
    }
    $cert = @($cert | Where-Object { $_.HasPrivateKey -and ($_.EnhancedKeyUsageList.ObjectId -contains '1.3.6.1.5.5.7.3.3') })[0]
    if (-not $cert) { throw 'WINDOWS_CERTIFICATE_PFX holds no code signing certificate with its key.' }
    Add-Env AC_SIGN_THUMBPRINT $cert.Thumbprint
    $timestamp = if ($env:WINDOWS_TIMESTAMP_URL) { $env:WINDOWS_TIMESTAMP_URL } else { 'http://timestamp.digicert.com' }
    Add-Env AC_SIGN_TIMESTAMP $timestamp
    Write-Host "Certificate ready ($($cert.Subject), until $($cert.NotAfter.ToString('yyyy-MM-dd')))."
  } else {
    throw 'No signing secrets: AZURE_CLIENT_SECRET (Azure Trusted Signing) or WINDOWS_CERTIFICATE_PFX (docs/SIGNING.md).'
  }
  Add-Env AC_SIGNTOOL $signtool
  Add-Env AC_WINDOWS_SIGN '1'
  exit 0
}

if ($Path) {
  if (-not $env:AC_SIGNTOOL -or -not $env:AC_SIGN_TIMESTAMP) { throw 'Signing is not set up (sign-windows.ps1 -Setup).' }
  $common = @('sign', '/v', '/fd', 'SHA256', '/tr', $env:AC_SIGN_TIMESTAMP, '/td', 'SHA256')
  if ($env:AC_SIGN_DLIB) {
    & $env:AC_SIGNTOOL @common /dlib $env:AC_SIGN_DLIB /dmdf $env:AC_SIGN_METADATA $Path
  } elseif ($env:AC_SIGN_THUMBPRINT) {
    & $env:AC_SIGNTOOL @common /s My /sha1 $env:AC_SIGN_THUMBPRINT $Path
  } else {
    throw 'Signing is not set up (sign-windows.ps1 -Setup).'
  }
  if ($LASTEXITCODE -ne 0) { throw "Signing $Path failed." }
  Test-Signature $Path
  exit 0
}

if ($Verify) {
  Test-Signature $Verify
  exit 0
}

if ($Cleanup) {
  if ($env:AC_SIGN_THUMBPRINT) {
    Remove-Item -Force -ErrorAction SilentlyContinue "Cert:\CurrentUser\My\$($env:AC_SIGN_THUMBPRINT)"
  }
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $env:RUNNER_TEMP 'trusted-signing')
  exit 0
}

throw 'usage: sign-windows.ps1 -Setup | -Path FILE | -Verify FILE | -Cleanup'
