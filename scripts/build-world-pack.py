#!/usr/bin/env python3
"""Writes the addon's world catalogue, addon/AzerothCapital_World/WorldData.lua.

The data is the EG Link output data set of Efficient Games
(https://github.com/JIVESCORP/eg-link-output-wowf): what players' games
recorded on World of Warcraft: Forever, one folder per client build. Data
from Efficient Games (https://efficient.games), licensed under CC BY 4.0
(https://creativecommons.org/licenses/by/4.0/); the pack selects it and
merges it across game builds. Game content belongs to Blizzard
Entertainment.

  python3 -I scripts/build-world-pack.py --cache DIR [--out FILE]
                                         [--budget BYTES] [--offline]

DIR keeps the downloads between runs: index.json is asked again with its
ETag (an unchanged index is not downloaded twice), and a build's dataset is
downloaded only when the index gives it another record count or day of
collection than the copy kept. --offline builds from DIR alone.

Merge (newest build first):
  - a merchant's goods come from the newest build that saw it, each good's
    price from the newest build that gave its regular price (Neutral and
    Friendly pay the same; a price seen only at Honored or Revered, 10 %
    off rounded up, is turned back); the merchant carries the oldest build
    of its prices. A trainer from the newest build. Names in English from
    the newest creature_details.enUS / object_details.enUS that has them;
  - loot counts (windows, drops, quantity, coins, kills) add up across
    builds, and the variants of one creature (|quest, |group) add up
    into one source (the share of corpses with loot from its solo ones);
    an item seen only as a quest drop stays marked. Windows with a Legacy
    talent that changes the yield stay out; pick pocket too.

Tables (the Lua file's shape is documented in its header):
  V  merchants      S  each item's best sources (at most 5)
  W  loot sources   F  farm spots per zone (at least MIN_FARM_WINDOWS windows)
  D  what a farm spot gives   T  trainers   Z  nearby zones
  N  where each herb and vein was seen, by zone
  R  the recipes trainers teach   K  what a rank asks of them
  G  which trainers teach each recipe

Budget: the file stays under --budget bytes (2,000,000 by default); when
it is larger, the farm spots with the fewest windows go first, then an
item's sources with the fewest windows (each item keeps its best), and the
script says how many rows it dropped.

Standard library only; run with `python3 -I`.
"""

import argparse
import json
import math
import os
import re
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT = os.path.join(ROOT, "addon", "AzerothCapital_World", "WorldData.lua")
BASE = "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/"
PRODUCT = "wowf"
DATASETS = ("vendors", "trainers", "loot", "creatures", "npcs", "creature_details.enUS", "object_details.enUS")
USER_AGENT = "Mozilla/5.0 (compatible)"

CREDIT_IT = "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco"
CREDIT_EN = "World data: Efficient Games (CC BY 4.0), selected and merged across game builds"
ATTRIBUTION = "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/)."

BUDGET = 2_000_000
MAX_SOURCES = 5  # an item's sources in S
MIN_FARM_WINDOWS = 10  # a farm spot needs this many loot windows (the app's and the addon's own minimum)


# ---------------------------------------------------------------- download


# Seconds before each new try. The busy minutes of the server that keeps the
# data outlast half a minute: the Windows files of 0.22.0 stopped on them.
RETRY_WAITS = (5, 30, 60, 120, 180)


def fetch(url, etag=None):
    """The body and ETag of `url`; (None, etag) when the server says it is
    unchanged (304). A network error, a server error or "too many
    requests" (429) is tried again after each of RETRY_WAITS; anything else
    fails at once."""
    headers = {"User-Agent": USER_AGENT}
    if etag:
        headers["If-None-Match"] = etag
    for attempt in range(len(RETRY_WAITS) + 1):
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read(), r.headers.get("ETag")
        except urllib.error.HTTPError as e:
            if e.code == 304:
                return None, etag
            if (e.code < 500 and e.code != 429) or attempt == len(RETRY_WAITS):
                raise
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            if attempt == len(RETRY_WAITS):
                raise
        time.sleep(RETRY_WAITS[attempt])
    raise AssertionError("unreachable")


def write_atomic(path, data):
    folder = os.path.dirname(os.path.abspath(path))
    os.makedirs(folder, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".part-")
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def load_index(cache, offline, fetcher=fetch):
    path = os.path.join(cache, "index.json")
    state_path = os.path.join(cache, "index.etag")
    if not offline:
        etag = None
        if os.path.exists(path):
            try:
                with open(state_path, encoding="utf-8") as f:
                    etag = f.read().strip() or None
            except OSError:
                etag = None
        body, new_etag = fetcher(BASE + "index.json", etag)
        if body is not None:
            json.loads(body)  # never keep a broken index
            write_atomic(path, body)
            if new_etag:
                write_atomic(state_path, new_etag.encode("utf-8"))
    index = read_json(path)
    if not isinstance(index, dict):
        sys.exit("Error: no index.json in the cache (run once without --offline)")
    return index


# The data set is someone else's, and what this script writes from it runs
# in the game: a build and a day are taken only in their own form (a build
# is also a folder of the cache), a name only without control characters
# and without «|», which starts the game's escape sequences.
BUILD = re.compile(r"[0-9]+(?:\.[0-9]+)*")
DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")


def digits(s):
    """Whether a key is an id: digits 0-9 only."""
    return isinstance(s, str) and s.isascii() and s.isdigit()


def build_key(build):
    return tuple(int(p) if p.isdigit() else 0 for p in str(build).split("."))


