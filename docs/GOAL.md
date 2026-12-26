# A gold goal from nothing

How Azeroth Capital plans a goal such as "100 gold in a week" for a
character that may have 1 copper, says how likely it is before starting,
guides the player step by step, and corrects itself from what really
happens. The rules live in the engine (`crates/capital-core/src/ladder.rs`)
and, the same rules and the same random draws, in the addon
(`addon/AzerothCapital/Goal.lua`): the addon alone gives the same answer as
the app. The shared cases are `goal_*` in `fixtures/parity.lua`.

## The goal

A goal is three choices, never a typed number:

- **the target**: 50, 100, 250 or 500 gold, or the next round amount above
  what the character has (10, 25, 50, 100, 250, 500, 1,000 gold and on);
- **the deadline**: a week, two weeks or a month;
- **the play time a day**: the time chips of *Today*. Until a week of play
  is measured they give the stated minutes of *Today* (little time 20, the
  usual 45, plenty of time 90 minutes a day); from seven days played on, the
  quarter, the middle and three quarters of the player's own minutes a day.

The days played are measured too: from seven days known, the share of days
the character played. Until then the plan takes the player at their word
(the time chosen, every day).

## What the character can do

Each thing the character can do is an *activity*, with where each of its
numbers comes from:

| Activity | Gold an hour from | Its limit a day |
|---|---|---|
| A spot this character farmed, wherever it is | all the loot of its sessions there over all their minutes (10 active minutes or more), at the prices of its faction's auction house; a kill of it is weighed with 30 of what the catalogue says of the same kills, so a lucky drop in ten minutes does not make an hour | the house's demand for the loot (past it, the loot counts at merchants' prices) |
| What the bags hold | merchants' prices (junk) and the house's prices (what sells at auction; only the posts whose deposit the gold in hand pays, and they come before any purchase takes that gold; in the addon alone, a price nobody is known to have paid, with too few on sale to say it sells, counts for ten times a merchant's at most) | once |
| Merchant goods resold at auction, vendor flips | the house's prices and the minutes of an action | a day's sales |
| Crafts | Today's plan (the app) or the recipes that pay (the addon alone) | the share of the product's sales a day |
| Bargains, carries between houses, gear to disenchant | the house's prices | once (what is on sale now) |

The odds rest on nothing else, so they are the same wherever the character
stands, and the same in the app: no spot of the map around it, no pace
carried over from another spot, no typical figure ever enters them, and
Blackwater's auction house open for a minute changes nothing. When nothing
is farmed yet there are no odds: the first step is to farm ten minutes, at a
place that is named, and the odds wait for it: the session under way counts,
the minutes left are said, and the odds are there at ten active minutes
while the farming goes on (`test_firsthour.lua` plays that first hour).
Trades and crafts alone give no odds either: they say nothing of the days
ahead. A spot nearby that may make more than the best one farmed (at the
player's pace elsewhere, or by arithmetic, each counting for less: see
[ADDON.md](ADDON.md)) is an offer beside the odds, never part of them:
*Nearby may pay more: Demo Wolf · Elwynn Forest 40.0, 60.0 · try it for 10
minutes*.

The pace on other spots serves the lever *taking up herbalism* (or mining),
the herbs and veins of a skill the character lacks at the account's
gathering pace, and the farm lists. It is the character's own for creatures,
and every character's of the account for herbs, veins and fishing (a node's
pace depends on the route more than on the class). In it the recent sessions
count more, one of a week ago half of today's, and for creatures those near
the character's level too, half every five levels (a character that levels
kills faster, and its old sessions would keep its pace down).
Once sessions are checked, the real gold an hour of play stands in when no
spot is measured.

## A day's plan: time and gold

A day has the chip's minutes (today, those still to play) and the gold
less the reserve (the share kept aside). They go first where they bring the most:

- with little gold, the return on the gold decides (a resale that doubles
  its money every day before a craft that ties up ten times as much);
