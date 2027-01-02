<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/logo-dark.png">
    <img src="docs/brand/logo-light.png" width="420" alt="Azeroth Capital">
  </picture>
</p>

<p align="center">
  <b>Auction house addon and gold-making terminal for World of Warcraft: Forever.</b><br>
  In-game addon · desktop app for macOS and Windows · free · nothing leaves your computer unless you say yes<br>
  <a href="https://azerothcapital.com/"><b>azerothcapital.com</b></a> · <a href="https://azerothcapital.com/download/">Download</a> · <a href="https://azerothcapital.com/guides/">Guides</a> · <a href="https://discord.gg/Mbw7CKqhy">Discord</a> · <a href="https://azerothcapital.com/it/">Italiano</a>
</p>

<p align="center">
  <a href="https://github.com/Natsume911/Azeroth-Capital/actions/workflows/ci.yml"><img src="https://github.com/Natsume911/Azeroth-Capital/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/today-light.jpg">
    <img src="docs/screenshots/today-dark.jpg" width="900" alt="Azeroth Capital: what to do today">
  </picture>
</p>

> Independent project, not affiliated with or endorsed by Blizzard Entertainment. No automation: the addon prepares purchases, posts and cancellations, but each one starts only from a click of yours (one game action per click, as the game requires). The screenshots show the Windows app (the Mac app has the same pages) on live prices of the EU Normal Alliance auction house, 27 December 2026; the character, Liraen Ashwood, and what it holds and did are fictional.

---

## New in 0.30: all your shopping in one list, with one button

- **Your shopping, one list and one button.** At the auction house all you still have to buy stands in one list: the profession you are taking to 300, the recipes you chose, the day's plan. You see the total and the gold you keep, leave out what you do not want, press *Start buying* and go on from the same button, one material a press (the game takes no more). No searches, no numbers to type, no second click while the price is the one you read; one that went up is in red and asked.
- **It never empties your purse.** The shopping list leaves at least a quarter of the gold you hold (or the share you set in the app), and the goods you have yet to sell are not counted as gold.
- **Never «and now what?».** The shopping done, the same button is the next step: the mailbox, the merchant, the profession, the sale. For a profession going to 300 and for what you craft to sell alike.
- **Fewer steps to 300.** One click learns the rank and every recipe your path uses at a trainer, one buys every line at a merchant, and the next recipe is picked by itself. The path buys for the next points too, never more than your bags hold: on simulated paths of four professions with 300g, the visits to the auction house are a third fewer than with 0.29.
- **A craft that stops paying is said before you buy.** Prices move while you walk to the auction house. When a search finds a material so dear that the craft now loses, one line in the middle of the screen says which price moved and how much each craft would lose. It happens: a Black Lotus went from 2g 34s to over 6g within an hour. Buying stays your click.
- **The newest price wins, everywhere.** What you searched last counts until something newer is seen: on *Today*, in the profession window, in the tooltips, when you sell. It used to go back to the older scan after three minutes.
- **One click opens the recipe.** Press *40 × Enchanted Leather* and Enchanting opens right on it, with the number to make; *Buy the materials* counts for the same forty.
- **Never more crafts than pay.** Of the batches it works out, the addon now says the count that brings the most gold, and when the materials in your bags are worth more sold as they are, it says so.
- **Lighter.** The window opens at once and its pages are drawn a piece a frame: on a character with hundreds of recipes, opening *Today* weighed 85 ms on a single frame of our bench and weighs 15 now.
- **The full check, `/ac check`.** One click and the addon goes through itself in your game: every page, every sum, what it touches in the game's windows, its errors and what came before them, in one text to send us. Your characters' names are left out, and those of the players it has met.

Every version's changes: [CHANGELOG.md](CHANGELOG.md).

## In short