def load_builds(cache, index, offline, fetcher=fetch):
    """{build: {dataset: parsed json}} for every build of PRODUCT, and the
    number of files downloaded: only those the index gives another record
    count or day of collection than the copy kept."""
    builds = index.get("products", {}).get(PRODUCT, {})
    out, downloaded = {}, 0
    for build in sorted(filter(BUILD.fullmatch, builds), key=build_key, reverse=True):
        listed = builds[build] or {}
        got = {}
        for ds in DATASETS:
            entry = listed.get(ds)
            if not isinstance(entry, dict):
                continue
            path = os.path.join(cache, PRODUCT, build, ds + ".json")
            meta_path = path + ".meta"
            want = {"records": entry.get("records"), "lastCollectedOn": entry.get("lastCollectedOn")}
            have = read_json(meta_path, {})
            if not offline and (have != want or not os.path.exists(path)):
                body, _ = fetcher(f"{BASE}{PRODUCT}/{build}/{ds}.json")
                json.loads(body)
                write_atomic(path, body)
                write_atomic(meta_path, json.dumps(want, sort_keys=True).encode("utf-8"))
                downloaded += 1
            data = read_json(path)
            if isinstance(data, dict):
                got[ds] = data
        if got:
            out[build] = got
    return out, downloaded


# ------------------------------------------------------------------- merge

# The game's reaction numbers of a standing: 4 Neutral, 5 Friendly,
# 6 Honored, 7 Revered. Forever's merchants charge Friendly the Neutral
# price and take 10 % off from Honored (the price rounded up), Revered as
# Honored: checked on every good the data saw at two standings.
NEUTRAL, FRIENDLY, HONORED, REVERED = "4", "5", "6", "7"

# The gathering spells a node is opened with.
HERB_SPELLS = {2366, 2368, 3570, 11993}
MINE_SPELLS = {2575, 2576, 3564, 10248}
SKIN_SPELLS = {8613, 8617, 8618, 10768}
# Legacy talents that change a source's yield: their windows stay out.
TALENT_PARTS = ("bountifulHarvest:", "luremaster:")

# creature_details' classification: 0 normal, 1 elite, 2 rare elite,
# 3 world boss, 4 rare. The pack's class: 0 normal, 1 elite, 2 rare,
# 3 rare elite or boss.
CLASS_FROM_DETAILS = {1: 1, 2: 3, 3: 3, 4: 2}
CLASS_FROM_NAMES = {"elite": 1, "rare": 2, "rareelite": 3, "worldboss": 3}

GATHER_HERB, GATHER_MINE = 1, 2
SIDE = {"Alliance": 1, "Horde": 2}

# A trainer's title (creature_details' line under its name) → what it
# teaches: a profession key (as the addon names them) or a class token.
TRAINER_WORDS = (
    ("alchemist", "alchemy"), ("alchemy", "alchemy"),
    ("blacksmith", "blacksmithing"), ("weaponsmith", "blacksmithing"), ("armorsmith", "blacksmithing"),
    ("enchant", "enchanting"), ("engineer", "engineering"),
    ("herbalis", "herbalism"), ("leatherwork", "leatherworking"),
    ("mining", "mining"), ("miner", "mining"), ("skinn", "skinning"), ("tailor", "tailoring"),
    ("cook", "cooking"), ("butcher", "cooking"), ("first aid", "first-aid"), ("medic", "first-aid"),
    ("physician", "first-aid"), ("fish", "fishing"),
    ("warrior", "WARRIOR"), ("paladin", "PALADIN"), ("hunter", "HUNTER"), ("rogue", "ROGUE"),
    ("priest", "PRIEST"), ("shaman", "SHAMAN"), ("mage", "MAGE"), ("portal", "MAGE"),
    ("warlock", "WARLOCK"), ("druid", "DRUID"), ("weapon master", "weapons"), ("pet trainer", "pet"),
    ("riding", "riding"),
)


def trainer_what(title):
    t = (title or "").lower()
    for word, what in TRAINER_WORDS:
        if word in t:
            return what
    return ""


def honored_to_neutral(price):
    """The Neutral price of a good seen at Honored: the largest whose
    10 % off, rounded up, gives it (exact, or one copper over)."""
    return price * 10 // 9


def gold_cost(costs):
    """A good's price at Neutral/Friendly in copper, or None."""
    if not isinstance(costs, dict):
        return None
    for s in (FRIENDLY, NEUTRAL):
        v = costs.get(s)
        if isinstance(v, int) and v > 0:
            return v
    for s in (HONORED, REVERED):
        v = costs.get(s)
        if isinstance(v, int) and v > 0:
            return honored_to_neutral(v)
    return None


def latin(name):
    """A name the addon can show: the enUS one; a contributor's name only
    in Latin letters (some are in their client's language), with nothing
    the game would read as an escape sequence."""
    if not isinstance(name, str) or not name.strip():
        return ""
    return name.strip() if all(ord(ch) < 0x250 and ch.isprintable() and ch != "|" for ch in name) else ""


def spots(positions):
    """{uiMap: [(x, y), ...]} of positions on a zone map (0-1)."""
    out = {}
    for p in positions or ():
        if not isinstance(p, dict):
            continue
        m, x, y = p.get("uiMap"), p.get("mapX"), p.get("mapY")
        if isinstance(m, int) and m > 0 and isinstance(x, (int, float)) and isinstance(y, (int, float)):
            out.setdefault(m, []).append((float(x), float(y)))
    return out


def densest(points, cell=0.04):
    """The middle of the densest place among `points`: the grid cell whose
    block of 3 × 3 cells holds the most, the mean of those points; as
    integers 0-1000."""
    grid = {}
    for x, y in points:
        grid.setdefault((int(x / cell), int(y / cell)), []).append((x, y))
    best, best_n = None, -1
    for (cx, cy) in sorted(grid):
        n = sum(len(grid.get((cx + dx, cy + dy), ())) for dx in (-1, 0, 1) for dy in (-1, 0, 1))
        if n > best_n:
            best, best_n = (cx, cy), n
    near = [p for dx in (-1, 0, 1) for dy in (-1, 0, 1) for p in grid.get((best[0] + dx, best[1] + dy), ())]
    mx = sum(p[0] for p in near) / len(near)
    my = sum(p[1] for p in near) / len(near)
    return min(1000, max(0, round(mx * 1000))), min(1000, max(0, round(my * 1000)))


