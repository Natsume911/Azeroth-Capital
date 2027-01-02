# Vendor flipping

Auction listings that cost less than what a merchant pays for the same
units. You buy them and sell them to any merchant, and you earn the
difference at once. Nothing here depends on price history, sales a day,
liquidity or a forecast: profit is what the merchant pays minus what the
listing costs, in whole copper, on the units the listing really has.

The section is called *Sotto il prezzo del mercante* / *Under merchant
price*, in the terminal (`/ac vendor`, a view of the *Compravendita* /
*Trade* tab) and in the desktop apps (a tab of the *Commercio* / *Trade*
section).

## How it works

1. **Merchant prices come from the game client only.** Each item's
   `sellPrice` (`C_Item.GetItemInfo`, the 11th value) is what a merchant
   pays for one unit. It is never the merchant's own asking price, and it
   never comes from a database outside the client.
2. **The full scan is reused.** Scan.lua's `ReplicateItems` read already
   goes through every listing of the house, in slices of 1,500 a frame.
   Each listing is handed to `Vendor.Collect` in the same pass: one table
   lookup per listing, and one client call per new item. There is no second
   scan.
3. **Unknown prices are loaded, never guessed.** An item the client has not
   loaded is requested with `C_Item.RequestLoadItemDataByID`, 100 at a time,
   every half second. Its listings wait (at most 150,000), and the answer
   comes with `GET_ITEM_INFO_RECEIVED` or `ITEM_DATA_LOAD_RESULT`. A request
   with no answer after 8 seconds is sent once more; an item the client
   cannot load after two tries is *missing* for that scan (it is asked
   again at the next one). It is never counted as zero and never priced
   from elsewhere. A scan with missing prices says so on the list
   (*incomplete: N items without a price*), and an opportunity of an item
   not priced this time, or of a scan cut short, is never recorded as
   gone. While prices load, the list shows what
   is known so far and says so. It is final once every price has come, or
   after 120 seconds.
4. **The opportunities.** These come from `V.Opportunities` and
   capital-core's `vendor_flip::opportunities`:
   - **A commodity** (bought by the unit, the cheapest first, as the server
     sells it): its listings are grouped by unit price. A level counts when
     its unit price is below the merchant's. A total that is not a whole
     multiple of its units is rounded up, never in the buyer's favour.
   - **An item's auction** is bought whole: it counts when the merchant
     pays more for its units than its buyout.
   - **No filter on liquidity, volume, history or count.** A single listing
     is an opportunity. Profit, investment, revenue and return (in basis
     points) are whole copper.
5. **The plan with your gold.** `V.Optimize` and `vendor_flip::optimize`
   use the character's gold less a reserve (0, 10, 25 or 50 %, an option).
   - **Everything fits:** everything is bought.
   - **Otherwise, an exact search.** It is a branch and bound over the
     lots. A commodity level is split into 1, 2, 4… units, so any number of
     its units can be chosen. An item's auction is all or nothing. The
     first answer is the densest lots that fit.
   - **It finishes, or settles.** The search stops after 20,000 steps. When
     it finishes, the plan is the most the gold can earn: "the most". When
     it stops early, it is the best found and says so.
   - **It does not just sort by return.** With 1s to spend and auctions
     earning 30c on 60c, 24c on 50c and 24c on 50c, it buys the two that
     earn 48c, not the one with the best return.
   - **A commodity's units are taken cheapest first**, as the server sells
     them.
   - **The bags (an option, off by default).** Auction purchases arrive by
     mail, so the bags only limit the trip to the merchant. When the option
     is on, the purchases with the least profit per bag slot are dropped
     until the rest fit, and the plan is then marked "best found".
