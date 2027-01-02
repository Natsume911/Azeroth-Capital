# Market data for the website

The price pages of [azerothcapital.com](https://azerothcapital.com/) read
three files that a job of this repository writes every hour. This page says
what is in them, where it comes from and what it cannot tell.

GitHub's hourly schedule seldom fires for this repository, so each run of the
job (`.github/workflows/market.yml`) starts the next one at the next hour's
:23, unless a newer run already exists. Cancelling a run stops the chain; a
run started by hand (Actions → Market data → Run workflow) starts it again,
and so does the website's workflow once the prices are more than 3 hours
old. A failed collection, and prices that late, are reported to the owner's
private Discord channel when the secret `DISCORD_WEBHOOK_ALERTS` is set
(site/README.md, "How old the prices are").

## Where it comes from

- **Source:** Blizzard's official Game Data API for World of Warcraft:
  Forever (namespace `dynamic-forever-{region}`): for each region, ruleset
  and house, the open auctions (`/data/wow/ruleset/{id}/auctions/{house}`)
  and the stackable goods (`…/commodities`), each refreshed about once an
  hour by Blizzard.
- **Client:** the project's own Battle.net API client, a client of its own
  kept as the repository secrets `BLIZZARD_MARKET_CLIENT_ID` and
  `BLIZZARD_MARKET_CLIENT_SECRET`. Never a player's client, and nothing
  about any player is read or kept: auctions carry no seller.
- **Houses:** every ruleset a region serves (its `/data/wow/ruleset/index`:
  Normal, PvP, RP and RP-PvP in the US and Europe; Normal and PvP in Korea
  and Taiwan), each with its Alliance, Horde and Blackwater house. A region
  that does not answer is skipped. The ruleset-to-house mapping is the
  engine's (`crates/capital-sources/src/houses.rs`). Four houses are read at
  a time; a run downloads several hundred megabytes (the largest European
  house is about 30 MB) and keeps only the aggregates and a compact copy of
  each house's listings. **A ruleset that opens** (Hardcore, on 4 February
  2027): each run also asks the houses no ruleset of the map names (112, 115
  and 118, empty since launch) and compares the rulesets served with the
  map; a reserved house that lists auctions, or a ruleset the map does not
  know, is a `NOTICE` line of the report and a warning on the workflow's
  run, so its houses are mapped the day it starts. Nothing is collected for
  it until then.
- **Item names:** the API's item catalogue (`static-forever-{region}`, or
  `static-classic1x-{region}` for the ids Forever's own catalogue does not
  know), in English, Italian, German, French and Spanish: the item
  document asked without a locale carries every one, so one request names
  an item in all five. An item neither knows keeps a `null` name and is
  asked again after a week. At most 3,000 names are asked per run: first
  the items not named yet, then the items named before the German, French
  and Spanish names were kept (each once; one whose document has none of
  them is asked again after a week).
- **Item icons:** for each named item without one, the item's media
  document (`/data/wow/media/item/{id}`, the same two namespaces); only the
  icon's file name is kept (`inv_misc_herb_blacklotus`: lowercase letters,
  digits, `_` and `-`). An item with none is asked again after a week; at
  most 3,000 a run (`--max-icons`). The website shows the image from
  Blizzard's own image service (`https://render.worldofwarcraft.com/us/icons/56/<icon>.jpg`),
  never a copy of it.

Game content (item names) belongs to Blizzard Entertainment. Azeroth
Capital is not affiliated with Blizzard.

## How it is computed

- **Prices:** the listings of each item at each house are aggregated with
  the engine's own statistics (`capital_core::auctions::aggregate`), the
  same the app shows. The **market value** is the weighted mean of the
  cheapest part of the listings (the cheapest 15 % of the units, up to 30 %
  while prices stay close), without the outliers; **min** is the cheapest
  unit. Prices are per unit, in copper.
- **Random-suffix items** ("… of the Bear") are left out: one suffix is
  not priced as another.
- **Sales a day** are inferred from two consecutive hourly scans, as the
  engine does (`capital_core::velocity`): an auction that disappears before
  it could have expired was bought, unless the listings show it was
  withdrawn (a cheaper one of the same item stood all along) or posted again
  lower, or, for goods sold one by one (gear, recipes: never seen in an
  auction of more than one unit), posted again in the same quantity at any
  price. A partly bought stack sold the difference. Checked against
  auctionhouse.tk.gg's count of the same hour on four houses of Europe (18
  December 2026): goods in stacks 0.83 to 0.97 of its units, gear 0.88 to
  0.95, other single goods 1.02 to 1.11 (before the rule for single goods:
  1.1 to 2.8 times). Scans that look partial
  or reset (weekly maintenance) are not compared, nor scans more than 12
  hours apart. Checked every day against the same outside count (below).
  - **Hours to a day by the rhythm of the day.** Sales are not spread
    evenly: the hour of 22:00 UTC sells about 1.3 times an average hour,
    07:00 about 0.7 (`capital_core::liquidity::RHYTHM`). Hours observed are
    turned into a day by the share of a day's sales they hold
    (`capital_core::velocity::rhythm_share`), not in proportion to their
    number: the twelve hours to midnight hold 55 % of a day, so 24 units
    in them are 43 a day, not 48.
  - **The week's figure** (`sales`, the sixth element of each row): for
    each UTC day the collector adds up, item by item, the units and the
    auctions bought from (events: a stack partly bought is one; a
    purchase that took several auctions counts each) and the share of
    the day's sales its compared hours cover. A day counts once that share
    is half a day or more (today too, from about 14:00 UTC); the last 7
    such days count. Each day's total is its units over its share; the
    figure is the **median** of those totals (the lower middle one for an
    even count): one buyer taking 2,000 units on one day, or the quiet day
    after the weekly reset (11 % of a week's sales against 18 % on the
    busiest, December 2026), does not move it. Its **low and high ends**
    are the second-lowest and second-highest day of five or more (the
    lowest and highest of three or four; none under three): about the
    middle half of the days, the range a usual day falls in. With them,
    the auctions sold over those days (how many sales the figure rests
    on) and how many days count.
  - **The last 24 hours** (`sales_per_day`, the fifth element) are kept
    as before, now scaled by the rhythm: the units of the last 24 hours,
    `null` until 12 hours of comparable scans exist. The website's
    bargain scorecard follows them hour by hour.
  - **What the pages and the advice use:** the week's median when there
    is one, else the last 24 hours'. The pages say it as "about 40 a day
    (25–60)" (two significant digits, the low and high ends), and with
    a word under 10 auctions sold in the days counted: "a few a day" (at
    least one a day), "rarely", "none seen"; never with a decimal. The
    advice worked out on these files (`market-data audit`, the live
    guides) sizes its quantities on the median, not on the low end: see
    "Why the median" below.
  - **Limits:** a withdrawal that cannot be told from a sale counts as one;
    sales between the API's own refreshes add up in the next one; a house
    the API did not refresh adds nothing that hour. The median follows a
    market that grows or shrinks a few days late.
- **History:** one point a day per item and house: the median of the day's
  hourly market values, the day's lowest price and the median quantity
  listed. Today's point changes until the day ends (UTC). 90 days are kept.

## The files

Written gzip-compressed (`.json.gz`), compact JSON, to the draft release
`market-data` of this repository by `.github/workflows/market.yml`
(`capital market-data collect --out <dir> --previous <last run's dir>`).

