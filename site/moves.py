"""What each item's price did in the whole world: the median, over the houses
that have it, of ln(today's market value / the usual one), the usual one
being the median of the house's last seven days (scorecard.usual_of).

A price away from its week comes back, but not whichever way it moved. On
36 houses in December 2026 what every house did together stayed, while of
the part one house alone made 41 % was gone in a day and 63 % in three
(docs/MARKET-DATA.md). So to tell a dump from a fall, and a peak from a
rise, a house's own week is not enough: it takes the others'.

Each site build publishes them as /prices/moves.json: the desktop app reads
the file with its prices, at most once an hour, and works out the rest
(crates/capital-core/src/pricing.rs, `toward_world`).

Python's standard library only.
"""
import math
import statistics

import scorecard

VERSION = 1
# Houses whose price against the usual one must be known for the world's
# (crates/capital-core/src/moves.rs, WORLD_HOUSES).
HOUSES = 4


def world(m):
    """{item: ln(today / usual) of the world's median house}, of the items
    HOUSES houses at least know."""
    logs = {}
    for h in m.houses:
        key = h["key"]
        for item, row in m.current.get(key, {}).items():
            if row[0] <= 0 or item not in m.slugs:
                continue
            usual = scorecard.usual_of(m, key, item)
            if usual:
                logs.setdefault(item, []).append(math.log(row[0] / usual))
    return {item: statistics.median(v) for item, v in logs.items() if len(v) >= HOUSES}


def to_json(m):
    """What /prices/moves.json says: [item, move in thousandths], in order."""
    return {"version": VERSION, "updated": scorecard.epoch(m.updated) if m.updated else None,
            "items": [[item, round(w * 1000)] for item, w in sorted(world(m).items())]}