def primary_map(by_map):
    """The map holding the most positions (the lower id on a tie)."""
    if not by_map:
        return 0
    return min(by_map, key=lambda m: (-len(by_map[m]), m))


def newest_first(builds):
    return sorted(builds, key=build_key, reverse=True)


def records(builds, ds, coll):
    """(build, key, record) of a dataset's collection, newest build first."""
    for b in newest_first(builds):
        for k, v in (builds[b].get(ds, {}).get(coll) or {}).items():
            if isinstance(v, dict):
                yield b, k, v


def merge(builds):
    """Everything the pack holds, merged across builds."""
    order = newest_first(builds)

    # Names in English, sides, reactions, levels and classes of creatures.
    creature_name, object_name, title, details_class = {}, {}, {}, {}
    for _, k, v in records(builds, "creature_details.enUS", "creatures"):
        if k not in creature_name and latin(v.get("name")):
            creature_name[k] = latin(v.get("name"))
        if k not in title and isinstance(v.get("title"), str):
            title[k] = v["title"]
        if k not in details_class and isinstance(v.get("classification"), int):
            details_class[k] = v["classification"]
    for _, k, v in records(builds, "object_details.enUS", "objects"):
        if k not in object_name and latin(v.get("name")):
            object_name[k] = latin(v.get("name"))
    side, listed, reactions = {}, set(), {}
    for _, k, v in records(builds, "npcs", "npcs"):
        listed.add(k)
        if k not in side and v.get("side") in SIDE:
            side[k] = SIDE[v["side"]]
        if k not in creature_name and latin(v.get("name")):
            creature_name[k] = latin(v.get("name"))
    for coll in ("objects", "approached"):
        for _, k, v in records(builds, "npcs", coll):
            if k not in object_name and latin(v.get("name")):
                object_name[k] = latin(v.get("name"))
    levels, classes = {}, {}
    for _, k, v in records(builds, "creatures", "creatures"):
        for f, rs in (v.get("reactions") or {}).items():
            if isinstance(rs, list):
                reactions.setdefault(k, {}).setdefault(f, set()).update(r for r in rs if isinstance(r, int))
        for lv, n in (v.get("levels") or {}).items():
            if digits(lv) and isinstance(n, int):
                levels.setdefault(k, {}).setdefault(int(lv), 0)
                levels[k][int(lv)] += n
        for c in v.get("classifications") or ():
            classes.setdefault(k, set()).add(c)
        if k not in creature_name and latin(v.get("name")):
            creature_name[k] = latin(v.get("name"))

    def side_of(npc):
        """1 Alliance, 2 Horde, 0 either: the NPC's own side; either for one
        listed without a side (nearly all of those that players of both
        factions met trade with both, whoever met it so far); else the one
        side its reactions show it can trade with (Unfriendly or better)."""
        if npc in side:
            return side[npc]
        if npc in listed:
            return 0
        ok = [SIDE[f] for f, rs in reactions.get(npc, {}).items() if f in SIDE and rs and max(rs) >= 3]
        return ok[0] if len(ok) == 1 else 0

    def class_of(npc):
        c = CLASS_FROM_DETAILS.get(details_class.get(npc), 0)
        for n in classes.get(npc, ()):
            c = max(c, CLASS_FROM_NAMES.get(n, 0))
        return c

    def placed(ds, coll):
        """{npc: (build, newest record, map, x, y)}: the newest record of
        each, and where it stands from the newest record with a position."""
        newest, where = {}, {}
        for b, k, v in records(builds, ds, coll):
            if not digits(k):
                continue
            newest.setdefault(k, (b, v))
            if k not in where:
                by_map = spots(v.get("positions"))
                m = primary_map(by_map)
                if m:
                    where[k] = (m,) + densest(by_map[m])
        return {k: (b, v) + where[k] for k, (b, v) in newest.items() if k in where}

    # Merchants: the goods of the newest build that saw them; each good's
    # price from the newest build that gave its regular price (a player with
    # the Legacy talent Bartering sees only a bartered one). The merchant
    # carries the oldest build its prices come from.
    older = {}
    for b, k, v in records(builds, "vendors", "vendors"):
        older.setdefault(k, []).append((b, v.get("entries") or {}))
    merchants = {}
    for k, (b, v, m, x, y) in placed("vendors", "vendors").items():
        goods, oldest = [], b
        for key, e in (v.get("entries") or {}).items():
            item = e.get("itemId")
            if not isinstance(item, int) or e.get("costItems") or e.get("currencyId"):
                continue
            cost, seen = None, None
            for ob, entries in older.get(k, ()):
                oe = entries.get(key)
                if isinstance(oe, dict) and not oe.get("costItems"):
                    cost = gold_cost(oe.get("costs"))
                    if cost:
                        seen = ob
                        break
            if not cost:
                continue
            if build_key(seen) < build_key(oldest):
                oldest = seen
            stack = e.get("stack") if isinstance(e.get("stack"), int) and e.get("stack") > 0 else 1
            limit = e.get("stockMax") if e.get("limited") and isinstance(e.get("stockMax"), int) else 0
            goods.append((item, cost, stack, max(0, limit)))
        if not goods:
            continue
        name = creature_name.get(k) or latin(v.get("name"))
        merchants[int(k)] = {"name": name, "map": m, "x": x, "y": y, "side": side_of(k), "build": oldest,
                             "goods": sorted(set(goods))}

    # Trainers likewise.
    trainers = {}
    for k, (b, v, m, x, y) in placed("trainers", "trainers").items():
        trainers[int(k)] = {"name": creature_name.get(k) or latin(v.get("name")), "map": m, "x": x, "y": y,
                            "side": side_of(k), "what": trainer_what(title.get(k))}

    # Loot: every build's counts added up, a creature's variants into one.
    sources = {}

    def source(key, kind, ident):
        s = sources.get(key)
        if s is None:
            s = sources[key] = {"kind": kind, "id": ident, "windows": 0, "qwindows": 0, "looked": 0, "empty": 0,
                                "deaths": 0, "coins": 0, "copper": 0, "cwindows": 0, "items": {}, "pos": [],
                                "levels": {}, "gather": 0}
        return s

    for b in order:
        loot = builds[b].get("loot") or {}
        kills = loot.get("kills") or {}
        for key, v in (loot.get("sources") or {}).items():
            if not isinstance(v, dict):
                continue
            parts = key.split("|")
            if any(p.startswith(TALENT_PARTS) for p in parts[1:]):
                continue
            base = parts[0]
            spell = next((int(p[6:]) for p in parts[1:] if p.startswith("spell:") and digits(p[6:])), None)
            quest = "quest" in parts[1:]
            group = "group" in parts[1:]
            kind_name, _, ident = base.partition(":")
            if not digits(ident):
                continue
            if kind_name == "npc" and spell is None:
                s = source("c" + ident, "c", int(ident))
            elif kind_name == "npc" and spell in SKIN_SPELLS:
                s = source("s" + ident, "s", int(ident))
            elif kind_name == "object":
                s = source("o" + ident, "o", int(ident))
                if spell in HERB_SPELLS:
                    s["gather"] = GATHER_HERB
                elif spell in MINE_SPELLS:
                    s["gather"] = GATHER_MINE
            elif kind_name == "fishing":
                s = source("f" + ident, "f", int(ident))
            elif kind_name == "item":
                s = source("i" + ident, "i", int(ident))
            else:
                continue  # pick pocket, a creature mined: left out
            w = v.get("windows") if isinstance(v.get("windows"), int) else 0
            s["windows"] += w
            if quest:
                s["qwindows"] += w
            for f in ("coins", "copper"):
                if isinstance(v.get(f), int):
                    s[f] += v[f]
            if isinstance(v.get("copperWindows"), int):
                s["cwindows"] += v["copperWindows"]
            for item, it in (v.get("items") or {}).items():
                if not (digits(item) and isinstance(it, dict)):
                    continue
                e = s["items"].setdefault(int(item), {"drops": 0, "qty": 0, "quest": False, "plain": False})
                e["drops"] += it.get("drops") if isinstance(it.get("drops"), int) else 0
                e["qty"] += it.get("quantity") if isinstance(it.get("quantity"), int) else 0
                if it.get("quest"):
                    e["quest"] = True
                else:
                    e["plain"] = True
            s["pos"].extend((p for p in v.get("positions") or () if isinstance(p, dict)))
            k = kills.get(key)
            if s["kind"] == "c" and isinstance(k, dict):
                deaths = k.get("deaths") if isinstance(k.get("deaths"), int) else 0
                unknown = k.get("unknown") if isinstance(k.get("unknown"), int) else 0
                s["deaths"] += max(0, deaths - unknown)
                if not group:
                    # Under a |group key a corpse meant for another member
                    # reads empty: the share of corpses with loot is solo's.
                    s["looked"] += max(0, deaths - unknown)
                    s["empty"] += k.get("empty") if isinstance(k.get("empty"), int) else 0
                for lv, n in (k.get("levels") or {}).items():
                    if digits(lv) and isinstance(n, int):
                        s["levels"][int(lv)] = s["levels"].get(int(lv), 0) + n
    # Kills of corpses never looted (every one empty) have no source key.
    for s in sources.values():
        if s["kind"] in ("c", "s"):
            npc = str(s["id"])
            s["name"] = creature_name.get(npc, "")
            lv = dict(levels.get(npc, {}))
            for l, n in s["levels"].items():
                lv[l] = lv.get(l, 0) + n
            s["lo"], s["hi"] = (min(lv), max(lv)) if lv else (0, 0)
            s["class"] = class_of(npc)
        elif s["kind"] == "o":
            s["name"] = object_name.get(str(s["id"]), "")
            s["lo"] = s["hi"] = s["class"] = 0
        else:
            s["name"] = ""
            s["lo"] = s["hi"] = s["class"] = 0
        by_map = spots(s["pos"])
        s["maps"] = by_map
        m = primary_map(by_map)
        s["map"] = m
        s["x"], s["y"] = densest(by_map[m]) if m else (0, 0)
        s["kills"] = max(s["windows"], s["deaths"])
    # A creature with no place on a zone's map: the instance it was killed in.
    homes = instances(builds)
    for key, s in sources.items():
        s["instance"] = homes.get(s["id"], 0) if s["kind"] in ("c", "s") and not s["map"] else 0
    recipes, ranks = lessons(builds)
    groups, teaches = teachers(builds, recipes, ranks)
    for npc, t in trainers.items():
        slug, t["bit"], t["rank"] = teaches.get(npc, ("", 0, 0))
        t["what"] = t["what"] or slug
    return {"merchants": merchants, "trainers": trainers, "sources": sources, "groups": groups,
            "nodes": node_zones(builds, object_name, sources), "recipes": recipes, "ranks": ranks}


