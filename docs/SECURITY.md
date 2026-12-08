# Security and privacy

## What we protect

| Asset | Threat | Controls |
|---|---|---|
| Battle.net API credentials | Theft from disk, logs or crash reports | Only in the **Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, not synced). Passed to the engine on every call and never stored by it. `Debug` output of the `Credentials`/`AccessToken` types is redacted (tested). The token is kept only in memory and is invalidated when the credentials change or on a 401/403 error |
| Battle.net account (linking) | Theft of the authorization code, CSRF, network exposure | Login happens only on Blizzard's site (the app never sees the password). Minimal scope `openid wow.profile` (read-only). The browser comes back to `http://127.0.0.1:47615/callback` (a literal IP, as RFC 8252 recommends: no `localhost`, which could resolve to an IPv6 port taken by another program), to a listener bound **only to 127.0.0.1**, open for at most 5 minutes and closed right afterwards. Non-local connections are dropped; each request gets 3 seconds in total and at most 8 KB; unrelated requests are ignored without ending the wait; the `Host` header must be `127.0.0.1:47615` (against DNS rebinding). A random 128-bit `state` is compared in constant time: a code with a different `state` is ignored (tested). The response page has no external resources, with `Referrer-Policy: no-referrer`, CSP `default-src 'none'` and `no-store`. The user token is used only once, for the list of characters, and then discarded; profiles are then refreshed with the app's token |
| User's Mac | Malicious code in game or third-party files | SavedVariables are **parsed, never executed**: the parser accepts only literals (tested with `os.execute`, variable references, operators). Limits of 64 MB and depth 64. JSON point imports are limited to 4 MB, with coordinate validation |
| Game (via the addon) | Lua injection through `AppData.lua` | Every string is written with `lua_string`, which uses decimal escapes for everything that is not printable ASCII. Tests with hostile strings. CI loads the generated file in an **empty Lua environment** and checks that it touches no global variables |
| Game (auction panel) | Unexpected spending or automation | Every purchase, posting and cancellation starts only from a click on the button, one protected call per click (checked by the simulator in the tests). Purchases only within the app's maximum price; before confirming, the **final total** must stay within the cost seen in the search (+1%), not just the average. A **purchase log** is saved and tied to the app's export: spending and quantity are not reset by switching tabs, leaving or reloading. While a purchase is in progress, "Skip" and the tabs are locked. Never a listing larger than needed. Postings never below the minimum or above the maximum; malformed price bands are discarded. Prices from another auction house are rejected |
| Game (chat and on-screen text) | Fake messages, links or images through the game's escape codes in names | Item names, map points and alerts go through `ns.Plain`, which neutralises `\|c`, `\|H`, `\|T` and control characters (tested) |
| Game folder | Unintended writes or corrupted installs | The app writes only `Interface/AddOns/AzerothCapital/**`. Installs go into a temporary folder that is then renamed (atomic), only the addon's file types, symbolic links never followed. `AppData.lua` is written atomically through a temporary file with a random name created exclusively (O_EXCL), so a symbolic link planted in the folder cannot hijack the write. **SavedVariables are never written** |
| Network | Exfiltration, MITM, contact with arbitrary hosts | Only **HTTPS** (also enforced in the client: `https_only`) and **no redirects followed**, to a fixed list of hosts (`oauth.battle.net`, `{eu,us,kr,tw}.api.blizzard.com`, `umbralmarket.com`, `raw.githubusercontent.com` (the project's own event calendar file: a plain download, nothing about the player is sent) and, only if the user sets them up, `discord.com` and `ntfy.sh` for notifications), checked before every request with strict address parsing: no user info (`host@other`), no ports other than 443, exact host (tested against `evil.test/?u=…`, look-alike subdomains, `discord.com:443@evil.test`). TLS with rustls and bundled Mozilla roots. Responses are capped by type: 2 MB for tokens, profiles and notifications, 16 MB for catalogues and history, 256 MB only for full auction listings. No incoming connections, except the local Battle.net linking listener described above |
| Notifications (Discord, ntfy) | Theft of the webhook URL, spam, mentions or disguised links | The URLs are secrets: only in the **Keychain**, never in the database or in logs (`Debug` redacted). Only `discord.com/api/webhooks/{id}/{token}` webhooks and `ntfy.sh/{topic}` topics with safe characters are accepted (tested against look-alike hosts). Discord messages have an empty `allowed_mentions` (no `@everyone`) and neutralised markdown (no links disguised as item names). Text is stripped of control characters and truncated. Each alert is sent at most once every 12 hours |
| CSV exports | Formula injection in spreadsheets (third-party item names such as `=HYPERLINK(…)`) | Every text field that starts, even after spaces, with `=`, `+`, `-`, `@`, `\|`, `%` or a tab is prefixed with `'`; quotes and separators are quoted (tested). Only the user's own data is exported, never the market feeds |
| Local database | Corrupted data, SQL injection | Only parameterised queries; transactional migrations; WAL; `foreign_keys` on. The database holds no secrets |
| Privacy | Collection of personal data | No telemetry, no account, no server. The only outgoing requests are price downloads, your characters' profiles if you link your account and, if you set them up, notifications to your own channels. Character data never leaves the Mac |
| Provider terms | Violations that lead to access being revoked | Automatic 30-day retention of Blizzard data (auctions and character profiles: characters known only from Battle.net disappear, recipes read from the profile are removed) and, by default, of all market history (including Umbral's, which is derived from the Blizzard API); visible attribution of Umbral, TSM and Blizzard; polling within the limits (1/hour per house on Umbral, conditional requests on Blizzard); a User-Agent that identifies the app |

## macOS app

- **App Sandbox** with minimal entitlements:
  - `network.client` (outgoing connections);
  - `network.server`, used only by the loopback listener for Battle.net linking;
  - `files.user-selected.read-write`;
  - `files.bookmarks.app-scope`.
- No camera, microphone, contacts, location or unrestricted file access.
- Access to the `_forever_` folder only after the user explicitly chooses it, remembered with a **security-scoped bookmark**.
- **Hardened runtime** and signing (ad hoc in development, Developer ID + notarization for distribution).
- Notifications are turned on only if the user enables them.
- **Updates** (`scripts/update-mac.sh`, bundled with the app):
  - downloads only from a green CI run of `main`, through an authenticated GitHub CLI;
  - refuses an archive that cannot prove where it comes from: for every build of `main`, CI records a **build-provenance statement** (signed through GitHub's Sigstore service, kept by GitHub) for the archive's exact bytes, and the script checks it with `gh attestation verify`, pinned to this repository and its CI workflow. CI itself checks that its package passes and that the same file with one byte more does not;
  - checks the bundle identifier and the code signature before replacing the app. The signature is ad hoc: it shows the app was not altered after signing, not who signed it, which is what the provenance check is for. Neither is Apple's notarization, which needs a paid Developer ID: until then macOS itself does not recognise the publisher and asks to confirm the first launch;
  - if the copy fails, restores the previous version.
- **Local signing**: the script re-signs every build with a certificate created on the user's Mac, whose private key stays in the login keychain and can be used only by `codesign`. This keeps the signing requirement stable from one update to the next, so the Keychain does not ask for permission again. A program already running with the user's permissions could use that key, but it could do worse things anyway. With a Developer ID this step is no longer needed.
- **Game sync**: the app reads the addon's SavedVariables and writes only `Data/AppData.lua` in the addon's folder. The addon is replaced only with the copy bundled in the signed app (same checks as the install: no symbolic links, only the addon's file types).

## Addon

- No automation:
  - auction actions (buying, posting, cancelling) start only from the player's click on the panel's button, one per click, as the game requires;
  - no synthetic clicks, no loops or timers that call protected functions;
  - no network communication.
- Every event handler is isolated with `pcall`: an API that changes in a client build does not break the rest.
- Events unknown to the client are ignored.
- The namespace stays private; the only public API, `AzerothCapitalAPI`, is read-only.

## Engine robustness

- No `unsafe` in the project's code.
- Errors become messages, not crashes; UniFFI catches panics.
- The database lock can be reused after a panic.
- Setting values (quotas, fees, intervals) are validated before they are saved.

## Reporting a problem

Open a private issue (Security advisory) on the repository. Never paste credentials, SavedVariables files or databases into public issues: they contain your characters' data.

## Audit of 7 December 2026

Two independent reviews (engine and network; addon and Mac app), a dependency scan with `cargo audit` and fuzzing of the parsers.

**Dependencies:** no known vulnerabilities in the 191 dependencies. Only one warning: `basic-toml`, used only at build time by the UniFFI tools, is no longer maintained.

**Fuzzing:** 60,000 corrupted inputs to the parsers (SavedVariables, Umbral JSON, Blizzard auctions and profiles), extreme nesting and 20 MB strings. No crashes.

**Fixed:**

| Severity | Problem | Fix |
|---|---|---|
| Medium | The HTTP client followed up to 10 redirects, even to hosts outside the list or over HTTP | Redirects disabled, HTTPS only |
| Medium | In the auction panel, switching tabs or going back to the auction house reset spending and quantity, allowing repeat purchases | Purchase log saved, tied to the export |
| Medium | "Skip" or a tab switch during a purchase lost track of the spending | Buttons locked until the purchase completes |
| Low | Final price of commodities checked against the average, not the total | Total within the cost seen in the search |
| Low | Huge compressed responses could exhaust memory | Size limits per request type, history rows capped |
| Low | The Battle.net login listener could be blocked by slow or numerous requests | Per-request timeout, unrelated requests ignored, `Host` check |
| Low | `check_url` accepted `host:443@other` (not used by the code, but risky) | Strict address parsing |
| Low | Arithmetic overflow on hostile auction prices | Checked division |
| Low | The login's IPv6 port could be taken by another program | Redirect to 127.0.0.1, IPv4 only |
| Low | Temporary file with a fixed name in the game folder (symbolic links) | Random name, exclusive creation |
| Low | A non-UTF-8 SavedVariables file blocked the import of every account | Tolerant reading, the other accounts carry on |
| Low | Game escape codes in names printed to chat | `ns.Plain` |
| Low | Listings larger than needed, malformed price bands | Discarded |
| Low | Game folder bookmark renewed without access; wrong folder remembered | Access during renewal; only valid `_forever_` folders |
| Info | Markdown in Discord messages, CSV fields with leading spaces | Neutralised |

**Open, with reasons:**

- **"Data protection" keychain**: requires signing with a Developer ID and a `keychain-access-groups` entitlement. Until then the credentials live in the login keychain, protected by the app's signature. It is a requirement for the public release (roadmap 0.5).
- **PKCE** in the Battle.net login: not documented by Blizzard. The code exchange still requires your client's secret, which stays in the Keychain.
- **Parser memory**: a SavedVariables file close to the 32 MB limit can need about 1 GB of memory. This is bounded by the cap on file size, and real files are much smaller.
