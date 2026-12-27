"""Where bargains come back: the items of each house whose price fell under
the bargain rule's ceiling most often in the last days, in the order a buyer
who can ask the prices of a few of them should ask.

Of the bargains the rule finds (scorecard.app_bargain) one in three is gone
after an hour and half after five: a list of this morning names many that are
no longer there. But they come back on the same items. Over the 36 houses in December 2026, an item whose
day's lowest price was under the ceiling on none of the last seven days had a
bargain standing at a given moment once in a thousand; on seven of seven,
once in five (CHANCE). A list of the ninety items at the top of this order,
asked at one moment, held about six of the eleven bargains standing at a
house; of 270 about eight (docs/MARKET-DATA.md says how it was measured).

Each site build works it out from the collector's daily history and publishes
it as /prices/spots.json: the desktop app reads it once a day and works out
each item's ceiling at the prices of the moment; the addon's data pack
carries it for whoever plays without the app.

Python's standard library only.
"""
import math
import statistics

import market
import scorecard

VERSION = 1
DAYS = 7
# Days of prices an item needs of the seven.
LEAST_DAYS = 5
# The items kept for a house: three questions of the game's own search
# (Spots.lua asks 90 items at a time).
LIMIT = 270
# The chance that a bargain stands at a given moment, by how many of the last
# DAYS days the item had one (36 houses, two collections of 26 and 27
# December 2026, 93,554 items).
CHANCE = (0.001, 0.004, 0.005, 0.009, 0.017, 0.025, 0.042, 0.195)


def of_house(m, key, limit=LIMIT):
    """[(item, days with a bargain of the last DAYS)] of a house, those to ask
    first: the chance of finding one times the square root of what it
    earned (the gold of a rare large one counts, without hiding the small
    ones that are there every day). Today, not over, is not counted."""
    faction = m.house[key]["faction"]
    cut, deposit = market.cut(faction), scorecard.APP_DEPOSIT.get(faction, scorecard.APP_FACTION_DEPOSIT)
    out = []
    history = m.history.get(key, {})
    for item, row in m.current.get(key, {}).items():
        if item not in m.slugs:
            continue
        sales = row[4] if row[4] is not None else row[5][0] if len(row) > 5 and row[5] else None
        if sales is None or sales < scorecard.APP_SALES:
            continue
        # (An item a hotfix moved: the days of its new level alone.)
        since = max(m.last - DAYS, m.level_index(item, m.house[key]["region"], m.last))
        days = [p for p in history.get(item, ()) if since <= p[0] < m.last]
        if len(days) < LEAST_DAYS:
            continue
        usual = scorecard.usual_of(m, key, item)
        gains = [got[1] for got in (scorecard.app_bargain((value, low, qty, 0, sales), usual, m.items[item]["vendor"], cut, deposit) for _d, value, low, qty in days) if got]
        if gains:
            out.append((-CHANCE[min(len(gains), DAYS)] * math.sqrt(statistics.median(gains)), item, len(gains)))
    return [(item, k) for _w, item, k in sorted(out)[:limit]]


def to_json(m):
    """What /prices/spots.json says of every house."""
    return {"version": VERSION, "updated": scorecard.epoch(m.updated) if m.updated else None, "days": DAYS,
            "houses": {h["key"]: [[item, k] for item, k in of_house(m, h["key"])] for h in m.houses}}