The history and the state cannot be made again, so they go up in two copies,
one after the other (`history-copy.json.gz`, `state-copy.json.gz`): a file
being replaced is deleted first, and lost when its upload then fails. A run
that finds neither copy of one of them, with other files there, stops and
tells the owner; only an empty release starts afresh. Days lost come back
from an older copy of the two, put on the release by hand as
`older-prices.dat` (gzip-compressed `{"history": ..., "state": ...}`): the
next run takes from it only the days its own files lack, says how many, and
removes it. (On 1 January 2027 at 10:26 UTC an error of GitHub's between the
delete and the upload took the four files, which then had one copy, and the
11:23 run began again from that day.)

House keys are `{region}-{ruleset}-{faction}`, e.g. `eu-normal-alliance`,
`us-rp-pvp-blackwater` (faction `alliance`, `horde` or `blackwater`).

### `index.json.gz`

```json
{"version":1,"updated":"2026-12-14T09:23:00Z",
 "houses":[{"key":"eu-normal-alliance","region":"eu","ruleset":"normal","faction":"alliance","updated":"2026-12-14T09:00:00Z"}],
 "items":{"2589":{"name":"Linen Cloth","name_it":"Stoffa di Lino","name_de":"Leinenstoff","name_fr":"Étoffe de lin","name_es":"Paño de lino","quality":1,"class":"Trade Goods","subclass":"Cloth","vendor":13,"stack":null,"icon":"inv_fabric_linen_01"}}}
```

- `houses[].updated`: when that house's listings were taken (Blizzard's
  `Last-Modified`). A house that failed keeps its last data and its old time.
- `items`: every item listed now or in the history. The website publishes
  its names in the other languages as `/prices/names.json` (the same
  format, only the names, only items with a name that differs from the
  English one), and the app reads that file once a day for the items'
  names in the player's language (its Market page and item search:
  `Engine::refresh_item_names`): the release itself is a draft, which only
  the repository can download. `name` and the other
  fields are `null` when the API does not know them; `name_it` is `null`
  when no Italian name was given; `name_de`, `name_fr` and `name_es` (the
  German, French and Spanish names: `es_ES`, else `es_MX`) are absent when
  the document has none or it is the English one, and readers fall back
  to `name`; `quality` 0 poor, 1 common, 2 uncommon,
  3 rare, 4 epic, 5 legendary; `vendor` what a merchant pays for one, in
  copper; `stack` is `1` for items that do not stack, otherwise `null`;
  `icon` the icon's file name, absent until known.

### `current.json.gz`

```json
{"updated":"2026-12-14T09:23:00Z",
 "houses":{"eu-normal-alliance":{"2589":[104,100,30,2,48.0]}}}
```

Per house and item: `[market, min, quantity, auctions, sales_per_day,
sales]`, copper and units:

- `sales_per_day`: the units of the last 24 hours scaled to a day (one
  decimal), or `null` while not measured;
- `sales`: the week's figure `[median, low, high, auctions, days]`: the
  median of the last days' totals and its low and high ends (units a day,
  one decimal; `low` and `high` `null` under three days), the auctions
  sold in those days and how many days count (1 to 7); `null` until a day
  has half its sales observed.

```json
{"updated":"2026-12-20T09:23:00Z",
 "houses":{"eu-normal-alliance":{"2589":[104,100,30,2,48.0,[41.0,25.4,60.2,210,7]]}}}
```

Files written before 20 December 2026 have five elements (no `sales`);
readers take the week's median when it is there, else `sales_per_day`,
and skip any element after the sixth.

### `history.json.gz`

```json
{"days":["2026-12-12","2026-12-13","2026-12-14"],
 "houses":{"eu-normal-alliance":{"2589":[[0,98,90,41],[2,104,100,30]]}}}
```

- `days`: consecutive UTC days, oldest first, at most 90, ending today.
- Per house and item, one point per day it was listed:
  `[day_index, market, min, quantity]` (`day_index` into `days`). Items with
  no point in the 90 days are dropped.

### `relations.json.gz` (daily; optional)

What links the items, for the item pages' "How to make it", "Used to make"
and "Where to get it". Written once a day (and whenever it is missing) by
`capital market-data relations --out <dir> --items-from <dir with
index.json.gz> --cache <dir> --previous <last run's dir>`; the website is
built without it when it is missing.

```json
{"version":1,"updated":"2026-12-14T04:10:00Z",
 "credit":"World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
 "build":"1.60.1.71346",
 "recipes":{"2330":{"n":"Minor Healing Potion","p":"Alchemy","c":"Potions","i":118,"q":[1,1],"r":[[2447,1],[765,1],[3371,1]]}},
 "names":{"npc":{"1":"Alchemy Supplies"},"object":{"1617":"Peacebloom"},"zone":{"1429":"Elwynn Forest"},"item":{"3371":"Empty Vial"}},
 "sold":{"3371":[[1,18,5,1453,"alliance"]]},
 "drops":{"2447":[["object",1617,1429,1.0,390,400,"herbalism"],["npc",30,1429,null,6,300,null]]},
 "farm":{"2447":[1429,1411]}}
```

- `recipes`: from Blizzard's API (the professions' skill tiers and each
  recipe, in English); only those that make or use an item of the site.
  `n` name, `p` profession, `c` category (optional), `i` the item made
  (absent for an enchant), `q` units made `[least, most]`, `r` reagents
  `[[item, units], …]`. Without API credentials the recipes of the last
  run are kept. Every recipe is read again each day (a hotfix changes the
  materials with no new client); one that does not answer stays as it was.
- `sold`, `drops`, `farm`: from Efficient Games' world data (CC BY 4.0,
  credited wherever it is shown as `credit` says), downloaded file by file
  into `--cache` and only again when a file changed. `sold`: per item, up
  to 5 merchants `[npc, price in copper, units for that price, zone or
  null, "alliance"/"horde" or null]`, the cheapest a unit first. `drops`:
  per item, up to 8 sources `[kind, id, zone or null, chance or null,
  drops, windows, gathering profession or null]`, the likeliest first;
  `kind` is `npc`, `object`, `fishing` (its `id` is the zone) or `item` (a
  container the site knows); `chance` (0–1, at most 4 decimals) only when
  the counts allow a percentage, otherwise the page says "seen N times in
  M"; quest drops and sources seen in fewer than 5 loot windows are left
  out, and spawns of one node or creature in one zone are one line.
  `farm`: per item, up to 3 zones where it was seen dropping most.
- `names`: the English names of the creatures, merchants, objects, zones
  and recipe items the file refers to.

### The live guides (`leveling`, `dungeons`, `farming` .json.gz; optional)

Worked out again after every collection, for the main houses (Normal and
PvP of Europe and the US, Alliance and Horde), by `capital market-data
guides --out <dir> --items-from <market dir> --cache <world data cache>`
from the hour's `index`, `current` and `history`. The website builds each
guide's pages only when its file is there.

