#!/usr/bin/env python3
"""Writes the addon's data on Waylaid Crates, Craftsman's Writs and what
Merchant's Favor buys.

  addon/AzerothCapital/FavorData.lua

Sources:
  - the writs (the item each asks, the reputation it gives), the places
    where players handed them in, and the goods sold for Merchant's Favor
    with their merchants: the EG Link output data set of Efficient Games
    (https://github.com/JIVESCORP/eg-link-output-wowf). Data from Efficient
    Games (https://efficient.games), licensed under CC BY 4.0
    (https://creativecommons.org/licenses/by/4.0/); selected and merged
    across game builds;
  - what a crate takes, its level and the sealed crate it becomes (CRATES
    below): the crates' own tooltips in the game client, checked by hand
    on 2026-12-19;
  - the most a writ pays and the level it asks (TIERS below): Blizzard's
    hotfix notes of 8 December 2026;
  - the Favor a sealed crate pays (SEALED below): what players report, in
    step with the money the quest pays in the data set; the game does not
    say it, so the addon calls it reported until the player's own hand-in
    (CrateFavor.lua) says it.

usage:
  python3 -I scripts/gen-favor-data.py --cache DIR [--offline]
                                 download what is new and rewrite the file
  python3 -I scripts/gen-favor-data.py --check
                                 the file reads and holds together (no network)
"""

import argparse
import json
import os
import re
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "addon", "AzerothCapital", "FavorData.lua")
BASE = "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/"
PRODUCT = "wowf"
DATASETS = ("vendors", "quests.enUS", "npcs")
USER_AGENT = "Mozilla/5.0 (compatible)"

FAVOR = 3402
FACTIONS = {2586: "Alliance", 2587: "Horde"}
# The two camps: Three Corners in Redridge, west of the Crossroads in the Barrens.
SIDE_OF_MAP = {1433: "Alliance", 1413: "Horde"}

# A writ's kind by the reputation it gives: the most it pays (copper) and
# the level it asks.
TIERS = {175: (10_000, 1), 225: (25_000, 20), 300: (60_000, 35)}

# Sealed crate: its quest, the Favor players report for it.
SEALED = {
    248765: (91899, 5), 248766: (91900, 10), 248767: (91901, 15), 248768: (91902, 20),
    248770: (91904, 10), 248771: (91905, 20), 248772: (91906, 30), 248773: (91907, 40),
}
# Who takes the sealed crates.
HAND_IN = {"Alliance": 91899, "Horde": 91899}

# Crate: its level, the sealed crate it becomes, the bundles (one fills it): item, units.
CRATES = {
    248682: (10, 248765, [(2447, 20), (765, 20), (2449, 10), (785, 10), (2450, 10)]),
    248683: (10, 248765, [(2770, 20), (2771, 20)]),
    248684: (10, 248765, [(2589, 40), (2318, 20)]),
    248685: (10, 248765, [(10940, 20), (10939, 4), (10978, 6), (11084, 2)]),
    248686: (10, 248766, [(3820, 10), (2453, 10), (3355, 10), (3369, 10), (3356, 10)]),
    248687: (10, 248766, [(2775, 10), (2772, 20)]),
    248688: (10, 248766, [(2592, 20), (4306, 40), (2319, 20)]),
    248689: (10, 248766, [(11083, 20), (11082, 4), (11138, 6), (11139, 2)]),
    248690: (20, 248767, [(3357, 20), (3818, 10), (3821, 10), (3358, 10)]),
    248691: (20, 248767, [(3819, 10), (4625, 10), (8831, 20), (8836, 10)]),
    248692: (20, 248767, [(2776, 10), (3858, 20)]),
    248693: (20, 248767, [(4338, 40), (4234, 20)]),
    248694: (20, 248767, [(11137, 20), (11135, 4), (11177, 6), (11178, 2)]),
    248695: (35, 248768, [(13464, 10), (8838, 20), (8839, 10), (8845, 10), (8846, 10)]),
    248696: (35, 248768, [(13463, 20), (13465, 20), (13466, 20), (13467, 20)]),
    248697: (35, 248768, [(7911, 10), (10620, 20), (11370, 20)]),
    248698: (35, 248768, [(14047, 40), (4304, 20), (8170, 20)]),
    248699: (35, 248768, [(11176, 20), (11175, 4), (14343, 6), (14344, 2)]),
    248702: (10, 248770, [(4231, 2), (2996, 20)]),
    248703: (10, 248770, [(2840, 20), (3576, 20), (2841, 10)]),
    248704: (10, 248770, [(4359, 16), (4361, 16), (4363, 4)]),
    248705: (10, 248771, [(2997, 6), (4305, 10), (4233, 2)]),
    248706: (10, 248771, [(2842, 10), (3575, 20)]),
    248707: (10, 248771, [(4371, 8), (4375, 7), (4382, 4), (10558, 45)]),
    248708: (20, 248772, [(4339, 8), (4236, 2)]),
    248709: (20, 248772, [(3860, 20), (3859, 15), (3577, 10)]),
    248710: (20, 248772, [(4387, 8), (10559, 5), (10560, 12), (10561, 5)]),
    248711: (35, 248773, [(14048, 8), (8172, 2)]),
    248712: (35, 248773, [(11371, 2), (6037, 10), (12359, 20)]),
    248713: (35, 248773, [(15994, 5), (18631, 5), (16000, 2)]),
}

