# "Azeroth Capital" addon for WoW Forever

Interface **16001** (client 1.60.x, "Camelot" project). Lua 5.1. No required dependencies; **TomTom** is optional.

## Installation

- **From CurseForge**: [curseforge.com/wow/addons/azeroth-capital](https://www.curseforge.com/wow/addons/azeroth-capital). Each release is uploaded there too.
- **From the app**: Settings → World of Warcraft → *Install / update the addon*.
- **Manually**: copy `addon/AzerothCapital` into `World of Warcraft/_forever_/Interface/AddOns/`, or use `scripts/install-addon.sh "/Applications/World of Warcraft/_forever_"`.
- In game: character screen → AddOns → enable "Azeroth Capital".

## Usage

| When | What it records |
|---|---|
| Login, bag changes, money | Bags (including the reagent bag), gold, equipment, Merchant's Favor, commerce reputations, profession levels |
| Bank open | Every tab of the character's bank |
| Profession window open | Known recipes and their **full schematic** (product, minimum/maximum yield, base reagents); when cooldown recipes (Mooncloth, transmutes…) are ready again |
| Items seen in bags and bank | Vendor sell price, required level, class, binding (from the client, once every 30 days per item) |
| Vendor open | What it sells, at what price in gold or Merchant's Favor, and whether stock is limited |
| Gold changes | One point every 10 minutes at most (last 300), for "gold earned today" |
| Mailbox open | Auction invoices (sales net of the cut and their deposit, purchases; never the other player's name), letters returning an expired or cancelled auction, attachments, coins in the mail |
| Auction house open | Your auctions with unit price, seconds left, house (faction or Blackwater), the game's id and, for one sold and waiting for the mail, that it sold |
| You post an auction (any window) | When, the item, units, unit price, length (2, 8, 24 h), deposit, the units listed cheaper and the lowest price at that moment, the house, and the number of the app's advice it answers; then how it ended (sold, expired, cancelled) and when, from your auctions at the house, the mail, the game's messages and the panel's cancel |
| Playing | Time in game each day, with the auction house, the mailbox and a profession window open, the auctions, purchases, crafts and cancels, and the hours (UTC) you played: how often you come back to list again decides the best length of an auction |
| `/ac mark` | A map point at your current position |
| Equipment, bags, tooltips, auction results | The **stats** of each piece as the game computes them, random suffix included (`GetItemStats`): the app compares upgrades with what you wear |
| Login | The pieces for sale whose stats the app asks for, and the self-test |

Data reaches the app **after `/reload` or logout**: the game decides when to write the files, and reads the app's only when it loads. *Sync with the app* in the terminal (or `/ac sync`) makes it two clicks: the first saves and reloads, and a few seconds later the addon says the app's new data is ready for the second.

**Points in the tooltip.** When you hover over a piece of gear (in your bags, in loot, at the auction house, Auctionator results included), the tooltip shows *For you (role): +N points*, that is, how much it is worth compared with the piece you wear in that slot, with the stats that change underneath. The stat weights and the role come from the app (the **Character** page, where you can change role); without data from the app the line does not appear.

## The terminal

`/ac` (or a key: **Options → Keybindings → AddOns → Azeroth Capital → Open or close the terminal**) opens one window with what the app worked out, so nothing needs the desktop while you play. Escape closes it. The **–** button beside the close button folds it to a small bar with today's number beside the name (the **+** button opens it again; it is remembered), and the addon's options page (the terminal's Options button) sets its size, from 80 to 130 %.

| Tab | What it shows |
|---|---|
| **Today** | your cycle: today's plan as one number with its range ("Today: about 38g (21 to 52)"; "Today: about 38g (no range)" before the app has measured its ranges on this house, or where they failed their test), the gold it spends, the gold this session made, what is left to buy, craft and post; the stock for the next weekly reset (see below); today's bargains with what each earns; what to do with your stock; what to buy at one auction house and sell at another; where each profession's path to 300 stands; the next event |
| **Market** | any item, searched by name or ID (or clicked in another tab): lowest price, market value, sales a day, a week of prices as a chart, the 24-hour and 7-day change, and what your plan, bargains and stock say about it; the market's move today (rising, falling, flat) and its most traded items |
| **Production** | the planned crafts still to make, with their profit; the shopping list, with what is already bought (a material clicked is searched at the open auction house); a button per profession of the plan that opens its window |
| **Sell** | what your bags can post, at the app's price and never below its floor; undercut auctions |

**Every row of Today explains and leads.** Hover a row for the sentences behind it, click it to go where it is done: a craft the bags cannot make lists the materials that are short (needed, held, and whether the rest is in the bank, on the shopping list with its ceiling or at a merchant) and leads to *Production*; *Buy* lists what is still to buy; *Sell* what to post and at what price, and leads to the *Sell* tab; a bargain shows its ceiling and the profit of reselling the lot after the cut (to a merchant: no cut); the stock advice carries the app's reason; a trade between houses says where to buy, up to which price, where to sell and what it should bring; a profession shows the next recipe of its path, or the rank to learn. A row with an item and no action of its own opens the item in *Market*.

**Stock for the reset.** After the plan's rows, *Today* shows the stock the app worked out for the raid week that starts at your region's next weekly reset (titled with its day and hour, UTC): a first row with what it should bring ("About 120g (80 to 160)"; the whole line, that it is not added to today's number, what the stock would bring less if prices went back to before the raids' run-up, and what the raids' study measured since they opened, on hover), then one row per product: the units to make and the name, what you hold (on auction too) and the lots to post, one a day. Hovering a row gives its reason (the week's target, what today's plan already makes of it, the lots and, only when the weekly rhythm passed its test in the app, the day it usually costs most) and its fall-back risk. A craft leads to *Production*, with the buttons that open the profession; a product only to sell is searched at the auction house when it is open, else opened in *Market*. The block is not there when there is nothing to prepare, and the trades between houses move below it; the folded bar is unchanged.

**Without the desktop app** the terminal uses what the addon knows by itself (its scans and their history, your recipes, your bags): *Today* lists the three steps to start and where each stands, the bargains of this house, the recipes worth crafting now, what to sell from your bags and where it pays more (at auction net of the cut, or to a merchant) and what to carry between your house and Blackwater; *Production* lists the recipes that pay; *Sell* lists the bags at today's prices; *Market* draws an item's week, its 24-hour and 7-day change, the market's move and its most traded items from your own scans; the search finds what your bags hold and what your recipes use. An item's page in *Market* also lists its cheapest price levels from your last scan. See [On its own, without the app](#on-its-own-without-the-app).

The footer says how old the app's data is (red after 12 hours) and its source. A round button with the logo on the minimap's edge opens it too (right click: the Next step panel; drag it along the edge to move it; `/ac minimap` hides it). The terminal closes when combat starts and opens out of combat (its profession buttons are secure buttons).

## Full auction house scan

It starts by itself a few seconds after you open the auction house when the last scan is over half an hour old (`/ac autoscan` turns that off), or by hand: at the auction house, `/ac scan` (or *Scan the auction house* in the terminal's Market tab) asks the server for every listing of the house you stand at, Blackwater included. The server allows one scan about every 15 minutes; a scan another addon makes is read too. The listings are read in slices, so the game does not stall, and summed up per item: lowest unit price, units and auctions on sale, a market value (the mean of the cheapest 15 % of units) and the five cheapest price levels.

Tooltips and the terminal use the scan's prices at once when they are newer than the app's data for that house (the tooltip says *scan 5 min ago*). The last scan of each house is kept for a week, so Blackwater's does not replace your faction's: prices are those of the house you stand at (or belong to). At the next save the app imports the last scan of every house as prices of that house, keeping the sales a day it already knew.

A watchdog gives up a scan that hears nothing for a minute (no answer, or a read that broke half-way); it looks again every minute while a scan runs, and before any new one.

## On its own, without the app

The addon keeps, for each house it scans, a record a day of every item: its market value, lowest price, units on sale and the units that went between two scans of that house a few hours apart (six at most). From that week:

- **Usual price**: the median of the item's daily market values, once there are three days of them. The seller's guard holds a post's price to one and a half times it, as it does with the app's.
- **Sales a day (estimate)**: the units that went from the cheapest prices between two close scans, net of the ones newly listed there, over the hours those pairs cover (four hours at least). A seller who takes units down and lists them again cheaper moves nothing. Units listed and bought between two scans are not seen, so the figure leans low; the tooltip says *estimate from your scans, N h*.
- **Deposits lost**: a 24-hour auction that expires keeps its deposit. Every profit the addon works out (recipes, bargains, trades) takes off the deposits expected to be lost before the units sell: the deposit times (1 − p) + (1 − p)² + (1 − p)³, where p is the chance one listing sells (sales a day over units on sale plus sales a day; even when unknown), for at most three listings. The deposit rate is the one the game asked the last time you posted for 24 hours at that kind of house, else 60 % (faction) or 300 % (Blackwater, still to be confirmed in game) of what a merchant pays.
- **Bargains** (Buy tab, terminal, Next step panel, Auctionator's *Bargains* list): the app's rule on these figures. An item on sale at least 20 % under the lower of its usual price and today's market value, selling five a day or more, bought up to a quarter of a day's sales within the gold you carry and resold just under that price after the cut.
- **To carry between houses**: from your house to Blackwater or back, an item whose price here (scan an hour old at most) leaves a 10 % margin after the other house's cut at its usual price there (three days of it, its last scan a day old at most), a tenth of three days of its sales there and 50 silver of profit at least.
- **Sell tab**: what your bags hold that pays more at auction than at a merchant, at today's price, never below a floor (what a merchant pays after the cut, and four fifths of the usual price) nor above one and a half times the usual price, no more than a day's sales when known.
- **Next step panel**: prices to read, bargains, what to carry, mail, the best recipe your bags allow (a day's sales at most), what to sell.

What only the app can add: sales measured for the whole region and hourly from Blizzard's data while you are not playing, alerts on your phone or Discord, the plan across all your characters and the history of months. An addon cannot reach the internet nor run while the game is closed.

## Is this recipe worth buying?

On the tooltip of an item that teaches a recipe (a recipe, pattern, plans, formula or schematic at the auction house, at a merchant or in your bags):

| Line | What it says |
|---|---|
| *Teaches* | the recipe's name |
| *You already know it* / *Already known by* | when this character makes the same product with a recipe it knows, or the app says which of your characters know it |
| *Needs* | the profession and skill, next to yours (marked when you are short, or when it is not a profession of yours) |
| *Profit per craft* | one craft at today's prices, after the house's cut and the expected deposit loss; *unknown* when the product or a reagent has no price here |
| *Sold a day* | units of the product sold a day |
| the verdict | in how many crafts the recipe pays for itself at its price (a merchant's when one sells it, else the lowest auction) and in how many days, counting a tenth of the product's sales as yours: within a week reads green, within a month *slow*, beyond that a no. A recipe whose craft loses money, whose product hardly sells or has no sales data, or that is made once per cooldown, says so instead |

The app works the figures out: the public recipe catalogue says which items teach each recipe, and each is valued as the app's Production page values it (`recipes = { [item] = { o = product, n = name, f = profession, k = skill, p = profit, d = sold a day, c = the item's own cheapest auction, cd = cooldown, w = who knows it } }` in the data file; `sales = { from = "regional" | "house", hours = N }` there says where the sales a day come from). Without the app, an item named *Recipe: X* is matched by the part after the colon against the recipes your profession window has listed, learned or not, and valued in game from your scan's prices; sales a day are then unknown and the verdict says so. The terminal's item page carries the same verdict.

`/ac recipes` lists in chat the recipes on sale worth buying now for this character: of a profession it has at the skill needed, not known yet, paying for themselves within a month at the cheapest auction, the quickest first.

## Seller's guard

The game's sell window fills in the lowest price on sale by itself. One unit listed at half price is then enough to make the next seller post a whole stack at that price, and whoever listed it buys the stack back. The guard stands in the auction window while you sell and reads the price you are about to post:

| It says | When |
|---|---|
| *This looks like bait: only 1 at 50s, then 4,200 at 1g* | a few units sit far below the price at which a meaningful quantity is on sale (2 % of the units, at least two; two hours of sales when the app knows them), and your price copies them |
| *A price on its own* | the same, with fewer than 20 units on sale in all |
| *This looks low* | your price is far under today's price and nobody else is down there |
| *The merchant pays more* | the price less the house's cut is no more than a merchant pays at once |
| *Under your floor* | below the lowest price that covers your cost (from the app's plan) |
| *N cheaper units are ahead of you* | with the sales a day, whether they can sell within the auction's time |
| *A heavy deposit* | the deposit is over a fifth of what the sale would bring (Blackwater) |
| *Post for 24 h: sells in about 11 h; at 8 h it expires 4 times in 10, −3s* | the length of auction that nets most for your lot and your sessions (below), how soon it sells, and what the other length would do; a warning when the window's length is another |

**The length of an auction.** The deposit an hour on sale is the same at every length (5, 20, 60 % of the merchant's price for 2, 8, 24 h): the length changes how much an expiry costs, the hours your goods are off the market until you come back, and the cost of cancelling. For each length the guard works out, per unit, the margin times the chance the lot sells within the three listings you would make, less the deposits of the listings expected to expire; each listing goes up at one of your sessions (once a day at 21:00 UTC, or as the app measured or you told it), sells in the hours it stays at the front of the queue (on a real week, half of them) at the sales of those hours of the day. The longest wins within 2 % of the margin. It is the app's rule (`capital-core` duration.rs), checked against the same cases (`fixtures/parity.lua`); when the app has sent a length for the item (its `sell` table, worked out on the house's own hourly prices) that one is used. The Sell tab's length button starts from it for each item and says *(advised)*; the Undercut tab says what cancelling costs (the auction's deposit), for how long a repost would stay at the front, and whether it pays.

Under them, always: the net per unit after the cut (5 %, or 15 % at Blackwater) and the deposit. A button puts the advised price (just under the first real level, never under your floor) in the price field; posting stays your click on the game's own button, and the guard never posts, buys or cancels.

It compares with the search the sell window just made (the live book), else the price levels of your last scan of this house (up to two hours old), else the app's prices for this house, and says which under the advice. Materials need a 10 % gap to count as far below, gear 25 %; gear with a random suffix is not compared with other suffixes. Prices of another house are never a reference.

It stands beside the game's two sell frames and, when Auctionator is installed, its selling tab. A post from any other window at a bait price or below the merchant's is said on screen right after. The addon's own Sell tab applies the same reading: it prices under the first real level and says which units it skipped. Nothing here needs the desktop app. Drag the box to move it; `/ac guard` turns it off and on, and `/ac selftest` lists the windows it found.

## Next step panel

A small panel (top right, drag it where you like) says what to do now in the plan's cycle, in order:

1. **Buy**: how many materials are still to buy at the auction house and the most they cost, and where (the Auctionator list or the addon's panel); merchant reagents apart.
2. **Mail**: when the auction house has sent purchases or gold.
3. **Craft**: the most profitable craft the reagents in your bags allow now, and how many more.
4. **Sell**: the queued items your bags hold, to post at the app's price.
5. **Cooldown**: cooldown recipes ready again (transmutes, Mooncloth…).
6. **Event**: the next game event within four days, with a countdown.

Its title shows the gold the session made. It follows bags, money and mail as they change. Closing it is remembered; `/ac hud` shows it again. Without data from the app it says how to start.

## One key for the next step

Set a key once in **Options → Keybindings → AddOns → Azeroth Capital → Next step**. Each press does one action, where you are:

| Where | One press |
|---|---|
| Auction house | first, **search the whole list** (every material in a row; what can be bought within its ceiling comes first). Then the queue's next action: buy **the whole line** within its price ceiling (a commodity line is one purchase however many units), confirm: about two presses per material. With Auctionator the first press opens the addon's panel on the shopping list. When the app's data is over 12 hours old, the first press warns. |
| Profession window | the next planned craft the bags allow, **the whole batch** (*Craft 45*): the game makes all of them; the next press starts the next recipe |
| Mailbox | collect the auction house mail |
| Merchant | buy the plan's merchant reagents |
| Bank | take the plan's reagents out |
| Anywhere else | show the Next step panel |

For the mouse wheel or a macro: `/click AzerothCapitalNextButton`. Blizzard's rules allow an addon to buy, post, cancel or craft only on a key press or click of yours, one action each: the key never runs on its own, and does nothing in combat.

## Auction house panel

When you open the auction house, the **Azeroth Capital** panel appears to the right of the window, with three tabs. A single large button runs the next step; every game action (buying, posting, cancelling) is **your click**, as the game requires (`PlaceBid`, `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`, `PostItem`, `PostCommodity`, `CancelAuction` are restricted to hardware events). Searches are not.

| Tab | What it does |
|---|---|
| **Buy** | The plan's shopping list (excluding vendor reagents) and the app's bargains. *Search* → *Buy N* → the game reports the final price → *Confirm purchase* only if it stays within the **maximum price** computed by the app (+10 % over the planned cost; for bargains, the minimum discount you set). If the price rises above it, the purchase is cancelled. A **session spending limit** (the sum of the maximums) blocks any purchase beyond what was planned. |
| **Sell** | Items in your bags that the app suggests selling (never reagents the plan will use; quantity capped at about a day and a half of sales, so you do not lose deposits). Price: one copper below the cheapest competitor, never below the **minimum** (75 % of market value, and never less than the vendor price) nor above the **maximum** (150 %). Shows the deposit; selectable duration (2, 8, 24 h). If the game asks for confirmation, *Confirm post* appears. |
| **Undercut** | *Check all* searches every one of your active auctions (one click starts all the searches) and keeps only those with a cheaper competitor, largest gap first; *Cancel auction* takes one click per auction. The item comes back by mail and you repost it from *Sell*. |

### At another house: what to buy there and carry

The lists above are for the house the app's prices are of. At **another house of the same ruleset** (Blackwater with your faction's prices, or the other way round) the **Buy** tab shows what the app's [cross-market plan](CROSS-MARKET.md) says to buy *there* and sell at the other house, each line marked `→ Alliance` (or the house it goes to) with its **price ceiling**; the status line says how much it takes and what it should bring. Nothing else is listed there, and the margins of the plan's crafts are not checked. At your own house such lines (goods to bring to Blackwater) follow the plan's and the bargains. An item of a trade between houses says so in its tooltip: `Blackwater → Alliance | buy up to 45s  sell at 90s`.

### Margins checked before buying

The plan comes from prices an hour old or more; prices at the auction house move within minutes. On the Buy tab, *Search all* (also the key's first press at the auction house) searches every material of the shopping list and then the **product of each planned craft**. With both books just read, each craft is priced again: the product at the first real price of its book (bait skipped) less the house's cut, each reagent at the price a meaningful quantity is on sale for right now (a merchant's price for what merchants sell).

- The panel says how many planned crafts still pay.
- A craft that would now lose money is named with its loss per craft, in the panel and on screen. Materials needed **only** for such crafts go to the end of the list, marked *not worth it*, and the button only skips them; a material another paying craft needs stays to buy.
- A product whose search gets no answer does not block: after three seconds the button reads *Go on* and the margins are worked out from the prices already known.
- **Bargains**: when the price a meaningful quantity sells for has come down to the bargain's ceiling, or the next listing above it nets no more than the ceiling, the line says what it sells at now and is skipped.

Nothing is bought, posted or cancelled by the check: searching is not a restricted action. The same figure marks the plan's rows beside the profession window (*at a loss now*).

### With Auctionator

If you use **Auctionator**, the addon hands it the app's lists and our panel stays closed (`/ac ah` reopens it and keeps it open).

- In Auctionator's **Shopping** tab you will find **Azeroth Capital · Shopping** and **Azeroth Capital · Bargains**. Each line is an exact search with the **quantity** you are missing and the app's **maximum price**: Auctionator shows only the listings within that price, and pre-fills the quantity in the purchase window.
- The lists are updated at login and when the auction house closes, never while it is open: Auctionator would immediately search a list that has just arrived and drop the search you are running.
- Purchases made with Auctionator, or with the game's own window, go into the addon's log just like those made from the panel. They leave the list on your next visit and the app counts them at the next import.
- Only its public API is used (`Auctionator.API.v1`: `ConvertToSearchString`, `CreateShoppingList`). Every call is guarded: if Auctionator changes, the game does not break and `/ac selftest` reports it.

### Craft queue and recipe profit

Next to the profession window a panel appears with three tabs. `/ac craft` shows or hides it.

**Plan**: the crafts from the production plan the app exported for that profession, most profitable first, with how many the reagents in your bags allow. Select a row and press **Craft N**: one click starts a batch. Crafted items are deducted from the plan. The Next step key crafts the plan's batch from either tab.

**Profit**: every recipe you know of the open profession, with its profit per craft at today's prices, the most profitable first (those with a price missing last), and the sales a day when the app knows them. The sum, shown when you hover a row:

- the product at the price a new post can ask (the first real price of its book, so a bait listing does not count; else the cheapest listing unless it sits far under today's value), less the house's cut, times what one craft makes;
- each reagent at a merchant's price when merchants sell it (learned the first time you visit one, or taken from the app's shopping list), else at today's value at the auction house;
- a line when selling the reagents as they are would bring more than the product.

Prices come from your last scan when it is newer than the app's data, else from the app, else from Auctionator's own prices when it is installed (no older than two days); the panel says which and how old. Click a row to pick the recipe (the game's window shows it too) and **Craft 1**: one craft per click. Without sales data the panel reminds you to craft a few at a time. This tab needs no desktop app, and the panel opens on it when there is no plan for the profession.

**Level up**: the recipes that still give skill, by what one skill point costs at today's prices, the cheapest first, each in the colour the game's list gives it. For one craft: the reagents, less what the product brings back, divided by the points the craft is expected to give. An orange recipe gives a point at every craft; the game does not say where in its range a yellow or green recipe stands, so they count as 3 points in 4 crafts and 1 in 4 (marked as estimates). The product counts at its auction price, net of the cut, only when the app's data says it sells at least once a day; otherwise at what a merchant pays, so the figure is what the point costs for sure (the tooltip shows both). A recipe that pays for itself reads *at a profit*. The status line shows your skill and the cheapest point right now, and says when you are at the cap and need the trainer. It tells the next step with the recipes you know; it does not plan the recipes still to learn.

**The path to 300.** *Level up* opens on the whole way from your skill to 300: the desktop app's (or the Windows companion's) when it has sent one, else the addon's own, worked out in the game (below). One row for each stretch (*120–135 Recipe name ×18 · 2g 91s*: the skills, the crafts left from where you stand, what is left of its net cost), in the colour the recipe has at your skill, and a row for each rank to learn where your skill meets its cap, with where to learn it for your faction. Hover a row for the sum and the sentences behind it. The first row switches to the recipes of right now and back. **Shopping** sends what the rest of the path buys at the auction house to the auction panel's Buy tab (a second click takes it back). The crafts shown are averages, short about half the times where the recipe is not orange all the way: the list buys what is enough **19 times in 20** on every stretch and says how many crafts over the average that is (`/ac level average`, `95` or `99` to choose; what is left over can be sold again); the big button crafts one of the current step's recipe, one craft per click.

The app works the path out at your house's prices: it follows each recipe's thresholds (the game's data), takes what you have first, buys a recipe only where it saves more than it costs, and stops where your level does not allow the next rank. Three things in it are not the game's own data, and it says so where they appear: the crafts between yellow and grey are *expected* by the original game's rule (the addon counts your own yellow and green crafts and says how they compare); the skill at which a trainer teaches a recipe is an estimate until the game's files or a trainer's window say otherwise; where ranks are learned is what Forever guides report.

**A recipe you do not know.** Its row reads *learn*, and the status line and the tooltip open with what to do: buy the item that teaches it at the auction house (with today's price) or from a merchant, learn it from the trainer (with the skill and price asked, once a trainer's window said so), or use the item already in your bags. **Shopping** puts those items on the Buy tab too, first, one each with its price ceiling: without them the materials are of no use. Rows name a recipe as your profession window does.

**The path without the desktop app.** With no path from the app, the addon works one out itself, from what the game tells it:

| What | Where it comes from |
|---|---|
| The recipes, with what each takes and makes | the profession window, which lists the ones you have not learned too (enchantments included) |
| The skill at which a recipe turns yellow and grey | the game client's own skill table, shipped with the addon (`SkillData.lua`, 2,500 recipes) |
| How a recipe you do not know is learned | a line of a trainer's window you opened (skill and price), or an item that teaches it seen at a merchant or in your scan |
| Prices | your scan of this auction house, bought up its cheapest price levels (else the app's prices or Auctionator's); merchants you visited |
| Ranks | the same guide the app uses (`RankGuide.lua`) |

It never guesses how a recipe is learned: one it cannot place is left out and counted in the notes (hover the first row), and before you have opened a trainer the notes ask you to. Common merchant goods (thread, vials, flux, spices…) not yet seen at a merchant are counted at four times what a merchant pays for them, and the notes say so. Products are counted at what a merchant pays, never for more than their materials cost: how many sell a day at auction only the desktop app knows, so its path also sells what the market takes. Recipes on a long cooldown are not steps. The path is worked out again when your skill, your scan, the recipes you know or a trainer's lines change. Its shopping reaches the Buy tab with no app, at the house whose prices it was worked out at.

The panel only uses prices from the **same house** you are at: if you exported Alliance data and you are in Booty Bay (Blackwater), it refuses and asks you to export for that house.

### Vendor, mail and bank

Three helpers appear next to the game's windows, only when they are needed. Each one starts from your click.

- **Vendor.** If the vendor sells reagents from the shopping list (vials, thread…), **Plan reagents** appears: each click buys the quantity needed, within the vendor's limit and your gold. Vendor purchases do not count against the auction budget.
- **Mail.** **Collect all** takes the gold and items from system letters: sales, purchases, expired or cancelled auctions. Letters from players and COD letters stay where they are. It reads the invoices first, so the accounting misses nothing. A second click (**Stop**) stops collecting.
- **Bank.** **Take from the bank** moves into your bags the stacks of reagents that the plan's crafts are missing.

**Notices**: at login, if the app has flagged undercut auctions, an alert appears in the centre of the screen with a short sound, and the list is printed in chat (`/ac notices` to see it again). When you open the auction house, the panel opens on the tab that has something to do.

## Trainers

The game's files do not say at which skill a trainer teaches a recipe; the trainer's window does. When you open a **profession trainer**, the addon notes every line the window lists: its name, the skill it asks, its price and the item it makes (ranks too, with the level they ask). It says so once a visit, and only when it learned something new. The addon's own path to 300 uses the trainer's skill and price at once; the desktop app's does after the next sync, and until then the *Level up* tab says it in the tooltip of a step whose recipe is still to learn. It also notes, for the character who opened it, how far the window goes (the highest skill asked by a line that names an item): a recipe of that level the window does not list is not a trainer's to teach, and the path says so instead of guessing (a window lists what that character does not know yet, so it speaks for that character only). The window is only read: nothing is learned or bought, and its filters are left as you set them (lines a filter hides are not read). `/ac selftest` lists what has been read.

## Maps

**On the game's world map.** When the world map shows a zone, the desktop app's farming route for it is drawn there: numbered nodes in the order to walk them and the loop between them, in gold. A zone with no route shows the gathering nodes recorded in it (herbs green, ore orange, fish blue). The places you used in that zone are shown too (trainers white, merchants, auction houses, banks and mailboxes light blue), and so are the rank trainers the path names. Hover a pin for its name and position; **click it to go there** (below). The map is the game's own: the pins sit on a layer of their own over it, and `/ac pins` (or the options page) turns them off.

## Places and TomTom

**Where things are.** When you open the window of a trainer, a merchant, an auctioneer, a banker or a mailbox, the addon notes where it stands (you are beside it): the zone's map, x and y, its name and which house an auction house is. Every character of the account adds to the same list (the last 400 places used are kept). The rank trainers the path to 300 names come with their position too, from public NPC pages; a trainer you have met is placed where you met it.

**The way there.** A click on a place puts a waypoint in **TomTom** with its arrow (the waypoint sent before goes, and it is not kept across sessions); without TomTom it puts the game's own map pin and tracks it. Places can be sent from:
- the *Level up* tab: a click on a rank's row (*▲ Artisan*) goes to the trainer of your faction (or anyone's), and the row names its zone;
- the world map: a click on any pin (a route's node, a gathering node, a place);
- `/ac go <name, zone or kind>`: `/ac go bank`, `/ac go mail`, `/ac go auction`, `/ac go trainer`, `/ac go merchant` (the nearest on the map you stand on, else the one used last), or part of a name or zone (`/ac go Kylanna`, `/ac go Feralas`). Italian works too: `/ac vai banca`, `posta`, `asta`, `mercante`, `istruttore`.

A place whose position is not known yet says so, and is noted the first time you open its window.

## Items: their page at the auction house, their name to copy

Wherever the terminal lists an item (Today, Production, Sell, the Market tab's lists):
- **right-click** it with the auction house open: the item's own page opens there, with its listings, as clicking it in the game's results would; you buy with the game's own button. When the client does not know the item yet, its name is typed in the house's search bar and searched;
- **right-click** it with the auction house closed: its name appears selected in a small box: **Ctrl+C** (Cmd+C on a Mac) copies it, Esc closes the box. The game cannot write the clipboard by itself;
- **shift-click** it: its link goes in the chat you are typing (or, with no chat open, the name box above).

The Market tab has the same as two buttons beside the item's name: **At the AH** and **Copy**. The name is always the client's own: an Italian client gets *Sanguesacro*, not *Kingsblood*, so it finds the item in the house's search.

**The Atlas.** The desktop app's Atlas page shows Azeroth, its two continents and every zone with the game's painted maps (drawn from your installation, like the Maps page), the levels, flight points and dungeon entrances the addon notes at login (`C_Map.GetMapLevels`, `C_TaxiMap.GetTaxiNodesForMap`, `C_EncounterJournal.GetDungeonEntrancesForMap` where the client has them), the places your characters used, the rank trainers of the path to 300, your gathering nodes, and a short story of each zone written for the app.

**In the desktop app.** At each login the addon notes what every zone's map is made of, as the game's own map functions say (`C_Map.GetMapArtLayers`, `C_Map.GetMapArtLayerTextures`, `C_MapExplorationInfo.GetExploredMapTextures`): sizes and the game's file numbers of the textures, and the areas each of your characters has explored. The app's Maps page then reads those textures from the game installed on your Mac (choose the World of Warcraft folder once: it is only read) and draws the real map behind your points and route, as the game draws it, explored areas included. Nothing of Blizzard's is shipped with the app or downloaded: the images are made on your Mac from your installation, and kept in the app's cache until the game updates.

## Options

Every switch of the addon is on one page, with a line that says what it does: **Esc → Options → AddOns → Azeroth Capital**, the terminal's **Options** button, or `/ac options`. Tooltips, the seller's guard, the Next step panel, the auction and profession panels, the automatic scan, the alert sound, the minimap button and node recording are checkboxes; one button chooses how sure the path's shopping list is (the average, 95 or 99 times in 100), three set the terminal's size (80% to 130%), one puts the windows back in their places. A checkbox and its `/ac` command are the same switch.

## Windows

Every panel of the addon is a window you can move: drag it by its title bar (or any empty part) and it stays there, also after a reload. Each panel that opens with a game window (auction house, profession, mail, merchant, bank) closes with it: when the game says the visit is over, when the game's window is no longer on screen, or when you are no longer at that NPC, whichever comes first. `/ac windows` puts every window back where it opens by default. The *Next step* panel and the terminal stay until you close them (`/ac hud`, `/ac`).

## Commands

| Command | Effect |
|---|---|
| `/ac` | the terminal on/off |
| `/ac help` | help |
| `/ac options` | the options page |
| `/ac windows` | puts every window you moved back in its place |
| `/ac level average` · `95` · `99` | how sure the path's shopping list is to be enough for each stretch: the average number of crafts, or what is enough 95 (the default) or 99 times in 100 |
| `/ac sync` | save and reload to exchange data with the app: once to send, once more (the addon says when) to receive |
| `/ac scan` | full scan of the auction house you stand at (one about every 15 minutes) |
| `/ac autoscan` | automatic scan when opening the auction house on/off |
| `/ac minimap` | the minimap button on/off |
| `/ac guard` | the seller's guard on/off |
| `/ac recipes` | recipes on sale that pay for themselves soonest, for your professions |
| `/ac status` | what has been recorded and when, data received from the app |
| `/ac price <link or ID>` | minimum, market value and sales/day from the app |
| `/ac shop` | shopping list of the production plan, with how much you already have |
| `/ac mark NAME [type]` | marks your position, e.g. `/ac mark Peacebloom [herb]` |
| `/ac route [zone]` | shows the route: with TomTom every point, otherwise the map pin |
| `/ac route next` / `clear` / `list` | next point, remove, list of routes |
| `/ac go <name\|zone\|bank\|mail\|auction\|merchant\|trainer>` | the way to a place: a TomTom waypoint with its arrow, or the map's pin (`/ac vai` too) |
| `/ac ruleset auto\|normal\|pvp\|rp\|rp-pvp` | forces the ruleset if it is not detected |
| `/ac tooltip` | prices in tooltips on/off |
| `/ac ah` | auction house panel on/off (default: open, closed if Auctionator is installed) |
| `/ac notices` | notices from the app's last export (undercut auctions…) |
| `/ac sound` | alert sound on/off |
| `/ac craft` | craft queue beside the profession window on/off |
| `/ac hud` | the Next step panel on/off |
| `/ac lang it\|en\|auto` | addon language (automatic: the app's) |
| `/ac pins` | points and routes on the game's world map on/off |
| `/ac nodes` | automatic recording of gathering nodes on/off (on by default: herbs, ore and fishing spots are marked on their own as you gather) |
| `/ac selftest` | checks the game functions the addon uses; after `/reload` the result and the recorded errors appear in the app's Settings |

Alias: `/azerothcapital`.

## SavedVariables (`AzerothCapitalDB`, schema 2)

File: `_forever_/WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua` (one per game account; the app reads them all).

```lua
AzerothCapitalDB = {
  schema = 2, addon = "0.2.0",
  client = { interface = 16001, build = "1.60.1", locale = "itIT", region = "eu" },
  settings = { ruleset = "auto", tooltip = true, auctionPanel = nil, alertSound = true, craftPanel = true },
  characters = {
    ["Player-…"] = {
      guid, name, surname, faction, race, class, level, money, region, ruleset, updated,
      seen = { bags = <unix>, bank = <unix>, mail = …, auctions = …, recipes = …, … },
      bags     = { { i = itemID, n = qty, b = true|nil (bound), v = "b:…"|nil (variant) }, … },
      bank     = { … }, mail = { … }, equipped = { … },
      auctions = { { i, n, p = unit price, t = seconds left, h = "neutral"|nil, a = the game's auction id, s = 1 when sold and waiting for the mail }, … },
      posts = { "id:item:qty:price:at:hours:deposit:ahead:lowest:advice:house", … },  -- every auction posted; id 0 until the game creates it; house f|n; max 400, 30 days
      ends  = { "id:item:qty:outcome:at:source", … },  -- outcome s|e|c (sold, expired, cancelled); source l (your auctions), m (mail), y (game message), x (panel's cancel); max 400, 30 days
      mailEnds = { [letter key] = <unix> },  -- letters returning goods already counted (a month)
      play = { [UTC day] = "seconds:auction:mail:craft:posts:buys:crafts:cancels:hours" },  -- hours: 24 bits, one per UTC hour in game; 35 days
      professions = { { name, rank, max }, … },
      recipes  = { [recipeID] = true, … },
      cooldowns = { [recipeID] = <unix: ready at>, … },
      trainers = { [profession] = { r = highest skill asked by a line with an item in the trainers' windows this character opened, t = <unix> }, … },
      moneyLog = { { <unix>, copper }, … },  -- max 300
      currencies  = { { id = 3402, name, n }, … },
      reputations = { { id = 2586|2587, name, reaction, value, max }, … },
      invoices = { { kind = "sale"|"purchase", item, n, amount, cut, dep = deposit back (sales), at, id }, … },  -- max 1000; no other player's name
    },
  },
  schematics = { [recipeID] = { name, prof, out = itemID, min, max, r = { { itemID, qty }, … } } },
  points = { { id, zone, map = uiMapID, x, y (0–100), name, kind, at, by = guid }, … },  -- max 2000
  items = { [itemID] = { s = vendor sell price, r = required level, c = class, u = subclass, q, st = stack size, b = binding, t }, … },  -- max 20 000
  merchants = { [npcID] = { name, at, faction, items = { { i, n = stack, p = price in copper, a = available, f = Favor }, … } }, … },  -- max 300
  trainers = { [profession] = { at, lines = { [name] = { s = skill asked, c = price in copper, i = item made, lv = level asked, t = <unix> }, … } }, … },
  places = { ["npc:<id>" | "mail:<map>:<x>:<y>"] = { k = "trainer"|"merchant"|"auction"|"bank"|"mail", n = name, id = npcID, map = uiMapID, x, y (0–100), z = zone, f = faction, h = house (auction), at }, … },  -- max 400
  mapArt = { [uiMapID] = { n = name, w, h, tw, th = tile size, f = { texture file, … }, o = { [first file] = { w, h, x, y, f = { … } } },
               p = parent map, ty = map kind (1 world, 2 continent, 3 zone), lv = { min level, max level },
               fp = { { flight point, x, y, faction }, … }, de = { { dungeon entrance, x, y }, … }, t }, … },  -- max 300 maps
  effects = { [recipeID] = { name, prof, r = { { itemID, qty }, … } } },  -- recipes that make no item (enchantments), max 600
  scan  = { at, market, listings, items = { [itemID] = { min, qty, auctions, mv, { p1, q1, … p5, q5 } }, … } },  -- the newest full scan
  scans = { [market] = { … the same … }, … },  -- the last scan of every other house, a week at most
  history = { [market] = { day, hours = { [day] = hours of scan pairs }, items = { [itemID] = "day:mv:min:qty:gone;…" } }, … },  -- 8 days
  depositRate = { faction = 0.6, neutral = 3.0 },  -- the deposit the game asked for a 24 h post, over what a merchant pays for the units
  depositRates = { faction = { r2, r8, r24 }, neutral = { … } },  -- the same for each length
  under = { [market] = { [itemID] = "pairs:falls" } },  -- scans of a house close together, and how often the lowest price of the items you sell or make fell between them; 300 items
  purchases = { log = { { at, c = guid, i, n, s = copper, v = merchant, h = "f"|"n" (house), k = advice number }, … } },
  produced = { { t = batch start, at, c = guid, s = spell, n = crafts, k = advice number }, … },
  noNames = true,  -- the names older versions kept with invoices are gone
}
```

- **Variants**: key `b:<sorted bonus ids>` taken from the item link, the same key the engine uses for Blizzard auctions. Base market prices are never applied to variants.
- **Invoices**: the time is estimated from the days left before the mail expires (30 days) and rounded to the hour, so that the same invoice read again gets the same key (deduplicated both in the addon and in the database). The key is `kind|item|n|amount||hour#copy`: the empty slot once held the buyer's or seller's name. Versions before 0.7 kept it; the first start after the update removes it from every invoice and its id (copies of one key numbered again), and the app keys its own records the same way, so nothing is counted twice.
- **Your auctions' outcomes**: an outcome that does not name its auction (an invoice, a letter, a message) goes to the auction of that item it fits: for a sale, one running when it sold (the same units and unit price first); for an expiry, the one whose time ran out last before the letter. The app does the same for what the addon could not place, and never counts the "probably sold" estimate from the prices as an outcome.

## Data from the app (`Data/AppData.lua`)

Generated by the app (*Export to the addon*) and loaded at login or on `/reload`. It contains only literals, with every string escaped.

```lua
AzerothCapitalAppData = {
  version = 3, generated = <unix>, basis = <unix>, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
  prices   = { [itemID] = { minBuyout, marketValue, soldPerDay×10 (-1 if unknown) }, … },  -- max 20 000 items
  usual    = { [itemID] = what it usually sold for at this house over the past week, … },  -- no sale is expected above 1.5 times it
  shopping = { { i, n, cost, max = maximum unit price, vendor, name }, … },
  deals    = { { i, n, max, sell = expected resale price, name }, … },
  posts    = { { i, n, min, normal, max, k, name }, … },
  crafts   = { { spell, n, profit, k, name }, … },
  sell     = { [itemID] = { d = hours (2, 8, 24), p = tenths the lot sells out, t = hours it takes, q = lot, u = hours between undercuts, s = "within_day"|"two_or_three"|"slow" }, … },
  sessions = 1,  -- times a day you list (measured by the addon over a week, or as chosen in the app's Settings)
  routes   = { { zone, map, points = { { x, y, name }, … } }, … },
  notices  = { { kind = "undercut", i = itemID, text }, … },
  -- k: the number of the app's advice each line is; the addon writes it
  -- beside what it does from the line (purchase, craft, post).
  chars    = { [guid] = { shopping, posts, crafts, …,                -- lists by character
               carry = { { i, n, max, sell, at = house to buy at, to = house to sell at, p = profit, d = days, name }, … },
               -- today's plan (crafts, bargains, trades, sales from stock) as one
               -- number, copper: the median and band P10-P90 only when the app has
               -- measured its ranges on this house (ev = "market"); otherwise the
               -- mean alone, shown as having no range (ev = "first_estimate",
               -- "cannot_estimate" or "not_measured"); lines = 0: nothing to do
               today = { mean, ev, n = cases behind the band, lines, p10, p50, p90, loss = tenths it loses } } },
  -- the stock for the next weekly reset (left out when there is nothing to
  -- prepare): when (short, UTC), the head line, that it is not today's
  -- number, the whole stock's fall-back risk, what the raids' study measured;
  -- a row per product: i, spell (0: only to sell), n = units to make,
  -- h = units held (on auction too), lots, name, why, risk
  reset    = { when, head, note, risk, ctx, lines = { { i, spell, n, h, lots, name, why, risk }, … } },
}
```

API for other addons: `AzerothCapitalAPI.GetPrice(itemID)` → `minBuyout, marketValue, soldPerDay` in copper (`nil` if unknown).

## Tests

```bash
cd addon/tests && lua5.1 test_addon.lua && lua5.1 test_auction.lua && lua5.1 test_guard.lua && lua5.1 test_crafting.lua && lua5.1 test_recipes.lua && lua5.1 test_leveling.lua && lua5.1 test_planner.lua && lua5.1 test_security.lua && lua5.1 test_maps.lua && lua5.1 test_windows.lua
```

The suite simulates the client APIs (bags, bank, professions, mail, auctions, map, tooltips, TomTom, and auction house search, purchase, posting and cancelling) and checks about 710 behaviours. The simulator fails any restricted call made outside a click, as well as a second call within the same click. It also writes `out/AzerothCapital.lua` in the game's format; that file must match `fixtures/addon_harness_output.lua`, which the Rust engine reads in its tests. `test_appdata.lua` loads an `AppData.lua` generated by the engine into an empty Lua environment.

## Blizzard policy

The addon is free, with its source code visible, and has no ads or donation requests in game. It automates nothing: every auction action is your click, one per click, and no loop or timer runs restricted actions. Searches and scans, which the game does not restrict, are the only things it starts by itself. It has no fast-buy or sniper feature, shares no data with other players, and needs no account.