- **`leveling.json.gz`**: each profession from 1 to 300 for the least
  gold, the engine's own path planner (`capital leveling`, the addon's path
  tab) for a new character of the house's side who knows no recipe yet. The
  recipes and the skill each turns yellow and grey at come from Umbral
  Market's recipe catalogue (`https://umbralmarket.com/api/forever/v1/recipes`,
  shown with its required credit "Data by Umbral Market"; Blizzard's API
  does not give those skills); what merchants sell (vendor materials and
  recipes) from Efficient Games' world data. Per profession and house:
  `total` (materials and recipes less what the products sell back for),
  `materials`, `recipes`, `recovered`, `ranks` (books, quest items),
  `keep_aside` (the gold to have before anything is sold back, safe 19 times
  in 20), `crafts`, `stop` (why it ends before 300, if it does), `steps`
  (`k` `craft`: skill range, recipe, crafts and the crafts that are enough 19
  times in 20, cost, net, how the recipe is learned and where, materials
  `[item, units, cost, source, made with]`; `k` `rank`: the rank, its level
  and the engine's sentences on where to learn it), `shopping` (`[item,
  units, total, merchant 1/0, units not on sale now]`) and the engine's
  `notes`. If the catalogue cannot be read the file is not written and the
  last one stays.
- **`dungeons.json.gz`**: per dungeon or raid (by the game's instance map
  id), the bosses the world data's `encounters` place there, and the value
  of their loot a clear at each house: each boss seen in at least 5 loot
  windows (like the relations) is valued like a place to farm
  (`capital_core::world::farm_value`): each item's expected units a kill
  times its value (an item with a price at the house at it after the 5% cut
  and the deposits expected to be lost; one with none at what a merchant
  pays, most soulbound gear; quest items nothing), plus coins. `top`: the 10
  items most of the value comes from, `[item, units a clear, unit value,
  at auction 1/0]`. **Limits:** only bosses count: the data does not place
  the creatures between them (they are looted inside instances, which
  record no position); an expected value from recorded drop rates, not a
  guarantee.
- **`farming.json.gz`**: per house and band, the 10 places worth the most a
  kill or a node, by the farming index's valuation and rules (sources with
  10 loot windows or more; elites, rares and bosses left out): creatures by
  their highest level (`combat-1-20` … `combat-51-60`), herbs and veins by
  the skill they need (`herbalism-1-75` … `mining-226-300`). A creature's
  value is weighed with the average of its level (30 windows of it), so ten
  windows with one lucky drop do not come first. Each: name,
  zone, levels or skill, `value` a kill (items and coins while the house
  takes every unit), `cap` (kills a day before the first item sells no more
  at the house) and `after_cap`, `rough` (most of the value from items seen
  a few times), `windows`, and the 3 items worth most `[item, units, unit
  value]`.

### `reliability.json.gz` (daily; optional)

The reliability tables of the website's scorecard page, worked out once a
day (with the relations) by `capital market-data reliability --from out
--out out` on the files above with the engine's own tests: nothing else is
read or asked. Each table has `rows`, the houses and the days it rests on;
each row `{"label", "group", "said", "came", "cases", "items", "ci"}`: the
share said, the share that came out as said, the cases and items, and the
95 % interval of `came` resampling the items (`null` under 20 items). A row
with fewer than `min_cases` (200) cases is shown as too few.

- `forecast`: the app's 7-day forecast's 80 % and 95 % bands, 1, 3 and 7
  days ahead (`group`), on the walk-forward test of `history.json.gz` (each
  forecast knows only the days before it, from two weeks of them), the
  spread drawn toward its category's as the app does;
- `sales_range`: the usual day of sales ("about 40 a day (25-60)", the
  range of the week's figure) of every item with 10 auctions sold over the
  days counted, scored on the day after them, by days counted (`group`, 3
  to 7); `said` is the share such a range holds on days that vary at
  random (50 %, 60 %, 33 %, 43 %, 50 %);
- `sell_chance`: the chance of selling within 2, 8 and 24 hours (`group`)
  by class of chance said, on real auctions put at the lowest price at
  every house and followed to their end (`followed` below); `items` counts
  houses, and only days whose auctions have all ended are read. What is
  tested is the formula every copy of the app and of the addon uses, fitted
  on the auctions of 27 to 29 December 2026 (days before 2 January 2027
  were told another chance and are not counted). "Sold" is
  gone before it could run out: the feed does not tell a sale from most
  withdrawals, so `came` is at most that much too high. Not on the site yet;
- `goal_odds`: the app's odds of a gold goal by word, on simulated players
  whose outcome is known (`goal_players`): no record of real players'
  goals is public.

### `rivals.json.gz` (daily; optional)

The app's bargains against the classical ways of finding them, worked out
once a day (with the relations) by `capital market-data rivals --items-from
out --previous previous --out out` on the files above: see [method against
method](#method-against-method). `before` has the evenings the app's rule
was measured on, `since` those from `set` on (`null` while there are none);
each has `first`, `last`, `houses`, `evenings`, and

- `lines`: a `method` (`app`; `app_alone`, looking at one house only;
  `app_trial`, a change to the rule waiting for the later evenings, not
  shown on the site; the classical ones) with a `purse` (copper) and, for the classical ones,
  the share of its price it buys `under`; over all houses and evenings
  (`evenings`, one a house a day) the purchases `bought` and `paid` (they
  earned), the copper `spent`, `said` (expected to be earned), `earned` and
  `lost` (by the bad ones);
- `misses`: the average `|ln(price / market value)|` of what each method
  said an item is worth, 1 to 3 `days` later, each held to 2;
- `kinds`: the app's bargains found with the middle purse, by what they
  count on (`sure`, `comeback`, `risen`), and how many paid.

`known` says whether its evenings were judged with the sales a day known at
the end of the day before each of them (`since`), or with the latest
(`before`).

### `known.json.gz`, `known-copy.json.gz` (daily; not published on the site)

The sales a day as they were known at the end of each day, so that no evening
is ever judged with what came later, not even in the hours after it: `days`,
by day (from 30 December 2026, the last 35), house and item, the median of
the seven days up to that one (one decimal), for the items that sold five a
day or more. An evening goes by the day before it. Added to once a day by the
same command, from the state's days; a day missed is made up while the state
still holds five days up to it, and otherwise the evening after it is not
counted. Two copies, uploaded one after the other: they cannot be worked out
again, and a file whose replacement fails is lost. The next run reads both,
and one that finds neither readable stops and tells the owner.

### `state.json.gz` (not published on the site)

What the next run continues from: each house's last scan (auction ids,
items, quantities, prices, time-left bands), the sales inferred over the
last 25 hours (each pair of scans compared: its end, its seconds and the
units by item), the sales of each of the last 7 UTC days and today
(`days`: `[day, share, {item: [units, auctions]}]`, `day` counted from 1
January 1970, `share` the part of the day's sales its compared hours
cover, four decimals; a few megabytes compressed for every house), the
auctions followed (`followed`: one in 32 of those listed at the lowest
price since the scan before: id, when first seen, time-left band, class,
units ahead and its own over the item's usual day of sales) and what those
of the last 14 days came to (`came`: `[day, hours, class, auctions, sold,
chances said added up, squared errors]`), the day's hourly samples, the
HTTP validators, and the items the API does not know with when they were
last asked. A state without `days` (before
20 December 2026) starts them empty: the week's figure appears once a day
has half its sales observed.

## Checked every day

Once a day (the first collection from 05:00 UTC; the day is noted on the
release as `sales-check.txt`), `capital market-data sales-check --from out`
compares the hours of sales just kept in the state with auctionhouse.tk.gg's
count of the same hours on four houses of Europe (Normal Alliance, Horde
and Blackwater, PvP Alliance: the site's `eu-2-111`, `eu-2-114`,
`eu-2-117` and `eu-2-110`, the same Blizzard snapshots to the second). It
needs no second scan of its own: the state keeps each hour the collector
compared. An hour of ours (scans 50 to 70 minutes apart) counts when the
site compared the hour it closes in and the one before (both counts start
from the same snapshot); in it, every item the site lists with a figure.
Our units over the site's, summed over those hours, per house and kind:
goods in stacks (the site's commodities), gear (weapons and armour sold
one by one) and other single goods. A kind with at least 100 of the
site's units outside **0.75 to 1.25**, a house with no hour in common, or
a check that cannot run sends one message to the owner's private Discord
channel (`DISCORD_WEBHOOK_ALERTS`, optional, as the failed collections);
the prices are published either way. One overview per house a day, at its
versioned address, with a generic User-Agent, as the site asks.

On the state and overviews of 18 December 2026 (before the rule for
single goods, 23 hours of four houses) it reads goods in stacks 0.86 to
0.95, gear 0.92 to 1.43 and other single goods 1.84 to 2.50: the two
kinds the rule then fixed are flagged. With the rule, one hour of the same
houses read 0.83 to 0.97, 0.88 to 0.95 and 1.02 to 1.11. The comparison
runs on saved files too (`--overviews <folder of <key>.json>`).

## Why the median, and sizing on it

Measured on auctionhouse.tk.gg's hourly sales of two houses (EU Normal
and Roleplay Alliance, 2,288 items, 15 November to 12 December 2026,
39,141 item-days): for each day, each figure from the days before it
against the units really sold that day and over the next three.

| figure | error, next day | error, next 3 days | over the next 3 days |
|---|---|---|---|
| last 24 hours | 0.40 | 0.33 | 44 % |
| mean of 7 days | 0.33 | 0.24 | 41 % |
| median of 7 days | 0.34 | 0.26 | 35 % |
| second-lowest of 7 | 0.51 | 0.50 | 10 % |

(Median absolute log error; the share of item-days the figure stood above
the next three days' sales.) The median is about as close as the mean and
stands above the coming days less often; the last 24 hours are the worst.

Sizing on the low end was tested too: the advice buys or makes a share of
a day's sales (a quarter for bargains, resales and disenchanting, a tenth
for crafts). Sized on the median, the market sold less than a quarter-share
plan within three days on 0.13 % of item-days (0.47 % for items selling 5
to 50 a day); on the second-lowest day, 0.03 % (0.13 %), for 18 % fewer
units over all and half the units between 5 and 50 a day. The share already
leaves the margin, so quantities are sized on the median and the low end
is only shown.

## What sells, by the auctions on sale

The addon alone sees few sales: the units that went between two scans of its own, a few hours of a day. Until it has watched longer, it starts from what an item with as many auctions on sale usually sells (`H.LISTED` in the addon's `History.lua`). The figures were measured on this collection: every item on sale in one scan of the 36 houses, by its number of auctions, against the units of it bought over the two days that followed (19 to 22 December 2026, days with at least 80 % of their hours read).

| Auctions on sale | Units a day, faction house | One sells within two days | Units a day, Blackwater | One sells within two days |
|---|---|---|---|---|
| 1 | 0.5 | 57 % | 0.3 | 43 % |
| 2 to 4 | 1 | 72 % | 0.55 | 62 % |
| 5 to 9 | 2.6 | 85 % | 2.2 | 77 % |
| 10 to 24 | 6.5 | 93 % | 9 | 87 % |
| 25 to 59 | 19 | 96.5 % | 80 | 96 % |
| 60 to 149 | 120 | 98 % | 300 | 99 % |
| 150 or more | 1,100 | 99 % | 1,200 | 99 % |

The units are the middle of a wide spread, so the figure says "about" wherever it shows. It is weighed against what the addon saw as if it were four hours of an average day: of the weights tried (1, 2, 4, 8 and 16 hours) four gave the figures closest to the real sales. The more hours are watched, the less it counts. A bargain or a trade counts half of a figure that rests on this table alone: of the items it puts at five a day, about one in two really sells five.

## Starting prices for the addon (Prices.lua)

Each release of the addon carries what every item usually sold for in the last week, and how many a day, at each house: a file, `Prices.lua`, written by `scripts/build-price-pack.py` and put at the end of the world catalogue's data (`addon/AzerothCapital_World/WorldData.lua`), from `index.json.gz`, `current.json.gz` and `history.json.gz` of the `market-data` release and from nothing else. `scripts/release-prices.sh` downloads them and runs it, in the release workflows of the addon, the Mac and the Windows app.

- **Price**: the median of the daily market values of the last seven days and today, of three days at least; an item a hotfix moved counts only the days of its new level. **Sales a day**: the week's median, else (bought on fewer than half the days) the purchases seen over the days counted. An item nobody bought in the week is left out.
- **Form**: one string a house, by growing item ID, three digits of the price and two of the sales; under 590,000 bytes: over it the lines that move the least gold a day go first. The format is written at the top of the file and in the addon's `Pack.lua`, which reads the player's own region and house.
- **Where bargains come back**: the first of each house's list ([below](#where-bargains-come-back-and-how-long-they-stay)), one string a house in `spots`: a letter for the days of the last seven (*A* one … *G* seven) and the item ID in base 36.
- **Date**: the day of the data is in the file. The addon shows it beside every such price and stops using them from the 31st day after it.
- **It stops the release** rather than ship prices that say little: files that cannot be read, older than three days, fewer than 12 houses or fewer than 300 items a house.
- Never kept in the repository (`.gitignore`). `scripts/test_build_price_pack.py` checks the script on invented data, `addon/tests/test_pack.lua` the reading; with a file named, the shape of the real one.

## Daily reports

The website's `/reports/<day>/` pages (and `/reports/`) and the Discord post
of `.github/workflows/market-report.yml` (`site/report_discord.py`) are
worked out from `history.json.gz` by `site/market.py`: each complete UTC day
against the day before, for the EU and US Normal and PvP houses (Alliance,
Horde, Blackwater). Risers and fallers need 3 units listed on both days,
both days' market values at least 20 silver, a move of 1% or more and, where
sales are measured, to change hands ("Market index and weekly report" below,
*Risers and fallers*); most
listed is by the day's median units; a new 30-day high or low needs 7
earlier points in the 30 days before. The first report needs two complete
days of history; the archive keeps the last 90.

## Hotfixes that move prices

Blizzard's hotfixes sometimes change the supply or the demand of goods at
once. On 17 December 2026 every herb node gave twice the herbs, and herbs
and what is made from them halved in a night (Dreamfoil 75s to 37s, Black
Lotus 17g 70s to 9g 90s, Flask of the Titans 34g to 20g). Compared with its
usual price (a median of past days), the new level reads as a bargain for
days, and a forecast that pulls toward the old week calls for a rise that
does not come.

**The calendar** is `data/hotfixes.json` (English), the one source: the
engine builds it in (`crates/capital-engine/src/hotfix.rs`), the website
reads it (`site/market.py`), and the addon reads its copy
`addon/AzerothCapital/HotfixData.lua`, written by
`python3 -I scripts/gen-hotfixes.py`; `scripts/test-all.sh` runs it with
`--check`, which fails when the copy differs or the calendar does not read.

```json
{"version": 1,
 "hotfixes": [{"id": "2026-12-17-herbs", "date": "2026-12-17", "regions": ["us", "eu", "kr", "tw"],
   "title": "Twice the herbs per node; …", "source": "https://news.blizzard.com/…",
   "affects": [
     {"why": "…", "direction": "down", "note": {"en": "bonus Black Lotus in high-level herbs", "it": "…"},
      "items": [{"id": 13468, "name": "Black Lotus"}]},
     {"why": "…", "direction": "down", "note": {"en": "twice the herbs per node", "it": "…"},
      "class": {"id": 7, "name": "Trade Goods"}, "subclass": {"id": 9, "name": "Herb"},
      "except": [{"id": 8153, "name": "Wildvine"}]}]}]}
