# Performance of the addon

What the addon costs the game, and how to measure it yourself. No figure for frames per second is claimed here: none has been measured on a real client yet. When one is, it goes in the table at the end, with how it was measured.

## In the game: `/ac perf`

`/ac perf` (or the **Addon performance** button in Options › Advanced) shows a report and saves it for the app (Settings › Data › Diagnostics export includes it). `/ac perf reset` starts the counts again, to measure one activity alone (a scan, an hour of farming).

What it measures, never estimates:

- **Memory**: the addon's memory now and its peak since login, read with the game's own `UpdateAddOnMemoryUsage` and `GetAddOnMemoryUsage`. The game walks every addon to update it, so it is read only after the login's work, after each scan, every ten minutes out of combat and when you ask: the peak is the highest of those readings, not every moment's.
- **Time of the heavy work**, on the game's profiling clock (`debugprofilestop`):
  - at load: the addon's files, the app's data file (`Data/AppData.lua`), the saved data file, `ADDON_LOADED` and `PLAYER_LOGIN`;
  - the work put off after login and at the auction house (below): the readings at login, the quiet self-test, the zone maps, what the game says of the app's items (the facts pass), the options page when first opened;
  - the full scan's processing (every frame of it), the record of prices after it, the usual prices and bargains worked out ahead, the market reset detection;
  - the item tooltip: how many calls, the mean and the worst; with the mouse still on an item, how many times the game drew it again, how many of those its text had changed, and how much item data was asked of the server (*0* changed is a steady tooltip);
  - the auction house's opening;
  - the five events whose handlers cost the most.
  
  A job spread over frames says its frames and its worst frame: the worst frame is what you could feel as a hitch.
- **CPU**: the game counts each addon's processor time only while its `scriptProfile` setting is on. The report then shows the addon's; otherwise it says how to turn it on. Profiling costs frames per second while it is on, for every addon: turn it on only to measure, then off.

  ```
  /console scriptProfile 1
  /reload
  ... play as usual, then /ac perf ...
  /console scriptProfile 0
  /reload
  ```

**Gear variants in the full scan** (`Scan.lua`): for a listing of a weapon or armour (its kind asked once an item a scan) the scan reads its link and the variant in it without making a table, inside the same slices and the same time budget a frame as every listing; each variant is then summed up as one short string, not two tables, and the record of the house keeps one string a variant a day. Plain goods cost nothing more.

**Prices seen in searches** (`Scan.lua` `S.OnBrowse`, `S.OnCommoditySearch`, `S.OnItemSearch`) cost one pass over the results an answer of the game carries, when it comes, and nothing between answers: no timer and no work a frame. A browse's whole list, which the client says changed after each search of one of its items, is read again only while it is one page (500 results at most); a longer list was read page by page as its pages came. What they cost shows among the events in `/ac perf`.

**What is kept** (`Core.lua`): a result is worked out once while nothing it reads changed (`ns.Memo`, `ns.Once`), under a stamp that the game's events and the addon's own writes move. What a loot changes (the bags, the gold) is told apart from what a scan or a new skill changes (`ns.HeldMoved`, `ns.Moved`, `ns.Touch`): a loot no longer has five hundred recipes and every price worked out again. The pages ask for what they need a piece a frame before they draw (`Home.lua` `H.Soon`). Two tests hold it: `test_kept.lua` plays hours drawn at random and compares every list, as kept, with the same worked out again; `test_budget.lua` holds each gesture to a budget of work.

The measuring itself is cheap: each measure is a fixed set of counters (count, total, worst, last, frames, worst frame) made once when the addon loads; a measured call adds numbers to it and never makes a table or a string. The report is written only when asked, and at logout for the app.

## Frames per second with the addon on and off

The only number that says what a player feels. Measure it like this:

1. **The game's own display**: press `Ctrl+R` (the game's frame rate counter), or turn it on in the game's options. No other addon for it.
2. **The same place and the same time**: stand in the same spot (a capital at a busy hour is the hardest case; an empty zone is the easiest), facing the same way, at the same hour of the day, with the same settings and window size. A capital at 21:00 and one at 09:00 are not comparable.
3. **Three runs each**, alternating: with the addon, without it (disable it in the AddOns list at the character screen, nothing else changes), with it, without it, with it, without it. Wait 30 seconds after each login before reading, and read the counter for 30 seconds: note the lowest and the typical value.
4. **What the addon adds at moments of work**: open the auction house (with and without a full scan running), hover over items in your bags, open a profession window. Note any hitch you see.
5. Write the six readings down with the place, the time, the client version and your computer (processor, graphics card), and the median of each side.

The difference between the two medians is the addon's cost there. Smaller than the spread between runs of the same side means no measurable cost.

## What each gesture costs, on the test harness

`addon/tests/bench_hot.lua` times what a player does with a heavy character: five full bags, 500 recipes known, 15 000 prices, a week of record of 6 000 items. The game's functions are the harness's, far cheaper than the client's, so these compare two versions of the addon's own Lua; they are not milliseconds on a player's computer.

```
cd addon/tests && lua5.1 bench_hot.lua app                     # with the app's data
lua5.1 bench_hot.lua alone /path/to/older/AzerothCapital        # without, another version
```

Median, Lua 5.1, the same machine (ms), 0.20.0 → 0.21.0:

