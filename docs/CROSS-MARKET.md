# Cross-market: the three auction houses compared

Every region and ruleset of WoW Forever has three auction houses with their
own listings: **Alliance**, **Horde** and **Blackwater** (the goblin towns:
Booty Bay, Gadgetzan, Everlook). The app's *Cross-market* tab (in the
Market section), the
`capital markets` and `capital compare` commands and the addon's Buy tab
answer one question for your character: *what is the best trade I can make
now, where, with how much gold, and what does it rest on?*

This page says how every figure is worked out. The code is in
`crates/capital-core/src/cross.rs` (the sums) and
`crates/capital-engine/src/cross_market.rs` (the view and its sentences).

## What is compared, and who can trade where

- Only the three houses of **one region and one ruleset**. Normal, PvP, RP
  and RP-PvP are separate economies, and so are the regions: nothing moves
  between them, and they are never added together.
- A character trades at **its own faction's house** and at **Blackwater**.
  The other faction's house is reached only by a **second character of that
  faction** in the same ruleset, with the goods handed over through a
  Blackwater auction. The app knows of that character when the addon has
  seen it.
- Blackwater's houses stand in Stranglethorn, Tanaris and Winterspring. A
  character too low for the easiest of the three is not told to trade there
  (`world::blackwater_in_reach`; in game `W.BlackwaterFor`, the same rule).
- A trade is **direct** (one character does it all), **with another
  character** (it takes the hand-off) or **out of reach** (no character of
  the other faction). Out-of-reach trades are listed after the others, with
  a score of 0, and never enter the plan of your gold. With no character
  imported, every house is looked at as reachable.
- Prices older than two days are not compared: the house is named as missing.
  Prices older than six hours are compared, but a trade that rests on them
  is speculative and never enters the plan of your gold.

Cross-faction mail and trade are taken as not existing on Forever, as in the
original game; Blackwater is the only bridge. This rests on the game's own
auction house rules, not on a test of ours.

## Fees

From the Forever client (changeable in Settings if Blizzard changes them):

| | Faction house | Blackwater |
|---|---|---|
| Cut on a sale | 5% | 15% |
| Deposit for 2 / 8 / 24 hours, of the merchant's price | 5 / 20 / 60% | five times as much |

The deposit comes back when the auction sells. What is expected to be lost
is `deposit × (1 − chance of selling within the listing)`.

## Sales a day: where the figure comes from

No source publishes what was sold at one auction house. The app keeps three
kinds of figure apart, and says which one stands behind every number:

| Label | What it is |
|---|---|
| **measured** | Seen at this very house: successive scans of its listings compared (with your Battle.net credentials), at least six hours of them in the last week. A listing that disappears is not taken as a sale by itself: one that goes while a cheaper one of the same item stays, or that comes back cheaper (a piece sold one by one, such as gear: that comes back at any price), is a cancellation. |
| **regional** | The price source's estimate of the region's average for a house. It is the same number in every house: fair for a faction house. |
| **scaled** | For Blackwater without measured sales: the regional figure times Blackwater's share of the faction houses' supply of that item. An estimate of ours: nobody has been seen buying there. |
| **none** | Not known. |

A trade whose destination rests on a *scaled* figure is always classed
**speculative**: the price listed there is what sellers ask, not what buyers
pay.

## What a quantity costs

The lowest price is never taken as the price of a quantity.

- **With the order book** (your own scan, or the official feed): the cost of
  `n` units walks up the listings.
- **With only a summary of the book** (the community feed gives the lowest
  price and a market value, the mean of the cheapest 15% of the units): `n`
  units cost the market value each, and no more than 15% of the listed units
  are counted on. Asking for more gives no price.

The comparison of an item shows what 1, 10, 50 and 200 units cost in each
house, or that there are not that many at a known price.

## Outliers and asking prices

- A price more than **4 times** away (above or below) from the median of the
  item's other prices (today's in each house, and each day of each house's
  last month) is an **outlier**: it is not taken as the market. A source that
  cheap is not bought from; a destination that dear is counted at the item's
  own month's median.
- A destination price more than **twice its own month's median** is a
  **spike**: the trade is classed speculative.
- An item not seen selling at least once a week is **dormant**: its listings
  are kept apart from the house's listed value (one listing at ten million
  gold is not ten million gold of goods).

## The sums of a trade

For `q` units bought at one house and sold at another:

```text
sell price        just under the cheapest listing where it is sold, never over the market value nor 1.5 × the usual price there
gross             q × sell price
cut               gross × the destination's cut
net revenue       gross − cut
hand-off          purchase × 15%, only with a second character (Blackwater's cut on an auction at the purchase price)
deposit           what listing q units for 24 hours costs; expected loss = deposit × (1 − chance of selling in a day)
net profit        net revenue − purchase − hand-off − expected deposit loss
capital           purchase + deposit
return            net profit / capital
days to sell      q / (sales a day at the destination × your share)
return a day      return / max(days to sell, 1)
liquidity-adjusted return   return × share expected to sell within a day
break-even        (purchase + hand-off + expected deposit loss) / q / (1 − cut)
most to pay       net of a unit sold / (1 + least margin + hand-off rate)
```

**How many units.** The least of: the units on sale under *most to pay*
(up the order book, or the cheap 15% of the listings); what the destination
takes, `sales a day × your share × 3 days`; and what your gold pays, deposit
included. *Your share* of a house's sales is the setting "share of daily
volume" (10% by default). A trade is listed only when it leaves at least a
10% margin on the purchase.