```

- `date`: the day of the hotfix, UTC; `regions`: where it applies; `source`:
  Blizzard's notes.
- `affects`: groups of goods, each with why, the direction of the price
  when known (`up`, `down`) and `note`, what the hotfix did in a few words
  for the player, in English and Italian. A group lists `items` (ids, with
  their names for the reader), or names a `class` and `subclass` by the
  game's numbers and English names, less `except`. An item's group in a
  hotfix is the first that names it; an item of no class known to a
  catalogue is matched only where it is listed.
- Ids are checked against the published market data's `index.json.gz` and
  `relations.json.gz` (recipes) before they are written.

**The price regime rule**, the same everywhere: for an item a hotfix moved,
its price level starts again the day after the hotfix, 00:00 UTC (the day
of the hotfix mixes the two levels: a hotfix lands at a different hour in
each region, and on 17 December every region's daily value was still at the
old level). The days before do not count toward its usual price, its
history's references, its window's figures or its forecast's pull; until a
place's own minimum of days exists since, the item has none of them, and
what has none already says so. A later hotfix of the same item starts its
level again.

| Where | What counts only the new level | Minimum |
|---|---|---|
| Engine, usual price (`PriceBook::usual`, the bargains, sale prices, crafts) | the week's median of daily values; the feed's average paid and day-ago price are not used in the week after | 3 days |
| Engine, references (`analysis::references`: bargains, alerts) | the two weeks' median of daily values | 5 days |
| Engine, item page (forecasts, 14-day figures, price references), alerts (few on sale, forecast moves), trades between houses (history median, week's and month's change) | the item's points since | each its own |
| Engine, backtests (`walk_forward_with`, the decision and allocation tests, the calibration) | each origin knows the item's prices since its level started | as live |
| Website (`Market.stats`, the hub's lists, arbitrage, daily reports' highs and lows) | the 30-day median, the 7-day change, a new 30-day high or low | 3 days; a point 7 to 9 days back; 7 points |
| Addon (`H.Usual`, bargains, trades to carry, the most traded, the terminal's week) | the week's median of daily values; the terminal's week's change is not given | 3 days |

The cases both the engine and the addon answer alike are
`fixtures/parity.lua`'s `regime`. A day's own move (the daily reports'
risers and fallers, the 24-hour change, the charts) is shown as it is.

**What the player reads**: while a place's figures still look back before
the change (the week for the addon's tooltip, two weeks for the app's item
page, 30 days for the website's item page), one short line: *New price
level since 17 Dec (game update: twice the herbs per node)* (*Nuovo livello di
prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)*), on the website
with Blizzard's notes linked and the regions when not all.

**Adding a hotfix**: a new entry in `data/hotfixes.json`, its ids checked
against the market data, then `python3 -I scripts/gen-hotfixes.py`. The
website takes it at its next build; the app and the addon with their next
version.

The December 2026 entries: 11 December (reagents of raid flasks, elixirs
and potions cut, their herbs needed less, Winterfall Firewater lasting
longer, Malleable Essence of Nature no longer from disenchanting crafted
raid items, the Damaged Undermine Supply Crate's rewards changed) and 17
December (herbs per node doubled less the scarce ones, the uncommon herbs
and seeds, and Wildvine, which comes from creatures; a bonus Black Lotus;
the flasks, elixirs and potions made from the nine high-level herbs; mana
potions dropping twice as often). Not listed: the stat elixirs that went
from 30 minutes to an hour (the notes do not name them, beyond those with
fewer reagents) and the food creatures drop less often.

## Does a price that moved come back?

An item's price moved when its market value is a tenth or more from its usual one (the median of its last seven days, three at least). The app and the addon say how far, and how many units are on sale against the median of the days before. That number does not tell why a price rose: of the prices up 30 % or more, 31 % had at least 1.6 times the usual units on sale and 17 % had 0.6 times or fewer, because sellers follow a price up. It tells whether the price lasts.

Measured on this project's hourly collection, 36 houses, 14 to 26 December 2026, items that sell five a day or more with twenty units usually on sale: 123,093 item-days. The share whose price, two days later, was at least half way back to the usual one of the day it moved:

| The price | fewer on sale (0.6 times or less) | as many | more on sale (1.6 times or more) |
|---|---|---|---|
| up 30 % or more | 61 % | 72 % | 81 % |
| up 10 to 30 % | 50 % | 58 % | 73 % |
| down 10 to 30 % | 57 % | 43 % | 27 % |
| down 30 % or more | 54 % | 36 % | 21 % |

So a rise beside a full auction house is the one that goes, and a fall beside a full auction house the one that stays. No single day is more than eleven points from its cell. It is said in tenths, and only of items like those measured; nothing is said of who moved a price or why, except where the game's own notes ([hotfixes](#hotfixes-that-move-prices)) say it.

**A bargain among many more units than usual** pays less often. Of the 3,678 bargains the [scorecard](#bargain-scorecard-scorecardjsongz) had judged by 27 December 2026, 96 in 100 got back to their resale price where the units on sale were the usual ones, 88 in 100 where they were 1.6 times as many or more. They still earn on average, so they stay in the lists, with the figure beside them (`capital_core::moves::crowded`, `CROWDED_FAIL`; `Why.lua`'s `W.CROWDED`, one parity case).

**The price ranges know it too.** The app's ranges of a price some days ahead (the chance of a loss on a bargain, and what a day of waiting may bring) are measured on the player's own house by class of item: how much gold it moves, where its price stands against the usual one and, since 0.25, how many are on sale against the usual (`capital_core::calibration::Class`). A class with too few cases falls back to the one that does not look at the units.

## One house's price, and the whole world's

An item away from its usual price at one house may be so everywhere, or only there. The world's move of an item is the median, over the houses that know it (four at least), of ln(today's market value / the usual one): each site build publishes them (`/prices/moves.json`, `{"version": 1, "updated": <unix>, "items": [[item, thousandths], …]}`, `site/moves.py`), and the app reads the file with its prices, once an hour at most (`capital-sources::moves`).

Measured on 36 houses in December 2026: what every house did together **stays**; of the part one house alone made, 41 % is gone the day after and 63 % after three days; and each doubling of the units on sale against the usual takes 6 % off the price that comes. A price said so (`capital_core::pricing::toward_world`) is nearer to the one that comes than any other tried here (the last table [below](#method-against-method)).

So the app has two kinds of bargains:

- **sure**: on sale far enough under *today's* price, as before (and as in the addon alone, which knows its own house only);
- **counting on the days ahead**, where the world's move is known: a price that fell at this house alone (5 % at least under where the world's stands, no reset in its week, no more units on sale than usual), bought for what it is expected to be in three days, to twice today's at most; and a price that rose everywhere, bought for the part that stays. More is asked of them: 35 % earned instead of 20 % with a purse of up to 100g, down to 20 % at 1,000g. They say what they count on and how such bargains went: played again on 13 days of the 36 houses, 17 in 100 of the first and 8 in 100 of the second were resold at a loss.

In what order: with gold to spare the bargains that earn the most come first, with little those that earn the most on what they cost: `gain / (cost + purse / 60)` (`purse_worth`, `History.lua`'s `H.PurseWorth`). The gain used here, and only here, is at the price expected in three days: a price under its usual comes back part of the way, one above it goes down (in the addon alone, 0.35 of today's and 0.65 of the usual, in logs: `H.InThreeDays`). What a line says it earns stays the prudent figure. Chosen on the whole books of 23 and 27 December 2026 (36 houses, resold at the mean price of the three days after) against the order before (the gain said, and a thirtieth of the purse): 10g earned 21.6g an evening instead of 16.3g, 100g 51.9g instead of 49.7g, 1,000g 97.9g instead of 94.6g; and on the eight evenings of the comparison below it is ahead with 100g on both stretches and never behind.

## Method against method

`capital market-data rivals --items-from <dir>` plays the same evenings at the same houses with the same gold for the app's rule and for the classical ones. A buyer reads the lowest price of each item, buys one unit of what the method finds cheap until the purse or thirty purchases run out, and resells everything at the average market value of the three days after, the house's cut taken. A few seconds; the website shows the file made once a day at `/markets/bargain-methods/` (`site/methods.py`), once the version players download has the rule (0.26; `SITE_PREVIEW=1` builds the page before): the later evenings alone as soon as there are three, and until then the first ones with the warning below.

The classical methods say what an item is worth from its own history and buy under a share of it, 60, 70 and 80 % each: the **weighted average of two weeks**, the way [TradeSkillMaster describes its market value](https://support.tradeskillmaster.com/en_US/tsm-addon-documentation/auctiondb-market-value) (the cheapest auctions, outliers out, averaged over 14 days with a half-life of a little over two); the plain average of two weeks; the week's median; today's price. They are written here, on this collection's prices: none of them is that product's own numbers. All go through the same list in the same order and need the same five sales a day, so only the price they believe in differs. That order is the app's own (`purse_worth`, above), set on 31 December 2026. When the rule changes, the evenings that judge it start again (`SET` in `rivals.rs`): a test whose rule changes along the way is no test. The figures here are of the order before it.

Four evenings, 20 to 23 December 2026, 36 houses, gold an evening:

| Purse | | bought | paid | earned | lost on the bad ones | spent |
|---|---|---|---|---|---|---|
| 10g | the app | 20.5 | 95.6 % | **17.5g** | 0.1g | 8.3g |
| | weighted average, best share (70 %) | 23.4 | 86.8 % | 16.1g | 0.3g | 8.8g |
| 100g | the app | 24.8 | 92.4 % | **43.3g** | 0.9g | 56.6g |
| | weighted average, best share (70 %) | 27.6 | 82.9 % | 41.9g | 2.1g | 70.3g |
| 1,000g | the app | 26.9 | 90.6 % | 80.1g | 1.9g | 155.3g |
| | weighted average, 70 % | 29.6 | 80.6 % | 73.8g | 5.0g | 188.7g |
| | weighted average, 80 % | 29.6 | 77.1 % | **86.9g** | 9.2g | 334.4g |

With little gold the app's rule earns a little more and fails half as often; with 1,000g the average that buys under 80 % earns more, spending twice as much and losing five times as much on the bad ones. How far each price was from the market value that came (average of |ln|, 187,600 prices each):

| | 1 day | 2 days | 3 days |
|---|---|---|---|
| the app | 0.254 | 0.313 | 0.324 |
| today's price | 0.276 | 0.359 | 0.377 |
| the week's median | 0.307 | 0.332 | 0.341 |
| weighted average | 0.312 | 0.347 | 0.357 |
| plain average | 0.344 | 0.365 | 0.374 |

What this does not prove. **These are the evenings the app's rule was measured on**, so they favour it: the file counts those from 31 December 2026 on apart, and only they are a test. The collection began on 14 December, so the averages had seven to ten days of prices, not fourteen. On these evenings how many of an item sell a day is what is known now, for all the methods: it was not written down then. That favours the app's rule more than the others. The eight evenings (20 to 27 December) tried again with the sales known on 23 December in place of those of the 31st: the app earned 16.1g instead of 18.0g with 10g, 39.5g instead of 43.0g with 100g, 68.9g instead of 74.9g with 1,000g (8 to 11 % less); the weighted average at its best share 15.7g instead of 16.7g, 40.4g instead of 41.3g, 78.3g instead of 79.9g (2 to 6 % less). So with 10g the app keeps a small lead, with 100g its lead is gone, and with 1,000g the average that buys at 80 % earns more, on twice the gold and with one purchase in five at a loss. **From 31 December each evening is judged with the sales a day known at the end of the day before** (`known.json.gz`, above), and one without them is not counted. One unit of each item at the day's lowest price: no whole order books, no deposits lost, nobody else buying the same things.

## At the same price, the last one listed sells first

Two collections an hour apart (27 December 2026, 09:26 and 10:26 UTC) of the same 36 houses, 2.5 million auctions, compared one by one. An auction **sold in part** (6,897 of them) shows who was before it and who after:

| Beside an auction of goods that stack, sold in part | gone | still whole |
|---|---|---|
| cheaper ones | 46,128 | 0 |
| at the same price, listed after it | 15,350 | 3 |
| at the same price, listed before it | 5,498 | 41,631 |

So the cheapest first and, at the same price, the newest first, at every house. Of the auctions at the lowest price, the share gone within the hour, by the hours of sales listed after them at that price: 43 % with none, 36 % with half an hour to an hour, 22 % with two to four, 14 % with eight to sixteen (about what is withdrawn anyway). An hour later 77 % of the auctions that were first and unsold had somebody after them at their price. Things that do not stack are picked one by one: there the newest goes more often than by chance (42 % of the time against 27 %), no rule.

Going a copper under the lowest price instead of matching it: 57 % against 53 % sold or withdrawn within the hour, at the same house and size (95 % interval of the difference 2 to 7 points, and who goes under also withdraws more). The addon keeps writing a copper under it, and says that matching is as good as being first (`Guard.lua`); on the *Auctions* tab it says how many were listed after yours.

## Where bargains come back, and how long they stay

A bargain is an item under the most the app's rule pays for it ([the rule](#bargain-scorecard-scorecardjsongz)). Two things were measured on this project's hourly collection in December 2026.

**They come back on the same items.** Of 93,554 items at 36 houses, by how many of the last seven days each had been a bargain, the share that was one at a given moment:

| Days of the last 7 | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| A bargain now | 0.1 % | 0.4 % | 0.5 % | 0.9 % | 1.7 % | 2.5 % | 4.2 % | 19.5 % |

So each website build lists, for every house, the 270 items most likely to have one (`site/spots.py`), and publishes them: `/prices/spots.json`, `{"version": 1, "updated": <unix>, "days": 7, "houses": {"eu-normal-alliance": [[item, days], …]}}`, the likeliest first. The app reads it once a day (`capital-sources::spots`), works out each one's ceiling at the prices of the moment (`capital_core::trading::bargain_spots`), shows them in *Trade* › *Recurring bargains* and passes the first ones to the game (`AppData.lua`, `spots`); without the app the addon has the list of the day its [starting prices](#starting-prices-for-the-addon-priceslua) were made. In game one click asks for 90 items at a time, three times at most: at the 36 houses the first 90 find six of the eleven bargains on sale on average, all 270 about eight.

**They do not last.** Of the bargains on sale at one collection, how many could still be bought under the same ceiling at a later one:

| Later | bargains | all | items with one on 6 or 7 days of 7 | the others |
|---|---|---|---|---|
| 1 hour | 416 | 66 % | 75 % | 54 % |
| 5 hours | 421 | 49 % | 61 % | 33 % |
| 6 hours | 421 | 49 % | 62 % | 32 % |
| 13 hours | 382 | 35 % | 44 % | 26 % |
| 80 hours | 360 | 40 % | 56 % | 23 % |

(Days later part of them are new ones on the same items.) The dearest go first. The app and the addon count a bargain's gold times the chance that it is still there: `(1 + 3 × hours)^-b`, with *b* 0.2 for an item with one on six or seven of the last seven days, 0.4 for the others, 0.28 when that is not known (`capital_core::trading::still_there`, `Spots.lua`'s `P.StillThere`, on `fixtures/parity.lua`'s `still_there`). The same for what a merchant pays more for and what is bought to disenchant, always with 0.28 (merchant flips measured at 1, 5 and 13 hours: 65, 46 and 37 %; it says 68, 46 and 36 %). The scorecard page [counts it again](#bargain-scorecard-scorecardjsongz) at every collection.

## For development

`capital market-data synthetic --out <dir> [--items 300] [--days 30]` writes
fictional data in the same three files (invented items over six houses in
two regions), to build the pages without the API.

`capital market-data audit --items-from <dir> --cache <dir> [--top 15]
[--tsv]` checks the advice on these files: the bargains, the goods to sell
to a merchant and the merchant resales of every house (the world
catalogue's merchants, its files kept in `--cache`), worked out by the
engine's own functions for a player with 200g and a week of history, each
line with the signs that it may be wrong in the game: `bag` (more than one
bag carries), `fell` / `spike` (today's price under half, or over twice,
the usual one), `holiday` (a seasonal good), `churn` (more sold a day than
five times the units listed), `return` (earns more than its cost in a
day), `crumbs` (under 1s a unit over 200 units), `never` (gear the game
cannot disenchant). It prints counts by kind and sign and the lines that
earn most under each sign; `--tsv` prints every line instead. The gear to
disenchant is not checked: the files carry no item levels.

`capital market-data replay --items-from <dir>` plays the advice again on
the files' history, day by day, with the engine's own functions and only
what was known each evening, and prints what was said beside what came:
the odds of a better price three days later, the chance of a loss on each
bargain and its gold, the prices inside the range said, the falls of five
and of one in a hundred, each with and without the units on sale. On the
36 houses to 27 December 2026: a better price after three days said 5.1
times in 10, came 4.8 (342,702 cases; squared error 0.2429, 0.2446 without
the units on sale); a loss on a bargain said 0.8 times in 10, came 1.0
(31,941 bargains; 0.0880 against 0.0896), for 17,654g said and 17,901g
come; prices inside the range said for 8 in 10, 8.04 (1,355,808 prices one
and three days later); falls said for 5 in 100, 4.6, for 1 in 100, 1.0.
Still short: a bargain at its usual price among many more units than usual
is lost 2.5 times in 10 where 1.1 is said.
The same replay runs in the tests on a house made up on purpose
(`replay.rs`), whose items crash, slide, are bought out and put back at
four times the price, are flooded, rise, hardly sell or hide one absurd
auction: from the evening after a price breaks, no more than one bargain
in twenty may be lost, none may be bought against a price somebody has
just inflated, and none proposed on what hardly sells.

`--freeze <dir> --houses <key>,<key>` writes those houses instead (their
prices, their last 8 days of history, the items they list and the
merchants' offers of those items). Two real houses frozen this way live in
`fixtures/advice` (EU Normal Alliance and US Normal Blackwater, 19 December
2026): a test of `capital-cli` works their advice out on every change,
checks what no line may ever be (gear the game cannot disenchant, a resale
beyond one bag, white or grey gear resold) and compares the report with
`fixtures/advice/expected.txt`. A change that moves the advice fails it
until the record is written again (`UPDATE_ADVICE=1 cargo test -p
capital-cli frozen`) and the difference read.

## Permanent item addresses (slugs.json.gz)

The website build keeps `slugs.json.gz` on the same `market-data` draft release: every item that ever had a page keeps its address for good (`/items/<slug>/`, with `-<id>` only for a name already taken), with the day it was last on sale and its last price. A page is never removed: an item no longer listed says since when and at what price it was last seen. The build uploads the registry after its checks pass and before deploying; when the copy on the release is missing it falls back to the copy deployed with the site (`/prices/slugs.json`), then to the live search index, and stops rather than change a live address.

## Bargain scorecard (scorecard.json.gz)

The website's page `/markets/bargain-scorecard/` says how many of the bargains its price pages show reached their resale price within three days, from the data above alone (nothing else is fetched). The bargains are the items of each house's **Bargains to resell** list, found by the engine's own rule. The merchant flips (the best flip, the items below what a merchant pays) are left out: they are resold to a merchant at a set price, not to the market.

**The rule** (`scorecard.app_bargains`, the rule of `capital_core::trading::find_flips` on the published files). At least 5 sold a day; the lowest price at least 20% under the lowest of three prices: the usual one (the median of the last 14 daily market values, of 5 at least), today's market value and the one expected in a day (half-way between the two, in log price); resold 2% under that price, still earning 20% of its cost, and of 5 silver at least, after the house's cut and the deposits expected to be lost (24 hours, up to three listings, from the merchant's price in `index.json.gz` and the share of the auctions that sell in a day). The 15 that would earn the most at each house are shown and recorded, with their resale price. The published files do not carry the order book: the units are those below, where the app counts the auctions under its price one by one.

**The list before it.** Until 26 December 2026 the pages listed something broader (lowest price under 85% of the 30-day median, 3 auctions and 3 units, however little of it sold), while the rule above was already followed beside it from 23 December. On the scores of both it was replaced: 59% of its bargains had reached their price, 48% of those under 5 sold a day, against 94% of the rule's. Nothing enters its record any more; what is in it is followed to the end, shown in a table of its own and gone with the 30 days.

**What is recorded.** Each website build (`site/scorecard.py`, run by `site/build.py` after every collection) records the bargains its pages show, per house: the item, the collection it first appears in (the house's `updated` time), its lowest price then (the price paid), its units, the resale price counted on and its sales a day then. An item stays one bargain while it stays on the list; it can be recorded again only once its 72 hours are over, so one dip is never counted twice. **Units:** a quarter of the units sold a day when shown, at least one and no more than the units on sale: the share of a market the engine's own bargains plan to resell (`capital_core::trading::FlipParams::max_share`). The published files carry no order book, so the units under the price cannot be counted; the engine counts one unit in that case, which would make the sales test empty.

**Followed hour by hour.** Every later build reads the house's new collection (a collection already read changes nothing) for each bargain still open: hour *k* after it was shown (rounded) is **seen** when the item's row has its sales a day measured, or when the item has no auction at all (then no price is reached and no sale counted). In an hour seen, the lowest price is compared with the resale price, and the units sold since the last hour counted are added: the hour's sales a day times the hours since then (a day at most), which also covers the hours missed in between.

**Scored after 73 hours** (the last hour's collection included):

- **worked**: in at least one hour seen, the lowest price stood at or above the resale price, and the units sold over the 72 hours cover the bargain's units;
- **did not work**: otherwise;
- **not scored**: sales a day not measured when it was shown, or fewer than 60 of its 72 hours seen, however the missed ones fall.

Why missed hours are allowed: Blizzard refreshes a house about once an hour, not exactly, and a website build is sometimes cancelled by the next, so 72 hours out of 72 would leave most bargains unscored; and one long gap in the collection would void every bargain open that day. A missed hour can hide a price reached, never make one up, and a bargain that did not reach its price in the hours seen did not work, whatever the gap hides: gaps can only lower the share. Every bargain in the record is judged by the same rule: one left unscored is looked at again at each build. Scoring early on success alone would raise it (a success needs fewer hours seen than a failure), so every bargain waits its 72 hours.

**Published.** Over the last 7 and 30 days (the bargains whose 72 hours ended in them), overall and per house: bargains shown, scored, worked and the share that worked, split by the sales a day when shown: 5 (the least the rule needs, `FlipParams::min_sold_per_day`) to 50, 50 or more; for the list before it also under 5 and not measured. A share needs 20 scored bargains. The line under each "Bargains to resell" list says the 7-day share in tens ("6 in 10"); before any bargain is scored the page and the line say only the rule and *first results after* the date the first one can be, and before 7 days of results, the day the first 7-day figure appears. A house page gives its own share when it has one, every house's otherwise. The numbers are also published as `/prices/scorecard.json` (the same counts: `{"version", "since", "first", "now", "open", "scored", "periods": {"7": {house or "all": {bucket or "all": [shown, scored, worked]}}, "30": …}, "app": {the same numbers of the bargains the pages show}, "chance": {"since", "first", "app": [shown, scored, worked], "chance": […]}, "stay": {hours: [looked for, still there]}}`, times in unix seconds). The numbers outside `app` are those of the list before it.

**Against chance.** A price that fell often comes back by itself, so a share says little alone. Three controls:

- *Live.* With each bargain recorded, an item taken by chance (`scorecard.by_chance`): among those of the same house that sell as much a day (5 to 50, 50 or more) and are no bargain, asked for the same rise from its own lowest price, with the same units, hours and score. The draw follows from the bargain and its collection, so a build made twice takes the same. The page shows the two shares side by side once both have 20 scored.
- *Played over a month.* The hourly prices of 300 items at two European Alliance houses, 21 November to 21 December 2026: buy at the most the rule pays, offer from two hours later at the price counted on, sell half of an hour's sales at most and only while the cheapest, sell what is left at the price there is after 72 hours, pay the 5 % cut and the deposits.

  | | purchases | earned | median result | gold back on gold spent |
  |---|---|---|---|---|
  | the app's rule | 424 | 96 % | +36 % | +35 % |
  | anything 15 % under its usual price | 2,359 | 72 % | +11 % | −11 % |
  | bought at random | 1,996 | 4 % | −12 % | −20 % |

  It says that the rule finds what comes back, not what a player earns: two houses, one month, and the purchase was always in time.
- *How many are still there.* At each collection the bargains of the ones 1, 2, 3, 6, 12 and 24 hours before (twenty minutes more or less) are looked for again under the ceiling of then (`scorecard.stays`); the page gives a share from 100 looked for, over the last 30 days.

**Read by the app and the addon.** The desktop app reads the file once a day (`capital-sources::scorecard`) and says the share beside its bargains (*Trade*, *Today*'s detail) and in the game's (`AppData.lua`, `proof`; `Proof.lua` in the addon); without the app the addon has the shares of the day its [starting prices](#starting-prices-for-the-addon-priceslua) were made (`scripts/build-price-pack.py`). One rule for all: of the last seven days, this house's share among the items that sell as much a day (steady, fast) when it has 20 scored, else every house's of the same, else every house's of all; nothing before three days of results, and *since* the first day until there are seven.

**The file**, kept on the `market-data` draft release by `.github/workflows/site.yml` like the slug registry (downloaded before the build, uploaded back after its checks; when it is there but cannot be downloaded, the build shows the numbers last published and does not write it, so a failed download never wipes it):

```json
{"version":1,"since":1797235200,"updated":1797249600,
 "houses":{"eu-normal-alliance":[[2447,1797235200,63,17,76,69.6,null,"f",1797249600,11.6,3]]},
 "app":{"since":1797235200,"houses":{}},
 "chance":{"since":1798345616,"houses":{}},
 "stay":{"sets":{"eu-normal-alliance":[[1798345616,[[2447,70]]]]},"days":{"2026-12-27":{"1":[402,301]}}}}
