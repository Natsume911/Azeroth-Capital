#!/usr/bin/env python3
"""Writes the goods sold at auction that the game's quests ask players to
bring: who asks for them, how many, from which level.

  data/quest-goods.json                  the app's engine and the website
  addon/AzerothCapital/QuestData.lua     the addon

Sources:
  - the quests, what each asks and the level it asks: the EG Link output
    data set of Efficient Games
    (https://github.com/JIVESCORP/eg-link-output-wowf). Data from Efficient
    Games (https://efficient.games), licensed under CC BY 4.0
    (https://creativecommons.org/licenses/by/4.0/); selected and merged;
  - which of the things asked are sold at auction: the market data the
    website collects (`current.json`), a thing counts when at least HOUSES
    auction houses list it.

Left out: the Craftsman's Writs (FavorData.lua has them), quests never
finished by the game's makers (their titles say so), and those of content
the game has not opened (NOT_OPEN). A quest in the game's data may still
wait for its day: whatever shows these says which quests ask, not how many
players do.

usage:
  python3 -I scripts/gen-quest-goods.py --quests quests.enUS.json --market current.json[.gz]
  python3 -I scripts/gen-quest-goods.py --check    the files hold together (no network)
"""

import argparse
import collections
import gzip
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JSON_OUT = os.path.join(ROOT, "data", "quest-goods.json")
LUA_OUT = os.path.join(ROOT, "addon", "AzerothCapital", "QuestData.lua")

HOUSES = 5
ALLIANCE, HORDE = 0x55155555B1354C4D, 0xAA2AAAAA4E0AB3B2
EVERY = 0xFFFFFFFFFFFFFFFF

# The client's quest categories that say whom a quest is for.
FOR = {
    61: "warlock", 81: "warrior", 82: "shaman", 141: "paladin", 161: "mage", 162: "rogue", 261: "hunter", 262: "priest", 263: "druid",
    121: "blacksmithing", 182: "leatherworking", 201: "engineering", 304: "cooking", 101: "fishing", 264: "tailoring", 181: "alchemy", 24: "herbalism", 324: "first-aid",
    22: "season", 364: "darkmoon",
}
# The dungeon sets' pieces the Tier 0.5 chain takes: the game's data does not
# say the class, the piece does.
PIECE = {
    "shaman": (16671, 16672, 16673), "hunter": (16681, 16676, 16680), "mage": (16683, 16684, 16685), "priest": (16697, 16692, 16696), "warlock": (16703, 16702, 16705),
    "rogue": (16710, 16712, 16713), "druid": (16714, 16716, 16717), "paladin": (16722, 16723, 16724), "warrior": (16735, 16736, 16737),
}
CLASS_OF = {item: who for who, items in PIECE.items() for item in items}
# Content the game has not opened: the war effort for Ahn'Qiraj, Naxxramas.
CLOSED = {365}
NOT_OPEN = re.compile(r"^The (Alliance|Horde) Needs |Naxxramas")
UNFINISHED = re.compile(r"<|\bunused\b|\bdeprecated\b|\btest\b|\bnyi\b|\(\d+\)aa", re.I)
WRIT = re.compile(r"^Craftsman's Writ")

# What the best known chains lead to, by the quest's title.
AIMS = {
    "tier05": ["An Earnest Proposition", "Just Compensation", "Anthion's Strange Request", "The Ectoplasmic Distiller", "The Instigator's Enchantment", "A Shifty Merchant", "Final Preparations"],
    "mount": ["Manna-Enriched Horse Feed", "The Divination Scryer", "Collection of Goods", "Arcanite", "Bell of Dethmoora", "Doomsday Candle", "Wheel of the Black March", "Imp Delivery"],
    "city": ["A Donation of Wool", "A Donation of Silk", "A Donation of Mageweave", "A Donation of Runecloth", "Additional Runecloth"],
    "enchant": ["Libram of Constitution", "Libram of Resilience", "Libram of Rumination", "Libram of Tenacity", "Libram of Voracity", "Libram of Focus", "Libram of Protection", "Libram of Rapidity"],
}
AIM_OF = {title: aim for aim, titles in AIMS.items() for title in titles}

HEADER = """-- Azeroth Capital - the goods sold at auction that the game's quests ask
-- for. Written by scripts/gen-quest-goods.py: do not edit by hand.
--
-- Data from Efficient Games (https://efficient.games), licensed under CC BY
-- 4.0 (https://creativecommons.org/licenses/by/4.0/), selected and merged.
-- Game content belongs to Blizzard Entertainment.
--
-- One quest a line: the numbers of the quest (one for each side, city or
-- class where the game has several alike) : the level it asks : the side
-- (A, H, or - for both) : who it is for (a class, a profession, "season",
-- "darkmoon", or -) : what its chain leads to ("tier05", "mount", "city",
-- "enchant", or -) : item=units, ... : its English title.

local _, ns = ...
"""


