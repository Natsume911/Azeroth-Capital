# Azeroth Capital: auction house and gold-making companion for WoW: Forever

**Azeroth Capital** is a free addon for **World of Warcraft: Forever** (client 1.60, interface 16001) that helps you make gold at the auction house: it shows market prices and gear upgrade points in tooltips, turns your crafting plan into **Auctionator** shopping lists, and guides each step of buying, crafting and selling. It pairs with the free **Azeroth Capital desktop app**, which downloads hourly prices, plans what to craft and works out what to buy.

Every auction house action stays **one click of yours**: the addon never buys, posts or cancels on its own, as Blizzard's add-on rules require.

## What it does

- **Seller's guard**: the game's sell window fills in the lowest price on sale, so a single unit listed at half price makes the next seller post a whole stack at that price. When you sell, in the game's window or in Auctionator's, the guard reads your price before you post and says it plainly: *this looks like bait: only 1 at 50s, then 4,200 at 1g*, *the merchant pays more*, *this looks low*, with the net after the house's cut and the deposit. One click takes the advised price; posting stays your click. No desktop app needed.
- **Prices in tooltips**: market value, cheapest listing and sales per day for the item under the mouse, with the data source credited.
- **Gear upgrade points**: hover any piece of gear (in bags, loot, the auction house or Auctionator's results) to see *For you (role): +N points* against what you wear in that slot, and which stats change. The role comes from your talents (every class; a feral druid is told cat or bear).
- **Auctionator shopping lists**: with Auctionator installed, your plan becomes the lists *Azeroth Capital · Shopping* and *Azeroth Capital · Bargains*, each line with the quantity still to buy and a price ceiling, so Auctionator only shows listings worth buying.
- **Purchases tracked**: everything you buy at the auction house, with any window, is recorded and leaves the list.
- **The plan in tooltips**: materials show how many are still to buy and the most to pay; your crafted goods show the price to sell at and the floor not to go below.
- **Full auction house scan** (`/ac scan`, about every 15 minutes): current prices of the house you stand at, Blackwater included, used at once in tooltips and the terminal.
- **Options in the game's own options** (or `/ac options`): every switch with what it does; nothing to memorise.
- **The terminal** (`/ac`): one in-game window where every row says why on hover and leads to where it is done on a click, with *Today* (your cycle, the plan's expected profit, bargains, stock, the next event), *Market* (search any item: prices, sales a day, a week of prices as a chart, what your plan says about it; the market's move and most traded items), *Production* (crafts and shopping list) and *Sell* (what to post and at what price, undercut auctions).
- **Next step panel**: a small, movable panel that tells you what to do now: materials still to buy (and the most they cost), mail to collect, the best craft your bags allow, items to post, the next event, and the gold this session made.
- **One key for the whole cycle**: bind *Next step* (Options → Keybindings → AddOns → Azeroth Capital) and each press does the next action where you are: buy the next shopping line in one purchase within its price ceiling, confirm, craft the next planned batch, collect the mail, buy merchant reagents. One press, one action, as Blizzard's add-on rules require. Macro: `/click AzerothCapitalNextButton`.
- **Is this recipe worth buying?** Hover a recipe at the auction house or at a merchant: what it teaches, what a craft earns at today's prices, how many of the product sell a day, in how many crafts it pays for itself, and whether you or another of your characters already know it.
- **Profit on every recipe**: beside the profession window, every recipe you know with its profit per craft at today's prices (product net of the house's cut, reagents at a merchant's or the auction house's price), the sales a day when known, and a note when selling the reagents pays more. No desktop app needed.
- **Level up for less**: beside the profession window, the recipes that still give skill ordered by what one skill point costs at today's prices, the cheapest first.
- **The path to 300**, with or without the desktop app: the whole way from your skill to 300 at your auction house's prices: which recipe from which skill to which, about how many crafts, which recipes to learn and where (your trainer's own skill and price, or the item to buy and what it costs today), where each rank is learned for your faction, and one button that sends the recipes and the materials to the Buy tab in quantities that are enough 19 times in 20. On its own the addon works it out from the game: the recipes your profession window lists, the game's skill thresholds, your scan's prices.
- **Trainers as you meet them**: open a profession trainer and the addon notes at which skill and price each recipe is taught, so the path uses the trainer's own word instead of an estimate. Nothing is learned or bought by the addon.
- **Between auction houses**, with or without the desktop app: at one house the Buy tab lists what is worth buying there and selling at the other (your faction's or Blackwater), each line with its price ceiling; the tooltip of such an item says where to buy it, up to which price, and where to sell it. On its own the addon works it out from your scans of both houses.
- **Bargains and a week of prices on its own**: the addon keeps the last scan of every house and a week of each item's prices. From them: the price an item usually sells for, an estimate of its sales a day, the bargains of the house you are at (on the Buy tab and in Auctionator's *Bargains* list), an item's week as a chart, the market's move. Each figure says it comes from your scans and how many hours it rests on.
- **Windows that behave like the game's**: every panel can be dragged by its title bar, stays where you leave it, and closes with the game window it belongs to.
- **Margins checked before you buy**: at the auction house one press searches the plan's materials and the products they become, and prices every planned craft again on the books just read. Materials for a craft that has turned to a loss are set aside, and it says which.
- **Craft queue** beside the profession window: the planned crafts, how many your bags allow, one click per batch.
- **Auction panel** (when you do not use Auctionator): buy within a price ceiling, post in the right price band, find and cancel undercut auctions.
- **Helpers**: collect all auction mail in one click, take the plan's reagents from the bank, buy vendor reagents at the merchant.
- **Records for the app**: gold, bags, bank, mail, professions and recipes, auction invoices, gear and talents, so the desktop app can plan with what you actually own.
- **Languages**: English and Italian.

