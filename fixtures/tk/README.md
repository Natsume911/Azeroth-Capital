# auctionhouse.tk.gg fixtures

Cut from live responses of the open API of https://auctionhouse.tk.gg
recorded on 2026-12-10: `markets.json` (`/api/markets`, four houses kept),
`overview.json` (`/api/m/eu-2-119`, four items kept, then synthetic edge
cases: one item's hourly arrays shortened to 20 hours, a row without an id)
and `item.json` (`/api/m/eu-2-119/item/14047?hours=720`, the first five
hours and the latest one, two trades, two price levels, the first three
daily candles). Prices and sales derived from Blizzard's Battle.net API.