- with little time, the gold an hour decides.

The plan works out four orders and keeps the best: the gold an hour, the
return on the gold for each day it is tied up, and the return left once the
time is paid at two prices. Against the most any division of that time and
gold could bring, it falls short by 0.5 to 0.7 % on average on random days
with 4 to 15 purchases to choose from (two orders alone, as in 0.18: 1.1 to
3.6 %), 5 % when the first unit of most things is dear.

A purchase is judged on what lots really fetch, not on the price hoped for:
one whose margin that takes away is not made. Once the gold and what is on
sale for the next days make the target, nothing more is bought.

An activity that needs gold starts only when its first unit is paid for;
no more is bought than the gold less the reserve; nothing is done past the
house's demand; a purchase whose gold would not be back by the deadline is
not made. With 1 copper, only what needs no gold fits: farming, gathering,
selling what the bags hold. As the gold grows, merchant resales and vendor
flips come in, then crafts, then trading at the auction house: the
*capital ladder*. Nobody sets the rungs by hand: each comes in on the day
its first unit is affordable and it pays more than what it replaces.

## The ladder and the odds

The **ladder** is the average path: each day planned again from that day's
gold, a day worth its plan times the share of days played, purchases back
with their profit when their goods sell. It says when each rung comes in.

The **odds** come from 500 simulated paths of the days ahead, as the gold
goal's odds do:

- a day is played or not (the share of days played);
- a day's gold varies around the plan (a spread of 0.22, the plan's value
  from one day to the next on a real month of a European house, until three
  sessions of the player's own measure theirs);
- the pace itself is only as sure as what measured it. Each path draws once
  how far the real gold an hour is from the figure, for all its days: within
  a third or so after a dozen kills or nodes (ten minutes), a quarter after
  twenty, a tenth after a few hundred (the spread of its logarithm is
  the root of 1.5 over the kills, and never less than 0.1). So a goal
  within reach is less sure on ten minutes of farming, and one out of reach
  is not ruled out;
- the minutes are minutes of play, and a pace is an active hour's: a farm's
  gold counts for the share of the minutes really farmed, that of the
  character's own sessions (active minutes over those from the first event
  to the last), weighed with half an hour at 92 %;
- the market drifts: the part of a day's gold that rests on auction prices
  moves with a market regime whose spread grows with the days as it did on
  that house (0.22 after a day, 0.33 after three, about 0.6 from a week on);
