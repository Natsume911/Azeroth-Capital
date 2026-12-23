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

**The recipes that pay, and prices** (`Crafting.lua` `C.Recipes`, `Guard.lua` `G.Ask`): the list of the open profession's recipes is worked out once while nothing it reads changed (`ns.Memo`); an item's price once until a scan, a search, the app's data or the house changes it (`ns.PriceStamp`), at most ten seconds. A change of the bags, the gold or a craft counts the crafts again and asks no price again. `test_perf.lua` checks both with 500 recipes and 700 items, in work done rather than in time.

The measuring itself is cheap: each measure is a fixed set of counters (count, total, worst, last, frames, worst frame) made once when the addon loads; a measured call adds numbers to it and never makes a table or a string. The report is written only when asked, and at logout for the app.

## Frames per second with the addon on and off

The only number that says what a player feels. Measure it like this:

1. **The game's own display**: press `Ctrl+R` (the game's frame rate counter), or turn it on in the game's options. No other addon for it.
2. **The same place and the same time**: stand in the same spot (a capital at a busy hour is the hardest case; an empty zone is the easiest), facing the same way, at the same hour of the day, with the same settings and window size. A capital at 21:00 and one at 09:00 are not comparable.
3. **Three runs each**, alternating: with the addon, without it (disable it in the AddOns list at the character screen, nothing else changes), with it, without it, with it, without it. Wait 30 seconds after each login before reading, and read the counter for 30 seconds: note the lowest and the typical value.
4. **What the addon adds at moments of work**: open the auction house (with and without a full scan running), hover over items in your bags, open a profession window. Note any hitch you see.
5. Write the six readings down with the place, the time, the client version and your computer (processor, graphics card), and the median of each side.

The difference between the two medians is the addon's cost there. Smaller than the spread between runs of the same side means no measurable cost.

## The start, on the test harness

`addon/tests/bench_start.lua` measures the login's frame, the frames of the first 30 seconds, the auction house's opening frame and the two seconds after it, on the harness with a large app export (15 000 prices, 300 items offered) and a week of record (6 000 items). The game's functions are the harness's, far cheaper than the client's, so these compare two versions of the addon's own Lua; they are not milliseconds on a player's computer.

```
cd addon/tests && lua5.1 bench_start.lua 9                       # this version
lua5.1 bench_start.lua 9 /path/to/older/AzerothCapital            # another one
```

Median of 11 runs (Lua 5.1, the same machine), 0.14.1 → this version:

| | 0.14.1 | this version |
|---|---|---|
| Login's frame (`ADDON_LOADED`, `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD`) | 1.06 ms | 0.32 ms |
| Auction house's opening frame | 0.64 ms | 0.24 ms |
| Frames of the first 30 s with work | 7 | 12 |
| The 2 s after the auction house opens, in all | 0.34 ms | 1.04 ms |

The same work, in more frames and smaller pieces: what left the login's frame and the auction house's runs in the frames after them. The heaviest frame of the first 30 seconds stays about the same on the harness (2.2 to 2.5 ms before, 2.2 to 2.3 ms after, 8 seconds in: the quiet self-test's first part, which a frame's share cannot split); a single frame's maximum over 30 seconds also catches the machine's own noise, so it is not in the table. What moved (each in the queue of work put off, `ns.Later`, at most 2 ms a frame, never in combat):

- the bags, gear, currencies and professions read at login (`Capture.lua`, `Character.lua`): one reading a frame at most;
- the quiet self-test at login and at the auction house (`Selftest.lua`): a part a frame at most;
- the zone maps read at login (`MapArt.lua`): a few maps a frame;
- the facts pass, what the game says of the app's items, at login and at the auction house (`Facts.lua`): eight items at a time;
- the options page's contents (`Options.lua`): made when the page is first shown, not at login (the page is still registered in the game's options at login);
- the other addons' check (`Coexist.lua`).

In the game these pieces call the client's own functions (item data, tooltips, maps), far slower than the harness's: `/ac perf` shows what each costs there (*Work put off to the next frames* and each job's worst frame).

## Measured on a real client

None yet. A measurement goes here with the place, the time, the client, the computer and the six readings.
