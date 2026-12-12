# "Azeroth Capital" addon for WoW Forever

Interface **16001** (client 1.60.x, "Camelot" project). Lua 5.1. No required dependencies; **TomTom** is optional.

The addon works **inside the game's own windows**: no window of its own opens by itself. What to do with an item is the first line of its tooltip, the profession window shows each recipe's profit and writes the plan's quantity in its own box, the auction house gets the shopping list over its search and the right price already written when you sell. Every purchase, post, cancel and craft is your click on the game's own button. The addon's panels (the Next step card, the Auction and Profession panels, the terminal) are still there, off by default, a click away.

## Installation

- **From CurseForge**: [curseforge.com/wow/addons/azeroth-capital](https://www.curseforge.com/wow/addons/azeroth-capital). Each release is uploaded there too.
- **From the app**: Settings → World of Warcraft → *Install / update the addon*.
- **Manually**: copy `addon/AzerothCapital` into `World of Warcraft/_forever_/Interface/AddOns/`, or use `scripts/install-addon.sh "/Applications/World of Warcraft/_forever_"`.
- In game: character screen → AddOns → enable "Azeroth Capital".

## In the game's own windows

What you see, where, and what you do:

| Where | What you see | You |
|---|---|---|
| **An item's tooltip** (bags, auction house, loot, links) | First, what to do with the item, in plain words with the number: *Buy 60 · for 20 Elixir of Greater Firepower (also needs 20 Crystal Vial from a merchant and 60 Fire Oil)*, *Craft 5 · +60s*, *Sell at 54c (sells within the day)*, *Keep it: …*, *To a merchant: 3s* (also: a bargain, a trade between houses, a recipe worth learning, a piece of gear for you). What your own path to 300 still needs is never to sell: *Keep it: your Alchemy path uses it (42)* (*Tienilo: serve per salire di Alchimia (42)*) on a material of its steps ahead (one you do not hold: *Your Alchemy path uses it (172)*), *Learn it: your Alchemy path uses it from 90* (*Imparala: il percorso di Alchimia la usa da 90*) on the item that teaches a recipe it learns; an item that teaches a recipe of one of your professions you do not know yet is not offered for sale either. A reagent of the plan you hold says what it is for and what the set still lacks (*You have 60 · for 20 Elixir of X: still missing 20 Crystal Vial and 60 Fire Oil*); one whose set cannot be completed now says not to buy it and why. Under a planned craft, one short line on how long its batch takes to sell behind the units already on sale (*sells in ~2 days: 319 on sale, 198 a day*, amber beyond a day; the app's figures: the units at or near the price counted, yours among them, and the sales a day). For an item you hold that was bought, a line on what the units cost beside what one nets today (*Paid 14s each · today they net 13s: -1g in all*; it only informs, what was paid is sunk). Then at most two lines: the price (and the market value) and the sales a day with where they come from. Everything else (a coming event, the references and the data's source, the gear's points and stats, a recipe's figures, the plan's band) only while **Shift** is held; the first line says *Shift: details* (*Maiusc: dettagli*) when there is more. | read it |
| **The profession window** | On each row of the game's recipe list, a short label on the right: the profit of one craft (*+12s* green when it pays, *-1s 16c* grey otherwise, *(merchant)* when a merchant pays more for the product than the auction house nets, nothing when a price is unknown), *plan ×5* (*piano ×5*) on the plan's recipes (the crafts left), *to level · 1s 16c a point* on the path's next recipe (the net cost of a skill point, never a bare negative number) and *to level · learn* while that recipe is still to learn, *Tool* on a profession tool's recipe (one word, so that the end of the rods' names shows), and *needs Runed Silver Rod* on a recipe that asks for a tool you do not hold. Picking a planned recipe **writes the plan's count in the game's own quantity box** (as many as the bags allow; the path's next recipe gets the crafts its stretch takes); the game resets the box when it checks the recipe again, and the count goes back in, unless you typed a number of your own or a batch is under way. The recipe's name is cut short when the label and the game's count after it would not fit beside it. The recipe's pane gets a few lines at its foot, above the game's *track recipe* box (its top holds the recipe's name and what it requires): *Plan: 5 · earns about 60s*; one craft's three facts, which add up (*Cost 3s 21c · fetches 2s 5c (merchant) · -1s 16c a craft*); for a tool *Tool: it stays in your bags, serves 12 recipes (…). Cost 28s 90c* or *You have it already*; on the path's recipe *To level: 10 crafts, up to 100 · about 1s 16c a point, 11s 60c in all* (*Per salire: 10 creazioni, fino a 100 · …*), then *90 to 150 needs about 1g 61s; you have 1s 71c.* (*Da 90 a 150 servono circa 1g 61s; hai 1s 71c.*); with **Shift**, in two lines, what else the path weighed for the stretch and what it could not use (*Alternatives considered: Coarse Thread +3s, 4 more crafts. Not usable here: Salted Hide (no price for Salt).*); when the path's next recipe is still to learn (after a rank at the trainer, say), on whatever recipe is picked and from the Next step key: *To level: first learn Enchanted Thorium Bar at the trainer (from skill 250, to be confirmed), then 10 crafts to 260.* (*Per salire: prima impara … dall'istruttore (…), poi 10 creazioni fino a 260.*), and the key picks it in the list when the window lists it; and, when the gold less the reserve does not pay what one craft lacks, *Not enough capital: sell first 7 Greater Magic Wand (about 14s 35c from a merchant, 12s 22c at auction)* in place of a count. | press the game's **Create** |
| **A profession trainer's window** | On each line, bottom right: the profit of one craft with where it sells, or for a recipe that makes no item (an enchantment) what its materials cost (*materials 3s*), and *on the path* when the path to 300 uses it. Its tooltip, under the game's: one craft's three facts (*Cost 3s 21c · fetches 2s 5c (merchant) · -1s 16c a craft*) or *Materials: 3s a craft*, then each material with what it costs; where the path uses it (*On your path: 25 crafts from 100 to 125 · about 1s 16c a point*), or for a recipe that earns how many crafts pay for learning it, or that it loses on every craft; and a tool it asks for that you lack. A line is known once the profession window has listed its recipe (learned or not). | press the game's **Train** |
| **The auction house, buying** | A slim strip of chips along the top of the window, on the buy pages: the shopping list's lines still to buy (*Earthroot ×20 max 15s · to earn*: the plan's, the path's, bargains, trades to carry; with Auctionator its list stays as it is and the strip is there too). Each line ends with what it is for, a short coloured tag: *to earn* (*per guadagnare*, green: the plan), *to level* (*per salire*, gold: the path to 300), *bargain* (*occasione*, blue), *disenchant* (*disincanto*, teal: gear to buy and disenchant, see [Disenchanting](#disenchanting)), *between houses* (*tra case*, violet: to sell at the other auction house), *for the reset* (*per il reset*, orange: the stock for the weekly reset); the buy page's line and the Auction panel's rows carry the same tag. **The plan's lines come by complete sets** (see below), a craft's reagents together, in the plan's order; a planned craft that cannot be completed offers none of its reagents, and the strip says why in one line (*Elixir of X: no Fire Oil within the most to pay — do not buy the rest*, *…: your gold does not pay all the materials of one craft*; in Italian *nessuno vende Fire Oil sotto il prezzo massimo*, *l'oro non basta per tutti i materiali di una creazione*). A chip's tooltip names the craft and the rest of its set. A click runs the game's own search; on the game's commodity buy page the **quantity box gets what is left to buy** (no more than is on sale within the ceiling, once the search is in) and the most to pay shows under the game's unit price with the craft, the tag and the rest of the set (*Most to pay 1s 10c · 60 for 20 Elixir of Greater Firepower · to earn (also needs …)*, in Italian *Prezzo massimo 1s 10c · …*, red when the game's price is over it). After a purchase the rest goes back in the box. A line bought in full leaves the strip; purchases from any window count. | press the game's **Buy** |
| **The auction house, selling** | Put an item in the game's sell window (right-click it in the bags, or drag it): **the price is written for you** (the seller's guard's: one copper under the first real price on sale, bait skipped, inside the plan's band) with the length the duration advice picks, and one line under the Post button says why: *Right price · earns 3g 20s*, *Careful: under your cost (54c)*, *the competition sells under your cost; at this price better wait*, or the bait warning. When the window's own search comes back the price follows it, unless you typed another. Hover the line for every reason; when it offers a better price (*Click: use 59c*), a click puts it in. | press the game's **Post** |
| **The bags, at the auction house** | A small gold corner on the slots holding what the plan or the stock for the reset says to sell today (without the app: what pays more at auction than at a merchant, never what your path to 300 still needs nor a recipe of yours not known yet). | right-click: the game's sell window |
| **The auction house's Auctions tab** | Your undercut auctions get a small red label with the price under yours (*undercut at 12s*; in Italian *c'è chi vende a 12s*, since the Italian client's *superata* means outbid). Opening the tab searches your auctions quietly (searching needs no click). | the game's **Cancel** |
| **A merchant's window** | Each item of the merchant's page that sells at auction for more than it costs gets a short label on its button, the profit of a unit: *+42s 61c at auction* (*+42s 61c all'asta*); its tooltip one line: *Resell it at auction: +42s 61c net each, about 8 sell a day, 3 left · buy 2* (*Rivendilo all'asta: +42s 61c netti l'uno, se ne vendono circa 8 al giorno, ne ha ancora 3 · compra 2*). The auction side is the addon's one valuation (the app's price, else your last scan of this house, with its sales a day), less the house's cut and the deposits expected to be lost; the merchant's side its price a unit (a stack's price over its units, rounded up); at least the bargains' least profit a unit. How many to buy: a quarter of a day's sales, as a bargain, never more than the merchant has left. The app's `resales` give the figures for the items they name at that merchant. Gold prices only (no Merchant's Favor or other currency); an item whose sales a day are unknown gets nothing (nothing is guessed). The labels follow the pages, hide on the buyback tab and when the window closes. | buy it with the game's own click |
| **Login** | One chat line with today's plan: *Azeroth Capital: today buy 6 materials, craft 5 Elixir, sell 4 items. Expected profit about 38g. Click the minimap button: the next step.* (in Italian *oggi compra 6 materiali, crea 5 Elixir, vendi 4 oggetti. Guadagno previsto circa 38 g. Clic sul pulsante della minimappa: il prossimo passo.*; the last sentence only while the button is shown). The undercut auctions the app found close the same line (*2 auctions of yours are undercut, according to the app: …*; in Italian *2 tue aste hanno qualcuno sotto di te*) and show in the middle of the screen, with a sound. Nothing to do: no line. The first time, with no prices yet: *first time? Open the auction house: I read all its prices in a few seconds. Then every item's tooltip tells you what to do with it.* (*prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi. Poi il tooltip di ogni oggetto ti dice cosa farne.*) When the desktop app found a newer version of itself at launch, one more line: *Azeroth Capital 0.9.2 is out (you have 0.9.1): update it from the app.* (the addon cannot reach the internet; the app tells it). | |
| **A crafted product's tooltip** | What one unit fetches at auction (after the cut and the deposits expected to be lost) and from a merchant, the better one first: *Fetches 2s 5c from a merchant · 1s 75c at auction*. | read it |
| **The minimap button** | Its tooltip lists the same steps and where each is done (*Buy 6 materials · auction house, list over the search*, *Craft 5 Elixir · Alchemy, quantity written*, *Sell 4 items · auction house, gold corner in the bags*), the day's number as *Expected profit about 38g*, the first time the same words as the first login, a newer version of the app when there is one, and what the clicks do: **click**, the Next step card; **right click**, the terminal. | |
| **The Next step key** (when bound) | It acts on the game's windows: at the auction house it writes the buy page's quantity, else searches the next chip (complete sets only, a craft's reagents one after the other; with none, it says why the plan's crafts wait), else puts the next thing to sell in the game's sell window (priced), else opens the Auctions tab for undercuts; at a profession window it picks the next planned recipe the bags allow (else the path's) in the game's list, count written; at the mailbox and bank it runs the errand, at a merchant one press buys one batch of the plan's reagents (those of the sets that can be completed); anywhere else it says the step in one chat line and sets the way there (TomTom or the map pin). | at the auction house and the profession window it never buys, posts, cancels or crafts: the game's own buttons do |