def instances(builds):
    """{creature: the instance (its map's number) it was seen fighting in the
    most}: the combat log of the runs, where a place in a dungeon has no
    zone's map. The numbers of the open lands (those of the places that have
    one, and the two continents) are no instance."""
    open_lands = {0, 1}
    for name, table in (("vendors", "vendors"), ("trainers", "trainers"), ("npcs", "npcs"), ("loot", "sources")):
        for _, _, v in records(builds, name, table):
            for p in v.get("positions") or ():
                if isinstance(p, dict) and isinstance(p.get("uiMap"), int) and isinstance(p.get("instance"), int):
                    open_lands.add(p["instance"])
    seen = {}
    for _, k, v in records(builds, "creatures", "creatures"):
        log = v.get("combatLog")
        for p in (log.get("positions") if isinstance(log, dict) else None) or ():
            m = p.get("map") if isinstance(p, dict) else None
            if digits(k) and isinstance(m, int) and m > 0 and m not in open_lands:
                by = seen.setdefault(int(k), {})
                by[m] = by.get(m, 0) + 1
    return {k: min(by, key=lambda m: (-by[m], m)) for k, by in seen.items()}


# -------------------------------------------- professions: nodes, lessons

# The herbs and veins the addon knows the skill of (World.lua W.NODE_SKILL;
# scripts/test_build_world_pack.py checks they are the same).
NODES = (
    "Peacebloom", "Silverleaf", "Earthroot", "Mageroyal", "Briarthorn", "Stranglekelp", "Bruiseweed", "Wild Steelbloom",
    "Grave Moss", "Kingsblood", "Liferoot", "Fadeleaf", "Goldthorn", "Khadgar's Whisker", "Wintersbite", "Firebloom",
    "Purple Lotus", "Arthas' Tears", "Sungrass", "Blindweed", "Ghost Mushroom", "Gromsblood", "Golden Sansam", "Dreamfoil",
    "Mountain Silversage", "Plaguebloom", "Icecap", "Black Lotus",
    "Copper Vein", "Tin Vein", "Incendicite Mineral Vein", "Silver Vein", "Ooze Covered Silver Vein",
    "Lesser Bloodstone Deposit", "Iron Deposit", "Indurium Mineral Vein", "Gold Vein", "Ooze Covered Gold Vein",
    "Mithril Deposit", "Ooze Covered Mithril Deposit", "Truesilver Deposit", "Ooze Covered Truesilver Deposit",
    "Dark Iron Deposit", "Small Thorium Vein", "Ooze Covered Thorium Vein", "Rich Thorium Vein", "Ooze Covered Rich Thorium Vein",
)
MIN_SEEN = 3  # a zone where a node was seen fewer times is left out

