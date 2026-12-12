# Architecture

## Principles

1. **One engine**: all the logic (economy, data, analysis, sources) is in Rust, shared by macOS, the future Windows app and the CLI.
2. **Thin native interfaces**: SwiftUI displays ready-made data; no economic calculations in the interface.
3. **Local first**: SQLite on the user's disk, works offline, no server.
4. **Pure domain**: `capital-core` does no I/O and always receives "now" as a parameter → deterministic and testable.
5. **Data as configuration**: fees, the auction house map and tables that Blizzard may change live in the settings, not in the code.

## Modules

```
                    ┌─────────────────────────┐      ┌──────────────────────┐
                    │  apple/ (SwiftUI)       │      │  WinUI 3 (future)    │
                    └───────────┬─────────────┘      └──────────┬───────────┘
                                │ Swift (generated)              │ C# (generated)
                    ┌───────────▼───────────────────────────────▼───────────┐
                    │ capital-ffi   UniFFI: AzerothEngine object + records    │
                    ├─────────────────────────────────────────────────────────┤
 capital-cli ──────►│ capital-engine  settings, import, refresh, views,       │
                    │                 analysis, AppData export, WoW folders   │
                    ├───────────────┬───────────────┬─────────────────────────┤
                    │ capital-store │ capital-sources│ capital-savedvars      │
                    │ SQLite        │ Blizzard,Umbral│ Lua parser + schema    │
                    ├───────────────┴───────────────┴─────────────────────────┤
                    │ capital-core  pure domain: money, markets, fees,        │
                    │ pricing, crafting, planner, trading, portfolio, ledger, │
                    │ statistics, forecasts, inferred sales, routes           │
                    └─────────────────────────────────────────────────────────┘
```

| Crate | Main dependencies | Notes |
|---|---|---|
| `capital-core` | serde, thiserror | no I/O, 55+ tests |
| `capital-savedvars` | core | hand-written Lua parser, with size and depth limits |
| `capital-store` | rusqlite (bundled SQLite) | WAL, migrations with `user_version`, transactions |
| `capital-sources` | ureq + rustls (bundled Mozilla roots) | replaceable `HttpClient` trait, mocks for the tests |
| `capital-engine` | all of the above | synchronous, thread-safe API |
| `capital-ffi` | uniffi 0.33 | staticlib + cdylib; `uniffi-bindgen` binary |
| `capital-cli` | clap | same commands as the engine |
| `capital-desktop` | serde_json (tiny_http for the dev server) | the Windows app's core: engine calls by name for the window (generated from `capital-ffi`), and the app layer (prices on a timer, game sync, addon, credentials, updates) |

## Data flows