**Never half a recipe.** The plan's purchases are worked out in the game, live, by complete sets. For each planned craft batch: what one craft takes (the app sends each craft's reagents), times the crafts still to make, less what this character holds (bags, bank, the mailbox as last seen and what was bought at auction since); each missing unit at the cheapest units on sale within its line's ceiling (the game's search when the client holds it, else your last scan of this house, under a day old, else the ceiling itself), or at the merchant's price. A reagent that neither a search nor a recent scan has seen on sale comes first among its craft's purchases and says *search it first: no recent scan says how many there are*: its search then tells how many whole crafts there are before anything else of the set is bought. A batch gets the fewest of: the plan's crafts still to make, the whole sets your gold of the moment pays once the plan's reserve is kept (a share of the gold the plan was made with, a quarter by default, which stays put as you spend), and the sets on sale within the ceilings. Batches are served in the plan's order and share the gold, the bags and the listings; bargains, the path's materials and trades to carry come after, within the gold the sets leave. A plan made with another character's gold buys nothing here. The chips, the buy page, the tooltip, the Next step key, the Auction panel's Buy tab (which checks the sets again with what its searches found, and before each purchase), Auctionator's list, the merchant's reagents, the card and the terminal all read the same quantities. Lines from an older app (without the crafts they serve) are offered one by one as before, within the same gold.

**One valuation, everywhere.** A crafted unit is worth the better of what it nets at auction (today's price less the house's cut, rounded down as the engine takes it, less the deposits expected to be lost on listings that expire; not counted when the app knows the house sells none of it) and what a merchant pays for it. A craft's profit is that times the yield, less its reagents, each at the cheaper of its auction price and a merchant's, or, for the units you hold (bags, bank, mail, purchases on their way), at what selling them would net. The engine (`craft_value`, crafting.rs) and the addon (`C.Worth`, Crafting.lua) write the same rule, checked on the same cases (`fixtures/parity.lua`); the profession row, the pane, the tooltip, the Profit tab, the terminal and the app's pages read it. The production plan still weighs what its products net at auction: it lists them there.

**Capital while levelling.** The path's purchases never spend below the reserve: the plan's (a share of the gold the plan was made with), or, without the app's plan, the addon's own rule, a quarter of the gold the session started with. When the gold less the reserve does not pay what one craft of the path's next step lacks, the path offers no quantity: the pane, the auction house's strip, the Buy tab, the Next step card and the Profession panel say *Not enough capital: sell first …*, naming what you hold that the path or the profession made and where it pays more. A craft whose products are worth less than its reagents counts as levelling cost; the cost of the rest of the rank (*90 to 150: about 1g 61s, you have 1s 71c*) shows before the first purchase.

**Tools.** The profession tools (the five runed enchanting rods, Arclight Spanner, Gyromatic Micro-Adjustor, Philosopher's Stone, Blacksmith Hammer, Mining Pick, Skinning Knife: listed in Crafting.lua as game facts) are made or bought once and kept: their recipe shows no profit but *Tool*, and its pane what the tool serves and what it costs, or that you hold it (bags or bank). Which recipes ask for a tool is read from the profession window (`C_TradeSkillUI.GetRecipeRequirements`, where the client has it) and kept on the recipe's record. When the path's next steps ask for a tool you lack, the path gets a step of its own before them, *Once: Runed Silver Rod · to make · 28s 90c*: counted in the cost to the rank, not in the cost a point; its reagents go on the path's shopping list. When the gold pays it only by going under the reserve, it says what would be left (*with 30s you keep 1s 10c*) and what could be sold first, and you decide.

**The panels, on demand.** The Next step card, the Auction panel, the Profession panel and the terminal stay in the addon. **Options → Azeroth Capital panels** (or `/ac panels`) makes the card, the Auction panel and the Profession panel open by themselves again, as before; at any time the minimap button (click: the card; right click: the terminal) and `/ac` open them. A save from an earlier version gets the panels turned off once, and the first login after says where they went. The mail and bank errands are unchanged: they run by themselves, and their small panel shows only while working or when something is left.

**When a hook cannot attach.** Every hook into a game window follows the frame names and fields of the client's own UI source (`Blizzard_AuctionHouseUI`, `Blizzard_Professions`, the bags' `ContainerFrame`, the merchant's `MerchantFrame` with its `MerchantItem1ItemButton`… and `MerchantFrame_Update`; read from the Forever branch of the game's interface code) and is guarded: if a frame or a field is missing on this client, that part stays off and the rest works. `/ac selftest` lists each one, *In game: …*, as **attached**, **waiting** (the game loads the auction and profession windows the first time they open) or **off**, with what is missing; the app's Settings show the last report. These hooks were built on that source and tested on the addon's simulation of the client; the first visits to the auction house and a profession window with this version are their check on the real client.

## What it records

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
| A while after login (never in combat) | **The game's calendar** for this month and the next two: the holidays, the Darkmoon Faire and the other public world events it lists, with their start and end (see below) |

Data reaches the app **after a reload or logout**: the game decides when to write the files, and reads the app's only when it loads. *Sync with the app* in the terminal (or `/ac sync`) makes it two clicks: the first saves and reloads; once the app has had time to write the new data, the **Next step** card shows *New data from the app* with a **Load** button, the second click. The time of the first click is kept until the sync is over, so the data the app wrote after it counts as new (before, the second click moved that time on and the addon kept asking). A terminal that was open opens again after each reload. If two loads bring nothing new, the card stops offering it and says the app has not written (is it open?).

