# Roadmap

What Azeroth Capital already does, and what is coming.

## 0.2 — Foundations

- [x] Engine:
  - economic core, forecasts, sales deduced from the auction house scans;
  - local database with limited history;
  - prices from Blizzard and Umbral Market;
  - command line.
- [x] Addon:
  - records gold, bags, bank, mail, professions and recipe reagents;
  - auction house invoices;
  - prices in tooltips;
  - shopping list;
  - TomTom routes and map pins.
- [x] macOS app:
  - dashboard, market with forecasts, crafting and planner;
  - trading and arbitrage;
  - portfolio, accounting, maps;
  - settings, first-launch setup, menu bar, notifications, demo.
- [x] Security: sandbox, Keychain, HTTPS to a fixed list of hosts, game files read and never executed.
- [x] Automated tests for the engine and the addon, run on Linux, Windows and macOS.

## 0.3 — Your game, better (current version)

- [x] Market history kept for 30 days by default (all sources).
- [x] CSV export of the shopping list and the accounting (safe to open in a spreadsheet).
- [x] **Buying in game**: auction house panel that searches and buys within the price ceiling, one click per purchase, with a session spending limit.
- [x] **Posting and cancelling in game**: a queue with the price range from the app (never the plan's reagents), a check for undercut auctions, one click per action.
- [x] **Liquidity and undercut auctions**: sales per day, days of supply, your auctions' position in the queue, chance of selling, alerts in the app and in game.
- [x] **Link your Battle.net account**: every character on the account from the first launch, with levels, professions and known recipes updated from the profile.
- [x] **Profession cooldowns** that are ready, with the profit per craft and an alert when they come back.
- [x] **More price references per item** (minimum, market value, 24-hour and 7-day medians, the other auction houses, vendor), **market trend** (rising, falling, steady, weighted index, best and worst) and **gold earned today**.
- [x] **Demand forecast** from the level spread deduced from real sales: buyers' median level and how fast it moves, level ranges today, 7 days ago and 14 days from now, the armor type in demand, materials and items with their expected demand.
- [x] **Vendor deals**: auctions below the vendor price (also in the in-game panel), vendor reagents at the real price read in game.
- [x] **Stock advice**: for every material in the bags, banks and mail of all your characters, whether to craft it (with whom, how much more than selling it, whether it needs mailing), sell it, sell it to a vendor or keep it.
- [x] **New look**: obsidian, gold and emerald monogram, light and dark theme following the system, native sidebar and toolbar, market inspector, gold chart.
- [x] **Craft queue in game**: beside the profession window, the plan's crafts with how many you can make and one click per batch.
- [x] **Website** in English and Italian, with a privacy notice (not online yet).
- [ ] **iPhone and iPad app** with iCloud sync (postponed).
- [x] **Merchant's Favor value**: gold per Favor point for every quartermaster reward you can sell.
- [ ] **More languages** (German, French, Spanish…), and item names in the chosen language.
- [x] **Alerts through Discord webhooks or ntfy** (set up by you and kept in the Keychain, no server in between, one message per alert every 12 hours).
- [x] **Gear advice**: stat weights for your character's role, and the upgrades on sale within your gold (the Character page).
- [x] **Next step panel and one key** in game: what to do now in the cycle, and one key press per action (search the list, buy a whole line, craft a batch, collect the mail).
- [x] **The terminal in game** (`/ac`): Today, Market, Production and Sell in one window, with a minimap button.
- [x] **Seller's guard**: a warning in the auction window, before you post, when the price copies a bait listing, is below a merchant's or far under today's; it needs no desktop app.
- [ ] **Sales a day measured at your own auction house**, with where each number comes from and its range, instead of the regional average.
- [x] **Live margin check**: the plan's crafts priced again on the auction house's book a moment before you buy.
- [x] **Profit on every recipe** in the profession window, worked out in game with or without the desktop app.
- [x] **Cost of a skill point** for every recipe that still gives skill, in the profession window (the cheapest way to the next point with what you know).
- [x] **Profession leveling path** to 300 that knows the recipes still to learn, your stock and the book: shown beside the profession window with the ranks and where to learn them, and a shopping list for the auction house.
- [x] **Cross-market**: the Alliance, Horde and Blackwater houses compared for your character: the best trade it can make now with every cost, liquidity and data-confidence scores, your gold over the trades that pay, where to sell what you hold; in game, what to buy at the house you stand in and sell at another.
- [ ] **Cross-market, next**: sales measured at Blackwater by your own scans; what to craft for another house; selling at another house from the in-game Sell tab.
- [x] **Trainers as you meet them**: the addon reads a profession trainer's window (which recipes at which skill and price), and the path uses that instead of an estimate.
- [x] **Sure quantities**: how often the average number of crafts is enough, and the crafts (and the shopping list) that make each stretch sure 19 times in 20.
- [ ] **The path in the desktop app**, with its shopping list as a file; recipe merchants (who sells which recipe, where) as you meet them.
- [ ] **Gathering professions** (herbs, ore, skins, fish) by what gives points at your skill and where.
- [ ] **Production accounting**: reagent costs assigned to the batches you craft, the real profit per recipe, and what was planned against what was made.
- [x] **Event calendar**: raid openings and weekly resets, the items they move, and their measured effect on your auction house.
- [x] **A calendar that updates itself**: events are a data file the app refreshes daily, with each region's weekly reset and dates Blizzard did not announce marked as such.
- [x] **Event study**: what each kind of item did day by day around an event, against the whole market, kept for the next event of the same kind.
- [ ] **Event stock plan**: how many consumables to prepare before an event, from the effect measured at the previous one.
- [x] **"Probably sold" alerts** for your auctions while the game is closed, with the gold waiting in the mail.
- [ ] **Volume alerts**: supply crashes, buying waves.
- [x] **Is this recipe worth buying?** On the tooltip of an item that teaches a recipe: profit per craft, sales a day, in how many crafts it pays for itself, who already knows it.
- [ ] **Complete recipe catalogue** with where each recipe comes from and its trainer cost.
- [ ] **Azeroth Commerce Authority and Durotar Supply and Logistics contracts**: gold per Merchant's Favor, cheapest reputation path.

## 0.4 — More data, fewer dependencies

- [x] Full auction house scan in game, as a price source that needs no keys (Blackwater included).
- [ ] Disenchant value.
- [ ] Gathering nodes from openly licensed data, and routes ranked by gold per hour.

## 0.5 — Distribution

- [x] **Free**, with no paid features.
- [ ] Signed and notarized app, DMG download, automatic updates.
- [ ] Privacy notice and support page.

## 1.0 — Windows

- [ ] Windows app on the same engine.
- [ ] Credentials in the Windows Credential Manager, game folder detection, installer.

## Under consideration

- Item groups, with pricing and posting rules shared by the whole group.
- Forecasts from trained models, once there are months of history and tagged events.
- Official population data, if a source with an API and a suitable license becomes available (today it is estimated from the market).
