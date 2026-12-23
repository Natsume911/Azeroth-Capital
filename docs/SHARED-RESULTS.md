# Shared results

Nothing leaves your computer unless you say yes. This page says what a yes sends, why it is asked, how to stop, how the results are used and tested, and how the project's owner sets it up.

## Why it is asked

The addon says what a farming place gives an hour, what a craft will earn, how likely a goal is. Those figures start from the game's rules, prices and a few typical paces. Only real play says how close they come, and one player's week says little: a hundred players' weeks say it for everyone.

## How it is asked

The app asks once, in plain words, with two buttons of the same size: yes, or no. Nothing is chosen for you, and nothing of yours is sent while you have not answered. The question appears only when the site takes results: until you answer, the app asks the site that once a day, with a request that carries nothing of yours. The answer can be changed at any time in the app's settings. After a no the app does not even ask the site whether it takes results.

The addon asks nothing and sends nothing: the game gives an addon no internet. Without the app, `/ac share` shows the same card as text to copy, and [azerothcapital.com/share](https://azerothcapital.com/share/) reads it, says in words what is in it, and sends it if you click *Send these results*.

## What is sent

One card a week, with totals only:

| Part | What it says |
| --- | --- |
| The week | the calendar week (`2026-W52`), the game's build, the addon's version, the region, the kind of house (normal, PvP, RP, Hardcore), the character's level in bands of five |
| `farm` | by place (the zone and the creature or node farmed most): minutes, all the kills, nodes and casts of those minutes, which creatures and nodes, what dropped, coins, level band, alone or in a group |
| `advice` | by kind of advice (craft, resale, farming…): how many times you followed it, the gold it said and the gold that came, the minutes it said and those it took |
| `lots` | your auctions: how many sold, expired or were cancelled, by the units listed cheaper when you posted and by length |
| `goals` | goals reached and missed, by the chance the addon had said, in tenths |
| `disenchants` | what came out, by quality, kind and level band of the item |
| `crates` | the Merchant's Favor each kind of sealed crate paid |

**Never in it:** a name (character, guild, realm, seller), the gold you own, a price you paid, a day or a time, anything you typed. Of the farming places, what was seen only once or twice stays out too: a place farmed for less than ten minutes, the name of a creature killed fewer than five times, an item looted fewer than three times. The other rows have no such floor: a single auction, craft or crate makes one. A craft you followed has its gold there to the copper, never which item it was or on which day.

Beside the card there is a **random number**, made for this and tied to nothing else, so that a player's weeks count as one player's, and a **secret** with it, so that nobody else can replace or delete your cards. *See what is sent* in the app is the text sent, to the letter; the page shows the same.

The app sends the card of the week once a day at most, on the round of its other daily downloads, to one address: `https://azerothcapital.com/api/share`. If the site does not answer, it tries the next day and says nothing. A week can be replaced while it runs and during the one after; then it is final.

## What the site keeps

The site's function (`site/functions/api/share.js`) checks every field against fixed bounds and refuses a card with a field it does not know. It stores the card, the week, and two hashes: of the random number and of the secret. It stores no address, no time and nothing about the browser or the computer. To slow a flood it counts an address's last requests, and the new players it brought, in memory only and for an hour at most. Cards are deleted after twelve weeks. The database keeps backups of its own (Cloudflare's *Time Travel*: 7 days on the free plan, 30 on a paid one), so a deleted card can be in them for that long.

## How to stop

- **In the app**, *Settings* › *Data*: the switch turns sharing off and nothing more is sent. *Stop and delete my results* also asks the site to delete every card of yours; if the site does not answer, the app asks again every day until it is done.
- **Without the app**: paste the text of `/ac share` in [the page](https://azerothcapital.com/share/) and click *Delete my results from the site*.

If you play on two computers that do not share the addon's saved data, each has a number of its own: they count as two players, and each stops and deletes its own cards.

Delete your results before removing the app or the addon's saved data: the secret that deletes your cards is there. Cards left behind go by themselves after twelve weeks.

## How the results are used, and tested

Once a day `site/learned.py` reads the cards and works out the figures. Cards come from anybody, so none is believed on its own:

1. A card no week of play can make is dropped.
2. **One voice a player.** All the weeks of a player are one value for each figure, however much they played.
3. **The middle value** of the players counts. For goals, reached or missed, each player's share counts once. Nothing is said under 3 players.
4. The value is **drawn toward the figure in use**, as if five players had said that one. Under 10 players it moves it 1.3 times at most, and never more than twice; the range beside a pace never goes past twice either.
5. **It must win.** A figure is worked out on the earlier weeks and tried on the last closed one: it is kept only if it comes closer to what that week's players found than the figure in use. Where there is none in use (a crate's Favor, a place's loot), it takes 10 players and the same found again on that week (within 10 % for Favor, 25 % for loot).

The tests (`site/tests/test_learned.py`) try it on invented players and on invented attackers: one, three among honest players, three with nobody else.

The page [What players' results say](https://azerothcapital.com/results/) shows the figures from 30 players on. Before, it says how many are missing.

The site leads to its share page only once the version players can download has the card to share (0.20) and the collection is set up (step 3 below), and to this one only once it has figures to show.

### learned.json

The file goes on the draft release `market-data`, beside the market's files. At each release the addon takes from it the paces measured by ten players or more (`scripts/release-prices.sh`: they go beside the starting prices), and the website its page every hour.

| Key | What |
| --- | --- |
| `v`, `made` | the format (1), when it was made |
| `shared`, `players` | players with a card, and those with one in a closed week |
| `weeks`, `checked` | the closed weeks read, and the one the figures were tried on |
| `dropped` | cards refused |
| `pace` | `c` (kills an hour, by the first level of the character's band: `"35"` is 35-39), `o` (herbs and veins), `f` (fishing). Each entry: `hour`, `low` and `high` (between a quarter and three quarters of the players), and the three below |
| `advice` | by kind, `gold` and `minutes`: `factor` is what came over what was said, of what was sold or done (auctions that expired are in `lots`) |
| `goals` | by tenth of the chance said (`"6"` is 60-69 %): `said`, `came` |
| `crates` | by the crate's item: `favor` |
| `spots` | by zone and creature or node (`"1429:c117"`): `hour`, and `loot`, the units in a hundred kills by item, with `players` |
| `tried` | what did not come closer, with its value: for reading, never for use |

Every figure has `players`, `in_use` (the one it was tried against), `error` and `error_in_use` (how far each was from the last closed week; for goals the mean square, for the rest the middle distance as a logarithm). A figure that is not there has not won: the one in use stays.

## For the project's owner: the setup

Until step 2 the site answers that it takes no results: the app does not ask and the page only reads the card.

1. **The database.** In Cloudflare: *Storage & Databases* › *D1 SQL database* › *Create*. Name: `azeroth-capital-share`. If the form offers a jurisdiction or a location, choose the European Union. There is no table to make: the function makes its own.
2. **The binding.** *Workers & Pages* › the site's project (`azeroth-capital`) › *Settings* › *Bindings* › *Add* › *D1 database*. Variable name: `SHARE_DB`. Database: the one above. Environment: Production. Save.
3. **The read key.** Make one of at least 32 characters, for example with `openssl rand -hex 32`. In GitHub: the repository's *Settings* › *Secrets and variables* › *Actions* › *New repository secret*. Name: `SHARE_READ_KEY`. The Website workflow hands the same key to the function (a secret of the Pages project with the same name) at its next run. To do it by hand: the Pages project's *Settings* › *Variables and Secrets* › *Add*, type *Secret*, the same name and the same value.
4. **Publish.** A binding or a secret counts from the next deployment: run the *Website* workflow, or wait for the next hour.
5. **Check.** `https://azerothcapital.com/api/share` opened in a browser says `"open":true`. Then run the *Learned figures* workflow by hand once: its log says how many cards it read.

Without step 3 results are taken, but nobody can read them and nothing is learned.

**To stop taking results**: in the Pages project's *Variables and Secrets*, set `SHARE_OPEN` to `off` and publish again. The app stops asking and sending; players can still delete theirs. **To delete everything**: the database's *Console*, `DELETE FROM cards;`. **A new read key**: put the new one in the GitHub secret; the next run of the Website workflow replaces the other.

The free plan is enough for a long time: a player is one row a week and one or two requests a day.