HEADER = """-- Azeroth Capital - Waylaid Crates, Craftsman's Writs and what Merchant's
-- Favor buys. Written by scripts/gen-favor-data.py: do not edit by hand.
--
-- The writs, the places seen and the goods sold for Favor: data from
-- Efficient Games (https://efficient.games), licensed under CC BY 4.0
-- (https://creativecommons.org/licenses/by/4.0/), selected and merged
-- across game builds. The crates: their own tooltips in the game. What a
-- writ pays at most and the level it asks: Blizzard's hotfix notes of
-- 8 December 2026. Game content belongs to Blizzard Entertainment.
--
--   build   the newest client build the data comes from
--   writs   { quest, the writ, the item asked, units, reputation
--             [, map, x, y, who takes it] }  (x and y: hundredths of the map)
--   tiers   [reputation] = { the most it pays in copper, level }
--   crates  { crate, level, the sealed crate it becomes, { item, units, ... } }
--   sealed  [sealed crate] = { quest, Favor as players report it }
--   camps   [side] = { map, x, y, who takes the sealed crates }
--   sellers [npc] = { name, side, map, x, y }
--   goods   { item, Favor, the Alliance's merchant or 0, the Horde's or 0 }

local _, ns = ...
"""


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def load(cache, offline):
    """Every build's datasets, oldest first: { dataset: [(build, json)] }."""
    os.makedirs(cache, exist_ok=True)
    index = os.path.join(cache, "index.json")
    if not offline:
        body = get(BASE + "index.json")
        json.loads(body)
        with open(index, "wb") as f:
            f.write(body)
    with open(index, encoding="utf-8") as f:
        builds = json.load(f)["products"][PRODUCT]
    out = {d: [] for d in DATASETS}
    for build in sorted(builds, key=lambda b: int(b.rsplit(".", 1)[-1])):
        if not re.fullmatch(r"\d+(\.\d+){3}", build):
            continue
        for d in DATASETS:
            if d not in builds[build]:
                continue
            path = os.path.join(cache, f"{build}.{d}.json")
            if not os.path.exists(path):
                if offline:
                    continue
                with open(path + ".part", "wb") as f:
                    f.write(get(f"{BASE}{PRODUCT}/{build}/{d}.json"))
                os.replace(path + ".part", path)
            with open(path, encoding="utf-8") as f:
                out[d].append((int(build.rsplit(".", 1)[-1]), json.load(f)))
    return out


def place(positions):
    """The newest position with a map: (map, x, y) in hundredths."""
    for p in positions or []:
        if p.get("uiMap") and p.get("mapX") is not None and p.get("mapY") is not None:
            x, y = round(float(p["mapX"]) * 100, 2), round(float(p["mapY"]) * 100, 2)
            if 0 < x < 100 and 0 < y < 100:
                return int(p["uiMap"]), x, y
    return None


def name_of(s):
    s = re.sub(r"[^\w '.,\-]", "", str(s or ""), flags=re.UNICODE).strip()
    return s[:60]