**Points in the tooltip.** When you hover over a piece of gear (in your bags, in loot, at the auction house, Auctionator results included) and nothing else is to be done with it, the tooltip's first line is *For you: +N points*, that is, how much it is worth compared with the piece you wear in that slot; with Shift held, *For you (role): +N points* and the stats that change. The stat weights and the role come from the app (the **Character** page, where you can change role); without data from the app the line does not appear.

## The terminal

`/ac` (or a key: **Options → Keybindings → AddOns → Azeroth Capital → Open or close the terminal**) opens one window with what the app worked out, so nothing needs the desktop while you play. Escape closes it. The **–** button beside the close button folds it to a small bar with today's number beside the name (the **+** button opens it again; it is remembered), and the addon's options page (the terminal's Options button) sets its size, from 80 to 130 %.

| Tab | What it shows |
|---|---|
| **Today** | the **Next step** guide's step and its button at the top (the same card, the same button: there is one "what now", not two); today's plan as one number with its range ("Today: about 38g (21 to 52)"; "Today: about 38g (no range)" before the app has measured its ranges on this house, or where they failed their test), the gold it spends, the gold this session made; the stock for the next weekly reset (see below); today's bargains with what each earns; what to do with your stock; what to buy at one auction house and sell at another; where each profession's path to 300 stands; the next event |
| **Market** | any item, searched by name or ID (or clicked in another tab): lowest price, market value, sales a day, a week of prices as a chart, the 24-hour and 7-day change, and what your plan, bargains and stock say about it; the market's move today (rising, falling, flat) and its most traded items |
| **Production** | the planned crafts still to make, with their profit; the shopping list by complete sets, each line with the craft it is for, then a line for each craft held back and why (a material clicked is searched at the open auction house); a button per profession of the plan that opens its window |
| **Sell** | what your bags can post, at the app's price and never below its floor; undercut auctions |

**Every row of Today explains and leads.** Hover a row for the sentences behind it, click it to go where it is done: a bargain shows its ceiling and the profit of reselling the lot after the cut (to a merchant: no cut); the stock advice carries the app's reason; a trade between houses says where to buy, up to which price, where to sell and what it should bring; a profession shows the next recipe of its path, or the rank to learn. A row with an item and no action of its own opens the item in *Market*. A planned craft the bags cannot make lists, on its *Production* row, the materials that are short (needed, held, and whether the rest is in the bank, on the shopping list with its ceiling, at a merchant, or why its set waits). A stock row's tooltip and an item's page in *Market* also say what the units held cost beside what one nets today.

**Stock for the reset.** After the plan's rows, *Today* shows the stock the app worked out for the raid week that starts at your region's next weekly reset (titled with its day and hour, UTC): a first row with what it should bring ("About 120g (80 to 160)"; the whole line, that it is not added to today's number, what the stock would bring less if prices went back to before the raids' run-up, and what the raids' study measured since they opened, on hover), then one row per product: the units to make and the name, what you hold (on auction too) and the lots to post, one a day. Hovering a row gives its reason (the week's target, what today's plan already makes of it, the lots and, only when the weekly rhythm passed its test in the app, the day it usually costs most) and its fall-back risk. A craft leads to *Production*, with the buttons that open the profession; a product only to sell is searched at the auction house when it is open, else opened in *Market*. The block is not there when there is nothing to prepare, and the trades between houses move below it; the folded bar is unchanged.

**Without the desktop app** the terminal uses what the addon knows by itself (its scans and their history, your recipes, your bags): *Today* starts with the guide's step (the first time, its three steps to start), the bargains of this house, the recipes worth crafting now, what to sell from your bags and where it pays more (at auction net of the cut, or to a merchant) and what to carry between your house and Blackwater, and each profession's path to 300 as the addon works it out (*Alchemy 62 · Elixir of Wisdom ×40 · 1g 61s*, its tooltip the next step in full), not only its skill; *Production* lists the recipes that pay and, under *To buy*, the auction house's list (the path to 300's purchases, the bargains of your scans) with each line's tag; *Sell* lists the bags at today's prices and, for your auctions, where the game shows who sells below you (the Auctions tab's red label); *Market* draws an item's week, its 24-hour and 7-day change, the market's move and its most traded items from your own scans; the search finds what your bags hold and what your recipes use. An item's page in *Market* also lists its cheapest price levels from your last scan. See [On its own, without the app](#on-its-own-without-the-app).

The footer says how old the app's data is (red after 12 hours) and its source. Without the app it says where the prices come from and, once, the free app's link: *Without the app: prices from your scan just now · Free app (optional): github.com/Natsume911/Azeroth-Capital*; the button beside it is then **Free desktop app** (*App desktop gratuita*): a click shows the link to copy and reloads nothing (see `/ac sync`). Section titles are in capitals with their accents (*PIÙ SCAMBIATI*). The round button with the logo on the minimap's edge opens it too, with a right click (a click opens the Next step card, its tooltip says today's plan; drag it along the edge to move it; the options hide it). The terminal closes when combat starts and opens out of combat (its profession buttons are secure buttons).

## Full auction house scan

It starts by itself a few seconds after you open the auction house when the last scan is over half an hour old, once the searches running at that moment are done (the Auctions tab's quiet check, or the optional Auction panel's, whose status line says it is waiting, then how far the scan has read). The very first scan, with the Auction panel off, says in chat when it starts and when it is done, with what to do next: *reading the auction house's prices (a few seconds, keep the window open)…*, then *prices read: 412 items. Hover over an item: the tooltip says what to do with it. Then open your profession: each recipe shows what it earns.* (*leggo i prezzi della casa d'aste (pochi secondi, tieni aperta la finestra)…*, *prezzi letti: 412 oggetti. Passa il mouse su un oggetto: …*). Later scans say nothing in chat. The options page (or `/ac autoscan`) turns it off. By hand: at the auction house, `/ac scan` (or *Scan the auction house* in the terminal's Market tab) asks the server for every listing of the house you stand at, Blackwater included. The server allows one scan about every 15 minutes; a scan another addon makes is read too. The listings are read in slices, so the game does not stall, and summed up per item: lowest unit price, units and auctions on sale, a market value (the mean of the cheapest 15 % of units) and the five cheapest price levels.

Tooltips and the terminal use the scan's prices at once when they are newer than the app's data for that house (the tooltip says *scan 5 min ago*, or *scan just now*: *scansione di adesso*). The last scan of each house is kept for a week, so Blackwater's does not replace your faction's: prices are those of the house you stand at (or belong to). At the next save the app imports the last scan of every house as prices of that house, keeping the sales a day it already knew.

A watchdog gives up a scan that hears nothing for a minute (no answer, or a read that broke half-way); it looks again every minute while a scan runs, and before any new one.

## On its own, without the app

The addon keeps, for each house it scans, a record a day of every item: its market value, lowest price, units on sale and the units that went between two scans of that house a few hours apart (six at most). From that week:

- **Usual price**: the median of the item's daily market values, once there are three days of them. The seller's guard holds a post's price to one and a half times it, as it does with the app's.
- **Sales a day (estimate)**: the units that went from the cheapest prices between two close scans, net of the ones newly listed there, over the hours those pairs cover (four hours at least). A seller who takes units down and lists them again cheaper moves nothing. Units listed and bought between two scans are not seen, so the figure leans low; the tooltip says *estimate from your scans, N h*.
- **Deposits lost**: a 24-hour auction that expires keeps its deposit. Every profit the addon works out (recipes, bargains, trades) takes off the deposits expected to be lost before the units sell: the deposit times (1 − p) + (1 − p)² + (1 − p)³, where p is the chance one listing sells (sales a day over units on sale plus sales a day; even when unknown), for at most three listings. The deposit rate is the one the game asked the last time you posted for 24 hours at that kind of house, else 60 % (faction) or 300 % (Blackwater, still to be confirmed in game) of what a merchant pays.
- **Bargains** (the chips over the auction house's search, the tooltip, the terminal, the optional Buy tab and Next step, Auctionator's *Bargains* list): the app's rule on these figures. An item on sale at least 20 % under the lower of its usual price and today's market value, selling five a day or more, bought up to a quarter of a day's sales within the gold you carry and resold just under that price after the cut.
- **From a merchant to the auction house**: the merchants you have opened (`AzerothCapitalDB.merchants`, what each sells and at what price), seen by your faction, give the goods that sell here for more than they cost, by the same rule as the merchant's labels (above): the terminal's *Today* lists them as *Merchant to auction* rows (*Dal mercante all'asta*: what, the merchant, the profit of a unit) and the guide gets one task with the best (*Buy 2 Formula: … from Merchant (demo) and resell them at auction*, *Compra 2 Formula: … da Mercante (demo) e rivendili all'asta*), whose **Take me there** leads to that merchant. It is never the merchant errand's purchase (the Next step key at a merchant buys the plan's reagents only): you buy at the merchant. Once bought, it is sold like anything else in your bags, at the auction house.
- **Gear to disenchant**: for an enchanter, from the last full scan of this house (an hour old at most), the gear on sale below what disenchanting it gives (see [Disenchanting](#disenchanting)).
- **To carry between houses**: from your house to Blackwater or back, an item whose price here (scan an hour old at most) leaves a 10 % margin after the other house's cut at its usual price there (three days of it, its last scan a day old at most), a tenth of three days of its sales there and 50 silver of profit at least.
- **To sell** (the tooltip's *Sell at…*, the price written in the game's sell window, the optional Sell tab): what your bags hold that pays more at auction than at a merchant, at today's price, never below a floor (what a merchant pays after the cut, and four fifths of the usual price) nor above one and a half times the usual price, no more than a day's sales when known. Never what your professions still need: the materials of the steps of your path to 300 still ahead (its shopping, `Leveling.lua`), the item that teaches a recipe the path learns, an item that teaches a recipe of one of your professions you do not know yet. The tooltip, the posts, the terminal's stock and the bag corners all leave them out.
- **Next step**: prices to read, bargains and what to carry (to buy), mail, the best recipe your bags allow (a day's sales at most), what to sell.

What only the app can add: sales measured for the whole region and hourly from Blizzard's data while you are not playing, alerts on your phone or Discord, the plan across all your characters and the history of months. An addon cannot reach the internet nor run while the game is closed.

**Said once, with the link.** What needs the free desktop app says so once, with its link (`github.com/Natsume911/Azeroth-Capital`, shown to copy where the game allows it) and what to do in game instead: `/ac sync`, `/ac notices` (the Auctions tab's red label instead), `/ac recipes` (a recipe's tooltip instead), `/ac shop` with nothing to buy (the profession window's path instead), `/ac route`, the bank errand (its option's line), the first-run card's third line, the terminal's footer. Everything else falls back to the addon's own data without naming the app: tooltips, the seller's guard, the profession window's labels, pane and quantity, the trainer, the path, the bag corners, the strip, the terminal's Today, Market and Sell, `/ac price` (*prezzo dalla tua scansione*), `/ac status` (*App: not connected (optional)*).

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

`/ac recipes` lists in chat the recipes on sale worth buying now for this character: of a profession it has at the skill needed, not known yet, paying for themselves within a month at the cheapest auction, the quickest first. It needs the app's catalogue; without it, it says so once, with the link, and points to the recipe's tooltip. In Italian a craft is a *creazione* (*Profitto a creazione*, *si ripaga in 42 creazioni*).

## Disenchanting

On the tooltip of a piece of gear that can be disenchanted (a green, blue or epic armor or weapon), one line says what to do with it and the numbers it rests on, the better first. It is the one verdict for the piece: by one valuation, no second figure elsewhere in the tooltip.

| Left | Right |
|---|---|
| *Disenchant it* | for a character whose Enchanting is high enough: *Disenchant ~94s (estimate) · merchant 86s · auction ~82s 78c net* |
| *Sell it to a merchant* / *Put it up for auction* | the options, the merchant's or the auction's first. For a character who cannot disenchant it (no Enchanting, or not enough) the verdict is the better of a merchant and the auction house, and only those two show: *Merchant 86s · auction ~82s 78c net*; what disenchanting would give is said only under Shift: *An enchanter would get ~94s from it* (*Un incantatore ne ricaverebbe ~94s*) |
| *They are even* | two options are worth the same |
| *Auction price unknown: open the auction house* | a price it needs is missing (*auction: no price*, *disenchant: a price is missing*): no word is guessed (*Prezzo all'asta sconosciuto: apri la casa d'aste*) |
| *No known price* | bound (or the house sells none) and no merchant price |

- **Disenchant** is the expected value of one: each possible result (dust, essence, shard, crystal) at what it nets at this house after the cut, or a merchant's price when more, times its chance and its average quantity. The chances and quantities are the classic-era game's disenchanting rules by quality, item level band and armor or weapon, used as an estimate (WoW Forever may differ). **Merchant** is what a merchant pays; **auction** what it nets at today's price after the cut and the deposits expected to be lost (the valuation of a craft's product); none for an item with a random suffix, whose other suffixes are no reference.
- Under **Shift**: each result with its chance, quantity and value a unit, the Enchanting skill it needs beside yours, and how many of your own disenchants of that band were recorded.
- **At the auction house**, the tooltip of a listing adds *Buying it to disenchant: loses 24s (-20%)* (or *earns +14s (+18%)*), at the listing's price.
- **Buying gear to disenchant.** For a character whose Enchanting is high enough for the item (and only for one), gear on sale below what disenchanting it gives on average joins the bargains. Without the app, from your last full scan of this house: every armor or weapon the client can describe (one it has not loaded yet is skipped, never asked for), its expected value (the estimate, or from 20 of your own disenchants of its band their average); the most to pay is the lower of that value less the bargains' least profit and a fifth under it (the bargains' discount); the units on sale within it, no more than the player's share of a day's sales of each result (a quarter, at least one unit: the result that sells least binds; a result nobody is known to buy lists nothing), less what you bought since the scan, within your gold. Worked out once a scan. With the app: its bargains marked `de`. They show on the auction house's strip with their own tag, *disenchant* (*disincanto*, teal); in the terminal's *Today* as *To disenchant* rows (*Da disincantare*: the item, the most to pay, *avg +56s* / *in media +56s*), whose tooltip says what one gives *on average* (*in media*, and *observed over 34* / *osservato su 34* from 20 of your own); in the tooltip *Buy up to 3, max 75s 20c (to disenchant)*; in the guide *Buy 3 items to disenchant at the auction house* (*Compra 3 oggetti da disincantare all'asta*), and once they are in your bags *Disenchant 3 items* (*Disincanta 3 oggetti*). What was bought as such a line is never offered for sale afterwards (no *Sell at…*, not on the Sell list, no gold corner): its word is the disenchant line's. Buying and the cast stay yours.
- **On an essence**: *3 Lesser are worth more than 1 Greater: convert it before selling (+30s a conversion)*, or *1 Greater is worth more than 3 Lesser: convert them before selling*, when converting first (a right-click in the bags) fetches more, each side net of the cut.
- **Observed results.** When you disenchant (the game's Disenchant spell, the item it locks in your bags during the cast, then the loot window), the addon records the item, its quality, its band and what came out in `AzerothCapitalDB.disenchants`. Once a band has 20 disenchants, their average at today's prices shows beside the estimate: *Disenchant ~94s (estimate; 76s observed over 20)*. The record stays on your computer; nothing is sent anywhere. A client without the functions it reads turns it off, and `/ac selftest` says why.

The engine has the same rules and valuation (the app's item page shows them as its *Disenchant* panel); the cases in `fixtures/parity.lua` keep the two alike. Disenchanting stays your own cast.

## Seller's guard

The game's sell window fills in the lowest price on sale by itself. One unit listed at half price is then enough to make the next seller post a whole stack at that price, and whoever listed it buys the stack back. The guard works in the game's own sell window: when an item goes in, it **writes its price there** (one copper under the first real price on sale, bait skipped, never above the plan's maximum nor under its floor, whole silver where the client takes no copper) and the length the rule below picks, and keeps **one line under the Post button** while you sell: *Right price · earns 3g 20s* when nothing is wrong, else the first thing that is. It reads the price in the window (yours or the one it wrote):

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

On hover, every reason, the net per unit after the cut (5 %, or 15 % at Blackwater) and the deposit, and what it compared with. When it has a better price to offer (just under the first real level, never under your floor), the line ends with *Click: use 59c* and a click puts it in the price field; posting stays your click on the game's own button, and the guard never posts, buys or cancels.

It compares with the search the sell window just made (the live book), else the price levels of your last scan of this house (up to two hours old), else the app's prices for this house, and says which under the advice. Materials need a 10 % gap to count as far below, gear 25 %; gear with a random suffix is not compared with other suffixes. Prices of another house are never a reference.

It stands in the game's two sell frames (commodities and items) and, when Auctionator is installed, beside its selling tab as a small box with a *Use* button (drag it to move it). A post from any other window at a bait price or below the merchant's is said on screen right after. The optional Auction panel's Sell tab applies the same reading: it prices under the first real level and says which units it skipped. Nothing here needs the desktop app. `/ac guard` turns it, and the written price, off and on; `/ac selftest` lists the windows it found.

## Next step: the guide (optional panel)

One of the optional panels: off by default (the login line, the minimap button's tooltip and the game's windows carry the day), it opens with a click on the minimap button or `/ac hud`, and by itself at login with the panels on. **Next step** (*Prossimo passo*) says what to do now and does it. It is a small card (top right, drag it where you like):

- **The step, in plain words, on one line**: *Buy 6 materials at the auction house*. Under it, at most three short lines of what comes after.
- **One big button that does the step.** Where the step happens, the action itself: *Buy 30*, *Craft 5*, *Post at 54c*, *Cancel auction*, *Collect*, *Take from the bank*. Elsewhere, **Take me there**: a TomTom waypoint (or the game's map pin) to the nearest place you have used of that kind (the auction house whose prices the app sent first; for merchant reagents, a merchant you met who sells them; for a rank, the trainer of your faction). For a craft away from the profession window, **Open Alchemy**: a secure button that opens the profession, as the terminal's Production buttons do (it leaves the card when combat starts and comes back after it).
- **New data from the app** is a step of its own, with **Load**.
- **Nothing left**: *All done for today*, with the gold the session made.
- At the bottom, the **key** that does the same as the button, or a small **Choose a key** button: it waits for the next key you press (with Shift, Ctrl or Alt if held) and binds the Next step to it, saved with the game's key bindings; Escape cancels. Choosing another key frees the first; the card says what the key did before. Out of combat only. The Keybindings menu is never needed.

The order of the steps: new data from the app; the auction mail, when you stand at a mailbox; **buy** (the plan's materials, and the path to 300's when the path is what is left); merchant reagents; gear to buy and disenchant (an enchanter's); the best of what a merchant sells for less than the auction house nets (at that merchant the step has no button: the labels on its goods say what to buy); the bank (what the plan still needs, what is to be sold now); the mail, away from a mailbox; **craft** (the plan's batches, then the stock for the reset's, then the path's current stretch); what was bought to disenchant (*Disenchant 3 items*: your cast, no button); **sell** (the plan's products in your bags, the stock for the reset's lot of today); undercut auctions (until the Undercut tab has checked them); all done. At a place with something to do there, that is the step. At the auction house the card follows the Auction panel: what it is searching, the purchase, the post or the cancel of its big button, on to the next tab.

**The first time** (no prices yet, no app data) the card has three steps with ticks (the game's ready-check icon): *Open the auction house: I read all its prices in a few seconds*, *Choose a key for the Next step (optional)*, *Free desktop app (optional): github.com/Natsume911/Azeroth-Capital*, with a small *Copy the free app's link* button that shows it selected, to copy. It goes away once prices exist.

It also says what an errand just did (*Auction mail collected (+12g). 1 letter from players left to you.*), when the app's data is over 12 hours old, and when a sync is over (or that the app wrote nothing, with its link when no data of it was ever loaded).

Closing it is remembered; a click on the minimap button brings it back (no command needed). It follows bags, money, mail and the game's windows as they change.

**The key and the button are one action** while the card is open (with it closed and the panels off, the key works on the game's windows instead: see [In the game's own windows](#in-the-games-own-windows)). Each press does one thing, where you are:

| Where | One press |
|---|---|
| Auction house | the Auction panel's next action: a whole line bought (a commodity line is one purchase however many units), confirmed, a product posted, an auction cancelled, on to the next tab |
| Profession window | the plan's next batch the bags allow (*Craft 45*: the game makes all of them), then the stock for the reset's, then the path's current stretch |
| Mailbox | collect the auction mail (when it was not collected by itself) |
| Merchant | buy the plan's merchant reagents |
| Bank | take what the plan needs out |
| Anywhere else | the card's button: the way there, or the new data loaded. With the card closed, the first press shows it |

The key cannot open a profession (the game allows that only to a secure button): there it shows the card, whose button does. For a macro: `/click AzerothCapitalNextButton`. Blizzard's rules allow an addon to buy, post, cancel or craft only on a key press or click of yours, one action each: the key never runs on its own, and does nothing in combat.

## Auction house panel (optional)

One of the optional panels. With the panels on (**Options → Azeroth Capital panels**, or `/ac panels`), when you open the auction house the **Auction panel** (*Pannello asta*) appears to the right of the window, with three tabs, and runs itself as far as the game allows (the same lists the chips, the written prices and the gold corners carry in the game's window when it is off):

- It opens on the **first tab with something to do**, in the order Buy, Sell, Undercut: lines still to buy (the plan's, the path's, bargains), products in your bags to post, your own auctions to check. It never opens on an empty Undercut tab: with nothing to do it says *Nothing to do here*.
- It **searches the whole tab by itself**: every line of Buy (then the products of the planned crafts, for the margins), each product's lowest price on Sell, every auction of yours on Undercut. The searches wait when the server is busy and go on by themselves; the full scan waits for them.
- When a tab's work is done, it **moves on to the next tab with work** and searches it, saying in a grey line how the last one ended (*Buy: 1 line with no good offer today*). The big button and the Next step key do the next action across Buy → Sell → Undercut; on a tab with nothing left the button reads *Next: Sell*.
- *Search again* searches the tab's lines anew.

Every game action (buying, posting, cancelling) stays **your click**, one each, as the game requires (`PlaceBid`, `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`, `PostItem`, `PostCommodity`, `CancelAuction` are restricted to hardware events). Searches are not.

| Tab | What it does |
|---|---|
| **Buy** | The plan's shopping list by complete sets (excluding vendor reagents; a craft's reagents together, each row saying the craft it is for), the path's shopping and the app's bargains, searched by themselves: the plan's sets first, in their order, then what can be bought within its ceiling. Once searched, and again before each purchase, the sets are worked out with what the searches found: a row whose craft can no longer be completed (a reagent gone from under its ceiling, the gold, a craft at a loss now) is held back, marked *set incomplete*, and the status line says why. *Buy N* → the game reports the final price → *Confirm purchase* only if it stays within the **maximum price** computed by the app (+10 % over the planned cost; for bargains, the minimum discount you set). If the price rises above it, the purchase is cancelled. A **session spending limit** (the sum of the maximums) blocks any purchase beyond what was planned. |
| **Sell** | Items in your bags that the app suggests selling (never reagents the plan will use; quantity capped at about a day and a half of sales, so you do not lose deposits), and today's lot of the stock for the reset (one a day). Every product's lowest price is searched by itself: those to post first, those whose competition is under your floor at the end. Price: one copper below the cheapest competitor, never below the **minimum** nor above the **maximum**. Shows the deposit; selectable duration (2, 8, 24 h). If the game asks for confirmation, *Confirm post* appears. |
| **Undercut** | Every one of your active auctions is checked by itself, and only those with a cheaper competitor stay, largest gap first; *Cancel auction* takes one click per auction. The item comes back by mail (collected by itself at the mailbox) and you post it again from *Sell*. |

### At another house: what to buy there and carry

The lists above are for the house the app's prices are of. At **another house of the same ruleset** (Blackwater with your faction's prices, or the other way round) the **Buy** tab shows what the app's [cross-market plan](CROSS-MARKET.md) says to buy *there* and sell at the other house, each line marked `→ Alliance` (or the house it goes to) with its **price ceiling**; the status line says how much it takes and what it should bring. Nothing else is listed there, and the margins of the plan's crafts are not checked. At your own house such lines (goods to bring to Blackwater) follow the plan's and the bargains. An item of a trade between houses says so in its tooltip: `Blackwater → Alliance | buy up to 45s  sell at 90s`.

### Margins checked before buying

The plan comes from prices an hour old or more; prices at the auction house move within minutes. The Buy tab's own search of every material of the shopping list goes on to the **product of each planned craft**. With both books just read, each craft is priced again: the product at the first real price of its book (bait skipped) less the house's cut, each reagent at the price a meaningful quantity is on sale for right now (a merchant's price for what merchants sell).

- The panel says how many planned crafts still pay.
- A craft that would now lose money is named with its loss per craft, in the panel. Materials needed **only** for such crafts go to the end of the list, marked *not worth it*, and the button only skips them; a material another paying craft needs stays to buy.
- A product whose search gets no answer does not block: after a few seconds the check goes on by itself (or the button, *Go on*) and the margins are worked out from the prices already known.
- **Bargains**: when the price a meaningful quantity sells for has come down to the bargain's ceiling, or the next listing above it nets no more than the ceiling, the line says what it sells at now and is skipped.

Nothing is bought, posted or cancelled by the check: searching is not a restricted action. The same figure marks the plan's rows beside the profession window (*at a loss now*).

### With Auctionator

The shopping chips sit over the game's window whether Auctionator is there or not. With the panels on, the Auction panel opens beside Auctionator's window as well, for selling and undercuts and, unless you choose otherwise, for buying.

- The addon also hands Auctionator the app's lists: in its **Shopping** tab you will find **Azeroth Capital · Shopping** and **Azeroth Capital · Bargains**. The shopping list holds only complete sets, as the chips do; the bargains only what the gold the sets leave pays. Each line is an exact search with the **quantity** you are missing and the app's **maximum price**: Auctionator shows only the listings within that price, and pre-fills the quantity in the purchase window.
- **Buy with Auctionator's list** (options page, off by default): the plan's lines then leave the panel's Buy tab, and the Next step card says *Buy 6 materials with Auctionator's list*.
- The lists are updated at login and when the auction house closes, never while it is open: Auctionator would immediately search a list that has just arrived and drop the search you are running.
- Purchases made with Auctionator, or with the game's own window, go into the addon's log just like those made from the panel. They leave the list on your next visit and the app counts them at the next import.
- Only its public API is used (`Auctionator.API.v1`: `ConvertToSearchString`, `CreateShoppingList`). Every call is guarded: if Auctionator changes, the game does not break and `/ac selftest` reports it.

### Profession panel and recipe profit (optional)

The game's own recipe list carries each recipe's profit, the plan's marks and the plan's count (see [In the game's own windows](#in-the-games-own-windows)). With the panels on, next to the profession window the **Profession panel** (*Pannello professione*) appears too, with three tabs; `/ac craft` shows or hides it.

**Plan**: the crafts from the production plan the app exported for that profession, most profitable first, with how many the reagents in your bags allow. Select a row and press **Craft N**: one click starts a batch. Crafted items are deducted from the plan. The Next step key crafts the plan's batch from either tab.

**Profit**: every recipe you know of the open profession, with its profit per craft at today's prices, the most profitable first (those with a price missing last), and the sales a day when the app knows them. The sum, shown when you hover a row:

- the product at the better of: the price a new post can ask (the first real price of its book, so a bait listing does not count; else the cheapest listing unless it sits far under today's value), less the house's cut and the deposits expected to be lost, times what one craft makes; and what a merchant pays for it (*(merchant)* beside the profit then);
- each reagent at the cheaper of a merchant's price (learned the first time you visit one, or taken from the app's shopping list) and today's value at the auction house; the units you hold at what selling them would net, which the tooltip says;
- a line when selling the reagents as they are would bring more than the product.

Prices come from your last scan when it is newer than the app's data, else from the app, else from Auctionator's own prices when it is installed (no older than two days); the panel says which and how old. Click a row to pick the recipe (the game's window shows it too) and **Craft 1**: one craft per click. Without sales data the panel reminds you to craft a few at a time. This tab needs no desktop app, and the panel opens on it when there is no plan for the profession.

**Level up**: the recipes that still give skill, by what one skill point costs at today's prices, the cheapest first, each in the colour the game's list gives it. For one craft: the reagents, less what the product fetches (the one valuation above), divided by the points the craft is expected to give. An orange recipe gives a point at every craft; the game does not say where in its range a yellow or green recipe stands, so they count as 3 points in 4 crafts and 1 in 4 (marked as estimates). A product the app knows sells none of counts at what a merchant pays (the tooltip shows the auction's figure and the merchant's). A recipe that pays for itself reads *at a profit*. The status line shows your skill and the cheapest point right now, and says when you are at the cap and need the trainer. It tells the next step with the recipes you know; it does not plan the recipes still to learn.

**The path to 300.** *Level up* opens on the whole way from your skill to 300: the desktop app's (or the Windows companion's) when it has sent one, else the addon's own, worked out in the game (below). One row for each stretch (*120–135 Recipe name ×18 · 16s a point*: the skills, the crafts left from where you stand, the net cost of a skill point there; *pays for itself* when it levels at a profit), a row for a tool to make once before the steps that need it, in the colour the recipe has at your skill, and a row for each rank to learn where your skill meets its cap, with where to learn it for your faction. Hover a row for the sum and the sentences behind it; a stretch's last sentence says what else the path weighed for it, with what each would cost more, and the recipes that give points there it could not use, with why (no item that teaches it on sale, a material without a price, the trainer does not teach it, doubtful, a long cooldown; the addon's own path: it does not know where the recipe is learned). The first row switches to the recipes of right now and back. **Shopping** sends what the rest of the path buys at the auction house to the Auction panel's Buy tab (a second click takes it back). When the path is what is left to do (the plan has nothing left to buy or craft, or there is no plan), the path's shopping goes on the Buy tab **by itself** when you open the auction house; taken back by hand, it stays off until you send it again. The crafts shown are averages, short about half the times where the recipe is not orange all the way: the list buys what is enough **19 times in 20** on every stretch and says how many crafts over the average that is (the options page chooses the average, 95 or 99; what is left over can be sold again). The big button crafts **the current stretch in one click**: *Craft all (18)* when the bags hold the materials for it, else *Craft 5 of 18*, as many as they allow (`C_TradeSkillUI.CraftRecipe` takes how many to make, as the plan's batches use it; the game makes them one after the other, and moving or Escape stops it). The Next step key and card do the same.

The app works the path out at your house's prices: it follows each recipe's thresholds (the game's data), takes what you have first, buys a recipe only where it saves more than it costs, and stops where your level does not allow the next rank. Three things in it are not the game's own data, and it says so where they appear: the crafts between yellow and grey are *expected* by the original game's rule (the addon counts your own yellow and green crafts and says how they compare); the skill at which a trainer teaches a recipe is not in the game's files: until a trainer's window says it, the path counts on the recipe from the skill at which it turns yellow, the latest it can be learned (never earlier: a recipe with no orange range, learnable at 250 and yellow at 250, is not scheduled at 240), and says *to be confirmed at the trainer* (*da confermare dall'istruttore*); where ranks are learned is what Forever guides report. What a trainer asks for a rank is in the path once a trainer's window was read; until then the path says it is not counted. A recipe item a merchant the addon saw sells for less than the house asks is bought there, the merchant named with where the addon noted them (and the levels of the zone when they are above yours).

**A recipe you do not know.** Its row reads *learn*, and the status line and the tooltip open with what to do: buy the item that teaches it at the auction house (with today's price) or from a merchant, learn it from the trainer (with the skill and price asked, once a trainer's window said so), or use the item already in your bags. **Shopping** puts those items on the Buy tab too, first, one each with its price ceiling: without them the materials are of no use. Rows name a recipe as your profession window does.

**The path without the desktop app.** With no path from the app, the addon works one out itself, from what the game tells it:

| What | Where it comes from |
|---|---|
| The recipes, with what each takes and makes | the profession window, which lists the ones you have not learned too (enchantments included) |
| The skill at which a recipe turns yellow and grey | the game client's own skill table, shipped with the addon (`SkillData.lua`, 2,500 recipes) |
| How a recipe you do not know is learned | a line of a trainer's window you opened (skill and price), or an item that teaches it seen at a merchant or in your scan (an item that does not say the skill it asks: from where the recipe turns yellow, the app's rule too) |
| Prices | your scan of this auction house, bought up its cheapest price levels (else the app's prices or Auctionator's); merchants you visited |
| Ranks | the same guide the app uses (`RankGuide.lua`); what the trainer asks for one, once its window was read |

It never guesses how a recipe is learned: one it cannot place is left out and counted in the notes (hover the first row), and before you have opened a trainer the notes ask you to. Common merchant goods (thread, vials, flux, spices…) not yet seen at a merchant are counted at four times what a merchant pays for them, and the notes say so. Products are counted at what a merchant pays, never for more than their materials cost: how many sell a day at auction only the desktop app knows, so its path also sells what the market takes. Recipes on a long cooldown are not steps. The path is worked out again when your skill, your scan, the recipes you know or a trainer's lines change. Its shopping reaches the Buy tab with no app, at the house whose prices it was worked out at.

The panel only uses prices from the **same house** you are at: if you exported Alliance data and you are in Booty Bay (Blackwater), it refuses and asks you to export for that house.

### Errands by themselves: mail, bank, merchant

Taking mail, moving bank items and buying from a merchant need no click in the game's rules, so the addon does them when the window opens, each with its option (Esc → Options → AddOns → Azeroth Capital). A small panel beside the game's window shows while the errand works, or when something is left; its button does the same by hand.

- **Mail** (on by default). At the mailbox the auction house's mail is collected by itself: gold, items bought, expired and cancelled auctions (letters the game sends, without cash on delivery). Letters from players are left alone and counted (*1 letter from players left to you*). It reads the invoices first, so the accounting misses nothing. The panel shows only while collecting, or when something is left (bags full: it says so, and its button takes the rest once there is room).
- **Bank** (on by default). At the bank the addon takes out what the plan still needs: the reagents of the crafts **still to make** (counted from what is left of each line, not its whole quantity) and the products the plan or the stock for the reset says to sell now (the post list, today's lot), whole stacks.
- **Merchant**: never by itself, since every purchase is your click. At a merchant who sells the plan's reagents, the panel's button (or the Next step key) buys one batch per click. Merchant purchases do not count against the auction budget.

**Not checked on this client yet.** These calls have not been verified on WoW Forever. Every call is guarded: an errand that errors or does nothing (the letter is still there, the stack did not move, the gold did not change) stops, says so, and leaves its button; from then on that errand waits for the button until its option is turned off and on again. What happened the first time each errand ran, and since, is in the self-test (`/ac selftest`, and the app's Settings): *mail on open: worked the first time, 4 runs, last run ok*.

**Notices**: at login they are part of the day's one chat line. When the app has flagged undercut auctions, the line ends with *3 auctions undercut according to the app: see the auction house's Auctions tab*, and an alert shows in the centre of the screen with a short sound; with nothing else to say, the line is the app's first notice of what probably sold while you were away. The rest is in the terminal's Sell tab (`/ac notices` prints them all).

## Trainers

The game's files do not say at which skill a trainer teaches a recipe; the trainer's window does. When you open a **profession trainer**, the addon notes every line the window lists: its name, the skill it asks, its price and the item it makes (ranks too, with the level they ask; the rank the window offers is noted with the cap it lifts, so the path knows what it costs). It says so once a visit, and only when it learned something new: *Enchanting trainer read: 42 lines. The path to 300 already uses them.* (*Istruttore di Incantamento letto: 42 righe. Il percorso verso 300 ne tiene già conto.*). The addon's own path to 300 uses the trainer's skill and price at once, ranks included; on the desktop app's path, the profession window's lines and a step's tooltip say the trainer's skill and price at once, and the app's sums take them at its next export. It also notes, for the character who opened it, how far the window goes (the highest skill asked by a line that names an item): a recipe of that level the window does not list is not a trainer's to teach, and the path says so instead of guessing (a window lists what that character does not know yet, so it speaks for that character only). The window is only read: nothing is learned or bought, and its filters are left as you set them (lines a filter hides are not read). `/ac selftest` lists what has been read.

## The game's calendar

The app's calendar of events (raid openings, holidays, the Darkmoon Faire) keeps itself up to date from the game: a while after login, and never in combat, the addon reads the **in-game calendar** (`C_Calendar`, the data behind the game's own Calendar window) for this month and the next two, and saves what it lists: each event's title and description in the client's language, its kind and when it starts and ends (converted from the server's time to UTC). The app merges them into its calendar at the next sync: where the game lists an event the calendar file has (the same kind, starting within three days), **the game's dates win** in your region, with the game's title in your language and the file's text and items to watch; an event the file lacks is added as it is. The app's export brings them back here, to the terminal and the tooltips.

- **What is kept**: the game's holidays (Winter Veil, Hallow's End…), the **Darkmoon Faire** (*faire*), raid openings the calendar lists (*raid*, from a title that says raid in the client's language), and the other public events that last half a day or more, such as a battleground weekend (*other*: shown in the app, with no items until one is measured). Shorter entries (a two-hour fishing contest) move no market from one day to the next and are left out. **Never read past their type**: your own events and invitations, guild and community events, and your raid lockouts. At most 60 events; titles cut to 80 characters.
- **Quiet**: no window opens, nothing is printed, no sound plays. The calendar is read month by month and put back on the month it was on; while the game's Calendar window is open nothing is read (the month you look at stays yours) and the reading waits a minute. In combat it waits for the combat to end. It reads again in a long session, every six hours at most. The calendar's filter (*Darkmoon Faire*, *Holidays*) is yours: the addon never changes it, and `/ac selftest` says when it hides the faire or the holidays.
- **Nothing leaves your computer** from here: the events go into the SavedVariables with the rest, and reach the app as today, after a reload or logout.
- A client without the calendar's functions leaves this off; `/ac selftest` lists *Game calendar* with what is missing, and its notes what was read (*game calendar: 4 events in 3 months (faire 1, holiday 1, other 1, raid 1)*).
- **Not checked on this client yet**: the calls follow the client's API documentation (`CalendarDocumentation.lua` of the Forever branch); whether WoW Forever's calendar lists the Darkmoon Faire and the raid openings, and under which titles, the first logins with this version will tell (`/ac selftest`).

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

Every switch of the addon is on one page, with a line that says what it does: **Esc → Options → AddOns → Azeroth Capital**, the terminal's **Options** button, or `/ac options`. Two columns of checkboxes: **Azeroth Capital panels** (off: the card, the Auction and Profession panels open only when asked), *Buy with Auctionator's list* (for the Auction panel), the three errands (*Collect the auction mail*, *Take from the bank*, *Buy reagents from the merchant*), the automatic scan (when the last one is over half an hour old), *What to do in tooltips*, the seller's guard (the written price and its line), the alert sound, the minimap button, the world map's points and node recording. One button chooses how sure the path's shopping list is (the average, 95 or 99 times in 100), three set the terminal's size (80% to 130%), one puts the windows back in their places. A checkbox and its `/ac` command, where it has one, are the same switch.

## Windows

The addon's panels are off by default (see [In the game's own windows](#in-the-games-own-windows)); opened, each is a window you can move: drag it by its title bar (or any empty part) and it stays there, also after a reload. Each panel that opens with a game window (auction house, profession, mail, merchant, bank) closes with it: when the game says the visit is over, when the game's window is no longer on screen, or when you are no longer at that NPC, whichever comes first. `/ac windows` puts every window back where it opens by default. The *Next step* panel and the terminal stay until you close them (`/ac hud`, `/ac`).

## Commands

| Command | Effect |
|---|---|
| `/ac` | the terminal on/off |
| `/ac help` | the main commands, in eight lines |
| `/ac help all` | every command; those that need the app tagged *(app)*, its link once |
| `/ac panels` | the addon's panels open by themselves on/off (off by default: everything is in the game's own windows) |
| `/ac options` | the options page |
| `/ac windows` | puts every window you moved back in its place |
| `/ac level average` · `95` · `99` | how sure the path's shopping list is to be enough for each stretch: the average number of crafts, or what is enough 95 (the default) or 99 times in 100 |
| `/ac sync` | save and reload to exchange data with the app: once to send; the Next step card's **Load** receives. When no data of the app was ever loaded, it reloads nothing: it says where the free app is (the link, shown to copy) and that a second press within two minutes reloads, for an app just installed |
| `/ac scan` | full scan of the auction house you stand at (one about every 15 minutes) |
| `/ac autoscan` | automatic scan when opening the auction house on/off |
| `/ac minimap` | the minimap button on/off |
| `/ac guard` | the seller's guard on/off |
| `/ac recipes` | recipes on sale that pay for themselves soonest, for your professions (app) |
| `/ac status` | what has been recorded and when, data received from the app (*App: not connected (optional)* without it) |
| `/ac price <item, link or ID>` | the item's name, lowest price, market value and sales a day, and where they come from (your scan, the app, Auctionator) |
| `/ac shop` | the plan's shopping by complete sets, each line with the craft it is for and the rest of its set, the crafts held back and why, and the gold behind it (*Gold 100g: 25g stay aside (the reserve), you can spend 75g; the plan uses 40g*). Without the app, the auction house's list (the path's purchases, bargains) with each line's tag |
| `/ac mark NAME [type]` | marks your position, e.g. `/ac mark Peacebloom [herb]` |
| `/ac route [zone]` | shows the app's gathering route: with TomTom every point, otherwise the map pin (app) |
| `/ac route next` / `clear` / `list` | next point, remove, list of routes |
| `/ac go <name\|zone\|bank\|mail\|auction\|merchant\|trainer>` | the way to a place: a TomTom waypoint with its arrow, or the map's pin (`/ac vai` too) |
| `/ac ruleset auto\|normal\|pvp\|rp\|rp-pvp` | forces the ruleset if it is not detected |
| `/ac tooltip` | the tooltip's block (what to do, price, sales a day) on/off |
| `/ac ah` | the Auction panel on/off (turning it on turns the panels on) |
| `/ac notices` | notices from the app's last export (undercut auctions…) (app) |
| `/ac sound` | alert sound on/off |
| `/ac craft` | the Profession panel on/off (turning it on turns the panels on) |
| `/ac hud` | the Next step card on/off (also: a click on the minimap button) |
| `/ac lang it\|en\|auto` | addon language (automatic: the app's if there is one, else the game's) |
| `/ac pins` | points and routes on the game's world map on/off |
| `/ac nodes` | automatic recording of gathering nodes on/off (on by default: herbs, ore and fishing spots are marked on their own as you gather) |
| `/ac selftest` (or `/ac log`) | checks the game functions the addon uses, which hooks into the game's windows attached (or why not), and what the errands did on this client, and opens a window with the report and the errors the addon recorded, to read and copy; after the next sync both also appear in the app's Settings |

Alias: `/azerothcapital`.

## SavedVariables (`AzerothCapitalDB`, schema 2)

File: `_forever_/WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua` (one per game account; the app reads them all).

```lua
AzerothCapitalDB = {
  schema = 2, addon = "0.2.0",
  client = { interface = 16001, build = "1.60.1", locale = "itIT", region = "eu" },
  settings = { ruleset = "auto", tooltip = true, native = 1 (the in-game default applied), panels = nil|true (the panels open by themselves),
               auctionPanel = nil|true|false, alertSound = true, craftPanel = true,
               hud = nil|true|false, auctionatorBuy = nil|true, autoMail = nil|false, autoBank = nil|false },
  sync = { at = <unix: the first click>, loads = n, terminal = tab to open again },  -- while a sync is pending
  auto = { mail|bank|merchant = { first = { at, ok, x = why }, last = { … }, n = runs, off = true when it waits for its button } },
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
      levelBuy = { at, prof, items = { [itemID] = { n, max, name, recipe } }, own, market },  -- the path's shopping on the Buy tab
      levelAuto = false,  -- the path's shopping taken back by hand: not sent by itself
      resetLots = { [itemID] = <UTC day> },  -- the day the stock for the reset's last lot went up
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
  purchases = { log = { { at, c = guid, i, n, s = copper, v = merchant, h = "f"|"n" (house), k = advice number, de = bought to disenchant }, … } },
  produced = { { t = batch start, at, c = guid, s = spell, n = crafts, k = advice number }, … },
  noNames = true,  -- the names older versions kept with invoices are gone
  -- the game's calendar, this month and the next two (see "The game's calendar"); times in UTC
  calendar = { at, region, locale, tz = seconds the server's time is ahead of UTC, from, to = the span read,
               ev = { { id = the game's id, k = "holiday"|"faire"|"raid"|"other", t = title, d = the game's description, s = start, e = end }, … } },  -- max 60
  disenchants = {  -- your own disenchants, created at the first one
    bands = { ["<quality>:<armor|weapon|any>:<band's top level|top>"] = { n = disenchants, r = { [itemID] = units that came out } }, … },
    log = { { at, i = itemID, q = quality, l = item level, b = band, r = { [itemID] = units } }, … },  -- the last 100
  },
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
  -- u: the planned crafts the line is for and the units bought for each
  shopping = { { i, n, cost, max = maximum unit price, vendor, k, u = { { s = spell, n = units }, … }, name }, … },
  -- de = true: gear to buy and disenchant (only for a character who can);
  -- sell is then what one gives disenchanted, net, on average
  deals    = { { i, n, max, sell = expected resale price, de, name }, … },
  posts    = { { i, n, min, normal, max, k, name }, … },
  -- r: what one craft takes; v = true when the plan buys it from a merchant, p its price
  crafts   = { { spell, n, profit, k, r = { { i, n = per craft, v, p }, … }, sells = { d = days to sell, q = units on sale ahead, v = sold a day }, name }, … },
  -- what the units the characters hold were bought for: the average price and the
  -- units it covers (the ledger's FIFO lots still open, the newest first)
  paid     = { [itemID] = { c = copper each, n = units }, … },
  sell     = { [itemID] = { d = hours (2, 8, 24), p = tenths the lot sells out, t = hours it takes, q = lot, u = hours between undercuts, s = "within_day"|"two_or_three"|"slow" }, … },
  sessions = 1,  -- times a day you list (measured by the addon over a week, or as chosen in the app's Settings)
  routes   = { { zone, map, points = { { x, y, name }, … } }, … },
  notices  = { { kind = "undercut", i = itemID, text }, … },
  -- k: the number of the app's advice each line is; the addon writes it
  -- beside what it does from the line (purchase, craft, post).
  chars    = { [guid] = { shopping, posts, crafts, …,                -- lists by character
               -- the plan's figures, the gold it was made with, the share of it kept
               -- back and the character it is for: in game the purchases are weighed
               -- against the gold of the moment less that reserve
               plan = { profit, cash, gold, reserve = 0.25, who = guid },
               carry = { { i, n, max, sell, at = house to buy at, to = house to sell at, p = profit, d = days, name }, … },
               -- goods to buy from a merchant (npc id, m = its name) at buy a unit
               -- and sell at auction at sell, net a unit after the cut and the
               -- deposits; lim = what the merchant had (limited supply). Never in
               -- an auction house list.
               resales = { { i, n, buy, sell, net, npc, m, lim, name }, … },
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
  -- a newer release of the desktop app its check at launch found: the latest
  -- version and the running one (left out when the app is the latest); the
  -- addon says it at login and in the minimap button's tooltip
  update   = { v = "0.9.2", cur = "0.9.1" },
}
```

API for other addons: `AzerothCapitalAPI.GetPrice(itemID)` → `minBuyout, marketValue, soldPerDay` in copper (`nil` if unknown).

## Tests

```bash
cd addon/tests && lua5.1 test_addon.lua && lua5.1 test_auction.lua && lua5.1 test_guard.lua && lua5.1 test_crafting.lua && lua5.1 test_recipes.lua && lua5.1 test_leveling.lua && lua5.1 test_planner.lua && lua5.1 test_security.lua && lua5.1 test_maps.lua && lua5.1 test_windows.lua && lua5.1 test_native.lua && lua5.1 test_sets.lua && lua5.1 test_never_half_recipe.lua && lua5.1 test_disenchant.lua && lua5.1 test_resale.lua && lua5.1 test_calendar.lua && lua5.1 test_firstrun.lua
```

The suite simulates the client APIs (bags, bank, professions, mail, auctions, map, tooltips, TomTom, and auction house search, purchase, posting and cancelling) and checks about 1,400 behaviours. `test_native.lua` models the game's own windows the hooks use (the auction house's search bar, buy page, sell windows and Auctions tab, the bags' slot buttons, the profession window's recipe list, count box and recipe pane), from the client's UI source, and checks each hook: it attaches when the frame is there and stays off, without errors, when it is not; the tooltip's first line in each case; the count written in the profession box; the price written in the sell window; the chips built from the shopping list and gone once bought; the gold corners; the login line; and the migration of the old default. `test_sets.lua` checks the complete sets (two crafts sharing a reagent, gold for one set and not two, a reagent missing from the scan, reagents held, purchases on their way, the chips' order by craft) and every text, and what the units held cost. `test_economy.lua` checks the one valuation on a real case (a Greater Magic Wand that loses at auction and less at a merchant: the row, the pane and the tooltip say the same three numbers, the path's cost a skill point), the path with gold for less than one set (no quantity, the *sell first* line, with and without the app), the profession tools (the rod's row and pane, a path that needs the rod once, a tool held, the reserve case) and the line that says a new version of the app is out. `test_calendar.lua` reads the game's calendar from a simulated `C_Calendar` (from the client's API documentation): the three months read and the one it was on put back, each kind kept with its times in UTC, the player's own, guild and lockout entries never kept, the caps, nothing in combat (read when it ends) or while the Calendar window is open, nothing printed or played, an error that leaves the month as it was, and a client without the calendar (off, said in the self-test). `test_parity.lua` checks the rules written in both languages against the engine's cases (`fixtures/parity.lua`), the valuation among them. `test_disenchant.lua` checks the disenchanting rules, the expected value, the tooltip's line and its words (the skill when it is too low, a missing price, a suffix), the line of a listing at the auction house, the essences' conversion, and the record of your own disenchants from the cast, the locked item and the loot window (an interrupted cast, someone else's loot and another spell record nothing; the average from 20; the log capped; off, and said, on a client without what it reads). `test_resale.lua` checks the two trades beside the bargains on the simulated merchant window (its item buttons, pages and buyback tab, from the client's UI source): the labels and the tooltip's line by the one valuation (limited supply, a stack's unit price rounded up, a loss, unknown sales a day, a Favor reward: nothing), the pages, the buyback tab and the closed window, the merchants seen giving the list without the app (another faction's: none), the app's `resales`, the guide's task and its way to the merchant, never the merchant errand's purchase nor the key's; then the gear to disenchant from a scan for an enchanter (none without Enchanting or with too little; an item the client has not loaded, a result nobody is known to buy: none; the observed average from 20), the strip's purpose and dot, the terminal's row said as an average, the guide's two tasks, the purchase marked and never posted, the app's `de` deals, no resale check on their search; and the self-test when the client lacks what it reads. `test_firstrun.lua` plays a fresh install with no app data on an Italian client (a character with little gold, Alchemy 62 and Herbalism 110): the first login line, the first card and its link to copy, `/ac help` in eight lines and `/ac help all`, the commands that need the app (said once, with the link and the game's own way), Sync that reloads nothing until pressed again, the terminal's footer and capitals, the first scan's two chat lines (none later, none with the Auction panel shown), one verdict for a piece of gear, the path's materials and recipe kept out of every list of things to sell with their tooltip lines, the purpose tags on the strip, the buy page and the panel, the undercut label, `/ac price` by name, the same in English, and no glyph or word the game's fonts or the Italian client get wrong. `test_never_half_recipe.lua` is the guard against buying half a recipe: it reads every place that suggests a purchase (the chips, the buy page's quantity, the tooltip's first line, the Next step key, the Auction panel's Buy tab, Auctionator's list, the merchant's errand, the plan's list) in eight states of gold, bags and listings, and checks that what each suggests at once never costs more than the gold less the plan's reserve, that the units suggested and held make whole crafts with nothing left over, that none exceeds what is on sale within its ceiling, and that every place says the same quantities. The simulator fails any restricted call made outside a click, as well as a second call within the same click. It also writes `out/AzerothCapital.lua` in the game's format; that file must match `fixtures/addon_harness_output.lua`, which the Rust engine reads in its tests. `test_appdata.lua` loads an `AppData.lua` generated by the engine into an empty Lua environment.

## Blizzard policy

The addon is free, with its source code visible, and has no ads or donation requests in game. It is no bot: every purchase, post, cancel and craft is your click on the game's own button (with the optional panels, a click or key press of yours on theirs, one per action), opening a profession is a secure button you click, and no loop or timer runs restricted actions. What the game does not restrict it does by itself: searches and scans, writing a quantity or a price in the game's own boxes, collecting the auction house's mail and moving bank items to the bags. It never buys anything by itself, from the auction house or from a merchant. It has no fast-buy or sniper feature, shares no data with other players, and needs no account.