```

- `since`: when the record started (unix seconds); `updated`: the data's time at the last build.
- Per house, one row a bargain: `[item, shown, price, units, resale, sales_per_day, outcome, seen, last, sold, reached]`: `shown` the collection it first appeared in; `price` its lowest price then and `resale` the price counted on to resell it, in copper; `units` (`null` while sales a day were not measured) and `sales_per_day` then (`null` likewise); `outcome` `null` while followed, then `1` worked, `0` did not, `-1` not scored; `seen` the hours seen as a hexadecimal bit mask (bit *k*−1 for hour *k*, 72 bits); `last` the collection its sales were last counted at; `sold` the units sold since it was shown (two decimals); `reached` the first hour its lowest price stood at or above the resale price, `0` if none.
- `houses`: the list before 27 December 2026, which only empties; `app`: the same of the bargains the pages show, `since` its own start; `chance`: the same of the items taken by chance. A file without one starts it.
- `stay`: `sets`, per house the bargains of its collections of the last 24 hours, `[collection, [[item, the most to pay], …]]`; `days`, per day and hours later, `[looked for, still there]`, 30 days of them.
- Kept: the bargains shown in the last 30 days plus their 73 hours, at most 3,000 a house (the newest). A file that does not read, or of another version, starts the record again.

## Market index and weekly report (economy.json.gz)

`/markets/market-index/` says whether prices rise or fall: one number a day for each auction house, and "every auction house", the mean of the houses' steps with each house counted the same (3 houses at least). `site/economy.py`, run by every website build.

**The basket.** At each house, the 200 goods (no weapons or armor, whose pieces differ) that move the most gold a day: sales a day times price, at least 5 sold a day and 3 auctions on sale. Each weighs its share of that gold, 5% at most. A house has an index when its goods move 20,000 gold a day: under it a handful of listings would be the whole number (26 December 2026: 27 of 36 houses).

**A day's step** is the weighted mean of the goods' price changes, in logs, from the day before, with the basket chosen when the day before was over. Goods missing on either day are left out; a day with less than half of the basket's weight has no step. A good's price is its daily market value (the median of the day's collections) **held** within half and double its own median of the last 7 days. No price is dropped, so the steps add up to the change between any two days: a listing at 500 times the price comes and goes without a trace, and a level that stays is followed as soon as the median does. (Clipping each day's *change* instead, the usual way, leaves the index higher or lower for good after every spike: tried on the 36 houses, it moved the level by up to a half.) Where 20,000 gold a day change hands the result is the same with any bound from 1.5 to 99 times; it matters only on thinner days.

**The levels** are 100 on the first day of the record. A day enters once it is over (UTC) and is never written again, so a figure quoted from the page stays true; the page shows today's so far beside it, which is in no file. Every step is also worked out for each kind of goods with 5 goods in the basket: herbs, metal and stone, cloth, leather, enchanting materials, elemental goods, consumables.

**The week** (`/reports/<year>-w<week>/`) is written once, on the first build after its Sunday is over, against the Sunday before: the index by house and kind of goods; the goods that moved the most (the median of their changes over the houses, held prices, traded in at least half of the houses with an index, 3 units on sale both days, 20 silver, a change of 5% at least), with the median change of their units on sale, at how many houses the change went the same way, and the hotfix that touched them that week; and how many of the bargains whose three days ended in it had worked. The changes are facts side by side, never a cause.

**The file**, kept on the `market-data` draft release by `.github/workflows/site.yml` and published whole, with the houses' names, as `/prices/market-index.json`:

```json
{"version":1,"updated":"2026-12-28T01:26:00Z","columns":["all","herb","metal","cloth","leather","enchanting","elemental","consumable"],
 "houses":{"all":{"levels":{"2026-12-14":[100,100,100,100,100,100,100,100]},"basket":[]},
           "eu-normal-alliance":{"levels":{"2026-12-14":[100,100,100,100,100,100,100,100]},"basket":[[13463,0.05]]}},
 "weeks":{"2026-w52":{"base":"2026-12-20","from":"2026-12-21","to":"2026-12-27","index":{"all":[-5.8,-27.4,6.9,0.8,-6.2,-1.2,11.1,-21.5]},
                      "moves":{"up":[{"item":14256,"name":"Felcloth","change":57.7,"supply":-33.2,"houses":27,"same":25,"now":8335,"hotfix":null}],"down":[]},
                      "score":[2850,2690]}}}
```

A level or a change is `null` where a kind of goods had too few goods that day. `basket` is the one the next day will be measured with. When the release's copy is missing or does not read, the build goes on from the published one, which is the whole record; with neither, the workflow stops rather than let an index start again and change what was published. Kept: 800 days and 120 weeks.

**Risers and fallers** (the hub's and the houses' lists, the daily reports, the Discord post) rank, where sales are measured, only goods that change hands: no gear, 5 sold a day, 50 gold a day (sales times price) and no price at either end further than 4 times from the median of the item's last 7 days. Without it the lists were a contest between single absurd listings (+499,900% for an item nobody bought).
