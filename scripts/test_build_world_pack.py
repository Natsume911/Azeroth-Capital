#!/usr/bin/env python3
"""Tests of scripts/build-world-pack.py on synthetic data (never the real
data set): the downloads kept between runs, the merge across builds, an
item's best sources, the farm spots, the Lua text and the budget rule.

  python3 -I scripts/test_build_world_pack.py [PACK]

With PACK, the pack made from the synthetic data is written there too, for
addon/tests/test_world.lua to check its shape in Lua (scripts/test-all.sh).
"""

import importlib.util
import json
import os
import re
import sys
import tempfile
import unittest
import urllib.error
from unittest import mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("build_world_pack", os.path.join(HERE, "build-world-pack.py"))
wp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wp)

OLD, NEW = "1.60.1.71000", "1.60.1.71309"


def pos(m, x, y, wx=0.0, wy=0.0, inst=0):
    return {"instance": inst, "uiMap": m, "mapX": x, "mapY": y, "worldX": wx, "worldY": wy}


def builds():
    """Two builds of a small synthetic world."""
    old = {
        "vendors": {"vendors": {
            # A merchant seen in both builds: the newest wins.
            "100": {"name": "Demo Merchant", "positions": [pos(1429, 0.41, 0.65)], "entries": {
                "item:10": {"itemId": 10, "costs": {"5": 900}, "stack": 1},
                "item:11": {"itemId": 11, "costs": {"4": 50}, "stack": 5},
                "item:13": {"itemId": 13, "costs": {"5": 300}, "stack": 1},
            }},
            # Seen only before: kept, with its build.
            "101": {"name": "Old Merchant", "positions": [pos(1436, 0.30, 0.30)], "entries": {
                "item:12": {"itemId": 12, "costs": {"6": 90}, "stack": 1},
            }},
        }},
        "trainers": {"trainers": {
            "151": {"name": "Demo Trainer 2", "positions": [pos(1429, 0.10, 0.10)], "services": {
                "3170": {"spellId": 3170, "name": "Demo Elixir", "skill": "Alchemy", "skillRank": 20, "level": 0, "costs": {"6": 45}},
                "2331": {"spellId": 2331, "name": "Demo Potion", "skill": "Alchemy", "skillRank": 25, "level": 0, "costs": {"5": 120}},
            }},
        }},
        "npcs": {"objects": {
            "310": {"name": "Peacebloom", "positions": [pos(1429, 0.60, 0.60)] * 2 + [pos(1436, 0.30, 0.30)] * 2},
            "311": {"name": "Demo Statue", "positions": [pos(1429, 0.60, 0.60)] * 9},
        }},
        "loot": {"sources": {
            "npc:200": {"windows": 10, "coins": 10, "copper": 1000, "copperWindows": 10,
                        "items": {"20": {"drops": 5, "quantity": 5}},
                        "positions": [pos(1429, 0.50, 0.50, 100, 100)] * 3},
            "object:300|spell:2366": {"windows": 4, "items": {"21": {"drops": 4, "quantity": 6}},
                                      "positions": [pos(1429, 0.20, 0.20, 50, 50)]},
        }, "kills": {
            "npc:200": {"deaths": 12, "empty": 2, "unknown": 0, "levels": {"10": 6, "11": 6}},
        }},
        "creatures": {"creatures": {
            "200": {"name": "데모", "levels": {"10": 3}, "classifications": ["normal"]},
            "100": {"reactions": {"Alliance": [5], "Horde": [1]}},
            "101": {"reactions": {"Alliance": [4], "Horde": [4]}},
            # Met by the Horde alone so far: one of them is listed, with no side.
            "151": {"reactions": {"Horde": [4]}},
            "152": {"reactions": {"Horde": [4]}},
            # Fought in a dungeon, once on the way to it; and in the open only.
            "202": {"combatLog": {"positions": [{"map": 33}, {"map": 33}, {"map": 1}, {"map": 2991}]}},
            "203": {"combatLog": {"positions": [{"map": 1}, {"map": 2991}, {"map": 0}]}},
        }},
    }
    new = {
        "vendors": {"vendors": {
            "100": {"name": "데모 상인", "positions": [], "entries": {
                "item:10": {"itemId": 10, "costs": {"5": 1000}, "stack": 1},
                # Seen at Honored only: the Neutral price is turned back.
                "item:11": {"itemId": 11, "costs": {"6": 45}, "stack": 5, "limited": True, "stockMax": 3},
                # Only a bartered price here: the regular one of the older build.
                "item:13": {"itemId": 13, "bartered": {"2": {"5": 250}}, "stack": 1},
                # Not for gold.
                "item:14": {"itemId": 14, "costItems": [{"currencyId": 3402, "amount": 10}], "stack": 1},
            }},
        }},
        "trainers": {"trainers": {
            # Teaches one of the two, in the open land of another number; and
            # a trainer whose title says nothing.
            "152": {"name": "Demo Hermit", "positions": [pos(2521, 0.30, 0.30, inst=2991)], "services": {
                "2331": {"spellId": 2331, "name": "Demo Potion", "skill": "Alchemy", "skillRank": 25, "level": 0, "costs": {"5": 100}},
            }},
            "150": {"name": "Demo Trainer", "positions": [pos(1429, 0.42, 0.66)], "trainerType": 2, "tradeskill": True, "services": {
                # Its price seen by a player with a discount only in the
                # older build: the newest regular one counts.
                "3170": {"spellId": 3170, "name": "Demo Elixir", "skill": "Alchemy", "skillRank": 15, "level": 0, "costs": None},
                "3101": {"spellId": 3101, "name": "Journeyman Alchemist", "skill": "Alchemy", "skillRank": 50, "level": 10, "costs": {"6": 450}},
                # Another client's language: the profession from the other record.
                "2331": {"spellId": 2331, "name": "데모 물약", "skill": "연금술", "skillRank": 25, "level": 0, "costs": {"5": 100}},
                # A class spell, a line with no skill: left out.
                "10": {"spellId": 10, "name": "Demo Blizzard", "skillRank": 0, "level": 20, "costs": {"4": 2000}},
            }},
        }},
        "loot": {"sources": {
            "npc:200|group": {"windows": 30, "coins": 30, "copper": 3000, "copperWindows": 30,
                              "items": {"20": {"drops": 10, "quantity": 12}}, "positions": [pos(1429, 0.52, 0.51, 102, 101)] * 3},
            "npc:200|quest": {"windows": 5, "items": {"22": {"drops": 2, "quantity": 2, "quest": True}}},
            "npc:200|spell:8618": {"windows": 6, "items": {"23": {"drops": 6, "quantity": 9}}},
            "npc:200|spell:921": {"windows": 6, "items": {"24": {"drops": 6, "quantity": 6}}},
            "object:300|spell:2368": {"windows": 8, "items": {"21": {"drops": 8, "quantity": 9}},
                                      "positions": [pos(1436, 0.70, 0.70, 900, 900)] * 3},
            "object:300|spell:2368|bountifulHarvest:1": {"windows": 50, "items": {"21": {"drops": 50, "quantity": 150}}},
            "object:301|spell:3365": {"windows": 9, "items": {"25": {"drops": 9, "quantity": 9}}, "positions": [pos(1429, 0.9, 0.9)]},
            "fishing:1429": {"windows": 19, "items": {"26": {"drops": 13, "quantity": 13}}, "positions": [pos(1429, 0.73, 0.75, 120, 130)]},
            "item:400": {"windows": 2, "items": {"27": {"drops": 2, "quantity": 2}}},
            # An item only a quest drops: kept, marked.
            "npc:201|quest": {"windows": 7, "items": {"28": {"drops": 3, "quantity": 3, "quest": 123}}, "positions": [pos(1436, 0.1, 0.1, 800, 800)]},
            # Another source of item 22 that is no quest drop.
            "npc:202": {"windows": 2, "items": {"22": {"drops": 1, "quantity": 1}}},
            "npc:203": {"windows": 2, "items": {"29": {"drops": 1, "quantity": 1}}},
        }, "kills": {
            "npc:200|group": {"deaths": 40, "empty": 30, "unknown": 2},
            "npc:200|quest": {"deaths": 6, "empty": 1, "unknown": 1},
        }},
        "creature_details.enUS": {"creatures": {
            "200": {"name": "Demo Wolf", "classification": 0},
            "201": {"name": "Demo Ogre", "classification": 1},
            "100": {"name": "Demo Merchant", "title": "Supplies"},
            "150": {"name": "Demo Trainer", "title": "Journeyman Alchemist"},
        }},
        "object_details.enUS": {"objects": {"300": {"name": "Demo Herb"}, "301": {"name": "Demo Chest"}}},
        "npcs": {"npcs": {"100": {"name": "Demo Merchant", "side": "Alliance"}, "152": {"name": "Demo Hermit"}},
                 "approached": {"310": {"name": "Peacebloom", "positions": [pos(1429, 0.61, 0.61)] * 3}}},
    }
    return {OLD: old, NEW: new}