6. **Every purchase is checked again, and is your click.** In the
   terminal's tab at the auction house:
   - **A click on a row searches the item again.** Searching needs no
     click. The answer says what earns *now*: the units on sale under the
     merchant's price, their price, and the merchant's price as the client
     gives it this moment. The scan's line is replaced by what was found.
   - **A line that no longer earns is withdrawn at once.** This covers sold
     out, a dearer price, or no merchant buying it. The record says why.
   - **Buy**, your click, makes one game action:
     - a commodity: `StartCommoditiesPurchase`, for the units your gold
       less the reserve pays for, the cheapest first;
     - an item: `PlaceBid` on its most profitable auction that your gold
       pays for, for its buyout, after the merchant's price is read again.
   - **The server's final price comes before Confirm.** For a commodity,
     the server's total (`COMMODITY_PRICE_UPDATED`) must stay under what the
     merchant pays for those units. If it does not, the purchase is
     cancelled and the line withdrawn. A higher but still profitable total
     is said, with the new profit, before **Confirm** (your second click).
     At that click the merchant's price and your gold less the reserve are
     read once more; if either no longer allows it, the purchase is
     cancelled.
   - **Profit is called theoretical until a merchant pays it.**
7. **The record and the accounts.**
   - **One record of each purchase.** The ledger (AuctionQueue.lua's
     `Q.Record`) records every purchase once, whichever window made it. A
     purchase of an opportunity, ours or made in the game's own window
     under the merchant's price, is marked `vf` and its units go to `hold`.
   - **Sales to a merchant.** Each character holds its own units (its
     bags are its own). With a merchant open, units of that character's
     `hold` that
     leave your bags while your gold grows by at least what the merchant
     pays are a sale. The record notes the money and the units' cost. A
     buyback in the same visit takes the sale back.
   - **The app.** It reads the record and puts each sale in the ledger once,
     as money from a merchant (`vendor_sale`, id `flip-<character>-<time>-<item>`).
     The auction purchase is already there from its mail, so nothing is
     counted twice. Reading the same save again changes nothing.
8. **Alerts.**
   - **Visual (on by default):** an item of the news feed, whose click opens
     the item's row; with a gold of profit or more also one line in the
     middle of the screen, unless something is being followed.
   - **Within your gold:** it tells as many units as the purse buys, the
     cheapest first, and nothing of what it cannot pay; *and N more* counts
     only the others the same gold pays after it. What is left out is not
     counted as told: a later scan tells it when there is the gold, and an
     offer told in part is told again when the purse buys all of it, or at
     least twice the gold told.
   - **Sound (off by default).**
   - **Thresholds:** profit (any, 10s, 50s, 1g, 5g; 10s by default) and
     return (any, 10 %, 25 %, 50 %, 100 %; 10 % by default).
   - **No spam:** an opportunity is alerted once in 6 hours, at most one
     alert every 30 seconds (the best of those waiting, *and N more*), and
     never in combat.

## Where it shows

- **Terminal, *Trade*, view *Under merchant price*** (`/ac vendor`):
  - **The table:** item with icon, buy price, merchant price, quantity,
    investment, profit, return, age and how the merchant price was read
    (*verified* this session, *remembered* under this build, *checked
    now*).
  - **Sorting and filters:** a click on a header sorts, a right click
    cycles its filter (cheapest price at most, merchant price at least,
    quantity, investment at most or *your gold*, profit, return, age,
    verified only, commodities or items). A search box filters by name.
  - **Above the table:** how many there are, the capital, the profit, the
    best one, and what your gold earns.
  - **Under the table:** the chosen line's check, then **Check**, **Buy**
    and **Confirm**, and **Scan now** (the server allows one scan every 15
    minutes).
- **Auction house:** a *Vendor: N +profit* button on the game's window
  opens the tab.
- **Minimap:** a green count on the button's edge, and a line in its
  tooltip.
- **Options:** *Avvisi sotto il prezzo del mercante* / *Under merchant price:
  alerts*, *Suono sotto il prezzo del mercante* / *Under merchant price: sound*. `/ac vendor alerts|sound|reserve|bags|diag`.