SKILLS = {"Alchemy": "alchemy", "Blacksmithing": "blacksmithing", "Cooking": "cooking", "Enchanting": "enchanting",
          "Engineering": "engineering", "First Aid": "first-aid", "Fishing": "fishing", "Herbalism": "herbalism",
          "Leatherworking": "leatherworking", "Mining": "mining", "Skinning": "skinning", "Tailoring": "tailoring"}
RANKS = ("Journeyman ", "Expert ", "Artisan ")
RANK_SKILLS = (50, 125, 200)


def node_zones(builds, names, sources):
    """{node: [(uiMap, x, y, seen)]}: the zones each herb and vein was seen
    in, the most sightings first, with its densest place there. Every
    sighting counts, gathered or not."""
    seen = {}

    def add(ident, positions):
        name = names.get(ident)
        if name in NODES:
            for m, pts in spots(positions).items():
                seen.setdefault(name, {}).setdefault(m, []).extend(pts)

    for s in sources.values():
        if s["kind"] == "o":
            add(str(s["id"]), s["pos"])
    for coll in ("objects", "approached"):
        for _, k, v in records(builds, "npcs", coll):
            add(k, v.get("positions"))
    out = {}
    for name, by_map in seen.items():
        rows = [(m,) + densest(pts) + (len(pts),) for m, pts in by_map.items() if len(pts) >= MIN_SEEN]
        if rows:
            out[name] = sorted(rows, key=lambda r: (-r[3], r[0]))
    return out


def lessons(builds):
    """What profession trainers teach: ({profession: [(spell, skill, cost)]},
    {profession: [(skill, level, cost)]}), the recipes and the ranks. The
    skill from the newest build that lists the line, the price (0: never
    seen) from the newest that gives its regular one."""
    found = {}
    for _, _, t in records(builds, "trainers", "trainers"):
        services = t.get("services")
        for s in (services.values() if isinstance(services, dict) else ()):
            spell, skill = (s.get("spellId"), s.get("skillRank")) if isinstance(s, dict) else (None, None)
            if not (isinstance(spell, int) and isinstance(skill, int) and spell > 0 and 0 < skill <= 300):
                continue
            e = found.setdefault(spell, {"skill": skill, "level": 0, "cost": 0, "of": "", "rank": False})
            e["cost"] = e["cost"] or gold_cost(s.get("costs")) or 0
            e["of"] = e["of"] or SKILLS.get(s.get("skill"), "")
            if isinstance(s.get("level"), int):
                e["level"] = max(e["level"], s["level"])
            if latin(s.get("name")).startswith(RANKS) and skill in RANK_SKILLS:
                e["rank"] = True
    recipes, ranks = {}, {}
    for spell, e in found.items():
        if e["of"] and e["rank"]:
            ranks.setdefault(e["of"], {})[e["skill"]] = (e["skill"], e["level"], e["cost"])
        elif e["of"]:
            recipes.setdefault(e["of"], []).append((spell, e["skill"], e["cost"]))
    return ({k: sorted(v, key=lambda r: (r[1], r[0])) for k, v in recipes.items()},
            {k: [v[s] for s in sorted(v)] for k, v in ranks.items()})


