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
  each house's listings.
- **Item names:** the API's item catalogue (`static-forever-{region}`, or
  `static-classic1x-{region}` for the ids Forever's own catalogue does not
  know), in English and Italian. An item neither knows keeps a `null` name
  and is asked again after a week. At most 3,000 new names are asked per
  run.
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
  hours apart. The figure is the units inferred over the last 24 hours,
  scaled to a day from the hours actually compared, and stays `null` until
  12 hours of comparable scans exist.
  - **Limits:** a withdrawal that cannot be told from a sale counts as one;
    sales between the API's own refreshes add up in the next one; a house
    the API did not refresh adds nothing that hour.
- **History:** one point a day per item and house: the median of the day's
  hourly market values, the day's lowest price and the median quantity
  listed. Today's point changes until the day ends (UTC). 90 days are kept.

## The files

Written gzip-compressed (`.json.gz`), compact JSON, to the draft release
`market-data` of this repository by `.github/workflows/market.yml`
(`capital market-data collect --out <dir> --previous <last run's dir>`).

House keys are `{region}-{ruleset}-{faction}`, e.g. `eu-normal-alliance`,
`us-rp-pvp-blackwater` (faction `alliance`, `horde` or `blackwater`).

### `index.json.gz`

```json
{"version":1,"updated":"2026-12-14T09:23:00Z",
 "houses":[{"key":"eu-normal-alliance","region":"eu","ruleset":"normal","faction":"alliance","updated":"2026-12-14T09:00:00Z"}],
 "items":{"2589":{"name":"Linen Cloth","name_it":"Stoffa di Lino","quality":1,"class":"Trade Goods","subclass":"Cloth","vendor":13,"stack":null,"icon":"inv_fabric_linen_01"}}}
```

- `houses[].updated`: when that house's listings were taken (Blizzard's
  `Last-Modified`). A house that failed keeps its last data and its old time.
- `items`: every item listed now or in the history. `name` and the other
  fields are `null` when the API does not know them; `name_it` is `null`
  when no Italian name was given; `quality` 0 poor, 1 common, 2 uncommon,
  3 rare, 4 epic, 5 legendary; `vendor` what a merchant pays for one, in
  copper; `stack` is `1` for items that do not stack, otherwise `null`;
  `icon` the icon's file name, absent until known.

### `current.json.gz`

```json
{"updated":"2026-12-14T09:23:00Z",
 "houses":{"eu-normal-alliance":{"2589":[104,100,30,2,48.0]}}}
```

Per house and item: `[market, min, quantity, auctions, sales_per_day]`,
copper and units; `sales_per_day` has one decimal, or `null` while not
measured.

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
  run are kept; a recipe already known is not asked again.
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
  the skill they need (`herbalism-1-75` … `mining-226-300`). Each: name,
  zone, levels or skill, `value` a kill (items and coins while the house
  takes every unit), `cap` (kills a day before the first item sells no more
  at the house) and `after_cap`, `rough` (most of the value from items seen
  a few times), `windows`, and the 3 items worth most `[item, units, unit
  value]`.

### `state.json.gz` (not published on the site)

What the next run continues from: each house's last scan (auction ids,
items, quantities, prices, time-left bands), the sales inferred over the
last 36 hours, the day's hourly samples, the HTTP validators, and the items
the API does not know with when they were last asked.

## Daily reports

The website's `/reports/<day>/` pages (and `/reports/`) and the Discord post
of `.github/workflows/market-report.yml` (`site/report_discord.py`) are
worked out from `history.json.gz` by `site/market.py`: each complete UTC day
against the day before, for the EU and US Normal and PvP houses (Alliance,
Horde, Blackwater). Risers and fallers need 3 units listed on both days,
both days' market values at least 20 silver and a move of 1% or more; most
listed is by the day's median units; a new 30-day high or low needs 7
earlier points in the 30 days before. The first report needs two complete
days of history; the archive keeps the last 90.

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

## Permanent item addresses (slugs.json.gz)

The website build keeps `slugs.json.gz` on the same `market-data` draft release: every item that ever had a page keeps its address for good (`/items/<slug>/`, with `-<id>` only for a name already taken), with the day it was last on sale and its last price. A page is never removed: an item no longer listed says since when and at what price it was last seen. The build uploads the registry after its checks pass and before deploying; when the copy on the release is missing it falls back to the copy deployed with the site (`/prices/slugs.json`), then to the live search index, and stops rather than change a live address.
