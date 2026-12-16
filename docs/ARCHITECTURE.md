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
- **The production plan's quantities** (`capital-core::planner`, `capital-engine::analysis`): crafts are allocated one at a time to the best marginal return on the copper they cost (cash plus owned materials at their value), within the budget less the reserve. A batch stops at the player's share of a day's sales (10 %, the price counted falling to −10 % at that cap), at the most crafts a recipe may have, at a cooldown, when the gold or the materials run out, and, the rule in use, **at the supply already on sale**. A new listing at the price counted waits behind the units on sale at or under it and within 5 % above it (the next undercut puts them under it): read from the house's order book when its scans keep one, else from auctionhouse.tk.gg's latest overview (its units within 5 % of the cheapest ask, `depth5`, kept per house in `settings` as `tk.near:<market>` and used within 3 hours of the price book), else every unit listed (an upper bound); then behind the player's own units of the product (bags, bank, mail, auctions). `days to sell = (ahead + held + batch) / sales a day`, with the sales a day the plan already counts: measured at the house by auctionhouse.tk.gg when the app reads it (the site's total of the last 7 days, a floor; not its confirmed part alone, a floor of the floor that left almost nothing to plan in the test below), else the region's estimate. The rule in use (`SupplyRule::Bound`): the batch stops where its last unit would wait past the longest wait (`planner::SUPPLY_WAIT_DAYS`, 3 days: three long auctions, the listings the deposits are counted over; the planner's `wait_days`, apart from the horizon the share of the sales is counted over), the share's cap kept (the smaller wins, `QuantityLimit::SupplyAhead`: "more would wait over 3 days behind the 1,180 already on sale (400 sold a day)"); a recipe whose first craft would already wait longer is left out ("would wait over 3 days behind the units already on sale"). Crafts keep their order by return on the copper they cost; ranking them by return per day the copper stays tied up (the days until the craft's units sell, an hour at least: `SupplyRule::Ranked`) sold faster in the test below but cost a tenth to a third of the gold at small budgets. Every batch carries its `SellTime`; Today, Production, the CLI's `plan` and the addon's tooltip say it ("sells in ~2 days: 319 on sale, 198 a day"). The stock for the reset is not bounded by it (it waits for the raid week on purpose).
- **The supply test** (`capital-core::backtest::supply`, `capital backtest --source tk --supply [--cache <folder>] [--budget …]`): a house's sample from auctionhouse.tk.gg (the most traded items, and the products of the database's recipes that sold 10 or more in its 24 hours with their materials), hour by hour: ask, units listed, units within 5 % of the ask, units sold and confirmed. At the end of each day the plan is made again from what was known then (the day's prices, the units on sale at its last hour, the sales a day of the 7 days before), by the rule before (the share of the sales only) and by the variants that weigh the supply on sale; each batch goes on sale at the next hour, at the plan's price or one copper under the cheapest ask, and each hour's measured sales are taken from the cheapest units first (more than 5 % under the ask, the batch's go first; within 5 %, unit for unit with that band; above, after it); unsold, a listing expires (its deposit lost) and goes up again under the market, three listings at most, then to a merchant. The house's listings do not react to the batch (a replay cannot know how). Two readings: each day from the same gold (gold realised, gold-days tied up, units unsold, listings expired, with 95 % intervals of the paired differences resampling the days), and one purse carried from day to day (the units still on sale counting as the player's own; the first variant's profit with its 95 % interval and each other's paired difference, the purse's days resampled). Variants: the rule before; bound and ranked, reading the units near the ask, with a longest wait of 1, 2 and 3 days; bound alone with 1 and 3. On the real hours of two houses (EU Roleplay and Normal Alliance, 802 and 1,236 items, 17 days of decisions from 22 November to 8 December 2026) and budgets of 3, 10, 30, 100 and 300 g (first round also 5,000 g). The rule in use is the bound alone at 3 days, chosen for a small budget that stays small (the owner's case: each day from the same gold). There, at 3, 10 and 30 g, it kept 98 to 99 % of the plan before's gold on the Roleplay house (306 g against 311, 472 against 478, 793 against 804 over the 17 days) and 99 to 102 % on the Normal one (452 against 455, 558 against 560, 885 against 866), with 48 to 83 % fewer units unsold on the Roleplay house and 25 to 83 % fewer on the Normal one; the 95 % intervals of the paired difference hold zero or lie above it, but on the Normal house at 3 g (−0.2 g a day). At 100 g and 300 g, 99 % of the gold on the Roleplay house and a little more on the Normal one. With the purse carried, its gold stayed within 1 % of the plan before on the Roleplay house (intervals holding zero at every budget) and 2 to 5 % above it on the Normal one, with 10 to 18 % fewer units unsold. A wait of one day sells fastest (2 to 13 units unsold at the small budgets on the Roleplay house, against 205 to 290) but cost 10 to 13 % of the gold at small budgets there and 5 to 8 % on the Normal one; ranking by return a day at one day, 26 to 34 % and 13 to 22 %. (`analysis::SUPPLY_RULE`, `SUPPLY_WAIT_DAYS`; `SupplyRule::Shown` puts back the plan before, the days to sell still shown.) The replay's purse grows from 3 g to about 1,900 g in the 17 days (it plays every day, sells into every hour's measured sales, never runs out of time), so with the purse carried a small starting gold binds only on its first days.
- After an error the app retries after 5 minutes; the next allowed time is recorded in `fetch_log`.

**Player**
```
Addon (in game) ─► SavedVariables (logout / reload) ─► parser ─► characters, ledger, points, recipes (addon)
```
- **Enchanting services** (`capital-core::services`, `capital-engine::services`): each character's `services` (the last 200 the addon keeps) are stored once by character, time, enchant and money, and each enters the ledger as income of kind `service` (one the addon only presumes, `presumed = true`, waits until the player confirms it in game); its `demand` hour and week buckets replace the stored ones of the same start (never by one that listened less). `services_view` gives the own record of 400 days (the median tip from 10 services; the money received, the own materials' value then and what was paid for them, each with the profit it leaves, over the services where it is known), the listening hours of 30 days, the funnel of 30 days (requests → replies sent → trades → services, the replies only prepared apart, shares from 10 requests) and, for each enchant asked for, the requests, the rate a listening hour from 30 of them (Poisson's n ± 2√n over the hours), who of the account can make it, its formula's cheapest gold price and where (the auction house, the merchants seen and the catalogue's, the trainers) and the verdict in three states, never a payback in days. A slot and a stat count as the one enchant of the catalogue whose name matches them, else stay in words.

**To the game**
```
engine.export_addon_data ─► Interface/AddOns/AzerothCapital/Data/AppData.lua (atomic write) ─► /reload
```

**Calendar** (`capital-engine::events`, `::event_study`)
```
data/events.json (built in) ─┐
same file on main (daily) ───┴─► the newer ─┐
game's calendar (addon, by region) ─────────┴─► Calendar ─► events listed, planner notes, stock for the reset, AppData.lua
Blizzard's news ─► daily workflow ─► pull request to data/events.json (merged by the owner)
```
- **The file**: `crates/capital-engine/data/events.json` is built into the app; the same file on the repository's main branch replaces it when its `updated` date is newer (read at most once a day). Kinds: `raid`, `holiday`, `faire`, `patch`, `other`; an event may name the game's id of its holiday (`game`).
- **The game's own calendar**: the addon reads `C_Calendar` in game for this month and the next two (`Calendar.lua`; holidays, the Darkmoon Faire, other public events; never the player's own, guild or lockout entries) and saves them in `AzerothCapitalDB.calendar`; the import keeps them by region in `settings` (`calendar.game`): a newer reading replaces what an older one said of its span, events before it stay 400 days for the studies. The calendar in use merges them in (`Calendar::with_game`): an event of the game that is one of the file's (same kind, starting within three days, same game id when the file gives one) takes the game's dates in that region, the game's title in the client's language and the file's other text and items; the file's entry stays for the other regions; one the file lacks is added (`game-<id>-<day>`). Every reader (`upcoming_events`, `dated`, the stock for the reset, the export) sees the merged calendar.
- **Items learned, not written**: each study (`update_event_studies`) also keeps, beside it, the items that moved apart from the whole market over the run-up (10 % and 10 points apart at least; ten that rose, five that fell; `movers:<market>:<event>` in `settings`). An event whose `watch` is empty watches what the latest earlier event of its kind moved on that house, measured over its whole run-up (a holiday or an `other` event only from the same event's last time, by its series: the game's id, else its id without the date), and its detail says so (*Items to watch: what the last raid opening moved (…), measured on this auction house.*). So a new raid needs only an id, a kind, a date and a title.
- **Blizzard's announcements** (`.github/workflows/calendar-news.yml`, `scripts/calendar_news.py`, tests on saved pages in `fixtures/news`): once a day the workflow reads https://news.blizzard.com/en-us/feed/world-of-warcraft (a few requests, a generic User-Agent), reads each WoW Forever article not seen before and looks for announced dates of raids, phases, patches and events; for an article with one it opens a pull request that adds the events (`announced`, the article in `source`, English and plain Italian titles, an empty `watch`, `updated` moved to the day), with the link and the sentences in its text. An article is read once: its pull request's branch (`calendar/news-<id>`, in any state) or its link in the file keeps it out, and those with nothing to propose are remembered in the Actions cache. **One-time setting**: GitHub lets a workflow open pull requests only with *Settings → Actions → General → Workflow permissions → Allow GitHub Actions to create and approve pull requests* on. A pull request opened with the workflow's token starts no other workflow: the job runs the engine's calendar tests on the change itself and writes the result in the pull request.
- Weekly resets need no entry: they are computed per region (`next_reset`).

**World catalogue** (`capital-sources::eglink`, `capital-engine::world`, `capital-core::world`)
```
EG Link output data set (GitHub, CC BY 4.0) ─► index.json (daily) ─► changed files only ─► world_file (trimmed, per build)
                                                                                  └─► merge (newest build first) ─► world_* tables ─► views
```
- **Download**: with the daily catalogue downloads (`refresh_recipes`), `data/index.json` of Efficient Games' EG Link output data set at most once a day; then, one at a time, each file of the datasets the app reads (`vendors`, `trainers`, `loot`, `creatures`, `npcs`, `creature_details.enUS`, `object_details.enUS`) of every World of Warcraft: Forever build that is not kept yet or whose record count or last day collected changed. Generic User-Agent, nothing about the player; only `raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/` is allowed besides the project's own files. What is kept of each file is trimmed to the fields used (`world_file`); a file that fails stops the run, the next day goes on.
- **Merge** (whole, after each download): builds newest first. A merchant's place and each of its offers come from the newest build that has them, the offer keeping its build (`merchant::holds` drops one of an older build than the newest known, as for the merchants the player saw). A loot source is a corpse (`npc:<id>`), a creature skinned or mined (`npc:<id>|spell:<id>`), a node or chest with the spell that opens it, a fishing spot (`fishing:<map>`) or a container (`item:<id>`): its counts add up across builds and across its `|quest` and `|group` keys; a key of a Legacy talent that changes the yields is left out; a quest item is counted over the quest keys' windows and stays marked; the share of corpses with loot counts the corpses looked at solo (a group key overcounts empty ones). English names from the `enUS` details, the newest build first.
- **Rules** (`capital-core::world`, the addon's alike, `fixtures/parity.lua`'s `world_chance` and `farm_value`): a chance a kill is the share of corpses with loot (from 10 looked at solo) × drops / windows, shown as a percentage only when the Wilson 90 % interval of drops / windows is narrower than half of it, else as its counts; a kill's worth is Σ units a kill × the house's one valuation of a unit (auction after the cut and expected deposit loss, or a merchant's price if more; a bound item a merchant's price, a quest item 0) + coins, an item valued at auction counting at its merchant price past the player's share of a day's sales (`cap_kills`, `after_cap`); creatures within the character's level −5…+2, elites and rares left out; herbs and veins by the game's skill of each node, skins by the game's rule on the creature's level. No kill rate is ever assumed.
- **Views**: `where_to_find` (merchants, the player's own winning; drops; recipes with their trainers and the merchants of their recipe item), `farm_index` (the 20 places worth most a kill for a character, with the thickest spot of each), the bargains' merchant resales joined by the catalogue's merchants (`origin`), `world_status` (Settings), and `world = { v, at }` in `AppData.lua`. Every view carries the credit line.

## Database (SQLite)

`settings`, `items`, `recipes` (key `source:id`, so the addon and the catalogues do not overwrite each other), `recipe_reagents`, `snapshots`, `quotes`, `price_history` (with `source` for retention), `last_scan`, `sales` and `sales_intervals` (by source: the house's own scans, `blizzard`, and auctionhouse.tk.gg, `tk`), `tk_daily` and `tk_items` (that source's daily candles and what was downloaded of each item), `characters` (JSON), `ledger` (deterministic IDs for deduplication), `points`, `watchlist`, `fetch_log`; the lives of the auctions in `auction_life` (4 days, a house as a small number from `life_house`), `life_curve`, `life_hours` and `life_score` (30 days); the world catalogue in `world_file` (what was kept of each build's files) and its merge, replaced whole at each download (third-party reference data, not Blizzard's: no 30-day rule), `world_merchant`, `world_offer`, `world_source`, `world_drop`, `world_creature`, `world_object`, `world_trainer`, `world_training`; the enchanting services in `service` (the player's record, 400 days, keyed by character, time, enchant and money, each also a `service` entry of the ledger) and the listening for requests in `demand_bucket` (counts of public chat, no text and no name: the hours 30 days like market data, the weekly totals 400 days).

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