def teachers(builds, recipes, ranks):
    """Who teaches what: ({profession: [(mask,)]}, one for each recipe, in the order
    of `recipes`; {trainer: (profession, bit, rank)}). Trainers of a
    profession seen with the same recipes share a bit, set in the mask of
    each of those recipes: neither a trainer's title nor the highest skill
    of its list says what is in it. `rank`: the skill the highest rank it
    teaches asks for (0: none seen)."""
    slug_of = {row[0]: slug for slug, rows in recipes.items() for row in rows}
    lists, tops = {}, {}
    for _, k, t in records(builds, "trainers", "trainers"):
        services = t.get("services")
        for s in (services.values() if isinstance(services, dict) and digits(k) else ()):
            spell = s.get("spellId") if isinstance(s, dict) else None
            if spell in slug_of:
                lists.setdefault(int(k), set()).add(spell)
            elif latin(s.get("name") if isinstance(s, dict) else "").startswith(RANKS):
                slug, skill = SKILLS.get(s.get("skill"), ""), s.get("skillRank")
                if any(row[0] == skill for row in ranks.get(slug, ())):
                    by = tops.setdefault(int(k), {})
                    by[slug] = max(by.get(slug, 0), skill)
    of, kinds = {}, {}
    for npc in set(lists) | set(tops):
        spells = lists.get(npc, ())
        slugs = sorted({slug_of[x] for x in spells} | set(tops.get(npc, ())))
        slug = max(slugs, key=lambda q: sum(slug_of[x] == q for x in spells))
        own = tuple(sorted(x for x in spells if slug_of[x] == slug))
        of[npc] = (slug, own, tops.get(npc, {}).get(slug, 0))
        if own:
            kinds.setdefault(slug, set()).add(own)
    bits = {slug: {own: 1 << i for i, own in enumerate(sorted(k, key=lambda o: (len(o), o)))} for slug, k in kinds.items()}
    masks = {slug: [(sum(bit for own, bit in bits[slug].items() if row[0] in own),) for row in recipes[slug]] for slug in bits}
    return masks, {npc: (slug, bits.get(slug, {}).get(own, 0), rank) for npc, (slug, own, rank) in of.items()}


# -------------------------------------------------------------------- pack

FORMAT = 1
FARM_KINDS = ("c", "o", "f")  # creatures, gathering nodes, fishing spots
ZONE_SHARE = 0.25  # a farm spot is listed in a zone with this share of its positions
NEAR_ZONES = 4
Z90 = 1.645


def wilson_low(k, n, z=Z90):
    """The lower end of the Wilson interval of k successes in n."""
    if n <= 0:
        return 0.0
    p = min(k, n) / n
    z2 = z * z
    mid = p + z2 / (2 * n)
    half = z * math.sqrt(p * (1 - p) / n + z2 / (4 * n * n))
    return max(0.0, (mid - half) / (1 + z2 / n))


def item_sources(sources):
    """{item: [(rank, key, drops, windows, qty, quest)]}, the best first:
    by the units a window, from the lower end of the drop chance's 90 %
    interval (one lucky window does not outrank a hundred), at most
    MAX_SOURCES. A quest drop only for an item that drops as nothing else."""
    found = {}
    for key, s in sources.items():
        for item, e in s["items"].items():
            if e["drops"] <= 0:
                continue
            quest = e["quest"] and not e["plain"]
            windows = s["qwindows"] if quest and s["qwindows"] > 0 else s["windows"]
            if windows <= 0:
                continue
            per_drop = e["qty"] / e["drops"] if e["qty"] > 0 else 1.0
            rank = wilson_low(e["drops"], windows) * per_drop
            found.setdefault(item, []).append((rank, key, e["drops"], windows, max(e["qty"], e["drops"]), quest))
    out = {}
    for item, rows in found.items():
        if any(not r[5] for r in rows):
            rows = [r for r in rows if not r[5]]
        rows.sort(key=lambda r: (-r[0], -r[3], r[1]))
        out[item] = rows[:MAX_SOURCES]
    return out


def zone_centres(merged):
    """{uiMap: (instance, worldX, worldY)}: the mean of every position seen
    on a map, on the instance most of them are on."""
    acc = {}
    rows = [p for s in merged["sources"].values() for p in s["pos"]]
    for p in rows:
        m, inst, wx, wy = p.get("uiMap"), p.get("instance"), p.get("worldX"), p.get("worldY")
        if isinstance(m, int) and m > 0 and isinstance(inst, int) and isinstance(wx, (int, float)) and isinstance(wy, (int, float)):
            a = acc.setdefault(m, {}).setdefault(inst, [0, 0.0, 0.0])
            a[0] += 1
            a[1] += wx
            a[2] += wy
    out = {}
    for m, by_inst in acc.items():
        inst = min(by_inst, key=lambda i: (-by_inst[i][0], i))
        n, sx, sy = by_inst[inst]
        out[m] = (inst, sx / n, sy / n)
    return out


def near_zones(centres, maps):
    """{uiMap: [the nearest other maps on its instance]} for `maps`."""
    out = {}
    for m in sorted(maps):
        if m not in centres:
            continue
        inst, x, y = centres[m]
        others = [(math.hypot(x - ox, y - oy), o) for o, (oi, ox, oy) in centres.items() if o != m and oi == inst]
        others.sort()
        if others:
            out[m] = [o for _, o in others[:NEAR_ZONES]]
    return out


