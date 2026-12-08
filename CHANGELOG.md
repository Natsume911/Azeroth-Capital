# Changelog

What changed in each version of Azeroth Capital (desktop app and addon).
The addon's section is also its release notes on CurseForge.

## 0.3.2

### Easier to use
- **Today**, the new home page: what to do now to make gold, in plain words. *Your cycle* lists what to buy (and where in game), what to craft and what to sell, with the expected profit and the gold to spend; then today's best bargains, what to do with your stock and the next event. Each block opens its detail.
- **A shorter sidebar with plain names**: Today, Production, Market and Character on top; Overview (the former Dashboard), Bargains (the former Trading Desk), Demand, Portfolio, Accounting and Maps under *More*.
- Error messages read as sentences (no more *CapitalCore.CapitalError.Invalid(…)*), and Today never pops one up at launch: it says in place what is missing.
- **Bargains** says in one sentence what each tab is for, starts with the sure profit (*Resell to a vendor*), and speaks plainly (*Usual price*, *Return*).
- **Production** (the former Crafting Lab) opens on the **Plan**, then *Your stock*, then *All recipes*, and remembers the tab you chose.

### Addon
- **Profit on every recipe, in the profession window**: the panel beside the profession window has a second tab, *Recipes and profit*: every recipe you know of the open profession with its profit per craft at today's prices, the most profitable first, and the sales a day when known. Hover a row for the sum: what the product sells at and nets after the house's cut, what each reagent costs (a merchant's price for what merchants sell, learned when you visit one; today's value at the auction house for the rest), and a line when selling the reagents as they are pays more. Click a row to pick it (the game's window shows it too) and *Craft 1*. It is worked out in the game from your scan or the app's prices, so **it needs no desktop app**: the panel now opens on it when there is no plan. A bait listing on the product does not move the figure.
- **Seller's guard**: the game's sell window fills in the lowest price on sale, so one unit listed at half price is enough to make the next seller post a whole stack at that price. When you put an item up for sale (in the game's window or Auctionator's selling tab), a small box in the auction window reads your price against what is really on sale and says, before you post: *this looks like bait: only 1 at 50s, then 4,200 at 1g*; *the merchant pays more*; *this looks low*; *under your floor*; how many cheaper units are ahead of you and how fast they sell; a deposit that eats the takings; and always the net after the house's cut. A button puts the advised price in the price field; posting stays your click on the game's own button. It compares with the search the window just made, else your last scan, else the app's prices, and says which. It works without the desktop app. The addon's own Sell tab skips bait too and prices under the first real level. A bait price posted from a window the guard does not know is said right after. Drag the box to move it; `/ac guard` turns it off.
- **Sync in two clicks**: the game hands its data to the app only when it saves and reads the app's only when it loads (there is no live link, for any addon). *Sync with the app* in the terminal (or `/ac sync`) saves and reloads; a few seconds later the addon says the app's new data is ready, and a second click loads it. Everything in the game itself (purchases, crafts, gold, bags, scans) is live in the terminal and the Next step panel.
- **Logo and minimap button**: the addon has its icon in the AddOns list, and a round button with the logo on the minimap's edge: a click opens the terminal, a right click the Next step panel; drag it along the edge to move it (`/ac minimap` hides it).
- **The scan starts by itself** a few seconds after you open the auction house, when the last one is over half an hour old (`/ac autoscan` turns it off). The server only answers auction house requests while its window is open, for every addon.
- **Open your professions from the terminal**: the Production tab has a button for each profession of the plan (*Open Alchemy (5)*), as clicking it in the spellbook. The terminal closes when combat starts and opens out of combat.
- **Cleaner undercut notices**: at most three in chat at login (`/ac notices` for all); they say only what is known (no more *? units ahead*), skip listings worth a few coppers and never advise reposting below your floor.
- **Full auction house scan in game** (`/ac scan` at the auction house, or *Scan the auction house* in the terminal's Market tab; the server allows one about every 15 minutes, and a scan another addon makes is read too): every listing of the house you stand at, Blackwater included, read in slices so the game does not stall. Tooltips and the terminal use its prices at once when they are newer than the app's (*scan 5 min ago*); the app imports the scan at the next save as prices of that house, keeping the sales a day it already knew.
- **The terminal** (`/ac`, or a key): one window in the game with four tabs. *Today*: your cycle with the plan's expected profit and the gold it spends, the gold this session made, what is left to buy, craft and post, today's bargains, your stock and the next event. *Market*: search any item by name or ID for its lowest price, market value, sales a day, a week of prices as a chart, the 24-hour and 7-day change and what your plan says about it; the market's move today and its most traded items. *Production*: crafts left and the shopping list with what is bought. *Sell*: what to post and at what price, undercut auctions. The footer says how old the app's data is. `/ac help` lists the commands. It has the app's look (warm dark surfaces, gold accents, underlined tabs), item icons in every list, the game's own tooltip on hover, a gold line chart for the week of prices, and it remembers where you put it.
- **Next step panel**: a small panel, movable, that says what to do now in the plan's cycle: materials still to buy (and the most they cost, with the Auctionator list or the addon's panel), merchant reagents, mail to collect, the best craft your bags allow now, the items to post, and the next event; its title shows the gold the session made. `/ac hud` shows or hides it.
- **One key for the next step** (Options → Keybindings → AddOns → Azeroth Capital): each press does one action where you are. At the auction house: search, buy a whole shopping line within its ceiling, confirm; the next line is then searched by itself, so the plan takes about two presses per material (next to Auctionator, the first press opens the addon's panel on the shopping list). At the profession window: the next planned craft the bags allow, the whole batch. At the mailbox, merchant and bank: their errand. Macro: `/click AzerothCapitalNextButton`. Nothing in combat, nothing on its own.
- After a purchase the panel searches the next line by itself.
- **Search the whole list**: on the Buy tab, *Search all* searches every material in a row, as Auctionator does with a shopping list; then the lines that can be bought within their ceiling come first and those with nothing under it go to the end. The key's first press at the auction house does it.
- **Old data warned**: when the app's prices and lists are over 12 hours old, the key's first press at the auction house says so (the next goes on), and the Next step panel says it too.
- The key works with the profession window and the auction house open together, moves the panel on screen when another addon hides the game's auction window, and works from a `/click` macro on key down or up; a failed cast of another spell no longer ends a craft batch.
- **Cooldowns in the Next step panel**: transmutes, Mooncloth and other cooldown recipes ready again are listed.
- **Gear points only for what you can wear**: no points in tooltips for armor your class cannot wear (plate before 40, shields…).
- A post the server refuses goes back in the Sell queue.
- **Crafts are remembered across /reload**: batches made since the app's last export are kept in the saved variables, so the craft queue and the key never make a batch twice.
- **Craft queue**: placed clear of the profession tabs along the window's edge; long recipe names are cut short instead of running under the profit; the first recipe the bags allow is selected until you pick a row; amounts read *90s 87c*, not *0g 90s 87c*.
- New files: restart the game after updating (`/reload` is not enough).

### Desktop app
- **Events studied day by day**: from two weeks before an event to two weeks after, the app measures how far each kind of item (the items the event was expected to move, consumables, trade goods, armor, weapons, recipes) moved from its price at the start of the run-up, next to the whole market over the same days, on your auction house. The event's panel says it in a sentence (*Over the two weeks before: consumables +14 % (the whole market −3 %). In the 5 days after: consumables −6 %*). Only these percentages are kept, so the measure outlives the price history, and the next event of the same kind says what the last one did (*Last time (Raids open…): consumables +14 % before and −6 % in the 14 days after*). A day counts as the median of its prices, so one odd hour does not stand for it.
- **A calendar that updates itself**: the events (raid openings, holidays, the Darkmoon Faire) are now a data file the app downloads once a day from the project's repository, so a date announced tomorrow needs no new version; the copy built into the app is used until a newer one arrives. Each event says whether **Blizzard announced it**: a date read from the game's calendar by community sites (the Feast of Winter Veil, the Faire's stops) is listed with *Not announced by Blizzard* and where it comes from. The **weekly reset** is your region's own (North America Tuesdays 15:00 UTC, Europe Wednesdays 04:00 UTC, Korea and Taiwan Wednesdays 23:00 UTC), and the first one after the raids open is pointed out. The download is a public file: nothing about you is sent (`raw.githubusercontent.com` joins the short list of addresses the app may contact).
- **Undercuts judged fairly**: another of your own listings is no competitor (the app no longer suggests undercutting yourself), and in game *Undercut* offers to cancel only when it pays: not when the repost would go below your floor, nor when the few cheaper units will sell soon anyway (cancelling loses the deposit, and the panel says so).
- **Events against the market**: an event's measured effect is shown next to the whole market's move over the same days (the turnover-weighted median of its 300 most traded items), so an item falling less than everything else reads as lifted by the event.
- **Honest forecast confidence**: a forecast is *high* only when its model beat "the price stays where it is" clearly and in every backtest, not by luck on noise; scores are now relative to that naive forecast. Short histories are still backtested (one or two folds), seasonal models only compete with enough history, and the recent-trend model uses the median step and fades over the horizon.
- **One sell window**: the planner and *Your stock* both aim at your share of two days of sales (one long auction), so they no longer disagree on the same recipe.
- **Your stock**: a vendor is advised only against a real auction price (an item nobody lists is kept, not sold to a vendor); owned reagents a vendor sells are valued at most at the vendor's price; a recipe whose reagent has few units on sale is still evaluated, at an estimated price.
- **Bargains on today's market**: a bargain's discount and resale are measured on the lower of its history and today's market value, so a market sliding below its history is no longer bought to resell at old prices; the addon's ceiling for bargains follows.
- **Planner and Your stock count what you already have to sell**: units of a product in bags, bank, mail or on auction take their share of the demand first, so the same batch is not advised again every day.
- **Shopping ceilings that keep the profit**: the most to pay for a material is at most 10 % over the planned cost and never more than half of what the thinnest craft it is for earns.
- **Post floors that cover the cost**: the lowest price the addon posts at covers what the planned craft cost per unit, or what a vendor pays, after the auction house cut and the deposit.
- **Forecasts that forecast**: the 7-day forecast compared its models only with five weeks of daily history, which no market had yet (the game is a month old, history is kept 30 days), so it always fell back to a flat line. Now every non-seasonal model is backtested from four weeks, and a new **recent trend** model (naive with drift) competes: on markets still sliding after launch it wins and the line follows the slide. The forecast card says in plain words what the model found (a flat line means no trend held up on the past data), and that the model does not know about an event in its period.
- **Price chart**: the event an item is moved by is marked on the time axis; the item's event note says how its price actually moved here since the run-up began, and when it went the opposite way.
- **Events, measured**: each item an event moves shows its change since the run-up began (two weeks before the event) on your auction house, and the event says how the items expected to rise and to fall actually moved (median). Events stay on the Dashboard two weeks after they start.
- **Your stock, more careful about crafting**: a craft is advised only for products the market is seen buying, never for more than your share of two days of their sales (one long auction, the planner's rule), not when the market already lists more than a week of them, and its gain counts the price falling as you add supply. The advice says how many the market buys a day, and what to do with the material the crafts do not use.
- **Planner, no crumbs**: a recipe whose whole batch would earn less than 50 silver (or 5 % of the cash to spend, if less) is left out and the plan is made again without it, so its materials are not on the shopping list; the plan says which and why.
- **Planner**: a product the market already lists more than a week of sales of is left out, and the plan says so (your crafts would wait behind the rest).
- **Bargains**: a cross-faction spread is shown only where the other side is seen buying the item at least once a day.
- **Addon post queue**: an item nobody is seen buying yet is offered one stack at a time, and items a vendor pays about as much for are left to the vendor.
- **Your stock, selling**: a sale is advised only for what the market is seen buying, and the days to sell count what is already listed (buyers spread over everything on sale), not only your own units.

## 0.3.1

### Addon
- **Talent trees as the game shows them.** On WoW: Forever the three trees of each class are groups of one talent tree; the addon now reads each group's name and points from the game, so the app knows the build without guessing from talent names.
- **The next event at login**: for example *Raids open: Barrow Deeps, Hyjal Summit, Onyxia's Lair: in 2 d 11 h.*
- **Events in tooltips**: an item a coming event moves says so, e.g. *Event: demand rising · in 2 d 11 h*.
- Gear points use the app's weights per rating point (hit, crit, haste and expertise are ratings on Forever).

### Windows
- **Windows companion**: `AzerothCapital-Windows.zip` with `install.cmd`. It installs the addon, asks your market once, and runs `capital.exe sync` minimized at every Windows login: prices every hour, and after each game save (`/reload`, logout) your data imported and the addon's prices, lists and gear weights written. New commands: `capital setup`, `capital sync`.

### Desktop app
- **Coming up** on the Dashboard: the raid opening (2026-12-09 23:00 UTC, the same moment in every region) and the next weekly reset, with a countdown, and the items they move (consumables, flask herbs, bars, cloth) with their price and 7-day change.
- **Stats as ratings**: hit, crit, haste and expertise are weighed per rating point, scaled by the character's level; hit counts for spells too; Stamina is worth more (15 health per point on Forever).
- The build comes first from the game's own tree names; talent names are only a fallback.
- **Market**: an item's detail says when a coming event moves it, and why; search and filters sit on two rows so nothing is squeezed beside the detail.
- **Crafting Lab**: crafts and reagents a coming event moves carry a note, e.g. *demand rising: Raids open… (in 2 d 11 h)*.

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