- each lot put on sale draws what lots really fetched: half of them all of
  the price at once, one in ten at most 81 % of it, one in fifty 40 %, part
  of it one or two days late (7,296 lots of two European houses, 19 days,
  each a quarter of a day's sales, posted under the lowest price and at most
  1.25 times the usual one, followed through the hours after; what did not
  sell in three days counted at a merchant's price, less its deposits). On
  average 95 %. So a purchase can lose gold, and sell late;
- the gold of a purchase comes back only when its goods sell; loot sold at
  auction counts from the next day;
- the goods already on sale count with the gold, at the same odds (net of
  the house's cut; a price over 1.25 times the usual one counts for
  nothing), and in the game so does the gold of what sold and still waits
  at the mailbox.

They say **the chance by the deadline**, the chance by every day after, and
**the day by which it is likely**: 8 paths in 10 have arrived. When the
deadline is not likely, the answer says so and gives the day that is ("100g
by 28 December: 35% · likely by 14 January", the chance to the nearest 5 %:
500 paths support no finer figure). A goal not likely within 120 days says
that too ("With this plan it is not likely even in 120 days.").

When the deadline is not likely (the chance by it under 8 in 10: the
likely day after it, or none), the goal offers the one that is, with a
button that switches to it in one click (the time chip kept): the next
longer deadline of the presets that makes the same amount likely ("With
more time: 100g by 4 January: 85% · likely by 1 January", *Switch to 1
month*); when none does, the largest smaller amount likely within a month
(the presets and the round amounts above the gold: "A smaller goal: 50g by
4 January: 90% · likely by 24 December"); when that neither, the likely
day alone, as before. Its odds are worked out as the goal would be once
switched to (set today, its own draws), so they are the odds then shown.

The **lever** is the one change that moves the odds most, worked out on the
same draws: more time a day (the next chip), one more day a week, a
gathering profession taken up (when its pace is known on another character
of the account; only the nodes a new gatherer gathers), the reserve put to
work.

## The next steps

The day's plan is cut into single trips, at most three at a time. In the
game, what the character holds and can turn into gold where it stands (at an
open auction house, at a merchant) comes first of all, before measuring a
spot. Then
selling what the bags hold (it is gold now), then the purchases and crafts
while in town (the merchant, then the auction house, then the profession
window), then farm blocks. A farm block lasts the chip's step (20 minutes
with little time, 30 with the usual, 45 with plenty), each followed by the
trip that sells its loot. The steps are worked out again after every action
(the gold, the bags, the minutes played), so each one done makes room for
the next.

## The checkpoints

Each play session (login to logout; a reload goes on with the same
session) is checked against the plan: the minutes played, the change of the
character's gold, and what the plan expected of those minutes. The addon
keeps the last 60 sessions of the goal's character (400 days at most), as
one short line each; the app reads them at the import.

What the player makes of the plan replaces the plan's figures little by
little: with *n* sessions, the plan's figures are multiplied by
*n / (n + 7)* times the real share (real gold over planned, between 0 and
3) plus *7 / (n + 7)* times 1. Planned is what the plan said before this
correction: against the corrected figures, a player at seven tenths of the
plan would have them stop half way. Seven is a starting value (a week), not an
estimate. The odds are worked out again with it.

## A goal that is an item

*I want this* makes an item of the auction house the goal: its lowest price
is the target, and the deadline the shortest preset with a third more days
than the plan's mean path needs (a month when none has them, two weeks
while no pace is measured). The game offers it on the item's page of the
auction house and in `/ac goal <item link>`, the app on the item's page,
only for an item dearer than the character's gold that the character does
not hold.

- **The target follows the price**: when the lowest price moves, the target
  moves with it and the goal says so, with the price when it was chosen.
  With nobody selling it, the last price stays.
- **Reached** means the gold is there, before the item is bought; from then
  on the goal stays reached, though the gold is spent on it.
- **The tooltip** of a weapon, a piece of armour, a bag or a recipe the
  character does not own and cannot pay yet says in how many days its gold
  would get there at the character's pace: the plan's mean path, no chance
  drawn, and nothing when no pace is measured.

## Goals that ended

A goal that ends (reached, not reached by its deadline, or dropped by the
player) is kept in one line: how it ended, the target, the gold at the
start, the days it took, the chance said at the start and the minutes
played; at most 40, 400 days. Two rules keep the record honest:

- a chance said for the first time after a third of the goal's time is not
  kept as the one *at the start*, and a goal set before this record existed
  has no start figures: they stay unknown, never worked out afterwards;
- a goal whose gold was already there when it was set is not one reached.

With two goals or more that ended, the record sets what happened beside
what was said: *Your goals: 3 of 4 reached · at the start I said, on
average: 75%*. Dropped goals are counted apart, never as missed.

## Where to find it

- **Addon**: *Today* has the goal's card (chosen in two clicks from chips:
  an amount, a deadline; the odds and the likely day in one line, a bar,
  the lever, the next three steps, the first of them the one action with
  its button), the next-step bar a thin goal line, the session's card
  *planned X, real Y* with the goal's odds now (from the third session, the
  last ten summed), and the welcome leads to a
  goal and its first step (docs/ADDON.md). `/ac goal` prints the goal, its
  odds, the lever, the rungs and the next steps; `/ac goal 100 week usual`, `/ac goal next month long`,
  `/ac goal clear`. The functions the addon's pages call are listed at the
  top of `Goal.lua` (`G.Set`, `G.Plan`, `G.Odds`, `G.Lever`, `G.Next`,
  `G.Checkpoint`). The odds take a tenth of a second or more in the game:
  they are worked out again when the goal, the day or the checkpoints
  change, and at most every five minutes as the gold moves, never in combat
  and never while a page is drawn (`G.Shown` shows what is kept, `G.Work`
  spreads the work over the next frames).