class Merge(unittest.TestCase):
    def setUp(self):
        self.m = wp.merge(builds())

    def test_merchant_newest_build_and_prices(self):
        v = self.m["merchants"][100]
        goods = {g[0]: g for g in v["goods"]}
        self.assertEqual(goods[10], (10, 1000, 1, 0), "the newest build's price")
        self.assertEqual(goods[11], (11, 50, 5, 3), "Honored 45 → Neutral 50, the newest stock limit")
        self.assertEqual(goods[13], (13, 300, 1, 0), "a bartered price is not the price: the older build's")
        self.assertNotIn(14, goods, "never a good bought with something else than gold")
        self.assertEqual(v["build"], OLD, "the oldest build its prices come from")
        self.assertEqual((v["map"], v["x"], v["y"]), (1429, 410, 650), "where it stands: the newest record with a position")
        self.assertEqual(v["side"], 1)
        self.assertEqual(v["name"], "Demo Merchant", "the English name, never the contributor's client's")
        old = self.m["merchants"][101]
        self.assertEqual((old["build"], old["side"], old["goods"]), (OLD, 0, [(12, 100, 1, 0)]), "either side; 90 at Honored is 100")

    def test_honored(self):
        # Every Neutral price whose 10 % off, rounded up, is h gives back
        # the largest of them.
        for n in range(1, 5000):
            h = -(-n * 9 // 10)
            back = wp.honored_to_neutral(h)
            self.assertEqual(-(-back * 9 // 10), h)
            self.assertGreaterEqual(back, n)
            self.assertLessEqual(back - n, 1)

    def test_trainer(self):
        t = self.m["trainers"][150]
        self.assertEqual((t["what"], t["map"], t["side"]), ("alchemy", 1429, 0))

    def test_sides(self):
        # A trainer of a neutral town that only one faction's players have met
        # yet is everybody's: the others were sent to one who teaches less.
        t = self.m["trainers"]
        self.assertEqual(t[152]["side"], 0, "listed without a side: either, whoever met it")
        self.assertEqual(t[151]["side"], 2, "not listed: the one side that met it")

    def test_loot_added_up(self):
        s = self.m["sources"]["c200"]
        self.assertEqual(s["windows"], 45, "every build and variant")
        self.assertEqual(s["qwindows"], 5)
        self.assertEqual(s["items"][20]["drops"], 15)
        self.assertEqual(s["items"][20]["qty"], 17)
        self.assertEqual((s["looked"], s["empty"]), (17, 3), "the share with loot: solo corpses only")
        self.assertEqual(s["kills"], 55, "every corpse looked at")
        self.assertEqual((s["coins"], s["copper"], s["cwindows"]), (40, 4000, 40))
        self.assertEqual((s["lo"], s["hi"], s["class"], s["name"]), (10, 11, 0, "Demo Wolf"))
        self.assertTrue(s["items"][22]["quest"] and not s["items"][22]["plain"])
        herb = self.m["sources"]["o300"]
        self.assertEqual((herb["windows"], herb["items"][21]["qty"], herb["gather"]), (12, 15, wp.GATHER_HERB), "a talent's windows stay out")
        self.assertIn("s200", self.m["sources"], "skinning")
        self.assertNotIn("p200", self.m["sources"])
        self.assertEqual(sum(1 for k in self.m["sources"] if k.startswith("c200")), 1, "pick pocket left out")
        self.assertEqual(self.m["sources"]["c201"]["class"], 1)


class Pack(unittest.TestCase):
    def setUp(self):
        self.pack = wp.build_pack(wp.merge(builds()), {"newest": NEW, "oldest": OLD, "count": 2, "collected": "2026-12-10"})

    def test_sources(self):
        s = self.pack["S"]
        self.assertEqual([r[1] for r in s[22]], ["c202"], "a quest drop only where nothing else drops it")
        self.assertEqual([(r[1], r[5]) for r in s[28]], [("c201", True)], "an item only a quest drops: marked")
        self.assertEqual(s[28][0][3], 7, "a quest drop counts its quest windows")
        self.assertEqual(s[23][0][1], "s200")
        self.assertEqual(s[27][0][1], "i400")

    def test_ranking(self):
        # One lucky window does not outrank a hundred.
        rows = wp.item_sources({
            "c1": {"items": {9: {"drops": 1, "qty": 1, "quest": False, "plain": True}}, "windows": 1, "qwindows": 0},
            "c2": {"items": {9: {"drops": 60, "qty": 60, "quest": False, "plain": True}}, "windows": 100, "qwindows": 0},
            **{f"c{k}": {"items": {9: {"drops": 1, "qty": 1, "quest": False, "plain": True}}, "windows": 50, "qwindows": 0} for k in range(3, 9)},
        })[9]
        self.assertEqual(rows[0][1], "c2")
        self.assertEqual(len(rows), wp.MAX_SOURCES)

    def test_farm(self):
        f, d = self.pack["F"], self.pack["D"]
        keys = {m: [r[0] for r in rows] for m, rows in f.items()}
        self.assertEqual(sorted(keys[1429]), ["c200", "f1429", "o300"])
        self.assertIn("o300", keys[1436], "a node where a share of its positions are")
        self.assertNotIn("o301", d, "a chest is no place to farm")
        self.assertNotIn("c201", d, "nothing but quest drops")
        self.assertEqual(d["c200"], [(20, 15, 17)], "quest drops left out")
        self.assertEqual(self.pack["Z"][1429], [1436])

    def test_nodes(self):
        # Every sighting of a herb, in both builds; a zone it was seen in
        # fewer than three times is left out, and so is what is no node.
        self.assertEqual(self.pack["N"], {"Peacebloom": [(1429, 606, 606, 5)]})

    def test_node_names(self):
        # The nodes are the ones the addon knows the skill of.
        with open(os.path.join(wp.ROOT, "addon", "AzerothCapital", "World.lua"), encoding="utf-8") as f:
            world = f.read()
        table = re.search(r"W\.NODE_SKILL = \{(.*?)\n\}", world, re.S).group(1)
        self.assertEqual(sorted(n.lower() for n in wp.NODES), sorted(re.findall(r'\["([^"]+)"\]', table)))

    def test_lessons(self):
        # The skill of the newest build, the newest price at Neutral (one
        # seen at Honored turned back); the ranks apart.
        self.assertEqual(self.pack["R"], {"alchemy": [(3170, 15, 50), (2331, 25, 100)]})
        self.assertEqual(self.pack["K"], {"alchemy": [(50, 10, 500)]})

    def test_teachers(self):
        # The two that teach both recipes share a bit; the hermit, who
        # teaches the second alone, has its own. The rank: the skill the
        # highest one it teaches asks for.
        t = {npc: (e["what"], e["bit"], e["rank"]) for npc, e in self.pack["T"].items()}
        self.assertEqual(t, {150: ("alchemy", 2, 50), 151: ("alchemy", 2, 0), 152: ("alchemy", 1, 0)})
        self.assertEqual(self.pack["G"], {"alchemy": [(2,), (3,)]}, "in the order of the recipes")

    def test_instances(self):
        # Where a creature with no zone was fought: a dungeon, never an open land.
        w = self.pack["W"]
        self.assertEqual((w["c202"]["map"], w["c202"]["instance"]), (0, 33))
        self.assertEqual((w["c203"]["map"], w["c203"]["instance"]), (0, 0))
        self.assertEqual((w["c200"]["map"], w["c200"]["instance"]), (1429, 0), "a zone says it already")

    def test_farm_needs_ten_windows(self):
        """As many as the app and the addon ask for: a spot is listed by all or by none."""
        b = builds()
        for npc, n in (("203", 9), ("204", 10)):
            b[NEW]["loot"]["sources"][f"npc:{npc}"] = {"windows": n, "items": {"20": {"drops": n, "quantity": n}}, "positions": [pos(1429, 0.5, 0.5)]}
        d = wp.build_pack(wp.merge(b), self.pack["meta"])["D"]
        self.assertEqual(("c203" in d, "c204" in d), (False, True))

    def test_lua(self):
        text = wp.render(self.pack)
        self.assertIn('},N={\n["Peacebloom"]={1429,606,606,5},\n},R={\n["alchemy"]={3170,15,50,2331,25,100},\n},K={\n["alchemy"]={50,10,500},\n},G={\n["alchemy"]={2,3},\n},', text)
        self.assertIn('[150]={"Demo Trainer",1429,420,660,', text)
        self.assertRegex(text, r'\nc202=\{[^}]*,0,33\},', "the dungeon at the end of a source's row")
        self.assertIn(wp.CREDIT_EN, text)
        self.assertIn(wp.CREDIT_IT, text)
        self.assertIn("Changed: selected and merged", text)
        self.assertIn('[100]={"Demo Merchant",1429,410,650,1,"1.60.1.71000",{10,1000,1,0,11,50,5,3,13,300,1,0}},', text)
        self.assertIn('c200={"Demo Wolf",1429,', text)
        self.assertIn("[28]={\"c201\",3,7,3,1},", text)
        self.assertNotIn("데모", text, "no name in another script")


class Budget(unittest.TestCase):
    def pack(self, n):
        """n farm spots and n items with two sources each, the windows rising."""
        w, s, f, d = {}, {}, {1: []}, {}
        for k in range(1, n + 1):
            key = f"c{k}"
            w[key] = {"name": "Demo " + "x" * 40, "map": 1, "x": 1, "y": 1, "lo": 1, "hi": 2, "windows": k + 5, "looked": 0,
                      "empty": 0, "kills": k, "coins": 0, "copper": 0, "cwindows": 0, "class": 0, "gather": 0, "instance": 0}
            f[1].append((key, 1, 1))
            d[key] = [(1000 + j, 1, 1) for j in range(10)]
            s[k] = [(1.0, key, 1, k + 5, 1, False), (0.5, "c1", 1, 6, 1, False)]
        return {"meta": {"newest": NEW, "oldest": OLD, "count": 2, "collected": "2026-12-10"},
                "V": {}, "T": {}, "W": w, "S": s, "F": f, "D": d, "Z": {}}

    def test_fits_untouched(self):
        p = self.pack(10)
        size = len(wp.render(p).encode("utf-8"))
        text, dropped = wp.fit_budget(p, size, wp.render)
        self.assertEqual(dropped, {"farm": 0, "sources": 0})
        self.assertEqual(len(text.encode("utf-8")), size)

    def test_fewest_windows_first(self):
        p = self.pack(200)
        full = len(wp.render(p).encode("utf-8"))
        budget = full * 2 // 3
        text, dropped = wp.fit_budget(p, budget, wp.render)
        self.assertLessEqual(len(text.encode("utf-8")), budget)
        self.assertGreater(dropped["farm"], 0)
        self.assertEqual(dropped["sources"], 0, "farm spots go first")
        kept = sorted(int(k[1:]) for k in p["D"])
        self.assertEqual(kept, list(range(201 - len(kept), 201)), "the spots with the most windows stay")
        self.assertTrue(all(rows for rows in p["S"].values()), "every item keeps its best source")

    def test_then_sources(self):
        p = self.pack(200)
        budget = len(wp.render({**p, "D": {}, "F": {}}).encode("utf-8")) - 2000
        text, dropped = wp.fit_budget(p, budget, wp.render)
        self.assertLessEqual(len(text.encode("utf-8")), budget)
        self.assertEqual(dropped["farm"], 200)
        self.assertGreater(dropped["sources"], 0)
        self.assertTrue(all(len(rows) >= 1 for rows in p["S"].values()), "an item's best source stays")

    def test_impossible(self):
        with self.assertRaises(SystemExit):
            wp.fit_budget(self.pack(50), 100, wp.render)


class Downloads(unittest.TestCase):
    def test_only_what_changed(self):
        index = {"products": {"wowf": {NEW: {"vendors": {"records": 1, "lastCollectedOn": "2026-12-10"},
                                             "loot": {"records": 2, "lastCollectedOn": "2026-12-10"},
                                             "quests.enUS": {"records": 9, "lastCollectedOn": "2026-12-10"}},
                                       "1.60.1.70000": {}}}}
        asked = []

        def fetcher(url, etag=None):
            asked.append(url)
            if url.endswith("index.json"):
                if etag == "e1":
                    return None, etag
                return json.dumps(index).encode(), "e1"
            return json.dumps({"meta": {}, "url": url}).encode(), None

        with tempfile.TemporaryDirectory() as cache:
            got = wp.load_index(cache, False, fetcher)
            b, n = wp.load_builds(cache, got, False, fetcher)
            self.assertEqual(n, 2, "the datasets the pack reads, nothing else")
            self.assertEqual(list(b), [NEW], "a build with no file is skipped")
            asked.clear()
            got = wp.load_index(cache, False, fetcher)
            b, n = wp.load_builds(cache, got, False, fetcher)
            self.assertEqual((n, len(asked)), (0, 1), "unchanged: only the index asked, answered 304")
            index["products"]["wowf"][NEW]["loot"]["lastCollectedOn"] = "2026-12-11"
            with open(os.path.join(cache, "index.etag"), "w") as f:
                f.write("e0")
            got = wp.load_index(cache, False, fetcher)
            b, n = wp.load_builds(cache, got, False, fetcher)
            self.assertEqual(n, 1, "a newer day of collection: that file again")
            asked.clear()
            b, n = wp.load_builds(cache, wp.load_index(cache, True, fetcher), True, fetcher)
            self.assertEqual((n, asked), (0, []), "offline: nothing asked")


class Untrusted(unittest.TestCase):
    """The data set is someone else's: a value of it never leaves its place
    in the Lua file, nor its folder in the cache."""

    def index(self, build=NEW, day="2026-12-10"):
        return {"products": {"wowf": {build: {"vendors": {"records": 1, "lastCollectedOn": day}}}}}

    def test_a_day_is_a_day(self):
        listed = {NEW: builds()[NEW]}
        self.assertEqual(wp.pack_meta(self.index(), listed)["collected"], "2026-12-10")
        for day in ("2026-12-10\nprint('x')", "9999\r\nprint('x') --", "2026-12-10\n", "zz"):
            meta = wp.pack_meta(self.index(day=day), listed)
            self.assertEqual(meta["collected"], "", repr(day))
            text = wp.render(wp.build_pack(wp.merge(listed), meta))
            head = text[:text.index("AzerothCapitalWorldData")]
            self.assertTrue(all(line.startswith("--") for line in head.splitlines()), "the header is a comment to its last line")

    def test_a_build_is_a_version(self):
        asked = []

        def fetcher(url, etag=None):
            asked.append(url)
            return b"{}", None

        with tempfile.TemporaryDirectory() as tmp:
            # (Deep enough that a path that climbs stays in this folder.)
            cache = os.path.join(tmp, "a", "b", "c", "cache")
            os.makedirs(cache)
            for build in ("../../../x", os.path.join(tmp, "x"), "1.60.1\nprint('x')", "1.60.1.71309\n", "", "1..2"):
                got, n = wp.load_builds(cache, self.index(build), False, fetcher)
                self.assertEqual((got, n, asked), ({}, 0, []), repr(build))
            self.assertEqual((os.listdir(cache), os.listdir(tmp)), ([], ["a"]))

    def test_a_name_has_no_escape(self):
        for name in ("|TInterface\\Icons\\x:64|t", "|cffff0000Demo|r", "Demo\0", "Demo\nMerchant", "Demo\x7f", "Demo\x9b"):
            self.assertEqual(wp.latin(name), "", repr(name))
        for name in ("Kylanna Windwhisper", "Kel'Thuzad", "«Démo» (The Wolf), 2nd-rank"):
            self.assertEqual(wp.latin(name), name)

    def test_a_key_has_plain_digits(self):
        b = builds()
        b[NEW]["loot"]["sources"]["npc:\u0663"] = {"windows": 9, "items": {"20": {"drops": 9, "quantity": 9}}}
        b[NEW]["loot"]["sources"]["npc:\u00b2"] = {"windows": 9, "items": {"20": {"drops": 9, "quantity": 9}}}
        self.assertTrue(all(k.isascii() for k in wp.merge(b)["sources"]))


class Busy(unittest.TestCase):
    """A server that is busy for some minutes does not stop a release."""

    def fetch(self, *answers):
        """What `fetch` gives with a server that answers so, and its waits."""
        waits = []

        def urlopen(req, timeout):
            a = answers[min(len(asked), len(answers) - 1)]
            asked.append(a)
            if isinstance(a, int):
                raise urllib.error.HTTPError(req.full_url, a, "busy", {}, None)
            if isinstance(a, Exception):
                raise a
            r = mock.MagicMock()
            r.__enter__.return_value.read.return_value = a
            r.__enter__.return_value.headers = {"ETag": "x"}
            return r

        asked = []
        with mock.patch.object(wp.urllib.request, "urlopen", urlopen), mock.patch.object(wp.time, "sleep", waits.append):
            try:
                got = wp.fetch("https://example.test/a.json", "old")
            except (urllib.error.URLError, TimeoutError) as e:
                got = e
        return got, waits

    def test_it_waits_and_asks_again(self):
        for busy in (503, 500, 429, TimeoutError(), urllib.error.URLError("reset")):
            got, waits = self.fetch(busy, busy, busy, busy, b"{}")
            self.assertEqual((got, waits), ((b"{}", "x"), [5, 30, 60, 120]), busy)

    def test_it_waits_minutes_then_says_so(self):
        got, waits = self.fetch(503)
        self.assertEqual(got.code, 503)
        self.assertEqual(waits, list(wp.RETRY_WAITS))
        self.assertGreaterEqual(sum(waits), 300)
        self.assertLessEqual(sum(waits), 600)

    def test_what_waiting_does_not_mend(self):
        for code in (404, 403):
            got, waits = self.fetch(code)
            self.assertEqual((got.code, waits), (code, []))

    def test_unchanged(self):
        self.assertEqual(self.fetch(304), ((None, "old"), []))


class Toc(unittest.TestCase):
    def test_same_version(self):
        def version(path):
            with open(path, encoding="utf-8") as f:
                for line in f:
                    if line.startswith("## Version:"):
                        return line.split(":", 1)[1].strip()
            return None
        root = os.path.dirname(HERE)
        main = version(os.path.join(root, "addon", "AzerothCapital", "AzerothCapital.toc"))
        world = version(os.path.join(root, "addon", "AzerothCapital_World", "AzerothCapital_World.toc"))
        self.assertEqual(world, main, "raise ## Version in both .toc files")


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else None
    result = unittest.main(argv=[sys.argv[0]], exit=False, verbosity=1).result
    if not result.wasSuccessful():
        sys.exit(1)
    if out:
        pack = wp.build_pack(wp.merge(builds()), {"newest": NEW, "oldest": OLD, "count": 2, "collected": "2026-12-10"})
        text, _ = wp.fit_budget(pack, wp.BUDGET, wp.render)
        wp.write_atomic(out, text.encode("utf-8"))
        print(f"{out}: the synthetic pack, {len(text.encode('utf-8'))} bytes")