def build_pack(merged, meta):
    sources = merged["sources"]
    best = item_sources(sources)
    farm, drops_of = {}, {}
    for key, s in sources.items():
        if s["kind"] not in FARM_KINDS or s["windows"] < MIN_FARM_WINDOWS or not s["map"]:
            continue
        if s["kind"] == "o" and not s["gather"]:
            continue  # chests and other objects are not a place to farm
        items = sorted((item, e["drops"], e["qty"]) for item, e in s["items"].items() if e["plain"] and e["qty"] > 0)
        if not items and not s["coins"]:
            continue  # nothing but quest drops
        total = sum(len(v) for v in s["maps"].values())
        for m, pts in s["maps"].items():
            if m == s["map"] or len(pts) >= ZONE_SHARE * total:
                x, y = (s["x"], s["y"]) if m == s["map"] else densest(pts)
                farm.setdefault(m, []).append((key, x, y))
        drops_of[key] = items
    used = {r[1] for rows in best.values() for r in rows} | set(drops_of)
    w = {key: sources[key] for key in used}
    maps = set(farm) | {s["map"] for s in w.values() if s["map"]}
    return {
        "meta": meta,
        "V": merged["merchants"],
        "T": merged["trainers"],
        "W": w,
        "S": best,
        "F": farm,
        "D": drops_of,
        "Z": near_zones(zone_centres(merged), maps),
        "N": merged["nodes"],
        "R": merged["recipes"],
        "K": merged["ranks"],
        "G": merged["groups"],
    }