- **App**: a card on *Today* (Mac `ZeroGoalView.swift`, Windows
  `ZeroGoal.tsx`, the same words): without a goal, the presets, under the
  day's plan (over it when there is nothing to do), and a link to the form
  of the other goal (an amount, an exact day, a profession to 300);
  with one, under the next move, the gold against the target, the goal in one line (*250g by
  4 January: 35% · likely by 19 January*; *With this plan it is not
  likely even in 120 days.* when it is not, said only of a plan with a
  spot farmed; *farm 10 minutes and I'll tell you the odds* before one is), the lever (*Helps most:
  more time a day (90 min) (60%, likely by Friday)*), the rungs and the
  next three steps; *Details* opens the chance day by day as a chart,
  each rung with what, where, how long a day, the gold and the source of
  each figure, the levers and the sessions checked (planned beside real).
  The chance is said to the nearest 5 % ("under 5%", "over 95%" at the
  ends): 500 paths support no finer figure. Days are said as *today*,
  *tomorrow*, a weekday up to six days ahead, else the date. The Monte
  Carlo runs when the page opens and when the data are refreshed
  (`zero_goal`); the steps alone (`zero_goal_steps`) after each refresh
  and every five minutes while the page is open. In the engine's
  interface (`crates/capital-ffi`): `zero_goal`, `zero_goal_steps`,
  `goal_presets` (with the character it is for, the goals that ended and
  their record), `set_zero_goal`, `set_item_goal` and `clear_zero_goal`, with every block's and rung's what, where, minutes,
  gold and the source of its numbers.
- **Between the two**: the app writes the character's goal in the addon's
  data as soon as it is set or removed there, for every character of the
  house, the goal alone for one without lists (`AppData.lua`,
  `chars[guid].goal = { t, d, chip, at, i = the item wanted }`, or `{ off = when }` once
  removed there); at each login and `/reload` the addon takes it when it
  was set after its own goal and after its own last removal (`goalOff` on
  the character), and the import does the same the other way: the newest
  wins on both sides, and a goal removed on one side never comes back from
  the other's older copy. The game keeps the deadline when only the play
  time changes (the same `at`): the import takes that play time too.

## Its limits

- It cannot see a large purchase to come (a mount, training at a new
  level): the chance is "if you play as you said and make no extraordinary
  purchase".
- What a spot made is the average of all the sessions there, at whatever
  level they were; a session counts whole for the spot it had most of.
- It does not count the room in the bags: with full bags a farm block
  loots nothing, though the plan counts its loot.
- A pace of gathering measured on another character of the account counts
  as soon as it is there, so a creature spot of the character's own, not
  measured yet, is not asked to be measured first.
- A zone's level comes from the game where the addon noted it, else from
  its creatures in the catalogue; a fishing spot's skill is not known.
- What lots fetch was measured on two European houses for lots of a quarter
  of a day's sales: a larger lot, or a smaller realm, does worse.
- The market regime drifts both ways alike: a market that keeps falling for
  weeks makes the odds optimistic.
- A bargain found today is counted today only, though new ones will appear.
- The minutes of a trip the addon does not time (to a merchant elsewhere, to
  the other auction house) are its own hand-measured ones.
- The odds have not been checked against many players' goals: each player's
  own ended goals are, on their computer, against the chance said at the
  start (*Goals that ended*, above). Players who share their results add
  theirs (docs/SHARED-RESULTS.md); until enough have, there is no figure.