- **Desktop apps** (*Commercio › Sotto il prezzo del mercante* / *Trade › Under merchant price*, Mac and Windows):
  - **Opportunities:** the last scan's listings, worked out again with the
    shared Rust engine, and the plan with the gold of the character who
    scanned.
  - **Numbers:** invested, realised, the potential not exploited (what was
    withdrawn), the realised return, the median time from finding to
    buying, and the units still to sell.
  - **The record and the scan's coverage.**

The addon works fully without the desktop app.

## Diagnostics

`/ac vendor diag` and the apps show:

- listings read;
- unique items;
- merchant prices known, and items no merchant buys;
- missing prices;
- coverage (known or none, over items);
- requests still pending;
- errors;
- merchant prices Blizzard changed since they were read;
- scan time;
- opportunities found and withdrawn.

## Saved data

- `db.items[id]` (the item facts already there) gains `v`, the client
  build number the price was read under, and `n`, the item's name in the
  client's language:
  - a price read under another build is not used until the client gives it
    again;
  - the client's price, when it differs from the saved one, replaces it and
    counts as *changed by Blizzard*.
- `db.flips` holds:
  - `last`: the last scan's listings under the merchant's price, at most
    2,000, with:
    - the prices and their states;
    - the stack sizes and commodities;
    - the gold, the reserve and the free slots;
    - the diagnostics;
  - `log`: found, withdrawn, bought and sold, at most 500 lines and 30
    days;
  - `open`: opportunities seen and not yet bought or gone;
  - `hold`: units to sell to a merchant, by character (`{ [GUID] = { [item] = { n, c, at } } }`);
  - `seen`: alerts given.

  No seller's name is ever saved. Your own listings are left out by
  comparing the seller with your name on the spot.

## Rust/Lua parity

The same rules, in the same order and with the same arithmetic, are
written in Lua (`Vendor.lua`) and Rust (`capital-core/src/vendor_flip.rs`).
Products of two amounts and shares of one are compared in doubles on both
sides, so they agree even past 2^53.

`fixtures/parity.lua`'s `vendor_flip` holds ten cases that both test
suites must answer alike: price levels, the best return losing to the most
profit, a commodity bought by the unit, a stack bought whole with two bag
slots, variants, rounding, no gold, and sixty auctions with two
commodities.

The large case's optimum was checked against an independent knapsack over
every unit. The same case with the search stopped after 40 steps checks
that both sides settle on the same "best found".

The addon's own save after its test (`fixtures/vendor_harness_output.lua`,
written by `addon/tests/test_vendor.lua`) is read by the engine's test.
That test checks:

- the same number of opportunities as the addon found;
- the plan within the budget;
- the sale in the ledger once.

## Limits

- **Variant prices.** A variant's own merchant price (a random suffix,
  bonus ids) is read from its link (`GetItemInfo(link)`), only for listings
  under the base item's price.
  - A variant whose merchant price is higher than the base item's, listed
    between the two prices, is not found. On classic items suffixes do not
    change the merchant's price.
  - When the auction window closes before a weapon's or armour's link is
    read, that listing is left out.
- **Commodities are told apart by stack size** (stackable and plain) until
  a search of the item says which it is. The purchase follows the search,
  so a wrong guess only changes how the plan groups the units.
- **Merchant sales are recorded only while a merchant is open.**
  - A sale is counted when the units leave your bags and your gold grows by
    at least what the merchant pays.
  - Units destroyed, mailed or posted are not sales; they stay "to sell"
    for 30 days.
  - A sale during a disconnection with the merchant open is not recorded.
- **The age of an opportunity.**
  - Older than 30 minutes, it is shown as old.
  - Opportunities of another house are shown with their house and cannot
    be bought until this house is scanned.
- **The bags option fits the plan by dropping purchases** (least profit
  per slot first). It does not search the best combination again.
