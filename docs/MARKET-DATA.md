# Market data for the website

The price pages of [azerothcapital.com](https://azerothcapital.com/) read
three files that a job of this repository writes every hour. This page says
what is in them, where it comes from and what it cannot tell.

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
  lower. A partly bought stack sold the difference. Scans that look partial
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
 "items":{"2589":{"name":"Linen Cloth","name_it":"Stoffa di Lino","quality":1,"class":"Trade Goods","subclass":"Cloth","vendor":13,"stack":null}}}
```

- `houses[].updated`: when that house's listings were taken (Blizzard's
  `Last-Modified`). A house that failed keeps its last data and its old time.
- `items`: every item listed now or in the history. `name` and the other
  fields are `null` when the API does not know them; `name_it` is `null`
  when no Italian name was given; `quality` 0 poor, 1 common, 2 uncommon,
  3 rare, 4 epic, 5 legendary; `vendor` what a merchant pays for one, in
  copper; `stack` is `1` for items that do not stack, otherwise `null`.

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

### `state.json.gz` (not published on the site)

What the next run continues from: each house's last scan (auction ids,
items, quantities, prices, time-left bands), the sales inferred over the
last 36 hours, the day's hourly samples, the HTTP validators, and the items
the API does not know with when they were last asked.

## For development

`capital market-data synthetic --out <dir> [--items 300] [--days 30]` writes
fictional data in the same three files (invented items over six houses in
two regions), to build the pages without the API.