def merge(data):
    quests, takers = {}, {}
    for _, d in data["quests.enUS"]:
        for k, v in d["quests"].items():
            quests[int(k)] = v
    # (A later build's place takes the earlier one's.)
    for _, d in data["npcs"]:
        for part in ("npcs", "objects"):
            for v in (d.get(part) or {}).values():
                at = place(v.get("positions"))
                for q in v.get("takes") or {}:
                    if at and name_of(v.get("name")):
                        takers.setdefault(int(q), {})[SIDE_OF_MAP.get(at[0], "both")] = (*at, name_of(v["name"]))
    writs = []
    for q, v in sorted(quests.items()):
        if not str(v.get("title", "")).startswith("Craftsman's Writ:"):
            continue
        rep = {r["factionId"]: r.get("override", 0) // 100 for r in v["rewards"].get("reputation", [])}
        items = [o for o in v["objectives"] if o.get("type") == "item"]
        if set(rep) != set(FACTIONS) or len(set(rep.values())) != 1 or len(items) != 2:
            sys.exit(f"writ {q} has a shape this script does not know")
        gives = rep[2586]
        if gives not in TIERS:
            sys.exit(f"writ {q} gives {gives} reputation: not one of {sorted(TIERS)}")
        row = [q, int(items[0]["objectId"]), int(items[1]["objectId"]), int(items[1]["amount"]), gives]
        seen = takers.get(q) or {}
        if len(seen) == 1:
            row += next(iter(seen.values()))
        writs.append(row)
    camps = {}
    for side, q in HAND_IN.items():
        for sealed_quest in [q] + [s[0] for s in SEALED.values()]:
            at = (takers.get(sealed_quest) or {}).get(side)
            if at:
                camps[side] = at
                break
    goods, sellers = {}, {}
    newest = 0
    for build, d in data["vendors"]:
        newest = max(newest, build)
        for npc, v in d["vendors"].items():
            for e in (v.get("entries") or {}).values():
                cost = [c for c in e.get("costItems") or [] if c.get("currencyId") == FAVOR]
                at = place(v.get("positions"))
                side = at and SIDE_OF_MAP.get(at[0])
                if len(cost) != 1 or len(e["costItems"]) != 1 or not side or not name_of(v.get("name")):
                    continue
                sellers[int(npc)] = (name_of(v["name"]), side, *at)
                g = goods.setdefault(int(e["itemId"]), {})
                g["cost"] = int(cost[0]["amount"])
                g[side] = int(npc)
    return {"build": newest, "writs": writs, "camps": camps, "goods": goods, "sellers": sellers}


def lua(v):
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, float):
        return f"{v:g}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    return str(v)


def render(m):
    out = [HEADER, "ns.FavorData = {\n", f"build = {m['build']},\n", "tiers = {\n"]
    out += [f"[{k}] = {lua(v)},\n" for k, v in sorted(TIERS.items())]
    out += ["},\nwrits = {\n"] + [lua(w) + ",\n" for w in m["writs"]]
    out += ["},\ncrates = {\n"] + [lua([k, v[0], v[1], [x for b in v[2] for x in b]]) + ",\n" for k, v in sorted(CRATES.items())]
    out += ["},\nsealed = {\n"] + [f"[{k}] = {lua(v)},\n" for k, v in sorted(SEALED.items())]
    out += ["},\ncamps = {\n"] + [f"{k} = {lua(v)},\n" for k, v in sorted(m["camps"].items())]
    out += ["},\nsellers = {\n"] + [f"[{k}] = {lua(v)},\n" for k, v in sorted(m["sellers"].items())]
    out += ["},\ngoods = {\n"] + [lua([k, g["cost"], g.get("Alliance", 0), g.get("Horde", 0)]) + ",\n" for k, g in sorted(m["goods"].items())]
    out += ["},\n}\n"]
    return "".join(out)


def check():
    with open(OUT, encoding="utf-8") as f:
        s = f.read()
    bad = []

    def part(name):
        m = re.search(rf"^{name} = {{\n(.*?)^}},", s, re.S | re.M)
        return m.group(1).splitlines() if m else []

    writs, crates, goods, sellers, camps = (part(n) for n in ("writs", "crates", "goods", "sellers", "camps"))
    if not s.startswith(HEADER):
        bad.append("the header is not this script's: run it again")
    if len(writs) < 150 or len({w.split(",")[0] for w in writs}) != len(writs):
        bad.append(f"{len(writs)} writs, or one twice")
    if len(crates) != len(CRATES) or [lua([k, v[0], v[1], [x for b in v[2] for x in b]]) + "," for k, v in sorted(CRATES.items())] != crates:
        bad.append("the crates are not this script's")
    if len(goods) < 290 or len({g.split(",")[0] for g in goods}) != len(goods):
        bad.append(f"{len(goods)} goods, or one twice")
    known = {re.match(r"\[(\d+)\]", x).group(1) for x in sellers} | {"0"}
    for g in goods:
        a, h = g.strip("{},").split(",")[2:4]
        if a not in known or h not in known or a == h == "0":
            bad.append(f"a merchant of {g} is not in the list")
    if len(camps) != 2:
        bad.append("a camp is missing")
    for line in bad:
        print("ERROR:", line)
    print(f"Favor data: {len(writs)} writs, {len(crates)} crates, {len(goods)} goods." if not bad else f"{len(bad)} problem(s).")
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache")
    ap.add_argument("--offline", action="store_true")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    if a.check:
        return check()
    if not a.cache:
        ap.error("--cache DIR is needed")
    text = render(merge(load(a.cache, a.offline)))
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(text)
    return check()


if __name__ == "__main__":
    sys.exit(main())