## How it plays

- **One press, one action.** Buying, posting, cancelling and crafting happen only when you click or press a key, one action each. Nothing is bought, sold or cancelled by itself; no timer or loop runs an auction action.
- **It advises, you decide.** The seller's guard, the margins check and the plan say what they see and why; the game's own buttons stay yours.
- **No fast buying.** There is no sniper: purchases stay within the price ceiling and the spending limit of your plan.
- **Free, no account.** No subscription, no paid features, no ads, no sign-up.
- **Your data stays on your computer.** The addon has no network access (no addon does); nothing is shared with a guild or anyone else.

## How it works

1. Install the addon (this page) and, if you like, the desktop app for macOS or Windows (free, from GitHub).
2. Play: the addon records what the app needs. When the game saves (`/reload` or logout), the app imports it and writes your prices and lists back into the addon.
3. In game, follow the cycle: buy the materials (Auctionator list), collect the mail, craft (craft queue), sell (tooltip prices).

Without the desktop app the addon still guards your posts, shows the profit of every recipe you know, finds the bargains of your house and what to carry to the other one, lists what to sell from your bags at today's price, keeps a week of prices from its own scans, works out each profession's path to 300, collects mail and checks your auctions. The app adds what an addon cannot do: sales measured for the whole region and hourly while you are not playing, alerts on your phone or Discord, the plan across all your characters and gear points.

## Commands

| Command | What it does |
|---|---|
| `/ac` | Open or close the terminal |
| `/ac help` | Help |
| `/ac scan` | Full auction house scan (also automatic when you open the auction house) |
| `/ac minimap` | Show or hide the minimap button |
| `/ac guard` | Turn the seller's guard off or on |
| `/ac recipes` | Recipes on sale worth buying for your professions |
| `/ac status` | What the addon knows: app data, lists, character |
| `/ac ah` | Show or hide the auction panel |
| `/ac hud` | Show or hide the Next step panel |
| `/ac shop` | Print the shopping list |
| `/ac selftest` | Check which game functions the addon can use on your client |
| `/ac lang en` / `it` / `auto` | Addon language |

## Frequently asked questions

**Is Azeroth Capital free?** Yes: the addon and the desktop app are free, with no account, subscription or ads.

**Does it work with Auctionator?** Yes. It fills Auctionator's shopping lists and records the purchases you make in Auctionator's window. Auctionator's own selling and undercut features keep working as usual.

**Is it an alternative to TradeSkillMaster on WoW: Forever?** It covers similar ground (prices, crafting profit, shopping lists, auction tracking) with a different approach: a desktop app does the analysis and the addon stays light. It needs no TSM account.

**Does it protect me from bait listings?** Yes: the seller's guard compares the price you are about to post with what is really on sale (the search your sell window just made, or your last scan) and warns when a few cheap units are far below everything else, when a merchant pays more, or when the price is far under today's. It only advises.

**Does it automate the auction house?** No. Buying, posting, cancelling and crafting are always your click or key press, one action each. The *Next step* key makes that one press per action: a whole shopping line per purchase, a whole craft batch per press.

**Do I need to scan or install the app to see prices?** No. With Auctionator installed the addon reads the prices it already has. A scan of yours (it starts by itself when you open the auction house, about every half hour) or the desktop app's hourly data replace them when they are fresher.

**Where do the prices come from?** From Umbral Market (hourly prices for WoW: Forever, credited in every tooltip) and, if you add your own Battle.net API key in the app, from Blizzard's official auction data, which the app also uses to measure sales in your own auction house.

**Which game versions does it support?** World of Warcraft: Forever (interface 16001), every ruleset (Normal, PvP, RP, RP-PvP) and both factions plus the neutral auction house.

**Which computers does it run on?** The desktop app runs on macOS and Windows (one installer, it stays in the notification area and keeps the addon up to date). The addon itself works on any computer.

**Is my data shared?** No. Everything stays on your computer; the addon has no network access, as no addon does.

**How do I report a bug?** Open an issue on GitHub: <https://github.com/Natsume911/Azeroth-Capital/issues>. Include the output of `/ac selftest`.

## Links

- Source code and desktop app: <https://github.com/Natsume911/Azeroth-Capital>
- Price data: Data by Umbral Market, <https://umbralmarket.com/forever>
