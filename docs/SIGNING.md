# Signing the apps

How the Mac app gets signed with a Developer ID and notarized by Apple, and
how the Windows app gets an Authenticode signature: what to buy, which
repository secrets to create, how to check the result.

Until the secrets exist, nothing changes: every release is built and
published exactly as before (the Mac app signed ad hoc, the Windows files
unsigned), and the website keeps telling people how to get past macOS's
*Open Anyway* and Windows' *Run anyway*. Each signing step of the Release
workflow runs only when its secrets are set, so the Mac and Windows sides can
be switched on one at a time.

## What it changes for the people who download the app

- **Mac.** A notarized app opens like any other: macOS asks once "downloaded
  from the Internet, are you sure?" and that is all; no trip to System
  Settings, no Terminal. The app's own update can then simply download the
  new disk image and open it (the update banner and Settings offer that
  first on a signed app); the Terminal command keeps working and keeps
  Apple's signature. The Keychain asks once more for the saved Battle.net
  keys with the first signed version (the app's signature changed), then
  never again across updates: every version carries the same Developer ID.
- **Windows.** The installer and the app show who published them instead of
  "Unknown publisher". SmartScreen can still warn for the first downloads of
  a new certificate until it has built a reputation (no certificate buys
  that any more, EV included).
- **Website.** Nothing to edit: the Release workflow labels every file it
  signed on the release page (`AzerothCapital-0.15.0.dmg (signed and
  notarized)`, `AzerothCapital-Windows-Setup.exe (signed)`), and the download
  page shows the *Open Anyway* / *Run anyway* steps only for a file without
  that label. A release built without the secrets (a certificate expired, a
  secret deleted) brings the steps back by itself.
- **Updates and trust.** Unchanged: the apps install a download only when its
  SHA-256 matches the release's `SHA256SUMS` list, and the release still
  carries GitHub's build-provenance statements. The signature is one more
  check on top, the one macOS and Windows themselves read. The bundle
  identifiers stay the same (`com.natsume911.AzerothCapital`,
  `com.natsume911.azerothcapital`).

Test builds from CI stay signed ad hoc: pull requests never get secrets, and
`update-mac.sh --ci` signs a test build on the Mac itself, as before.

## Mac: Apple Developer Program

What to buy: the **Apple Developer Program**, 99 USD a year (99 EUR in the
euro area), at <https://developer.apple.com/programs/enroll/>. Enrol as an
individual with your Apple ID (two-factor authentication on); Apple checks
your identity, which takes from a few hours to a couple of days. The name on
the certificate, the one macOS shows as the developer, is your legal name
(enrolling as an organisation instead needs a D-U-N-S number). Only the
account holder can make the certificate below.

### 1. The Developer ID certificate

1. On your Mac, in **Xcode → Settings → Accounts**, add your Apple ID, select
   the team, **Manage Certificates… → + → Developer ID Application**. (Without
   Xcode: Keychain Access → Certificate Assistant → *Request a Certificate
   From a Certificate Authority*, saved to disk; then
   <https://developer.apple.com/account/resources/certificates> → **+** →
   *Developer ID Application* (G2 Sub-CA) → upload the request, download the
   certificate and double-click it.)
2. In **Keychain Access → login → My Certificates**, find
   *Developer ID Application: Your Name (TEAMID)*. Its triangle must show a
   private key under it: that is what signs.
3. Right-click it → **Export…** → format *Personal Information Exchange
   (.p12)* → save as `DeveloperID.p12` with a long password of your choice.
4. In Terminal:
   ```bash
   base64 -i DeveloperID.p12 | pbcopy
   ```
   The clipboard now holds the value of `MACOS_CERTIFICATE_P12`.

The certificate is valid for five years. Apps signed with it keep opening
after it expires (each signature carries Apple's timestamp); renew it before
then to sign new releases, and replace the two secrets.

### 2. A key for notarization

Preferred: an **App Store Connect API key** (it is not tied to your password
and can be revoked on its own).

1. <https://appstoreconnect.apple.com/access/integrations/api> → **Team Keys**
   (the first time, *Request Access*) → **+** → name `notarization`, access
   **Developer** → *Generate*.
2. **Download** `AuthKey_XXXXXXXXXX.p8`: Apple lets you download it once.
3. Note the **Key ID** (the 10 characters in the file's name and in the
   list) and the **Issuer ID** (the UUID above the list).

Alternative: your Apple ID with an **app-specific password**
(<https://account.apple.com> → Sign-In and Security → App-Specific
Passwords → *Generate*) and your **Team ID** (developer.apple.com →
Membership details).

### 3. The secrets

GitHub → the repository → **Settings → Secrets and variables → Actions →
New repository secret**, one per line:

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_P12` | the base64 text from step 1.4 |
| `MACOS_CERTIFICATE_PASSWORD` | the password you gave the `.p12` |
| `APPLE_API_KEY_P8` | the whole text of `AuthKey_XXXXXXXXXX.p8`, `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines included (or the file in base64) |
| `APPLE_API_KEY_ID` | the Key ID |
| `APPLE_API_ISSUER_ID` | the Issuer ID |

Or, instead of the three `APPLE_API_…`: `APPLE_ID` (your Apple ID's email),
`APPLE_APP_PASSWORD` (the app-specific password), `APPLE_TEAM_ID`.

With GitHub CLI the same, without the clipboard:

```bash
base64 -i DeveloperID.p12 | gh secret set MACOS_CERTIFICATE_P12 -R Natsume911/Azeroth-Capital
gh secret set MACOS_CERTIFICATE_PASSWORD -R Natsume911/Azeroth-Capital
gh secret set APPLE_API_KEY_P8 -R Natsume911/Azeroth-Capital < AuthKey_XXXXXXXXXX.p8
gh secret set APPLE_API_KEY_ID -R Natsume911/Azeroth-Capital
gh secret set APPLE_API_ISSUER_ID -R Natsume911/Azeroth-Capital
```

(`gh secret set NAME` without a file asks for the value.) Then delete
`DeveloperID.p12` and keep the `.p8` somewhere safe or delete it too: GitHub
keeps them encrypted and shows them to nobody, you included.

With only the two `MACOS_CERTIFICATE_…` secrets the app is signed but not
notarized, and the run warns: macOS still asks for *Open Anyway* until it is
notarized, so set both.

### What the workflow does

`scripts/ci-macos-signing.sh` puts the certificate in a keychain made for
the run (random password, deleted at the end of the job) and stores the
notarization credentials there as a `notarytool` profile. Then
`scripts/build-macos.sh`:

1. signs the app with the Developer ID: hardened runtime, the app's
   entitlements (sandbox and the few it asks for), Apple's secure timestamp;
2. sends it to Apple's notary service and waits for the answer
   (`xcrun notarytool submit --wait`); anything but *Accepted* prints Apple's
   log and stops the release before anything is attached;
3. staples the ticket to the app (`xcrun stapler staple`), so Gatekeeper
   accepts it offline too, and checks it with `spctl`;
4. makes the disk image from the stapled app, signs it, notarizes it and
   staples it, and checks it again.

The same happens on the Intel runner. The release job then checks both with
`scripts/ci-macos-signing.sh --check`, and the disk images are attached with
the label *(signed and notarized)*.

## Windows: the options

Since June 2023 a public code signing certificate's key must live on
hardware: a USB token or the certificate authority's own cloud. A file you
can copy into a secret (`.pfx`) is no longer sold. What is left, for one
developer:

| | Cost | Who can have it | Effort | In GitHub Actions |
|---|---|---|---|---|
| **Azure Trusted Signing** (Microsoft) | 9.99 USD a month (Basic: 5,000 signatures) plus an Azure subscription | Organisations with a verifiable history in the US, Canada, the EU or the UK; individual developers only in some countries (at the time of writing the US and Canada: check Microsoft's current list when you enrol) | An afternoon: an Azure account, Microsoft's identity check (days), three settings and an app registration | **Yes, built in here** |
| OV certificate with the CA's cloud signing (SSL.com eSigner, DigiCert KeyLocker, Certum SimplySign…) | about 130 to 500 EUR a year, often plus a monthly fee for cloud signing | Individuals and companies, worldwide; the CA checks your identity | A few days for the check; each CA has its own signing tool | Possible, with the CA's tool: not wired here (it would go in `scripts/sign-windows.ps1`) |
| OV certificate on a USB token (Certum, Sectigo…) | about 70 to 300 EUR a year plus the token | Individuals and companies | The token signs only on the computer it is plugged into | **No** |
| A certificate you already hold as a `.pfx` | — | One issued before June 2023 and still valid, or a company's own | Minutes | **Yes, built in here** |
| EV certificate | 300 to 600 EUR a year, token or cloud | Registered companies only | Weeks | Like OV; since 2024 it no longer skips SmartScreen's reputation either |

Recommendation: **Azure Trusted Signing** if Microsoft accepts you: the
cheapest, nothing to plug in, the certificate renews itself, and its key
never leaves Microsoft. If it does not (an individual outside the countries
it serves), an OV certificate with cloud signing from a CA, which needs its
tool added to `scripts/sign-windows.ps1`; or stay unsigned, as today.

### Azure Trusted Signing, step by step

1. An Azure account with a pay-as-you-go subscription
   (<https://azure.microsoft.com>).
2. Azure portal → **Subscriptions** → yours → *Resource providers* → register
   **Microsoft.CodeSigning**.
3. Create a **Trusted Signing account** (search "Trusted Signing"; Microsoft
   has also been calling it *Artifact Signing*): a resource group, a name
   (this is `AZURE_SIGNING_ACCOUNT`), a region and the Basic plan. Its
   **Account URI** is `AZURE_SIGNING_ENDPOINT`, for example
   `https://weu.codesigning.azure.net/` in West Europe
   (`neu` North Europe, `eus` East US, `wus2`, `wus3`, `wcus` for the US
   West regions).
4. In the account: **Identity validations → New → Public** (individual or
   organisation, as you are). Microsoft checks your documents; wait for
   *Completed*.
5. **Certificate profiles → Create → Public Trust**, pick the validation,
   name it, for example `azeroth-capital`: this is `AZURE_SIGNING_PROFILE`.
6. **Microsoft Entra ID → App registrations → New registration**, name
   `azeroth-capital-signing`, nothing else. On its page note the
   **Application (client) ID** (`AZURE_CLIENT_ID`) and the
   **Directory (tenant) ID** (`AZURE_TENANT_ID`). **Certificates & secrets →
   New client secret**, 24 months: copy its **Value** at once
   (`AZURE_CLIENT_SECRET`); put a reminder in your calendar for its expiry.
7. Back in the Trusted Signing account (or only its certificate profile):
   **Access control (IAM) → Add role assignment → Trusted Signing
   Certificate Profile Signer** → *User, group or service principal* → the
   app registration of step 6.
8. The six repository secrets:

| Secret | Value |
|---|---|
| `AZURE_TENANT_ID` | Directory (tenant) ID |
| `AZURE_CLIENT_ID` | Application (client) ID |
| `AZURE_CLIENT_SECRET` | the client secret's Value |
| `AZURE_SIGNING_ENDPOINT` | the account's URI, `https://<region>.codesigning.azure.net/` |
| `AZURE_SIGNING_ACCOUNT` | the Trusted Signing account's name |
| `AZURE_SIGNING_PROFILE` | the certificate profile's name |

The workflow signs with Microsoft's `signtool` (Windows SDK, on GitHub's
Windows runners) and Microsoft's signing client for it (NuGet package
`Microsoft.Trusted.Signing.Client`, its newest version; to pin one, set the
repository **variable** `AZURE_SIGNING_CLIENT_VERSION`), with Microsoft's
timestamp server. The three `AZURE_` credentials reach only the steps that
sign.

### A certificate you hold as a .pfx

| Secret | Value |
|---|---|
| `WINDOWS_CERTIFICATE_PFX` | the `.pfx` in base64: in PowerShell `[Convert]::ToBase64String([IO.File]::ReadAllBytes("cert.pfx")) \| Set-Clipboard`, on a Mac `base64 -i cert.pfx \| pbcopy` |
| `WINDOWS_CERTIFICATE_PASSWORD` | its password |

The certificate goes into the runner's store for the job and is removed at
its end. The timestamp comes from DigiCert's public server; a repository
**variable** `WINDOWS_TIMESTAMP_URL` sets your CA's instead. When both ways
have their secrets, Azure Trusted Signing is used.

### What the workflow does

`scripts/sign-windows.ps1 -Setup` prepares the signing; then Tauri signs, as
it builds them, the app (`azeroth-capital.exe`), its uninstaller and the
installer (`bundle > windows > signCommand`, passed by
`scripts/build-windows-app.sh` only when signing is set up), and
`scripts/package-windows.sh` signs the companion's `capital.exe`. Each
signature is checked with `signtool verify /pa`; the checksums and the
build-provenance statements are made from the signed files, and the
installer is attached with the label *(signed)*.

## Checking a signed release

On the release page: the disk images read *(signed and notarized)*, the
installer *(signed)*. In the run of the Release workflow, the steps *Signing
with the Developer ID*, *Signed and notarized* and *Signing* ran instead of
being skipped.

On a Mac, with the app installed from the disk image:

```bash
codesign -dv --verbose=2 "/Applications/Azeroth Capital.app" 2>&1 | grep -E "Authority|TeamIdentifier|Timestamp|Runtime"
spctl --assess --type execute -vv "/Applications/Azeroth Capital.app"   # accepted, source=Notarized Developer ID
xcrun stapler validate AzerothCapital-0.15.0.dmg                        # The validate action worked!
```

On Windows: right-click `AzerothCapital-Windows-Setup.exe` → **Properties →
Digital Signatures** (your name, "This digital signature is OK"), the same
for the app's own `.exe` in its installed folder
(`%LOCALAPPDATA%\Azeroth Capital`); or in PowerShell:

```powershell
Get-AuthenticodeSignature .\AzerothCapital-Windows-Setup.exe | Format-List Status, SignerCertificate, TimeStamperCertificate
```

## When something goes wrong

- *MACOS_CERTIFICATE_P12 holds no valid "Developer ID Application"
  certificate with its key*: the `.p12` was exported without its private key
  (export the certificate from **My Certificates**, with the key under it),
  or it is another kind of certificate (Apple Development, Developer ID
  Installer).
- *Notarization … Invalid*: the run prints Apple's log, file by file. Fix
  what it names and publish the release again (or run the workflow by hand
  with the tag).
- *Signing … failed* on Windows with Azure: most often the client secret
  expired (make a new one, replace `AZURE_CLIENT_SECRET`) or the role of step
  7 is missing.
- To switch signing off: delete the secrets of that side. The next release is
  unsigned again, and the website says so by itself.