| | with the app | without the app |
|---|---|---|
| **A loot, a sale: the heaviest frame after it**, the next-step bar on | 23.8 → 3.2 | 86.2 → 6.7 |
| The heaviest frame of the 2 s after the auction house opens | 22.3 → 3.3 | 86.1 → 7.3 |
| A merchant opened | 31.7 → 1.8 | 89.2 → 0.7 |
| The window opened | 26.0 → 8.5 | 96.3 → 12.2 |
| *Today* | 39.9 → 8.4 | 109.6 → 12.3 |
| *Production* | 47.9 → 4.5 | 38.2 → 2.1 |
| *Sell* | 9.9 → 0.2 | 9.3 → 1.3 |
| The recipes that pay, in the profession window | 42.0 → 2.6 | 37.6 → 1.8 |
| An item's tooltip, after the bags moved | 2.0 → 2.0 | 0.6 → 0.4 |

At 60 frames a second a frame lasts 16.7 ms: anything near it is a hitch you see.

An item's tooltip when the mouse goes from one item to another three seconds apart, which the gestures above did not measure: 3.9 → 0.35 ms after 0.29.0. What it reads (the plan, the buy list, the recipes) was kept for one second even when nothing had moved; inside a tooltip it is now kept for fifteen (`ns.Patiently`), and the moment bags, prices, plan or settings move it is still worked out again.

The frame a gesture costs, and the heaviest of the 90 after it, with a character as big as one seen in the game (after 0.29.0; 492 recipes known, four professions, a house's whole scan, the app's data; median, ms):

| | its own frame | the heaviest after it |
|---|---|---|
| *Today* opened, 20 s after anything | 84.9 → 0.5 | 53.7 → 15.4 |
| *Today* opened, prices just moved | 85.3 → 0.5 | 0 → 17.8 |
| The bags moved, the next-step bar on | 1.4 → 1.2 | 26.0 → 7.3 |
| A tooltip, 20 s after the last | 24.9 → 3.9 | 0 → 5.4 |
| A tooltip, the bags just moved | 16.7 → 6.4 | 14.5 → 4.7 |
| A tooltip of a material, prices just moved | 50.3 → 9.7 | 0 → 6.9 |
| *Sell* opened | 112.5 → 44.8 | 0 → 3.6 |
| The goal's odds | | 91.8 → 9.3 |

How: a page that rests on everything is not drawn in the click. The window is, and the page once its parts were worked out a piece a frame (`Home.lua` `H.Ready`, `H.Soon`); what the player waits for looking at it uses up to 12 ms of each frame (`P.RUSH`), before the work nobody looks at, which keeps to 2. Parts that moved on the way are worked out again a piece a frame too, not all in the last one. A tooltip never waits for the plan or the buy list only because they got old: it says the last ones, and the next drawing has the new ones (`ns.Memo`, `slow`); how many to buy is never told as it was before something moved, and whether to sell or to keep what just came is said when it is known (*Sell or keep: one moment, working it out*). What is made of an old answer inside a tooltip is never kept as a new one. A piece that fails is recorded and the page is drawn with the rest (`ns.Apart`). In a fight nothing is put off and nothing new is started. The texts of ten pages, the bar and hundreds of tooltips were compared line by line with those of the version before: the same.

## The start, on the test harness

`addon/tests/bench_start.lua` measures the login's frame, the frames of the first 30 seconds and the auction house's opening frame, with the same export and record. Median of 9 runs, 0.20.0 → 0.21.0: the login's frame 0.42 → 0.40 ms, the heaviest frame of the first 30 seconds 7.9 → 4.8 ms, all their work 15.9 → 12.2 ms, the auction house's opening frame 0.18 → 0.16 ms. What is put off runs in the queue of `ns.Later`, at most 2 ms a frame where it can be split, never in combat: the readings of the bags, gear and professions, the quiet self-test, the zone maps, what the game says of the app's items, the options page, the other addons' check.

The heaviest frame after the login with the character above, 0.29.0 → now, ms (the world catalogue's own loading aside: one file of data, read once, which cannot be split; it takes about 60 here):

| | with the app | without the app |
|---|---|---|
| The next-step bar on | 80 → under 20 | 451 → 22 |
| The bar off | 49 → under 20 | 73 → under 20 |

What the bar and the day's line rest on is worked out before them, a piece a frame (`H.Ready`): without the app that is the week of every item of the house and every merchant's goods, which the first drawing used to ask for all at once (`addon/tests/test_login.lua`).

## Measured on a real client

None yet. A measurement goes here with the place, the time, the client, the computer and the six readings.

# Performance of the apps

The Mac and the Windows app ask the same engine (`crates/capital-engine`). Two things keep its answers quick:

- **What is worked out is kept until a row of the database changes** (`crates/capital-store/src/kept.rs`, `crates/capital-engine/src/answers.rs`): the month of prices of a house, its price book, the merged recipes, the plan of the day. The key is SQLite's own count of changes, by this program or another, so nothing kept outlives what it was worked out from. A question asked while the same one is being worked out waits for that answer.
- **At rest nothing is kept**: three minutes after the last question the memory goes back, so the app is small while you play.

The time until a page has all its answers, on a real 100 MB store (30 days of eight houses), the Windows app's window and engine in a browser on one Linux machine, two runs each of 0.20.0 and of 0.21.0:

| | 0.20.0 | 0.21.0 |
|---|---|---|
| *Today*, the app just started | 15 to 16 s | 2.6 to 2.8 s |
| *Today*, again | 4.9 s | 0.3 to 0.4 s |
| *Dashboard* | 2.1 to 2.4 s | 0.2 to 0.5 s |
| *Compare houses* | 1.4 to 1.9 s | 0.4 to 0.6 s |
| *Market* (500 rows) | 0.8 to 1.0 s | 0.3 to 0.5 s |
| The others | 0.7 to 1.0 s | 0.2 to 0.3 s |

629 answers were compared field by field with those of the engine as it was before this work, on two copies of that store, after each kind of change. The only ones that differ are *Today* asked again, which now keeps saying why a line stops and what was left out.