def fit_budget(pack, budget, render):
    """Drops the least useful rows until render(pack) fits in `budget`
    bytes: farm spots with the fewest windows first, then an item's
    sources with the fewest windows (an item keeps its best one), with the
    sources no row uses any more. Returns the text and what was dropped."""
    dropped = {"farm": 0, "sources": 0}
    text = render(pack)
    size = len(text.encode("utf-8"))
    if size <= budget:
        return text, dropped
    farm_rows = sorted(((pack["W"][k]["windows"], k) for k in pack["D"]), reverse=True)
    item_rows = sorted(((r[3], item, i, r) for item, rows in pack["S"].items() for i, r in enumerate(rows) if i > 0),
                       key=lambda t: (t[0], t[1], t[2]), reverse=True)
    while size > budget and (farm_rows or item_rows):
        # A few rows at a time, never past the kind being dropped.
        step = max(1, (size - budget) // 400)
        if farm_rows:
            for _ in range(min(step, len(farm_rows))):
                _, key = farm_rows.pop()
                del pack["D"][key]
                dropped["farm"] += 1
            for m in list(pack["F"]):
                pack["F"][m] = [r for r in pack["F"][m] if r[0] in pack["D"]]
                if not pack["F"][m]:
                    del pack["F"][m]
        else:
            for _ in range(min(step, len(item_rows))):
                _, item, _, row = item_rows.pop()
                pack["S"][item].remove(row)
                dropped["sources"] += 1
        used = {r[1] for rows in pack["S"].values() for r in rows} | set(pack["D"])
        pack["W"] = {k: v for k, v in pack["W"].items() if k in used}
        text = render(pack)
        size = len(text.encode("utf-8"))
    if size > budget:
        sys.exit(f"Error: the pack is {size} bytes with only each item's best source, over the budget of {budget}")
    return text, dropped


# --------------------------------------------------------------- Lua text


def lua_string(s):
    s = str(s).replace("\\", "\\\\").replace('"', '\\"')
    return '"' + re.sub(r"[\x00-\x1f\x7f]", " ", s) + '"'


def lua_list(values):
    out = []
    for v in values:
        if isinstance(v, bool):
            out.append("1" if v else "0")
        elif isinstance(v, int):
            out.append(str(v))
        elif isinstance(v, str):
            out.append(lua_string(v))
        elif isinstance(v, (list, tuple)):
            out.append(lua_list(v))
        else:
            raise TypeError(type(v))
    return "{" + ",".join(out) + "}"


HEADER = """-- Generated by scripts/build-world-pack.py. Do not edit: run the script.
--
-- {credit_en}.
-- {attribution} Changed: selected and merged across
-- the game builds {oldest} to {newest} ({count} builds), collected up to {collected}.
-- Game content (names) belongs to Blizzard Entertainment.
--
-- Tables (rows are flat lists; x and y are 0-1000 across the uiMap's map):
--   V[npc] = {{ name, uiMap, x, y, side, build, {{ item, cost, stack, limit, ... }} }}
--            a merchant; side 1 Alliance, 2 Horde, 0 either; cost in copper at
--            Neutral/Friendly for `stack` units; limit 0 = unlimited.
--   T[npc] = {{ name, uiMap, x, y, side, what, bit, rank }}   a trainer; what: a profession or
--            a class; bit: its list of recipes (G); rank: the skill the highest rank it
--            teaches asks for.
--   W[key] = {{ name, uiMap, x, y, lo, hi, windows, looked, empty, kills, coins, copper,
--            copperWindows, class, gather, instance }}   a loot source: key = kind .. id,
--            kind c creature, s skinning, o object, f fishing (id = uiMap), i container;
--            looked/empty: solo corpses (deaths - unknown) and those empty;
--            class 0 normal, 1 elite, 2 rare, 3 rare elite or boss; gather 1 herb, 2 vein;
--            instance: the dungeon's or raid's own map, for a creature with no uiMap.
--   S[item] = {{ key, drops, windows, qty, quest, ... }}   its best sources, best first.
--   F[uiMap] = {{ key, x, y, ... }}   farm spots on that map (at least {min_farm} windows).
--   D[key] = {{ item, drops, qty, ... }}   what a farm spot gives (quest drops left out).
--   Z[uiMap] = {{ uiMap, ... }}   the nearest maps on the same continent.
--   N[node] = {{ uiMap, x, y, seen, ... }}   the zones a herb or a vein was seen in.
--   R[profession] = {{ spell, skill, cost, ... }}   what its trainers teach; cost in
--            copper at Neutral/Friendly, 0 = not seen.
--   K[profession] = {{ skill, level, cost, ... }}   its ranks at the trainer, likewise.
--   G[profession] = {{ mask, ... }}   who teaches each recipe of R, in its order: the
--            trainers whose bit is in the mask.
"""


def render(pack):
    meta = pack["meta"]
    lines = [HEADER.format(credit_en=CREDIT_EN, attribution=ATTRIBUTION, min_farm=MIN_FARM_WINDOWS, **meta).rstrip("\n")]
    lines.append("AzerothCapitalWorldData = {")
    lines.append(f"format={FORMAT},build={lua_string(meta['newest'])},oldest={lua_string(meta['oldest'])},"
                 f"builds={meta['count']},collected={lua_string(meta['collected'])},")
    lines.append(f"credit={{it={lua_string(CREDIT_IT)},en={lua_string(CREDIT_EN)}}},")
    lines.append(f"attribution={lua_string(ATTRIBUTION)},")
    lines.append("V={")
    for npc in sorted(pack["V"]):
        v = pack["V"][npc]
        goods = [n for g in v["goods"] for n in g]
        lines.append(f"[{npc}]=" + lua_list([v["name"], v["map"], v["x"], v["y"], v["side"], v["build"], goods]) + ",")
    lines.append("},T={")
    for npc in sorted(pack["T"]):
        t = pack["T"][npc]
        lines.append(f"[{npc}]=" + lua_list([t["name"], t["map"], t["x"], t["y"], t["side"], t["what"], t["bit"], t["rank"]]) + ",")
    lines.append("},W={")
    for key in sorted(pack["W"]):
        s = pack["W"][key]
        lines.append(f"{key}=" + lua_list([s["name"], s["map"], s["x"], s["y"], s["lo"], s["hi"], s["windows"], s["looked"],
                                            s["empty"], s["kills"], s["coins"], s["copper"], s["cwindows"], s["class"],
                                            s["gather"], s["instance"]]) + ",")
    lines.append("},S={")
    for item in sorted(pack["S"]):
        rows = pack["S"][item]
        if rows:
            lines.append(f"[{item}]=" + lua_list([v for r in rows for v in r[1:]]) + ",")
    lines.append("},F={")
    for m in sorted(pack["F"]):
        lines.append(f"[{m}]=" + lua_list([v for r in sorted(pack["F"][m]) for v in r]) + ",")
    lines.append("},D={")
    for key in sorted(pack["D"]):
        lines.append(f"{key}=" + lua_list([v for r in pack["D"][key] for v in r]) + ",")
    lines.append("},Z={")
    for m in sorted(pack["Z"]):
        lines.append(f"[{m}]=" + lua_list(pack["Z"][m]) + ",")
    for table in ("N", "R", "K", "G"):
        lines.append("}," + table + "={")
        rows = pack.get(table, {})
        for key in sorted(rows):
            lines.append(f"[{lua_string(key)}]=" + lua_list([v for r in rows[key] for v in r]) + ",")
    lines.append("},")
    lines.append("}")
    return "\n".join(lines) + "\n"


# -------------------------------------------------------------------- main


def pack_meta(index, builds):
    listed = index.get("products", {}).get(PRODUCT, {})
    used = newest_first(builds)
    days = [e.get("lastCollectedOn") for b in used for ds, e in (listed.get(b) or {}).items()
            if ds in DATASETS and isinstance(e, dict) and isinstance(e.get("lastCollectedOn"), str)
            and DAY.fullmatch(e["lastCollectedOn"])]
    return {"newest": used[0], "oldest": used[-1], "count": len(used), "collected": max(days) if days else ""}


def counts(pack):
    return {
        "V": len(pack["V"]), "goods": sum(len(v["goods"]) for v in pack["V"].values()),
        "T": len(pack["T"]), "W": len(pack["W"]),
        "S": len(pack["S"]), "S rows": sum(len(r) for r in pack["S"].values()),
        "F": len(pack["F"]), "F rows": sum(len(r) for r in pack["F"].values()),
        "D": len(pack["D"]), "D rows": sum(len(r) for r in pack["D"].values()), "Z": len(pack["Z"]),
        "dungeon sources": sum(1 for s in pack["W"].values() if s["instance"]),
        "N": len(pack.get("N", {})), "R rows": sum(len(r) for r in pack.get("R", {}).values()),
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--cache", required=True, help="directory keeping the downloads between runs")
    ap.add_argument("--out", default=DEFAULT_OUT, help="the Lua file to write")
    ap.add_argument("--budget", type=int, default=BUDGET, help="the most bytes the file may take")
    ap.add_argument("--offline", action="store_true", help="build from the cache alone")
    args = ap.parse_args(argv)
    index = load_index(args.cache, args.offline)
    builds, downloaded = load_builds(args.cache, index, args.offline)
    if not builds:
        sys.exit(f"Error: no {PRODUCT} build with data in the index")
    pack = build_pack(merge(builds), pack_meta(index, builds))
    text, dropped = fit_budget(pack, args.budget, render)
    write_atomic(args.out, text.encode("utf-8"))
    c = counts(pack)
    print(f"{args.out}: {len(text.encode('utf-8'))} bytes; builds {pack['meta']['oldest']} to {pack['meta']['newest']} "
          f"({pack['meta']['count']}), collected up to {pack['meta']['collected']}; {downloaded} files downloaded")
    print("  " + ", ".join(f"{k} {v}" for k, v in c.items()))
    if dropped["farm"] or dropped["sources"]:
        print(f"  over the budget of {args.budget} bytes: dropped {dropped['farm']} farm spots and "
              f"{dropped['sources']} item sources with the fewest windows")
    return 0


if __name__ == "__main__":
    sys.exit(main())
