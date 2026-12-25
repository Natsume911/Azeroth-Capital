# Security and privacy

## What we protect

| Asset | Threat | Controls |
|---|---|---|
| Battle.net API credentials | Theft from disk, logs or crash reports | Only in the **Keychain**: a generic password in the login keychain, never synchronised, readable while the keychain is unlocked by this app (the item's access list trusts the app's signature). A new value updates the item in place: a write that fails (keychain locked, prompt denied) keeps the old one and says so. Passed to the engine on every call and never stored by it. `Debug` output of the credentials (engine and app side), the access token and every HTTP request (headers, form, path) is redacted (tested). The token is kept only in memory and is asked for again when the client id or the secret changes, or on a 401/403 error |
| Battle.net account (linking) | Theft of the authorization code, CSRF, network exposure | Login happens only on Blizzard's site (the app never sees the password). Minimal scope `openid wow.profile` (read-only). The browser comes back to `http://127.0.0.1:47615/callback` (a literal IP, as RFC 8252 recommends: no `localhost`, which could resolve to an IPv6 port taken by another program), to a listener bound **only to 127.0.0.1**, open for at most 5 minutes and closed right afterwards. Non-local connections are dropped; each request gets 3 seconds in total and at most 8 KB; unrelated requests are ignored without ending the wait; the `Host` header must be `127.0.0.1:47615` (against DNS rebinding). A random 128-bit `state` is compared in constant time: a code with a different `state` is ignored (tested). The response page has no external resources, with `Referrer-Policy: no-referrer`, CSP `default-src 'none'` and `no-store`. The user token is used only once, for the list of characters, and then discarded; profiles are then refreshed with the app's token |
| User's Mac | Malicious code in game or third-party files | SavedVariables are **parsed, never executed**: the parser accepts only literals (tested with `os.execute`, variable references, operators). Limits of 32 MB (64 MB in the parser itself) and depth 64; the file is read with a hard cap, whatever it has grown to since it was measured. Every other addon in the game can write into the table the file is saved from, so its content is treated as hostile: texts lose control characters and are cut to 256 characters, lists to 5,000 entries, characters to 200 with ids of the game's form only, and dates of things that happened are brought back to the present (a date years ahead would otherwise freeze the latest prices, a character's record or the purchase count for good; tested). JSON point imports are limited to 4 MB, with coordinate validation |
| Game (via the addon) | Lua injection through `AppData.lua` | Every string is written with `lua_string`, which uses decimal escapes for everything that is not printable ASCII. Tests with hostile strings. CI loads the generated file in an **empty Lua environment** and checks that it touches no global variables |
| Game (auction house) | Unexpected spending or automation | What the addon's lists suggest is bought and posted with the game's own buttons, on the player's click (its own Auction panel, which bought, posted and cancelled from its button, was retired in 0.15.0); an undercut auction is cancelled with the game's button or with the one beside it that names it (*Cancel next*): one click, one auction, never one with a bid or one the game would charge for: the addon searches and writes a quantity or a price in the game's own boxes, which the player can change. The quantity written is never more than the line still needs nor more than is on sale within its **price ceiling**; the price written is the seller's guard's, within the plan's band when the item has one (malformed bands are discarded). A **purchase log** of every purchase, from any window, is saved and tied to the app's export: leaving or reloading never asks for the same units again. The lists of another auction house's prices are rejected. The one purchase button of the addon's own is the terminal's vendor flip *Buy*: one listing per click of the player's, searched again before it |
| Game (chat and on-screen text) | Fake messages, links or images through the game's escape codes in names | Item names, map points and alerts go through `ns.Plain`, which neutralises `\|c`, `\|H`, `\|T` and control characters (tested) |
| Game folder | Unintended writes or corrupted installs | The app writes only `Interface/AddOns/AzerothCapital/**`. Installs go into a temporary folder that is then renamed (atomic), only the addon's file types, symbolic links never followed (the addon's `Data` folder and `AppData.lua` are checked to be a real folder and a regular file before they are used). `AppData.lua` is written atomically through a temporary file with a random name created exclusively (O_EXCL), so a symbolic link planted in the folder cannot hijack the write. **SavedVariables are never written** |
| Network | Exfiltration, MITM, contact with arbitrary hosts | Only **HTTPS** (also enforced in the client: `https_only`) and **no redirects followed**, to a fixed list of hosts (`oauth.battle.net`, `{eu,us,kr,tw}.api.blizzard.com`, `umbralmarket.com`, `auctionhouse.tk.gg` (sales and hourly prices per house: plain GETs with a generic User-Agent that names neither the app nor the player, carrying only the house's key and the snapshot's time, the same information the other price requests carry), `raw.githubusercontent.com` limited to this repository's own files (the event calendar: a plain download, nothing about the player is sent), `api.github.com` and `github.com` limited to this repository's releases, with `release-assets.githubusercontent.com` / `objects.githubusercontent.com` where GitHub sends their downloads (the app's own updates: each hop of a redirect is checked again, and a downloaded file is used only when its SHA-256 matches the release's `SHA256SUMS*.txt` list) `azerothcapital.com`, this project's website, for one file once a day (`/prices/names.json`, the items' names in Italian, German, French and Spanish: a plain GET read as data only, its names cleaned like every feed's, nothing about the player sent) and, only if the user sets them up, `discord.com` and `ntfy.sh` for notifications), checked before every request with strict address parsing: no user info (`host@other`), no ports other than 443, exact host (tested against `evil.test/?u=…`, look-alike subdomains, `discord.com:443@evil.test`). TLS with rustls and bundled Mozilla roots. Responses are capped by type: 2 MB for tokens and notifications, 16 MB for catalogues, profiles and history, 256 MB only for full auction listings. Feeds are not trusted further than their format: names lose control characters and are cut to 128 characters (so they cannot drive a terminal), prices and sales dated more than an hour ahead are refused (a future date would make them the latest for good), and the calendar is worked out for at most 24 events and 120 watched items. The app (not the engine) also loads item icons from `render.worldofwarcraft.com`, Blizzard's image service, by icon file name only (letters, digits, `_`, `-`), and the Atlas's dungeon and raid pictures, whose addresses come from the Battle.net API's Adventure Guide: the engine keeps one only when it is an HTTPS address on that host with a plain path (letters, digits, `/`, `-`, `_`, `.`, no `..`, ending in `.jpg` or `.png`), and the app checks the host again before loading it. No incoming connections, except the local Battle.net linking listener described above |
| Notifications (Discord, ntfy) | Theft of the webhook URL, spam, mentions or disguised links | The URLs are secrets: only in the **Keychain**, never in the database or in logs (`Debug` redacted). Only `discord.com/api/webhooks/{id}/{token}` webhooks and `ntfy.sh/{topic}` topics with safe characters are accepted (tested against look-alike hosts). Discord messages have an empty `allowed_mentions` (no `@everyone`) and neutralised markdown (no links disguised as item names). Text is stripped of control characters and truncated. Each alert is sent at most once every 12 hours |
| CSV exports | Formula injection in spreadsheets (third-party item names such as `=HYPERLINK(…)`) | Every text field that starts, even after spaces, with `=`, `+`, `-`, `@`, `\|`, `%` or a tab is prefixed with `'`; quotes and separators are quoted (tested). Only the user's own data is exported, never the market feeds |
| Local database | Corrupted data, SQL injection | Only parameterised queries; transactional migrations; WAL; `foreign_keys` on. The database holds no secrets |
| Privacy | Collection of personal data | Nothing about the player leaves the computer unless they say yes. Without it, the only outgoing requests are price and sales downloads, your characters' profiles if you link your account and, if you set them up, notifications to your own channels. After a yes to sharing results (asked once, off until then), one card a week goes to `azerothcapital.com/api/share`: totals only, no name, realm, gold owned, day or free text ([SHARED-RESULTS.md](SHARED-RESULTS.md)) |
| Shared results | A card that says who the player is; someone else's cards read, replaced or deleted; invented cards | One pure builder with bounds (`capital-core/src/share.rs`): a field not in the list cannot be added, and the site refuses a card with one. The preview is the text sent, to the letter. The install's number is random and tied to nothing; the site keeps its hash and the hash of a long random secret, which alone replaces or deletes the cards. No address, time or browser is stored; twelve weeks are kept. Bodies are limited to 128 KB, requests to 12 in ten minutes and new players to three an hour for an address (counted in memory). Every card is read with a key only the project's daily job has, compared as a hash. What the cards teach takes one voice a player, middle values, at least 3 players, and a figure moves 1.3 times at most under 10 (`site/learned.py`) |
| Provider terms | Violations that lead to access being revoked | Automatic 30-day retention of Blizzard data (auctions, the lives of the auctions followed from scan to scan, whose raw records go after 4 days and carry no seller, and character profiles: characters known only from Battle.net disappear, recipes read from the profile are removed) and, by default, of all market history (including Umbral's and auctionhouse.tk.gg's, which derive from the Blizzard API). auctionhouse.tk.gg's hourly data (sales and prices of every hour) counts as Blizzard data: 30 days whatever the setting; its daily candles follow the history setting, like Umbral's daily history (30 days by default); turning the source off deletes all of it. Visible attribution of Umbral, TSM, auctionhouse.tk.gg and Blizzard; polling within the limits (1/hour per house on Umbral; on auctionhouse.tk.gg at most one overview per house per hour, at the versioned address, and item histories one at a time, 2.5 s apart, 12 per refresh and 300 a day at most, only for the items the plan needs; conditional requests on Blizzard); a User-Agent that identifies the app, except on auctionhouse.tk.gg, where it is generic |

## macOS app

- **App Sandbox** with minimal entitlements:
  - `network.client` (outgoing connections);
  - `network.server`, used only by the loopback listener for Battle.net linking;
  - `files.user-selected.read-write`;
  - `files.bookmarks.app-scope`.
- No camera, microphone, contacts, location or unrestricted file access.
- Access to the game's folder only after the user explicitly chooses it (the `_forever_` folder, or the World of Warcraft folder that holds it), remembered with a **security-scoped bookmark** of `_forever_` alone. The only things the app writes there are its own addon and the addon's data.
- For the maps (Explore → Maps and Atlas), the World of Warcraft folder is remembered apart, **read-only** (chosen with the game's folder, or from those pages when only `_forever_` was): the app reads the game's own storage there to draw a zone's map (indexes, archives, the encoding and root tables, BLP textures; every size read is checked before it is trusted and every output capped) and writes only PNG files to its own cache folder. Nothing of Blizzard's is shipped with the app or sent anywhere.
- **Hardened runtime** and signing: ad hoc in development and in CI's test builds; releases are signed with the project's **Developer ID** and **notarized** by Apple, the ticket stapled to the app and to the disk image, once the repository has the signing secrets (`docs/SIGNING.md`). Until then releases are signed ad hoc and macOS asks to confirm the first launch. The certificate lives in a keychain made for the release job and deleted at its end; the workflow never runs on pull requests, so no fork's code sees the secrets.
- macOS notifications appear only once the user allows them at the system's prompt.
- Text from data (item, character and recipe names, addon error messages) is shown as plain text, never read as Markdown, so it cannot become a link.
- The update command the app shows (Settings) quotes its path for the shell, so a folder with any name cannot run anything when the command is pasted.
- **Updates** (`scripts/update-mac.sh`, bundled with the app). By default it installs the latest published release:
  - reads that release's `SHA256SUMS.txt` over HTTPS from GitHub, downloads the disk image it names with `curl` and refuses it unless its SHA-256 matches (the same check as the app's own update check); the version inside must be the one the file is named after, and never older than the one installed (`--force` to go back on purpose);
  - a file `curl` downloads carries no quarantine flag, so the new version opens without the warning a disk image downloaded by the sandboxed app gets; the bundle identifier and the code signature are checked as below.
  - when GitHub CLI is installed and signed in, the disk image must also carry GitHub's build-provenance statement from the release workflow for that version's tag (`gh attestation verify`, exact workflow identity, GitHub's own runners); the release workflow makes the statement before it attaches anything, so a release whose statement failed has no files to install. Without GitHub CLI the script says the checksum is the only check. `--no-provenance` installs on the checksum alone; `--dmg`/`--zip` (a file already on disk) are testing options that skip the download checks and say so.
- With `--ci` (a test build) the script instead:
  - downloads only from a green CI run of a push to this repository's own `main` (a pull request from a fork whose branch is also called `main` is not one), through an authenticated GitHub CLI;
  - refuses an archive that cannot prove where it comes from: for every build of `main`, CI records a **build-provenance statement** (signed through GitHub's Sigstore service, kept by GitHub) for the archive's exact bytes, and the script checks it with `gh attestation verify`, pinned to this repository and its CI workflow. CI itself checks that its package passes and that the same file with one byte more does not;
  - checks the provenance against the exact identity of the CI workflow on `main` (not a prefix), on GitHub's own runners, and, where the GitHub CLI reports it, against the run chosen; the build number inside the archive must be that run's, and never older than the one installed (`--force` to go back on purpose);
  - checks the bundle identifier and the code signature before replacing the app. A test build's signature is ad hoc: it shows the app was not altered after signing, not who signed it, which is what the provenance check is for;
- **An update that fails** says so in one line, with the app that was there back in its place and open again. The new version is copied beside the app before the app is quit, so putting it in is two renames; a place that cannot be written (a disk image, the read-only copy macOS runs from Downloads) is found out before anything is downloaded, and the new version then goes in Applications.
- **Local signing**: the script re-signs every build signed ad hoc with a certificate created on the user's Mac, whose private key stays in the login keychain and can be used only by `codesign`. This keeps the signing requirement stable from one update to the next, so the Keychain does not ask for permission again. A program already running with the user's permissions could use that key, but it could do worse things anyway. A release signed with the Developer ID is never re-signed: its signature is kept, and the script installs it only when Gatekeeper accepts it (`spctl --assess`, which also requires Apple's notarization).
- **Going back with the script**: `--version X` installs release X even when it is older than the one installed, `--previous` the newest release older than it (from GitHub's list of published releases); both go through the same checksum, provenance and signature checks as an update.
- **A damaged database** (one the engine cannot open): the app offers the newest copy it keeps (`backups/`, one a day), checked to be a database, or to start empty when there is none. The damaged file is set aside beside it, never deleted.
- **Game sync**: the app reads the addon's SavedVariables and writes only `Data/AppData.lua` in the addon's folder. The addon is replaced only with the copy bundled in the signed app (same checks as the install: no symbolic links, only the addon's file types).

## Windows app

The window is a web page in WebView2 (Tauri 2) that can only ask the app for things by name: one command (`api`), no plugin permission given to the page (`core:default` only), and a Content-Security-Policy that allows scripts and styles from the app itself, images from the app, `data:` and `render.worldofwarcraft.com`, and nothing else.

- **What the page may call**: the engine's read-and-compute calls, generated from `capital-ffi` (`scripts/gen-desktop-api.py`). Calls that take files, credentials or addresses (importing a save, writing the addon's data, drawing a map from the game, refreshing with Battle.net keys, notifications) are not reachable from the page: the app layer (`crates/capital-desktop/src/app.rs`) makes them with values it holds itself, such as the game folder it checked (`looks_like_wow_install`) and the keys in Windows Credential Manager.
- **Files**: the page never names a path. Folders and save locations come from the system's own dialogs (Rust side); a saved export must be `.csv` or `.txt`; `open_url` opens `https://` addresses only.
- **Finding the game** (`crates/capital-engine/src/wow.rs`): the app looks in the usual folders of the fixed drives and beside the folder Battle.net wrote in the registry (`InstallPath` of World of Warcraft, read only). A folder is used only if it holds the game.
- **Secrets**: Battle.net keys and notification addresses go to Windows Credential Manager (service "Azeroth Capital"), never to the database, the page or logs; the page only learns whether keys exist (and the client id, never the secret).
- **Updates**: the installer is downloaded from this repository's latest release and started only after its SHA-256 matches the release's list. Releases are signed with Authenticode (the app, its uninstaller, the installer and the companion) once the repository has the signing secrets (`docs/SIGNING.md`: Azure Trusted Signing, whose key never leaves Microsoft, or a certificate put in the release job's store and removed at its end); unsigned releases may get a SmartScreen warning on first install.
- **Data**: `%APPDATA%\AzerothCapital` (shared with the companion `capital.exe`). Uninstalling keeps it; with *Delete the application data* ticked, the uninstaller deletes it with the secrets saved in Credential Manager (`desktop/src-tauri/installer-hooks.nsh`), never as part of an update.

## Going back to the previous version (both apps)

When an update fails, the apps can go back to the version before it (`crates/capital-engine/src/rollback.rs`):

- **What is kept.** A file beside the database (`update-state.json`) holds versions, schema numbers, the kept file's name and its SHA-256: nothing personal. Before an in-app update, the running version's installer or disk image is downloaded from that version's own release on GitHub (`api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v<version>`, the same allowlist and redirect checks as updates) and kept in `previous/<version>/` only when its SHA-256 matches that release's `SHA256SUMS` list. One version only: the next update removes it. When it is used, its fingerprint is checked again; a file altered since is downloaded and checked afresh. Versions and file names from outside are checked (digits and dots; letters, digits, `-`, `_`, `.`, never a path).
- **When it is offered.** Every launch is noted before the data opens; the app marks itself started once its first page shows. Two launches in a row that do not get there make the next one ask, before anything opens. Settings › About offers it too while there is a version to go back to. Nothing goes back by itself.
- **The data.** When the newer version changed the database's schema, going back puts in place the copy the store took just before that change (the store never rotates out its newest pre-migration copy), as it is, without migrating it; the data as it is is copied first. With no copy the older version can read, going back is refused. The engine that prepared it stops writing to the file (it is left on an empty database in memory) and the app quits. If the newer version starts again instead, the data is put back as it left it. An older version (0.15.0 and later) that finds data newer than it reads offers the newest copy it can read, never one it cannot, and keeps the newer data in a copy.

## Addon

- No automation:
  - at the auction house and the profession window the game's own buttons buy, post, cancel and craft, on the player's click; the addon's own buttons that make one game action (the terminal's vendor flip *Buy*, *Today*'s craft step, *Cancel next* on the game's Auctions tab) make one per click, as the game requires;
  - no synthetic clicks, no loops or timers that call protected functions;
  - no internet (the game gives addons none); the only message it sends by itself is its version number on the game's hidden addon channel, to the guild and the group (`Updates.lua`, the options' "New versions" switch turns it off): no name, no data about the player; a version heard back is believed only from the guild or the group (anyone can whisper an addon) and only if it is a plausible next one, and only the version and the time are kept.
  - the crafters' network (`Network.lua`) is off until the player turns it on, and off it registers nothing, joins nothing and sends nothing. On, it sends the character's professions with their skill, the number of a recipe asked for, and whether the character can make one; the name is the one the game puts on every message. What comes in is hostile input: a fixed grammar of numbers and letters, 80 bytes at most, no text of another player ever shown, names only from the game, limits per sender, on memory and on the line of messages, the player's ignore list respected ([ADDON.md](ADDON.md#the-crafters-network)). `addon/tests/test_network.lua` plays it with up to sixty copies, malformed messages and floods.
  - the crafter book (`Artisans.lua`) keeps the names of players who offer a profession in public chat, 30 days, on this computer only, never the text of a message; its switch clears it. The app does not read it and it is not in the shared results.
- Every event handler is isolated with `pcall`: an API that changes in a client build does not break the rest.
- Events unknown to the client are ignored.
- The namespace stays private; the public API, `AzerothCapitalAPI`, is read-only. Other addons share the game's Lua environment, so they can still read and change the addon's saved table and data file: the desktop app treats the save as hostile input (see the table above), and the only spell a profession button can cast is a profession the game reports for the character.
- A purchase is matched to its own auction and recorded once: a bid answered late, after an unrelated error, is counted once and never asked for again. One key press is one step, even with a binding that sends key down and key up.
- The path's shopping, sent again, counts what was bought since its quantities were counted (the app's export, or bags, bank and mail for the addon's own path).
- Opening an item's page at the auction house calls the game's own `AuctionHouseFrame:SelectBrowseResult`, as the game's result list does (or types the name in its search bar): it buys nothing, and buying stays the game's own button, pressed by the player. TomTom and the map pin are only given a position and a name; the copy box only shows text (the game cannot write the clipboard). Names noted from the game (an NPC's, a zone's) are cut to 60 characters and shown as plain text.
- A letter from another player ends no auction in the addon's record, whatever its subject says, and goods sent against payment do not count as held.
- The world catalogue's data comes from a data set others write (`scripts/build-world-pack.py`): builds, days, ids and names enter the generated Lua file only in their own form (a build is numbers and dots, a day is a date, a name has no escape code); anything else is left out.
- The starting prices (`scripts/build-price-pack.py`) come from this project's own market data alone and are numbers: ids, prices, sales and a day, in strings of letters and digits. In the release workflows the token that can read the draft release with the data is given to the one step that downloads it.

## Website

- Static pages with a Content-Security-Policy written by the build (`site/build.py`): only the site's own scripts run, the few inside a page named by their hash; `site/check.py` refuses a page with any other. No third-party script, font or request.
- Names from the market data are escaped in the pages, and cannot end or swallow the script block they are in (`site/tests/test_security.py`).
- The feedback form's function (`site/functions/api/feedback.js`) takes only the site's own pages, at most 8 KB, at most five messages in ten minutes from one address (counted in the function's memory only, never written down). The message reaches Discord with mentions off and no link hidden behind words; the webhook is the function's secret.
- The shared results' function (`site/functions/api/share.js`) takes cards and deletions from the app and from the site's own pages only, at most 128 KB, at most twelve requests in ten minutes and three new players an hour from one address (in memory for an hour at most, never written down). It writes to the database only hashes of the install's number and secret, the week, and the card rebuilt field by field; statements are parameterised. The share page reads the pasted text in the browser, shows it as text and never as HTML, and takes the secret out of what it sends as the card.

## Engine robustness

- No `unsafe` in the project's code.
- Errors become messages, not crashes; UniFFI catches panics.
- The database lock can be reused after a panic.
- Setting values (quotas, fees, intervals) are validated before they are saved.

## Build and release pipeline

- Workflows use only GitHub's own actions (`actions/*`); the Rust toolchain comes from `rustup`, already on the runners. Checkouts keep no credentials.
- A release is built and attached only from a tag whose commit is on `main`, and without restoring any cache. Its files carry build-provenance statements (`gh attestation verify <file> -R Natsume911/Azeroth-Capital`), made before any file is attached, for the Mac and the Windows files alike.
- The program that publishes the website is installed from a lock with the hash of every package (`site/deploy`), without running install scripts; the collector and the apps are compiled without the job's keys in the environment.
- Text written by others (an issue's title and body) reaches a script only through environment variables and `jq`, and Discord with mentions off and links that show their address. A pull request from a fork never stands for one of the project's own (`scripts/test_workflows.py`).
- The CurseForge token is given only to the step that publishes, only from a commit on `main`, and reaches `curl` through standard input, never its command line.
- The website's publishing permissions belong to its deploy job alone.
- Pull requests from forks get no secrets. **Recommended repository setting:** require approval for workflow runs from every external contributor (Settings → Actions → General), so that no outside run ever appears among the project's builds.

## Reporting a problem

Open a private issue (Security advisory) on the repository. Never paste credentials, SavedVariables files or databases into public issues: they contain your characters' data.

## Audit of 22 December 2026: addon, website, scripts and workflows

Every finding was reproduced before it was fixed, and has a test.

| Severity | Problem | Fix |
|---|---|---|
| High | A day or a build name in the third-party data set behind the world catalogue could end the generated file's comment and run as Lua in the released addon, or write outside the script's folder; a name could carry an escape code | Each value taken only in its own form |
| Low | Another site's page could post through the feedback form, and nothing slowed a flood from one address or an endless body | Own pages only, five messages in ten minutes, 8 KB read at most |
| Low | The website had no Content-Security-Policy, and an item's name holding an HTML comment could swallow the rest of its page | A policy naming the site's own scripts; such names escaped |
| Low | An item's name or an issue's text could be a link with a hidden address in the project's Discord posts | The address shows |
| Low | A fork's pull request from a branch called like the workflow's own made it skip that Blizzard article | Only this repository's branches count |
| Low | The program that publishes the website brought whatever package versions were newest, beside the publishing token; build scripts of packages ran with the job's keys in the environment | A lock with hashes; builds without the keys |
| Low | Any player could whisper the addon a made-up version, a new one each time | Heard from the guild and the group only, within twenty patch numbers |
| Low | A player's letter called *Auction cancelled: …* ended one of your auctions in the addon's record, and goods sent against payment counted as held | Only the auction house's own letters; goods to pay for left out |

## Audit of 8 December 2026

Five independent reviews: the game files boundary (SavedVariables, `AppData.lua`, installs), network and secrets (feeds, OAuth, Windows companion), the in-game addon, the build and release pipeline, and the macOS app. `cargo audit`: no known vulnerabilities in the 191 dependencies (the same `basic-toml` warning as before). Every finding below was reproduced before it was fixed, and has a test.

| Severity | Problem | Fix |
|---|---|---|
| High | Update scripts of 0.3.1–0.3.2 picked "the latest green run of main" by branch name: a fork's pull request from a branch called `main`, once its workflows ran, would have been picked (no such run has ever existed in the repository) | The current script takes only pushes to this repository's `main`; the repository setting above keeps outside runs from ever running unapproved |
| Medium | A price snapshot dated in the future (from a feed, or from a save another addon wrote) stayed "the latest" for good and froze the prices | Refused when more than an hour ahead; one stored before is removed at the next update |
| Medium | Dates years ahead in a save froze the export's purchase count, a character's record and a scan | Dates brought back to the present at import; scans from the future left out |
| Medium | Huge names or long lists written into the save by another addon could exhaust the app's memory | Texts, lists and characters bounded at decode; names shown beside recipe items capped |
| Medium | The path's shopping sent again after a purchase asked for the same units again | What was bought since its quantities were counted is subtracted |
| Medium | After a refused post, a later warning about something else armed "Confirm post" on whatever the bag slot then held | The confirmation is tied to the panel's own post, its item and its quantity |
| Medium | The update script could be sent back to an older genuine build, and accepted provenance by a prefix of the workflow's name | Exact identity, build number bound to the run chosen, no downgrade |
| Medium | Third-party actions ran in jobs that sign builds and attach release files | Replaced with `rustup` and GitHub's CLI; no cache in releases |
| Low | A bid answered after an unrelated error was counted against the next bid, buying one more | Each answer is matched to its auction |
| Low | One key press bought twice with a binding that sends key down and key up | A second click within a moment is the same press |
| Low | Feed names with terminal escape sequences reached the Windows companion's console | Control characters dropped from names at the source |
| Low | Any repository's file on `raw.githubusercontent.com` was an allowed address | Only this repository's files |
| Low | Route zone names and a few path sentences reached chat and tooltips without the game's escape codes neutralised | `ns.Plain` there too |
| Low | The update command copied from Settings was not quoted for the shell | Single-quoted |
| Low | A failed Keychain write deleted the saved secret first | Updated in place |
| Low | The CurseForge token was visible to every step of its job and on `curl`'s command line | Given to the publishing step only, through standard input |
| Info | The Windows installer called `powershell` by name and stopped any process called `capital` | Full path; only its own process |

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
