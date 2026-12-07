# Changelog

What changed in each version of Azeroth Capital (desktop app and addon).
The addon's section is also its release notes on CurseForge.

## 0.3.0

### Addon
- **Auctionator integration.** With Auctionator installed, the app's lists become Auctionator shopping lists, *Azeroth Capital · Shopping* and *Azeroth Capital · Bargains*, each line with the quantity still to buy and the app's price ceiling. The lists refresh at login and when the auction house closes. The addon's own auction panel stays closed next to Auctionator (`/ac ah` opens it).
- **Every auction purchase is recorded**, whether made with the addon's panel, Auctionator or the game's own window, so bought lines leave the lists.
- **Gear points in tooltips.** Hover any piece of gear: *For you (role): +N points* against the piece you wear in that slot, and the stats that change.
- **Plan in tooltips.** Materials show how many are still to buy and the most to pay; things you crafted show the price to sell at and the floor.
- **Item stats** of worn gear, bags, tooltips and auction results are read from the game for the app's comparisons.
- **Self-test at every login**, with a check that every file of the addon was loaded (an update that adds files needs a full game restart, not `/reload`).

### Desktop app
- **Character page:** stats of every worn piece; upgrades scored in points for the character's role, with the reason (the stats gained and lost); the role read from the talents for every class (feral druid as cat or bear), weapon specialization talents counted; *Buy these first* and *The auction house's best for your build* across the whole market.
- **Crafting Lab:** *The cycle: buy, craft, sell*, the plan as three steps and where each happens in game; every shopping line says which crafts it is for.
- **Navigation:** links between pages open the market filtered to the item, and *Back* (⌘[) returns to the page you came from.
- **Price chart:** the period buttons set the time axis; one clear forecast band; the scale follows the prices seen.
- With Battle.net credentials, gear stats on sale are also fetched from the Blizzard Game Data API.
- The app tells when an addon update needs a game restart, and the addon report shows which build ran and when.

## 0.2.0

- First public build: market terminal (prices, history, forecasts, liquidity), Crafting Lab and production planner, Trading Desk, portfolio and accounting, maps and gathering routes, automatic sync with the game, own sales volumes from hourly scans of the official auction feed.
- Addon: data capture (gold, bags, bank, mail, professions, auctions), auction house panel (buy, sell, cancel undercut auctions, one click per action), craft queue, merchant, mail and bank helpers.