- **What it is**: a free auction house and gold-making tool for World of Warcraft: Forever (the classic-era game launched in November 2026): an in-game addon and a desktop app for macOS and Windows.
- **What the addon does**: it works inside the game's own windows and advises at the moment you act. An item's tooltip starts with what to do with it and its one number (*Craft 5 — +60s*, *Sell 7 at 60c — 3s 98c*, *Buy up to 20, max 12s — +1s 18c*), then at most one line of context, the rest under Shift; the profession window shows each recipe's profit, writes the plan's quantity in its own box and has a bar to 300 with the next step; at the auction house the shopping list sits over the search and the right price is already written when you sell, with a warning when a price is bait or under your cost. You press the game's own buttons; no window of the addon's own is needed.
- **Does the addon need the app?** No. On its own it guards your posts, scans the auction house for prices (or reads Auctionator's), values your recipes and your bags, and works out each profession's path to 300. The app adds what needs history and sales: the production plan, the quantities the market buys, the recipes worth buying, forecasts and alerts.
- **Selling services**: for enchanters, the requests you can fulfil come to you, with an alert, the price and a reply ready to send; the app tells you which formulas are asked for ([how it works](#services-sell-your-enchants-without-staring-at-the-chat)).
- **Having things made**: who offers a craft in chat, kept 30 days, and whether having it made costs less than buying it.
- **Does it automate?** No: one click or key press per action, as Blizzard's add-on policy requires; no sniper, no fast buying.
- **Works with** Auctionator (shopping lists, prices, selling tab). No TradeSkillMaster account, groups or operations needed.
- **Cost**: free, no account, no ads.
- **Your data**: nothing leaves your computer unless you say yes.

## How it plays by the rules

- **One press, one action.** Buying, posting, cancelling and crafting happen only when you click or press a key, one action each. Nothing is bought, sold or cancelled by itself; no timer or loop runs an auction action.
- **It advises, you decide.** The price check when you sell, the margins check and the plan say what they see and why; the game's own buttons stay yours.
- **No fast buying.** There is no sniper: purchases stay within the price ceiling and the spending limit of your plan.
- **Free, no account.** No subscription, no paid features, no ads, no sign-up.
- **Nothing leaves your computer unless you say yes.** The app asks once whether you want to share your results, with two equal buttons; without a yes it sends nothing about you, and a yes can be taken back, with everything sent deleted ([what is sent and why](docs/SHARED-RESULTS.md)). The addon has no internet access (no addon does). By itself it says only its version number, on the game's hidden addon channel to your guild and group, so it can tell you when a new version is out; one switch in its options turns that off. If you turn on the crafters' network, and only then, it also tells your name, your professions and the recipes you ask for or choose among the crafters, on a hidden channel of the game that anyone can read, like Trade, and the zone you are in to whom you order from or whose order you accept. The names of sellers the auction house shows and of crafters who offer in chat (public in the game) are kept on your computer for 30 days; two more switches turn that off and clear them.

## Features

The addon speaks English, German, French, Spanish and Italian; the app English and Italian, with German, French and Spanish in beta. The app follows your system language from the first screen (you can change it there or in Settings); the addon uses the app's language, or the game's (`/ac lang` to choose).

**Six places, one search.** The app's sidebar has six sections, Settings below them: **Today** (what to do now), **Market** (*Prices* with each item's page, *Cross-market*, *Demand*), **Professions** (the path to 300 first, then the plan, your stock, every recipe, recipes to buy), **Trade** (*Bargains*, *Under merchant price*, *Services*), **Explore** (*Atlas*, *Maps*) and **Wealth** (*Overview*, *Portfolio*, *Accounting*, *Character*). A section's pages are tabs at its top, and it opens on the tab you used last. **Search** (Ctrl+K on Windows, ⌘K on the Mac, or the field in the sidebar) finds any item, any recipe, every section and tab by its name or the words a player uses (*flip*, *farming*, *path 1-300*, *enchanting*), and the settings (language, risk profile, game folder…); arrows and Enter open the result.

### Today
The app opens on **Today**: what to do now to make gold, in plain words, at one of two levels of detail switched at its top (and in Settings): **Simple**, the default, and **Advanced**. In Simple, under the Next move, *What to do today* shows the plan's lines as plain cards, each with the advice (*Buy 12, at most 1g 20s each, and resell at auction*), its cost, the estimated profit (never a range; *about* for a first estimate), the selling time, how reliable it is (*High*, *Medium*, *Low*) and how old the data are; the rest of the day waits under one closed *More for today*. Advanced is the page described below, each line with its reliability, range, return, sales a day, units on sale and chance of selling within 24 hours too, *unknown* with why on hover when the data do not say it. In both, every card or line, and the Next move, has a *Why?* that answers why it is advised, how much it can earn, how reliable the estimate is and how fresh the data are; and Today says how good the data are (*Good*, *Fair*, *Poor*: the market, the prices' age, the days of sales measured, the sources), in one line in Simple and in full in Advanced. On top, the **Next move**: one action, why, the gold it brings and where in the game (the *To buy* row over the auction house's search, the profession window with the quantity written, the green corner in the bags and a right-click to sell), with *How much time do you have today?* beside it (*Little time*, *The usual*, *Plenty of time*). Then each number with its label: *Expected gain today* (today's plan, with its range), *Already made today*, and the *Stock for the reset* apart (not added to today's). Under it, the **Raid night**: what your own raid nights cost, measured by the addon from what your bags used up inside raids (not what you traded, mailed, banked, sold or destroyed), a typical night at today's prices, craft or buy for each consumable, how that night's cost moved over two weeks of prices, and one line when something you use is clearly under its usual price. Every line of the plan, whatever it is (a craft, a ready profession cooldown, a bargain, a purchase from a merchant or to disenchant, a trade between houses, a sale from stock), carries the same figures under it: *Capital*, *Minutes* (measured on your sessions, or why not), *Cash back* (the days until the gold is back, the same figure as the page that owns the line: a batch's wait behind the units on sale, the very figure Professions shows; a sale from stock or a trade, the days of *Your stock* and *Cross-market*, said as theirs), how often it *Loses* and the *Evidence*; when your time is short, what has no measured minutes is left out, said so. The Next move is the plan's first step, the same one the guide in game shows first while the app's data is fresh. *Your cycle* says what to buy, craft and sell, built from the same lines as the plan. Every line says what it is for, in the addon's words and colours: *to earn*, *to level*, *bargain*, *between houses*, *for the reset*. A craft line opens its recipe in Professions › Plan; an item opens on the market with its name in the search and the verdict first. Until the prices and a character are in, Today says what is missing and points to the *To start* steps (never "nothing to do"); in the demo a quiet badge says so and offers *Use my data*. Short words have their meaning on hover (reserve, price ceiling, deposit lost, range, reset, batch, liquidity). The sidebar has six sections (Today, Market, Professions, Trade, Explore, Wealth), each with its pages as tabs, and Ctrl+K (⌘K on the Mac) finds any item, recipe, page or setting.

**A goal from nothing**: 50 to 500 gold by a date, or an item at the auction house you cannot pay yet (*I want this*). Before you start you see the chance of getting there, the likely day, what would help most and the next three steps, from no gold at all; the goals that end stay in a list beside the chance given at their start. How the odds are worked out, and what they cannot see: [docs/GOAL.md](docs/GOAL.md).

**Your gold goal**: an amount and a date; Today says what is left, what it takes a day and when you get there at the pace your characters' gold actually kept over the last week. Or **a profession at 300**, picked from your characters' professions: its gold is never typed, it comes from the path at today's prices (the next stretch, up to the next rank), and the card funds it in stages: what to sell first, the gold to earn with its chance and date, the purchase, the crafts, the next rank and its level (*from guides, not verified* when that is where it comes from). No step it says can be done now costs more than you can spend.

### Market and forecasts
- **Prices from your auction house** (Alliance, Horde, Blackwater): from **Umbral Market** with no keys, or from the **official Blizzard API** with your own credentials. In the second case the app computes the statistics itself and **derives real sales** by comparing the hourly scans (an auction cancelled to be posted again cheaper is not counted as sold).
- **Sales measured at your house, no keys needed**: every hour the app reads [auctionhouse.tk.gg](https://auctionhouse.tk.gg)'s overview of your house (and of the other two of your ruleset), which infers each hour's sales from Blizzard's hourly snapshots. Its units sold replace the region's estimate wherever the app needs a sales figure ("measured here by auctionhouse.tk.gg, 24 h, at least": a floor, since an auction that could have expired is never counted; on gear and other non-commodities, an estimate), its hourly prices fill the hours missing from the history, and for the items that matter (the plan's products and materials, the stock for the reset, the items the events watch) it reads 30 days of hourly history and the daily candles once, one item at a time. On by default (Settings › Data); `capital backtest --source tk` runs the app's tests on a sample of a house's real data.
- **Robust market value and liquidity** for every item: sales per day, days of supply, liquidity grade. Plus the 24-hour **market trend** with a weighted index.
- **24-hour and 7-day forecasts** with 80% and 95% bands:
  - the model is chosen with a backtest on your own history, each test knowing only what was known at the time;
  - a weekly rhythm (raid nights, reset day) is looked for from four weeks of history;
  - its reliability is stated.
- **Events**: the next raid opening, holiday, Darkmoon Faire and weekly reset with a countdown, and the items they move (consumables, flask herbs, bars, cloth) with their price, and what the event did on your auction house, measured from the price two weeks before it (kept for two weeks after it starts). The addon reminds you at login. The calendar keeps itself up to date: the addon reads the game's own calendar (holidays, the Darkmoon Faire and other world events, this month and the next two) and its dates win; a date Blizzard announces in its WoW Forever news reaches the calendar file through a pull request a daily job opens, one tap to approve; and an event that lists no items to watch watches what the last event of its kind (the same holiday's last time) measurably moved on your auction house, and says so.
- **Price references** for each item: minimum, market value, 24-hour and 7-day medians, the other auction houses, the vendor.
- **Demand by level**:
  - where the players are, deduced from real sales;
  - which level ranges are growing;
  - which materials will be needed two weeks from now.

### Professions
- **Professions → All recipes**: every recipe your characters know, and every one still to learn that the app knows a source for (on sale at the auction house, a merchant, a trainer, or a drop in the world catalogue), with its real profit (the auction house cut, the expected deposit, the chance of selling, cooldowns) and the figures to rank them by. **Sort by** one control: *daily profit* (the default: a craft's profit times your share of the product's sales a day, a tenth by default, one per cooldown, as the plan counts it), *weekly profit* (whole crafts over seven days: your share of the week's sales less what you already have to sell, behind the units on sale before yours, the crafts a cooldown allows; never a day times seven), *ROI* (a craft's profit over its materials), *payback speed* (a recipe to learn: its cheapest price back in whole crafts at the crafts a day, the rule of *Recipes to buy*; a known one: the days a day's batch takes to sell, when the materials' gold is back; a recipe at a loss: never), *liquidity* (the product's sales a day, and the days a day's batch takes to sell), *capital needed* (the materials of a day's batch at today's prices) and *demand near events* (how much the product's price moved over the two weeks before the last event measured at your house: the coming event's kind when it was measured, else the last raid opening; the item itself when it moved apart from the market, else its kind of item; *not measured* otherwise, never a guess). The row shows the figure it is sorted by first and largest; an unknown one says *unknown* with why on hover and sorts last. Sorted by ROI or payback, one line says that the fastest payback is not necessarily the one that earns most gold. **Filters**: *rare* recipes (no trainer or merchant known to teach or sell them, and their items on sale on fewer than half of the last two weeks' days with prices; offered only where measured), *cooldowns*, *still to learn* (or *known only*), and *within* your gold (the gold the plan may spend, less the reserve: a day's materials, plus the recipe's price when it is still to learn). The recipe's detail lists every figure with how it was worked out.
- **Professions → Plan**: uses your stock first, then builds the shopping list with the most to pay for each reagent; each line says which crafts it is for. Each batch says how long it takes to sell behind the units already on sale at your house and your own (*sells in ~2 days: 319 on sale, 198 a day*), on Today and Production and in the product's tooltip in game; it stops where its last unit would wait more than 3 days (three long auctions), and a recipe whose first craft would already wait longer is left out and named. The plan is laid out in three steps, *The cycle: buy, craft, sell*, with where each one happens in the game.
- **Crafted to disenchant**: a piece of gear a character of the account can disenchant (its Enchanting reaches the item) goes to be disenchanted when that gives more than selling it, on the Professions recipes and plan (*to disenchant*, with who disenchants it) and in the game's profession window. One outlet a product, never two; only with a price and known sales for every result, as many as those sales allow; never a tool, a piece you wear or a material another recipe needs.
- **Your own disenchants**: what the addon records of your disenchants is read by the app; they are added from the first to the estimate from the game's rules, in the deals to disenchant and in the crafts to disenchant, and where they contradict the rules the rules no longer count; an item's page says it.
- **Professions → Your stock**: for every material in the bags, banks and mail of *all* your characters, it tells you what to do with it:
  - craft it, with which character and how much more it earns than selling it;
  - sell it;
  - sell it to a vendor;
  - keep it.
- **Professions → Path to 300**: for every profession of a character not at its top, the cheapest way up at today's prices: the ranks to learn and where, each stretch's recipe and crafts, the materials, what the products sell back. One headline, titled by its sign: the likely **net cost** with its range (red), or the **net gain** when the products pay for the path (green), recipes and ranks included (the trainer's price of a rank once a trainer's window was read in game, else said not counted); beside it, clearly apart, the gold **to keep aside** to be safe 19 times in 20 (the materials of the crafts over the average too, before selling back). Under each step, folded, the **alternatives considered**: the other recipes that could take the stretch with what each would cost more, and those it could not use with why (no item that teaches it on sale, a material without a price, the trainer does not teach it, doubtful). A trainer's recipe no window has listed yet is counted from where it turns yellow, the latest it can be learned, never earlier, *to be confirmed at the trainer*; a recipe item a merchant seen in game sells for less than the house is bought there, the merchant named with where they stand.
- **Professions → Recipes to buy**: every recipe on sale in your house, or at a merchant the addon saw (for gold, with how many it had left, or for Merchant's Favor, said in Favor), that a character of yours can learn, with its cheapest gold price (auction, merchant or trainer), a craft's profit and in how many crafts and days it pays for itself; every source in its tooltip, with what the game itself says of where the recipe comes from.
- **Crafts: expected and realised** (Wealth → Accounting): what the app expected of each batch you crafted, beside what its units brought once sold, net of the cut and of the reagents bought for them.
- **Profession cooldowns**, ready or coming up, with the profit per craft.

### In game (addon)
- **Automatic sync**: when the game saves (`/reload`, logout), the app imports the data and prepares the new lists for the addon, also after every market refresh. The addon updates together with the app; when an update adds new files, the app tells you to quit and restart WoW, because `/reload` is not enough.
- **To start, for a new player**: at the first login *Today* opens with two or three steps (a profession to open once, the auction house, a goal), each ticked as it happens. The first scan's end says the best thing to do with what it earns, and *Today* has the button that does its first step. No README, no command, no app needed; it never opens by itself again, and returning players never get it. `/ac start` opens it any time.
- **Inside the game's own windows, no window of the addon's own**: what to do, where you already look.
  - *Item tooltips*: the same three lines for every item: what to do with it, with its one number on the right (*Craft 5 — +60s*, *Sell 7 at 60c — 3s 98c*, *Buy up to 20, max 12s — +1g*, *Disenchant it — ~94s*, *Keep it for your Alchemy path*), at most one short line of why (*Sells within the day*), then *Shift: details*, until you have used it a few times. Green earns, amber is a caution, red loses, grey is information. Shift shows the rest (the price and sales a day, the options side by side, events, references, the gear's stats, a recipe's figures).
  - *Profession window*: a slim bar over the window shows your skill on its way to 300 with the rank's cap and each stretch, the next step and what a skill point costs (*Next: 20 × Minor Healing Potion, 62 to 75 · about 1s 24c a point · at 75: learn Journeyman at the trainer*); a click picks the recipe. Each recipe of the game's list shows its profit per craft (green when it pays, red when it loses), *craft 5* on the plan's recipes and *to level* on the path's next one; picking a planned recipe writes the plan's count in the game's quantity box, and the recipe's pane says *Craft 5 · earns about 60s*. You press the game's Create.
  - *Auction house*: the shopping list as chips over the window, each saying what it is for (*Earthroot ×20 max 15s · to level*: *to earn*, *to level*, *bargain*, *between houses*, *for the reset*); a click runs the game's search and its buy page gets the quantity left and the most to pay; a bought line leaves the strip. Put an item in the game's sell window and the right price and length are written, with one line saying why (*Right price · earns 3g 20s*, *Careful: under your cost*, the bait warning). What to sell today gets a green corner in your bags; undercut auctions get a red label on the game's Auctions tab. You press the game's Buy, Post and Cancel.
  - *Login*: one chat line with the day's plan (*today buy 6 materials, craft 5 Elixir, sell 4 items. Expected profit about 38g. Click the minimap button: the next step.*); the minimap button's tooltip lists the same steps and where. The first time, without the app: *first time? Open the auction house: I read all its prices in a few seconds. Then every item's tooltip tells you what to do with it.*, and the first scan says in chat when it is done. Without the app nothing advises selling what your own path to 300 still needs.

  Every auction house purchase is recorded, whichever window made it (the game's own, Auctionator), and purchases still on their way in the mail already count as yours, so no list buys twice.
- **One way to buy, sell and craft**: the game's own windows. The addon's own Auction, Profession and Next step panels of earlier versions were retired in 0.15.0; a player who had them on is told once, at login, where everything is now.
- **With Auctionator**: the app's lists become Auctionator shopping lists (*Azeroth Capital · Shopping* and *Azeroth Capital · Bargains*), with quantity and price ceiling; the chips stay over the game's window too; an option has the Next step send the plan's buying to Auctionator's list.
- **Price check when you sell** (the seller's guard): when you put something up for sale, it writes the right price in the game's sell window and one line under the Post button says if a price copies a bait listing (*only 1 at 50s, then 4,200 at 1g*), is below what a merchant pays, far under today's price or under your cost, or that it is right and what it earns. When someone bought out an item's whole offer and listed it again far above its usual price (a *market reset*, also said in the item's tooltip and on its page in the app), it keeps the usual price and says why until units are seen sold at the new one, then writes just under it for no more than sells. One click takes the advised price; posting stays yours. It needs no desktop app.
- **Find bargains**: a button over the auction house's search asks the price of the 90 items likeliest to be a bargain at your house (up to 270) and leaves in the results only those you can resell with a fifth earned. It searches; you buy.
- **Your character in one text** (`/ac export`, or *Sheet to copy* under your professions): professions and skill, every recipe known with one craft's cost, price, net, profit, return, sales a day and how many the market should take today, enchants with materials and fee, cooldowns, auctions, a month of sales and the goods held. One line a row, the same layout in every language, no name in it.
- **Is this recipe worth buying?** The tooltip of an item that teaches a recipe says, before you buy it, what a craft earns at today's prices, how many of the product sell a day, in how many crafts the recipe pays for itself, and whether one of your characters already knows it.
- **Profit on every recipe** in the profession window's own list: each recipe you know with its profit per craft at today's prices (product net of the cut, halfway to its usual price when that is lower, reagents at a merchant's or the auction house's price). It needs no desktop app.
- **The path to 300 of each profession**: its next recipe marked *to level* in the game's list with the crafts its stretch takes written in the count box, and the recipe's pane with the next step, what it costs a skill point at your auction house's prices and, with Shift, the rest of the rank and of the path; the ranks and where to learn them (trainer, book or quest), the recipes to learn and where (your trainer's own skill and price, or the item to buy and what it costs today); the next step's shopping, recipes included, goes on the list over the auction house's search by itself. When the next recipe is still to learn, the profession window and the Next step key say so first (*To level: first learn … at the trainer (from skill 250, to be confirmed), then 10 crafts to 260.*); with Shift the recipe's pane shows what else the path weighed for the stretch. It needs no desktop app: the addon works it out from the recipes the game lists, the game's skill thresholds and your scan's prices; with the app the path also sells what the market takes of each product.
- **A route from 1 to 300 for Herbalism, Mining and Skinning**: the zone to go to at your skill, what to gather there and what it sells for at your auction house, with *Take me there*.
- **"Not now", "Never this item", "Not levelling this one"**: right-click a step or a row and the advice works around it, in game and in the app; each is taken back in one click.
- **While you were away**: at login one line says which of your auctions ended and what to collect, and another what waits on your other characters; a sale made while you play is said too, with the gold after the cut.
- **Windows like the game's**: the addon's own windows drag by their title bar and stay where you leave them; an errand's panel closes with the game window it belongs to.
- **Prices from the first login**: the addon comes with what each item usually sold for in the last week at your auction house, always with their date; your own scan, the app's hourly data and the prices Auctionator already has win over them.
- **Minimap button** with the logo: a click opens *Today* (the next step, the news, the opportunities), a right click the terminal on its last tab; its tooltip says the next step and the latest news.
- **Full auction house scan in game** (by itself when you open the auction house and again as you stay there, or `/ac scan`): prices of the house you stand at, Blackwater included, right now. Tooltips and the terminal use them at once; the app imports them at the next save.
- **Vendor flipping in game** (`/ac vendor`, the terminal's *Under merchant price* view, a button on the auction house): listings under what a merchant pays, sortable and filterable, the best purchases for your gold, a live check and your click to buy, alerts for new ones and a count on the minimap button. It needs no desktop app.
- **The terminal in game** (`/ac`): one window with five tabs. *Today*: the single best thing to do now, with its button, and every way to make gold ranked by the gold an hour for your character (`/ac today`). *Market*: search any item by name or ID for its prices, sales a day, a week of prices as a chart and what your plan says about it, plus the market's move and its most traded items. *Professions*: a card for each profession on its way to 300, and *To craft and buy*: what is left to craft and to buy, each craft with its materials under it; *All recipes*: every recipe of the game, what it earns and where it is learned; *Crates and writs*: the cheapest Favor and reputation, and the recipes they buy; *Quests and goods*: the auction goods quests ask for. *Trade*: *Sell*, what your bags can post and at what price, and undercut auctions, and *Under merchant price*. *Crafters*: who can make a thing for you and what that is worth (`/ac crafters`); for an enchanter the tab is *Services*, with the enchanting requests you can fulfil now, one *Reply* each, this week's asks counted with the ones you can't make marked, and your last services with their tips (`/ac services`). It works on your own scan's prices, or on the app's when you have it.
- **Next step**: what to do now in the cycle (buy, collect the mail, craft, sell), at the top of *Today* with one button that does it (a click on the minimap button, or `/ac hud`).
- **What you start stays on screen**: *Take me to 300* on a profession (or `/ac follow alchemy`) and *Buy the materials* on a recipe put the next step on a small bar until it is done, wherever you are: buy, learn, craft, sell.
- **One key**: bind *Next step* in the game's Options › Keybindings › AddOns. It works on the game's windows: at the auction house it searches the next chip, writes the quantity and puts the next thing to sell in the sell window, priced; at the profession window it picks the next planned recipe, count written; at the mailbox, merchant and bank it runs their errand. The game's buttons buy, post and craft (one action of yours per press, as Blizzard requires; the space bar can press *Post*, off until you turn it on); `/click AzerothCapitalNextButton` for macros.
- **Errands** beside the game's windows: buy the plan's vendor reagents at the merchant, collect the auction house mail, take the plan's reagents out of the bank.
- **Gathering routes** on the game's own world map, with TomTom or the map pin, and in the app on the zone's real map (drawn from the game installed on your Mac). Herb, ore and fishing nodes record themselves when you loot them.
- **Places with TomTom**: the trainers, merchants, auction houses, banks and mailboxes you use are noted by themselves, and the rank trainers of the path to 300 come with their position. A click (on a rank in the path, a pin on the world map) or `/ac go bank` sets a TomTom waypoint with its arrow, or the game's map pin.
- **The Atlas**: Azeroth, its continents and every zone, with the game's own painted maps (drawn from your installation), levels, flight points, dungeon entrances, the places you used and a short story of each zone.
- **Items straight to the auction house**: right-click an item anywhere in the terminal and its page opens at the auction house, listings and all; with the house closed its name (in your client's language) is ready to copy and paste into the search.
- **Where things are, without the app**: the addon's world catalogue (a second folder in the same download, loaded only when needed) knows merchants and their goods, trainers and what creatures, nodes and fishing spots drop. Shift on an item's tooltip says *Where to find it*: the cheapest merchant of your side and the best place it drops, with its chance once enough was seen (*seen dropping 2 times in 5* before that); a creature's tooltip says *Worth about 12s a kill (from 140 kills)* at your house's prices; `/ac farm` lists the five best spots for your level, the nearby ones first, each with its gold an hour, where that figure comes from and *Take me there*: your own pace, which the addon measures by itself, or arithmetic said as such with its range (*at 60 kills an hour: about 1g 20s*).
- **Farming sessions, measured by themselves**: no button. *Take me there* on a farm spot keeps a small meter on screen, in fights too: the gold made, the gold an hour, and whether it beats your best elsewhere. A session starts with the first kill, loot or gathering in the open world and ends after 10 minutes without one, on a change of zone or at logout; its active time leaves out breaks over 3 minutes and time away. It counts kills (never the same creature twice), nodes, casts, the items and coins they gave, the XP and the repair after it, and says one line at the end: *Session in Elwynn Forest: 38 min, 51 kills, loot ~4g 20s at today's prices (~6g 38s an hour)*. Then `/ac farm` adds *your pace here: 46 kills an hour, from 2 sessions: about 6g 38s an hour*, and a creature's tooltip *(you: 12 kills)*. Nothing is recorded in instances or under the game's addon restrictions.
- **Self-test** at every login: the app shows the result in Settings → *Addon health* (`/ac selftest` runs it in game). `/ac check` goes through the whole addon on your own data, page by page, and makes one text to send.

### Trade
- **Bargains**: what can be resold with at least a fifth earned after the cut and the deposits, and sells enough a day to go again. Each says how the ones like it turned out (*93 in 100 worked*), how likely it is to be still there, and when far too many of the same item are on sale. *Recurring bargains* lists the items that are one again and again at your house, with the most to pay today.
- **Vendor flipping**: every auction listing that costs less than what a merchant pays, found in game during the full scan with the merchant prices of the game client itself, profit in whole copper on the units really on sale, and the purchases your gold pays for (exact). Checked again live before each purchase, which stays your click; the app keeps the record and the merchant sales in the accounts. [Details](docs/VENDOR_FLIPPING.md).
- **Merchant to auction**: what a merchant the addon saw, or a merchant of the world catalogue (marked *not met yet*, with where it stands), sells for less than it nets at auction (after the cut and the deposits), sized on your share of a day's sales and the merchant's supply; your own price wins over the catalogue's.
- **Where to find it** (item page): the merchants selling an item (zone, coordinates with a `/way` command to copy for TomTom, the price at Friendly or Neutral, limited stock), what drops it (creature, node, fishing spot, with its level range and the chance, or *seen dropping 2 times in 5* when the counts are too few for a percentage) and the recipes making it with who teaches them.
- **Where to farm** (Explore → Atlas): for a character, the creatures up to 2 levels above it and the lower ones that pay more (elites and rares left out) and the herbs, veins and fishing spots of its gathering skills, ranked by the gold an hour at this house's prices (each drop at the better of the auction after the cut and deposits and a merchant, coins included, the market's cap on a day's units said), with the zone, the thickest spot and the sample. Where your own sessions measured your pace, gold an hour is what they made (*measured over 3 sessions*); elsewhere it is worked out at your pace on other spots, or at a kill a minute with its range, and said so. **Your sessions** below: zone, day, minutes, gold an hour (repairs taken off) and, from three sessions, what the loot made against what the catalogue expected of the same kills at the same prices. Sessions recorded by the Yield addon are imported too (*from Yield*), once each, its file only read.
- **To disenchant**: gear on sale below what disenchanting it gives on average, with the most to pay and the Enchanting it needs, sized on what the dust, essences and shards sell a day; your own disenchants of its band count in it.
- **Merchant's Favor value** for every reward. In game, *Crates and writs* says what a point of Favor costs you today, crate by crate.
- **Cross-market** (Market → Cross-market): the Alliance, Horde and Blackwater houses compared for your character: the best trade it can make now, with every cost, the time to sell and what the figures rest on; where to sell what you hold; one item in the three houses ([how it is worked out](docs/CROSS-MARKET.md)).

### Services: sell your enchants without staring at the chat
Enchanters on WoW: Forever spend hours watching a tiny Trade chat for someone who needs *+7 agility on boots*. Customers have the opposite problem: they don't know who has the formula or what it should cost. Azeroth Capital now does the watching for you.

- **Never miss a customer.** The addon reads Trade, General, whispers, say and yell, in the five languages it speaks, links included. When someone asks for an enchant *you* can make, an alert appears in the middle of your screen with a sound: *Crusader: Name is looking for it · you have the mats*. Other enchanters' adverts are left out.
- **Answer in one click.** The request shows the enchant, whether you hold the materials, and the price: your own fee if you set one, otherwise the materials at today's prices plus a tip. *Reply* writes the whisper for you, and you press Enter. Nothing is ever sent by itself.
- **Trade with confidence.** At the trade window one line reminds you what they asked and which materials they put in, and warns you when the gold offered is below what your own materials are worth.
- **Short of materials?** One button under the trade line writes the whisper that asks for exactly what is missing.
- **Know what pays.** Every service is logged with what you received, the value and the cost of your own materials, and the tip. The app's *Services* page (Trade → Services) counts the requests seen per hour you listened, and for every enchant you can't make yet it gives a verdict: *asked for and you can't make it*, *rarely asked for* or *not enough listening*. It also tells you the formula's price and where to get it. Learn the formulas people actually ask for.
- **Looking for an enchant?** Pick it in the addon. You see what the materials cost today and which enchanters offered it in chat in the last half hour, and one click prepares the whisper to them.
- **Private by design.** No message from chat is ever saved. The crafter book keeps the names of who offers a profession, for 30 days and on your computer only; one switch turns it off and clears it. The addon only reads your own chat (your layer, your city, while you play) and has no internet access.

In game: the terminal's *Services* tab (`/ac services`), or the requests panel (`/ac ench`).

### Crafters: who can make it for you
- **The book fills by itself**, for alchemy, blacksmithing, cooking, enchanting, engineering, leatherworking and tailoring: who offers in the chat channels, with their skill and the recipes they showed. Open the profession another player linked and every recipe of theirs is noted.
- **What it is worth.** Search a thing (`/ac crafters`, or *Who makes it* on an item's page): its materials at today's prices, the price already made, and so the most a fee can be before buying it is better.
- **Looking for you.** The requests in chat that one of your characters can fulfil, for the last 15 minutes, with a reply ready to send.
- **The crafters' network** (`/ac network`), off until you turn it on: copies of the addon find each other with hidden messages made of numbers. The others see that you are online, your name, your professions with their skill, what you look for among the crafters and, when they ask, whether you can make a recipe; the channel is open, like Trade ([how it works](docs/ADDON.md#the-crafters-network)).
- **Orders and a chat of its own** (`/ac chat`): send a crafter of the network an order with its price, read the answer, agree on where to meet, and see at the trade window what you agreed beside what is there.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/services-light.jpg">
    <img src="docs/screenshots/services-dark.jpg" width="900" alt="Azeroth Capital: the Services page, requests seen per enchant with the verdict, and your services">
  </picture>
</p>

### Character (Wealth)
- **Gear** slot by slot with item level, missing enchants and market value, and the stats as the game reports them.
- **Points for your role**: the role comes from your talents, read from the game's own trees (for every class, cat or bear for feral druids), or you choose it on the page. Hit, crit, haste and expertise count as ratings, scaled by your level. Every piece on sale is rated in points against the one you wear, with the stats that change. Stats of the pieces on sale come from the game and, with Battle.net credentials, from Blizzard's Game Data API.
- **Upgrades on the auction house**: for each slot, the pieces on sale now that your class can wear at your level, within your gold. *Buy these first* picks the pieces that improve the character most for the gold they cost; *The auction house's best for your build* shows the best piece for each slot across the whole market, at any price.
- **Talents** (trees, points, talents taken, unspent points) and **stats**, read by the addon.

### Portfolio and accounting (Wealth)
- **Portfolio** at market and liquidation value, **gold over time**, **gold earned today**.
- **Your auctions**: position in the queue, chance of selling before they expire, suggested price to repost.
- **Accounting** from the auction house invoices in your mail, FIFO profit, CSV export.

### Alerts and account
- **Alerts** for undercut auctions, ready cooldowns, bargains and price thresholds. They reach you:
  - in the app;
  - in game;
  - on **Discord** or your **phone** (ntfy), once per alert.
- **Link your Battle.net account**: from the first launch you see all your characters, with levels, professions and known recipes.
- **Native Mac app**: light and dark theme following the system, your next move in the menu bar while you play, Keychain, sandbox. Links between pages open the market filtered to the item, and **Back** (⌘[) returns to the previous page; **⌘K** searches.

## Screenshots

| Market and forecasts | A profession's path to 300 |
|---|---|
| ![Market: an item's prices, sales a day and forecast](docs/screenshots/market-dark.jpg) | ![Professions: the path to 300, stretch by stretch](docs/screenshots/path-to-300-dark.jpg) |
| **Production plan** | **Between auction houses** |
| ![Professions: every recipe with what it earns a day](docs/screenshots/production-dark.jpg) | ![Cross-market: the best trade between houses](docs/screenshots/cross-market-dark.jpg) |
| **Where to farm, at your measured pace** | **Overview** |
| ![Explore, Atlas: where to farm and your farming sessions](docs/screenshots/where-to-farm-dark.jpg) | ![Wealth, Overview: net worth, gold over time, events, alerts](docs/screenshots/dashboard-dark.jpg) |

## Layout

```
crates/          Rust engine: economic core, SavedVariables parser, SQLite, data sources, engine, FFI, CLI
apple/           SwiftUI app for macOS
addon/           addon for WoW Forever (Lua 5.1) and its tests
docs/            getting started, addon, architecture, security, roadmap, brand
site/            static website (English and Italian)
fixtures/        synthetic test data and sample API responses
scripts/         app build, full test run, addon install
```

## Windows

**Azeroth Capital for Windows** is the full app, the same pages as the Mac app, from the same engine:

1. Download `AzerothCapital-Windows-Setup.exe` from the [latest release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) and run it. If the release does not label the installer *(signed)*, Windows may warn about an unknown publisher: choose *More info*, then *Run anyway*.
2. On first launch choose language and market; the app finds the game on any drive (or asks for its folder) and installs the addon.
3. In game, enable **Azeroth Capital** under AddOns, log in and `/reload`.

Step by step: [Getting started on Windows](docs/GETTING-STARTED.md#windows).

The app keeps running in the notification area (closing the window does not quit it) and can start with Windows: it downloads prices every hour, imports the game's saves and writes the addon's prices and lists back by itself. It updates itself from Settings or the banner that appears when a new version is out, and keeps the version before: if a new one does not start, it offers to go back (see [Updating and going back](docs/GETTING-STARTED.md#updating-the-app)).

The **companion** (`AzerothCapital-Windows.zip`, `capital.exe`) stays available for the command line and for running without a window; it shares the app's data (`%APPDATA%\AzerothCapital`). When the app starts and finds the companion set to start with Windows, it stops it and removes that start-up shortcut, so the two never sync the same game at once.

## Quick start (macOS)

Download **AzerothCapital-<version>.dmg** (Apple silicon) or **AzerothCapital-<version>-intel.dmg** (Intel Macs) from the [latest release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) (macOS 14+), open it and drag the app into Applications. A disk image the release labels *(signed and notarized)* opens like any app; otherwise macOS asks you to confirm it the first time in **System Settings → Privacy & Security → Open Anyway**. When a new version is out the app offers it (**Download and open**, or **Copy the command** for Terminal, which downloads it, checks it against the release's checksums, replaces the app and opens it again), and it can go back to the version before (see [Updating and going back](docs/GETTING-STARTED.md#updating-the-app)).

To check that a download was built by this repository's own workflow, with [GitHub CLI](https://cli.github.com):

```bash
gh attestation verify AzerothCapital-<version>.dmg -R Natsume911/Azeroth-Capital \
  --signer-workflow Natsume911/Azeroth-Capital/.github/workflows/release.yml --source-ref refs/tags/v<version>
```

To build it yourself you need macOS 14+, **Xcode 15+** and **Rust** (`curl https://sh.rustup.rs -sSf | sh`).

```bash
git clone https://github.com/Natsume911/Azeroth-Capital.git
cd Azeroth-Capital
scripts/build-macos.sh
open "dist/Azeroth Capital.app"
```

`scripts/build-macos.sh --universal --dmg` builds an app for Apple Silicon and Intel, and a `.dmg`. The signature is ad hoc (it works on your Mac); to distribute the app, set `CODESIGN_IDENTITY` and `NOTARY_PROFILE` (see the script). Releases are signed and notarized by the Release workflow once the repository has the secrets: [docs/SIGNING.md](docs/SIGNING.md).

For development: after the first build, open `apple/Package.swift` in Xcode.

## First launch

A step-by-step guide to your first run, from the download to the auction house in game: [`docs/GETTING-STARTED.md`](docs/GETTING-STARTED.md) (on [Windows](docs/GETTING-STARTED.md#windows)).

1. Check region, realm type and faction, and press **Start**.
2. **Prices**: they work right away with Umbral Market. For the Blizzard API, create a free client at [develop.battle.net](https://develop.battle.net/access/clients) and paste the Client ID and Client Secret in Settings: they stay in the Keychain (Credential Manager on Windows).
3. **Addon**: press **Connect** on the card *Connect the game* on Today: it finds the game (or asks for its folder: on the Mac, World of Warcraft) and puts the addon in it. In game, enable "Azeroth Capital", open your bank, mailbox and professions, then `/reload`.
4. From here on everything is automatic: the app imports every game save and prepares prices and lists for the addon. In game, `/reload` (or *Sync* in the terminal, then *Load*) is all it takes; the login line says the day's plan.
5. **Updates**: the app says when a new version is out. On the Mac, *Copy the command* and paste it into Terminal ([if it stops](docs/GETTING-STARTED.md#updating-the-app)); on Windows, *Update now*.

Just want to look around? Settings → *Demo mode (fictional data)* (a made-up market and items).

## Addon

The addon is on [CurseForge](https://www.curseforge.com/wow/addons/azeroth-capital) and in every [release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) (`AzerothCapital-addon.zip`); the desktop app installs it for you, on Mac and Windows.

```
/ac                   the terminal (Today, Market, Professions, Trade, Crafters)
/ac options           the options: eleven choices, every switch under Advanced
/ac price <item>      the item's price, from your scan (or the app)
/ac crafters [item]   who can make it for you, and whether it costs less than buying it made
/ac network           the crafters' network between players with the addon, off until you turn it on
/ac chat              the network's window: the chat of who has it on, and your orders
/ac crates            Waylaid Crates, Craftsman's Writs and what Favor buys: what they cost today and what they pay
/ac gold              your gold: where it comes from and goes, day by day, for all your characters
/ac again             make again what you sold that still pays: on the shopping list, one click
/ac recipes all       every recipe of the game: what it earns here, where it is learned; or a profession, or a name
/ac quests            the auction goods quests ask for: what pays to make, or what your own quests still take
/ac close             closes every window of the addon; again, reopens them
/ac export            your professions, recipes with their profit, cooldowns, auctions and sales, in one text to copy
/ac share             the week's results as a card with no names, to copy and send if you want
/ac feedback          a problem or an idea: the link to tell us, and the Discord
/ac help all          every other command, under five headings (each a button in Commands, from the options)
```

Details and data format in [`docs/ADDON.md`](docs/ADDON.md).

## Command line

The same engine, without the interface (also on Linux and Windows):

```bash
cargo run -p capital-cli -- demo
cargo run -p capital-cli -- market --limit 20
cargo run -p capital-cli -- item 12360
cargo run -p capital-cli -- plan --budget 250g --bank
cargo run -p capital-cli -- refresh --market eu/normal/alliance --catalogue
cargo run -p capital-cli -- backtest
```

`backtest` replays the price history kept in the database day by day: each forecast sees only the prices before its day and is scored at 1, 3 and 7 days against "the price stays", the 7-day median and the price the decisions use, with the share of real prices inside its 80 % and 95 % bands (`--hourly` for hours, `--from`/`--until` for a window). Every change to the forecasts is judged by it.

For the CLI, pass the Blizzard credentials in `BLIZZARD_CLIENT_ID` and `BLIZZARD_CLIENT_SECRET`.

## Tests

```bash
scripts/test-all.sh
```

The command runs:
- the Rust tests (core, store, sources with recorded responses, engine, FFI) and clippy;
- the addon tests in Lua 5.1, with the client's API simulated;
- the tests of the reader of Blizzard's news (`scripts/test_calendar_news.py`, on saved pages);
- the Mac app's rules that need no window (`scripts/test_app_rules.py`, where there is a Swift compiler);
- two **contract tests** between Lua and Rust, in both directions;
- the generation of the Swift bindings.

CI runs everything on Linux, tests the engine on Windows and builds the app on macOS.

## Privacy and security

Nothing leaves your computer unless you say yes:
- **no account**, and nothing sent about you or what you do;
- **if you say yes** to sharing your results, one card a week with your totals and no names, shown to you before; off and deleted whenever you like ([`docs/SHARED-RESULTS.md`](docs/SHARED-RESULTS.md));
- Battle.net credentials and notification addresses are kept only in the Keychain;
- the app talks only to a fixed list of hosts, over HTTPS, without following redirects;
- market history is kept for 30 days (configurable), as Blizzard's terms require; the hourly data of auctionhouse.tk.gg always 30 days;
- the app is sandboxed with minimal permissions;
- game files are read, never executed.

Details, threat model and the latest audit (with fixes) in [`docs/SECURITY.md`](docs/SECURITY.md).

## Sources and attribution

- Prices: **[Data by Umbral Market](https://umbralmarket.com/forever)**; estimated sales volumes: TradeSkillMaster (through Umbral Market).
- Sales and hourly prices per house: **[auctionhouse.tk.gg](https://auctionhouse.tk.gg)** (data derived from Blizzard's API; a free hobby project, not affiliated with Blizzard).
- Blizzard Entertainment data through the Battle.net API, with the user's own credentials.
- Recipes and the items that teach them: Umbral Market's recipe catalogue.
- World data (the world catalogue of the app and of the addon: merchants, trainers, loot): **World data: Efficient Games (CC BY 4.0), selected and merged across game builds**: data from [Efficient Games](https://efficient.games), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (the [EG Link output data set](https://github.com/JIVESCORP/eg-link-output-wowf)), selected and merged across the game's builds; game content belongs to Blizzard Entertainment. The app downloads its index at most once a day and only the files that changed.
- Combat numbers behind the gear points (rating conversions, attack power to weapon damage, Strength to attack power) were checked against the game tables published with the open-source **[WoWSims Forever](https://github.com/wowsims/forever)** simulator (MIT); no code of it is used.
- World of Warcraft and Blizzard are trademarks of Blizzard Entertainment, Inc.

## Community and feedback

- **Discord:** [discord.gg/Mbw7CKqhy](https://discord.gg/Mbw7CKqhy): release news, help and ideas.
- **Feedback:** [azerothcapital.com/feedback](https://azerothcapital.com/feedback/), or `/ac feedback` in game and *Send feedback…* in the app (Help menu on the Mac, Settings › About on both), which fill in your version. Messages reach the project's Discord.
- **Bugs and ideas on GitHub:** [open an issue](https://github.com/Natsume911/Azeroth-Capital/issues/new/choose); for a bug, paste the text of `/ac check`.

## Documentation

- [`docs/GETTING-STARTED.md`](docs/GETTING-STARTED.md) — step-by-step first run, from the download to the auction house in game
- [`docs/ADDON.md`](docs/ADDON.md) — addon guide: commands, SavedVariables schema, `AppData.lua`
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — modules, data flows, database, Windows port
- [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md) — what the addon and the apps cost, measured
- [`docs/GOAL.md`](docs/GOAL.md) — a goal from nothing: how the odds are worked out
- [`docs/VENDOR_FLIPPING.md`](docs/VENDOR_FLIPPING.md) — vendor flipping: how it works, decisions, parity, limits
- [`docs/SHARED-RESULTS.md`](docs/SHARED-RESULTS.md) — sharing your results: what a yes sends, how to stop, how they are used and tested
- [`docs/SECURITY.md`](docs/SECURITY.md) — threat model and controls
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — what is done and what is coming

## License

© 2026 Natsume911. All rights reserved, unless stated otherwise. The addon's code is visible, as Blizzard's addon policy requires.
