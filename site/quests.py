"""The quests that ask players to bring goods sold at auction
(data/quest-goods.json, written by scripts/gen-quest-goods.py from Efficient
Games' data set, CC BY 4.0): who buys an item, and from which level. A quest
says it asks, not how many players do it."""

import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
FILE = os.path.join(HERE, "..", "data", "quest-goods.json")


def read(path=FILE):
    """{ item: [(quest, units), …] }: those of a known chain first, then the
    highest level, then the most units (the addon's and the app's order)."""
    with open(path, encoding="utf-8") as f:
        quests = json.load(f)["quests"]
    by = {}
    for q in quests:
        for item, units in q["goods"]:
            by.setdefault(item, []).append((q, units))
    for rows in by.values():
        rows.sort(key=lambda r: (r[0]["aim"] == "-", -r[0]["level"], -r[1], r[0]["title"]))
    return by


BY_ITEM = read()