def opened(path):
    with (gzip.open(path, "rt", encoding="utf-8") if path.endswith(".gz") else open(path, encoding="utf-8")) as f:
        return json.load(f)


def side(mask):
    mask = int(mask, 16)
    if mask & ALLIANCE and not mask & HORDE:
        return "A"
    if mask & HORDE and not mask & ALLIANCE:
        return "H"
    return "-"


def rows(quests, market):
    """The quests alike as one, by level then title."""
    listed = collections.Counter(int(i) for goods in market["houses"].values() for i in goods)
    merged = {}
    for number, q in quests["quests"].items():
        title = q.get("title", "").strip()
        if not title or UNFINISHED.search(title) or NOT_OPEN.search(title) or WRIT.search(title) or q.get("categoryId") in CLOSED:
            continue
        goods = collections.Counter()
        for o in q.get("objectives", []):
            if o.get("type") == "item" and listed[o["objectId"]] >= HOUSES:
                goods[o["objectId"]] += max(1, o.get("amount") or 1)
        if not goods:
            continue
        who = FOR.get(q.get("categoryId")) or next((CLASS_OF[i] for i in goods if i in CLASS_OF), "-")
        key = (max(1, q.get("minLevel") or 1), title, side(q["raceMask"]), who, tuple(sorted(goods.items())))
        merged.setdefault(key, []).append(int(number))
    # The same quest asked of each side with a number of its own is one for
    # both.
    alike = collections.defaultdict(list)
    for key in merged:
        alike[key[:2] + key[3:]].append(key)
    for keys in alike.values():
        if len(keys) > 1:
            both = keys[0][:2] + ("-",) + keys[0][3:]
            merged[both] = [n for k in keys for n in merged.pop(k)]
    return [
        {"quests": sorted(ids), "title": title, "level": level, "side": s, "for": who, "aim": AIM_OF.get(title, "-"), "goods": [list(g) for g in goods]}
        for (level, title, s, who, goods), ids in sorted(merged.items())
    ]


def as_json(build, out):
    head = {
        "source": "EG Link (https://github.com/JIVESCORP/eg-link-output-wowf), Efficient Games (https://efficient.games), CC BY 4.0; selected and merged",
        "build": build,
    }
    lines = ",\n".join("    " + json.dumps(r, ensure_ascii=False) for r in out)
    return json.dumps(head, indent=2)[:-2] + ',\n  "quests": [\n' + lines + "\n  ]\n}\n"


def as_lua(build, out):
    text = [HEADER, "", "ns.QuestData = {", f'\tbuild = "{build}",', "\tquests = [["]
    for r in out:
        goods = ",".join(f"{i}={n}" for i, n in r["goods"])
        text.append(f"{','.join(map(str, r['quests']))}:{r['level']}:{r['side']}:{r['for']}:{r['aim']}:{goods}:{r['title']}")
    text += ["]],", "}", ""]
    return "\n".join(text)


def check():
    with open(JSON_OUT, encoding="utf-8") as f:
        text = f.read()
    data = json.loads(text)
    out = data["quests"]
    assert text == as_json(data["build"], out), "data/quest-goods.json is not as the script writes it"
    with open(LUA_OUT, encoding="utf-8") as f:
        assert f.read() == as_lua(data["build"], out), "QuestData.lua and data/quest-goods.json do not hold the same quests"
    assert len(out) > 200, "too few quests"
    seen = set()
    for r in out:
        assert r["goods"] and r["quests"] and 1 <= r["level"] <= 60 and r["side"] in "AH-", r
        assert "]]" not in r["title"] and "\n" not in r["title"], r
        for q in r["quests"]:
            assert q not in seen, f"quest {q} twice"
            seen.add(q)
        assert all(i > 0 and n > 0 for i, n in r["goods"]), r
    for aim, titles in AIMS.items():
        assert any(r["aim"] == aim for r in out), aim
    print(f"quest goods: {len(out)} quests, {len({i for r in out for i, _ in r['goods']})} goods")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--quests")
    p.add_argument("--market")
    p.add_argument("--check", action="store_true")
    a = p.parse_args()
    if not a.check:
        if not (a.quests and a.market):
            p.error("--quests and --market, or --check")
        quests = opened(a.quests)
        out = rows(quests, opened(a.market))
        build = quests["meta"]["clientBuild"]
        for path, text in ((JSON_OUT, as_json(build, out)), (LUA_OUT, as_lua(build, out))):
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
    check()


if __name__ == "__main__":
    sys.exit(main())