The risk of the hand-off (anyone can buy the Blackwater auction before your
other character does) is not priced: at the purchase price you would lose
only the cut. Such trades have their score halved instead.

## Liquidity score (0–100)

How readily an item changes hands in one house. Without sales a day the
score is 0, whatever is listed.

| Part | Weight | Measure |
|---|---|---|
| Velocity | 30% | sales a day on a log scale (0.1 a day: 0; 100 a day: 1), averaged with the item's rank among its category in that house (categories of 20 items or more) |
| Turnover | 20% | sales a day / (sales a day + units listed) |
| Cover | 15% | days of supply on a log scale (a day or less: 1; a month: 0) |
| Stability | 15% | 1 − volatility / 25% (unknown: half) |
| Continuity | 10% | days with a price among the last 14 |
| Depth | 10% | auctions on a log scale (100 auctions: 1) |

Volatility is the standard deviation of the day-to-day relative change of
the market value (at least six days of it).

## Data confidence score (0–100)

How far the data behind a figure can be trusted. It is a different thing
from liquidity: fresh, measured data about an item that hardly sells scores
high here and low there.

| Part | Weight | Measure |
|---|---|---|
| Freshness | 25% | prices up to 2 hours old: 1; two days old: 0 |
| Sales | 25% | measured: hours observed / 24 (at least a half); regional: 0.5; scaled: 0.25; none: 0 |
| History | 15% | days with a price among the last 14 |
| Sample | 15% | auctions / 5 (one listing is not a market) |
| Price | 10% | 0 when the price is an outlier |
| Depth | 10% | 1 with the order book, 0.5 with its summary |

A trade carries the lower confidence of its two houses.

## Opportunity score (0–100)

Seven measures, each from 0 to 1, times its weight. The detail of a trade
shows the points each one adds.

| Measure | Default weight | Full marks |
|---|---|---|
| Margin (net profit / purchase) | 20 | at 50% |
| Return a day | 20 | at 10% a day |
| Liquidity (score where it is sold) | 20 | 100 |
| Data confidence | 15 | 100 |
| Time to sell | 10 | within a day (none at a week) |
| Price stability where it is sold | 5 | no volatility (none at 25%) |
| Room in the market | 10 | no supply listed there (none at 10 days of supply) |

The weights are a setting (*Settings → Score of the trades between
markets*). They are proportions: the score brings them to 100 in all, so a
weight set by hand cannot push it over 100.

A trade that takes a second character scores half; one out of reach, 0.
Trades worth less than 50 silver are listed after those worth the trip.

## Classes

The first that applies:

| Class | When |
|---|---|
| Inaccessible market | the character cannot reach one of the two houses |
| Speculative | confidence under 50, an outlier on either side, a destination on *scaled* sales, or a destination spike |
| Capital trap | more than 14 days to sell, or under 2% of the supply sells a day |
| Saturation risk | more than 10 days of supply already listed where it is sold |
| High liquidity | liquidity 70 or more where it is sold |
| Low competition | 3 auctions or fewer where it is sold |
| Cross-market arbitrage | everything else that pays |
| Immediate flip | bought and listed again in the same house (see below) |

## Bargains within one house

Items that sell often and today cost at least 20% less than their usual
price (the app's *Bargains*, in the Trade section) stand among the trades between houses, with the
same score: the same gold can go to either. Without the order book, such a
bargain is **one unit**, the listing at the lowest price: the only one the
price summary vouches for. In game the price ceiling buys what is really
there, up to what your share of the sales can resell.

## Your gold over the trades

The plan takes the trades your character can make itself, leaves out the
speculative ones, the capital traps and the saturated markets, and those
worth less than 50 silver. The gold goes first where it returns most a day;
a trade the gold left cannot pay whole is sized again on what is left. One
trade per item. The list shows what earns most a day first, and its first
line is the answer to *what is the best trade I can make now*.

## Where to sell what you hold

For every unbound item in the bags, bank and mail of your faction's
characters in this ruleset: what the lot brings at each house, after the cut
and the deposit expected to be lost, and how long your share of the sales
takes to move it. Another house than your own is advised only when it brings
at least 10% more; a merchant, when it pays at least as much as the best
house. Advice to sell at Blackwater on *scaled* sales is marked as resting
on an asking price.

## A house at a glance

Items, auctions and units listed; listed value (dormant items apart, and an
outlier counted at the item's other prices); turnover a day, with where the
sales come from; days of supply (listed value / turnover); the median price
of an item; the change of prices over a day, a week and a month (the
turnover-weighted median of the items' changes, with at least 20 items);
the median volatility; the age of the data; the share of items with sales
and with a week of history; the median confidence. By category: listed
value, turnover, days of supply, median liquidity, and the **price index**,
the median of its items' prices over their cheapest house (1.00 is the
cheapest house for the category).

## In game

The app writes each character's plan of trades between houses into the
addon's data. At the auction house the **Buy** tab lists what to buy *in
that house* and sell at another, each line with its price ceiling: at
Blackwater you find what to bring home, at home what to bring to Blackwater.
An item's tooltip says where to buy it, up to which price, and where to sell
it. Every purchase stays your click, within the ceiling.

## What it does not do

- It does not know what was sold at Blackwater unless your own scans
  measured it.
- It does not price the time of the trip, nor the risk of the hand-off.
- With the community feed's summary of the book it cannot see how many
  units stand at each price: it counts on the cheap 15% and no more.
- Deposits rest on the merchant's price of the item; an item without one
  pays no deposit to speak of.