**Prices**
```
Umbral /items ─┐                           ┌─► detailed snapshot (last 3 per house)
               ├─► MarketSnapshot ─► store ─┼─► price_history (compacted to 1 point/day after 14 days)
Blizzard AH ───┘     │                      └─► sales (inferred sales, 30 days)
     │               └─ item catalogue (names, quality, icons)
     └─► last_scan (for the comparison with the next hour's scan)
```
- One request per house per hour (Umbral); conditional `If-Modified-Since` requests no more than once every 10 minutes (Blizzard).
- **Sales measured per house** (auctionhouse.tk.gg, on by default, `capital-sources::tk`, `capital-engine::tk`): before the prices, at most once an hour per house, the list of houses (`/api/markets`, shared by the houses of a refresh for ten minutes) and, when it has a newer snapshot, the house's overview at its versioned address. Its 24 hours of units sold go into `sales` (source `tk`) hour by hour, each hour once (keyed by its start), with the hours observed in `sales_intervals`; its hourly cheapest asks fill the hours of `price_history` that have no point from any source (never the last two: the price feed's). Readers take the source that observed the house longest, never two added together (the house's own scans on a tie); a source counts only the sales of the hours it observed. Measured over 20 hours or more, the sales a day replace the region's estimate as they are (a floor); the words beside them say so ("measured here by auctionhouse.tk.gg, 24 h, at least"; on non-commodities, "estimated"). After the prices, for the house played or looked at, the items that matter (the products and materials of the most profitable known crafts, the stock for the reset, the items the events watch, the most traded consumables; 300 at most) get 720 hours of hourly asks (the history's gaps) and their daily candles (`tk_daily`), one at a time, 2.5 s apart, 12 per refresh and 300 a day; then only the candles, and only after the overviews missed more than a day. The weekly rhythm's sales by day read the candles while the hourly sales have fewer than two complete raid weeks. `capital backtest --source tk` runs the app's tests on a sample of a house's real data in a database of its own.
- With the player's Battle.net keys, each scan that replaces the last one (at most three hours later) also follows the **lives of the auctions**: every auction that appeared between the two scans starts a life (where it stood against the lowest price, the units ahead of it, its length read from its band of time left), and every one that went ends it: *gone early* (with time left: bought, or cancelled; public data cannot tell the two apart, except where a cheaper auction of the item stood the whole time or the same units came back cheaper, which reads as *withdrawn*), *gone late* (in its last band: most likely expired, though a sale in those hours reads the same) or *cut* (the scans broke off). The chance of being gone early within 2, 8 and 24 hours is therefore an upper bound of the chance of a sale by the share of cancellations no scan can see (on the player's own auctions the share is seen, and shown), and a lower bound by the sales of a listing's last band and those bought before the first scan saw them. Raw lives are kept 4 days (the scores reach three days back); their counts by cell, the hours of the day they went in and the daily scores 30 days. Once a day the auctions of a day the counts were not fitted on are scored against the reconstruction from the hourly lowest price; a length uses the counts only while they score better beyond the noise of the comparison, and only at 2 hours: past the first hours a cancellation cannot be told from a sale, and on simulated houses the 24-hour counts were no better against the true sales though they passed the test (`capital lives`; offline, on simulated houses: `capital backtest --lives`).
- The player's own auctions are looked for in the same lives: by the game's id once five of them carried the same number in the game and in a scan with the same item, units and price and none another, by item, units, price and time until then. What the scans saw stays beside the addon's record and never enters its scores.
- **The chance of selling from the hourly sales** (`capital-core::liquidity::sales`, `capital-engine::liquidity`): when a house's sales are measured hour by hour (either source), every few hours each of its most sold items gets, beside its curve of hours at the front, the curve of the sales that reached a listing one copper under the lowest price in each window of its own hours (2, 8 and 24 hours, as a share of the sales the window was expected to have), kept in `front_stats` and drawn toward the curve of the items with as many sales a day (`settings`). Once a day the chance from those curves, recalibrated, is tested day by day on held-out days against the reconstruction from the lowest price and the house's base rate, on replays that sell what each hour really sold; the house uses it only while it beats both on Brier and strays under 10 points from the share that sold out, else the reconstruction (or the base rate, when the reconstruction loses to it). The verdict and its scores are in `settings` and `calibration`; Settings › Data says which and why; the length of auction follows the chance in use (`capital backtest --liquidity`, and `--source tk` on real data).
- **The 7-day forecast's check** (`capital-core::backtest::PullGate`, `capital-engine::calibrate`): once a day, with the ranges, the forecast's own walk-forward test runs on the house's last 30 days of market value and is scored on the last 7 complete days, group by group of the house's items by copper traded a day (the 100 busiest, the next 200, the rest). The pull's summed error over that of "the price stays" (1, 3 and 7 days pooled) gets a 95 % interval from a bootstrap that resamples whole items and whole target days at once (forecasts of one item on overlapping horizons, and of one day across the house, are not independent cases). A group switches to the price staying in the item page's 7-day forecast only when the whole interval is above 1, and back to the pull only when it is all below 1; otherwise, and with fewer than 30 distinct items or 5 distinct target days (conventions), it keeps the last check's choice (the pull at first; a choice older than the 7-day window, or made by an earlier version without an interval, is not carried). Each group's ratio, interval, items, days, choice and whether it was kept are in `calibration`; Settings › Data says which and why, with the interval (`capital calibrate`, and `capital backtest` by group).
- After an error the app retries after 5 minutes; the next allowed time is recorded in `fetch_log`.

**Player**
```
Addon (in game) ─► SavedVariables (logout / reload) ─► parser ─► characters, ledger, points, recipes (addon)
```

**To the game**
```
engine.export_addon_data ─► Interface/AddOns/AzerothCapital/Data/AppData.lua (atomic write) ─► /reload
```

## Database (SQLite)

`settings`, `items`, `recipes` (key `source:id`, so the addon and the catalogues do not overwrite each other), `recipe_reagents`, `snapshots`, `quotes`, `price_history` (with `source` for retention), `last_scan`, `sales` and `sales_intervals` (by source: the house's own scans, `blizzard`, and auctionhouse.tk.gg, `tk`), `tk_daily` and `tk_items` (that source's daily candles and what was downloaded of each item), `characters` (JSON), `ledger` (deterministic IDs for deduplication), `points`, `watchlist`, `fetch_log`; the lives of the auctions in `auction_life` (4 days, a house as a small number from `life_house`), `life_curve`, `life_hours` and `life_score` (30 days).

Paths:
- macOS (sandboxed app): `~/Library/Containers/com.natsume911.AzerothCapital/Data/Library/Application Support/AzerothCapital/capital.sqlite`; the demo uses `demo.sqlite` in the same folder. The CLI finds this path on its own.
- Windows: `%APPDATA%\AzerothCapital\capital.sqlite`.
- Linux: `~/.local/share/azeroth-capital/capital.sqlite`.

## Concurrency

`Engine` holds a `Mutex<Store>` and a shared HTTP client.
- Network calls do **not** hold the database lock: read the state, release, download, lock again to write.
- A poisoned lock can be reused, because every write is transactional.
- On macOS every call runs on a dedicated queue (`EngineClient`), never on the main thread.

## FFI boundary

- `capital-ffi` exposes "flat" records designed for display; enums travel as stable lowercase strings (`"updated"`, `"alliance"`, `"order_book"`…) and money always in copper (`i64`).
- Errors fall into four categories with a readable message: `Invalid`, `Authentication`, `Network`, `Storage`.
- UniFFI catches panics and turns them into errors.
- Regenerating the bindings: `scripts/build-macos.sh` does it by itself; by hand,
  `cargo run -p capital-ffi --features bindgen --bin uniffi-bindgen -- generate --library <libcapital_ffi.dylib> --language swift --out-dir <dir>`.

## macOS build

`scripts/build-macos.sh`:
1. Rust engine for `aarch64`/`x86_64-apple-darwin`;
2. Swift bindings;
3. static `CapitalCoreFFI` XCFramework;
4. `swift build` of the `apple/` package;
5. `.app` bundle with `Info.plist`, icon and bundled addon;
6. signing with hardened runtime and sandbox entitlements;
7. optional DMG and notarization.

## Windows app

`desktop/` is the Windows app: a Preact + TypeScript window (`desktop/src`, one file per page, ported from the SwiftUI views) inside a Tauri 2 shell (`desktop/src-tauri`, its own Cargo workspace because of the web view). The window asks for everything through `src/bridge.ts`:

- engine calls (`engine.dashboard(market)` …): typed by `src/generated/engine.ts` and answered by `crates/capital-desktop/src/generated.rs`, both generated from `capital-ffi` by `scripts/gen-desktop-api.py` (checked in `scripts/test-all.sh`), so the two apps get the same records;
- app calls (`app.refresh`, `app.choose_game_folder` …): the app layer in `crates/capital-desktop/src/app.rs`, the same work as the Mac app's `AppModel`, which also runs the timers in a background thread and keeps one state the window long-polls (`app.wait_state`).

The shell provides a `Host` (data folder, bundled addon, Credential Manager, dialogs, notifications, tray, start with Windows, the installer). `capital-desktop-dev` serves the same window to a browser for development and tests (`desktop/README.md`). `scripts/build-windows-app.sh` builds the installer; CI builds it on Windows and pictures every page on the demo market.

## Extending

- **New source**: a module in `capital-sources` that returns `MarketFetch` (or, for a source that adds to the prices, its own records, as `tk` does), a branch in `refresh.rs`, the host in `ALLOWED_HOSTS`, fixtures and tests.
- **New analysis**: a pure function in `capital-core` with tests, exposed in `capital-engine`, a record in `capital-ffi`, a SwiftUI view.
- **New data from the addon**: a field in the schema (`docs/ADDON.md`), capture in `Capture.lua`, tests in `addon/tests`, decoding in `capital-savedvars/export.rs`, an update of the golden file `fixtures/addon_harness_output.lua`.
