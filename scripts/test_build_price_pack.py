#!/usr/bin/env python3
"""Tests of scripts/build-price-pack.py on synthetic data (never the real
one): which days a price rests on, the sales a day, the three digits kept,
the houses' names, the budget, and the data it refuses.

  python3 -I scripts/test_build_price_pack.py [PACK]

With PACK, the pack made from the synthetic data is written there too, for
addon/tests/test_pack.lua to read in Lua (scripts/test-all.sh).
"""

import contextlib
import datetime
import gzip
import importlib.util
import io
import json
import os
import re
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("build_price_pack", os.path.join(HERE, "build-price-pack.py"))
pp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pp)

DAY = datetime.timedelta(days=1)


def files(updated, days=12, houses=("eu-normal-alliance", "eu-normal-horde", "eu-normal-blackwater")):
    """A market of `houses`, its last day the one of `updated`. Items: 100 a
    herb (day d worth 200 + d), 101 with two days of prices, 102 nobody
    bought, 103 sold on two of the seven days, 104 dear, 105 one no longer
    on sale."""
    dates = [(updated.date() - DAY * (days - 1 - k)).isoformat() for k in range(days)]
    last = days - 1
    named = {"100": ("Test Herb", "Trade Goods"), "101": ("New Thing", "Trade Goods"), "102": ("Unwanted Ring", "Armor"),
             "103": ("Rare Ring", "Armor"), "104": ("Dear Sword", "Weapon"), "105": ("Gone Cloth", "Trade Goods")}
    history = {
        "100": [[d, 200 + d, 190, 50] for d in range(days)],
        "101": [[last - 1, 500, 500, 3], [last, 500, 500, 3]],
        "102": [[d, 9000, 9000, 1] for d in range(days)],
        "103": [[d, 12344, 12000, 2] for d in range(days)],
        "104": [[d, 12_345_678, 12_000_000, 1] for d in range(days)],
        "105": [[d, 77, 70, 5] for d in range(days - 2)],
    }
    current = {
        "100": [210, 190, 50, 9, 44.0, [41.6, 25.4, 60.2, 210, 7]],
        "101": [500, 500, 3, 1, 3.0, [3.0, None, None, 6, 1]],
        "102": [9000, 9000, 1, 1, 0.0, [0.0, 0.0, 0.0, 0, 7]],
        "103": [12344, 12000, 2, 2, 0.0, [0.0, 0.0, 1.0, 2, 7]],
        "104": [12_345_678, 12_000_000, 1, 1, 1.0, [1.0, 0.5, 2.0, 7, 7]],
    }
    stamp = updated.strftime("%Y-%m-%dT%H:%M:%SZ")
    keys = []
    for key in houses:
        region, rest = key.split("-", 1)
        ruleset, faction = rest.rsplit("-", 1)
        keys.append({"key": key, "region": region, "ruleset": ruleset, "faction": faction, "updated": stamp})
    return {
        "index": {"version": 1, "updated": stamp, "houses": keys,
                  "items": {i: {"name": n, "class": c, "subclass": "Other", "quality": 1, "vendor": 1, "stack": None} for i, (n, c) in named.items()}},
        "current": {"updated": stamp, "houses": {k: current for k in houses}},
        "history": {"days": dates, "houses": {k: history for k in houses}},
    }


def write(folder, docs):
    for name, doc in docs.items():
        with gzip.open(os.path.join(folder, name + ".json.gz"), "wt", encoding="utf-8") as f:
            json.dump(doc, f)


def read(text):
    """The pack read back: {house: {item: (price, units a day)}}."""
    out = {}
    for key, body in re.findall(r'^\["([^"]+)"\]="([^"]*)",$', text, re.M):
        items, item = {}, 0
        taken = "".join("".join(p) for p in re.findall(r"([a-z0-9]+)([A-Z])([a-z0-9]{2})([a-z0-9]{2})", body))
        assert taken == body, "every character belongs to an entry"
        for grow, power, value, units in re.findall(r"([a-z0-9]+)([A-Z])([a-z0-9]{2})([a-z0-9]{2})", body):
            item += int(grow, 36)
            u = int(units, 36)
            items[item] = (int(value, 36) * 10 ** (ord(power) - 65), round(u % 100 * 10 ** (u // 100) / 10, 1))
        out[key] = items
    return out


class Pack(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.out = os.path.join(self.tmp.name, "Prices.lua")
        self.now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)

    def run_script(self, docs, *args):
        write(self.tmp.name, docs)
        with contextlib.redirect_stdout(io.StringIO()):
            pp.main(["--market", self.tmp.name, "--out", self.out, "--min-houses", "1", "--min-items", "1", *args])
        with open(self.out, encoding="utf-8") as f:
            return f.read()

    def refused(self, docs, why, *args):
        with self.assertRaises(SystemExit) as e:
            self.run_script(docs, *args)
        self.assertIn(why, str(e.exception.code))
        self.assertFalse(os.path.exists(self.out), "nothing is written")

    def test_the_week_and_what_it_says(self):
        text = self.run_script(files(self.now))
        houses = read(text)
        self.assertEqual(set(houses), {"eu/normal/alliance", "eu/normal/horde", "eu/normal/neutral"}, "Blackwater under the addon's name")
        items = houses["eu/normal/alliance"]
        # Days 4 to 11 of 12: the median of 204…211 is 207.5, 208 rounded.
        self.assertEqual(items[100], (208, 42.0), "the last seven days and today; the week's median of sales, two digits")
        self.assertNotIn(101, items, "two days of prices")
        self.assertNotIn(102, items, "nobody bought it in the week")
        self.assertEqual(items[103], (12300, 0.3), "sold on two of the seven days: the purchases over the days")
        self.assertEqual(items[104], (12_300_000, 1.0), "three digits of a price")
        self.assertNotIn(105, items, "no longer on sale: its sales are not known")
        self.assertIn(f"day={(self.now.date() - datetime.date(1970, 1, 1)).days},date=\"{self.now.date().isoformat()}\"", text)
        self.assertIn("Blizzard's\n-- official Game Data API", text, "the source is named in the file")

    def scorecard(self, days):
        """A scorecard's record `days` days of results old: at one house 40
        that sell a lot, 36 back at their price; one bargain elsewhere."""
        sc = pp.scorecard
        now = int(self.now.timestamp())
        since = now - days * sc.DAY - (sc.WINDOW + 1) * sc.HOUR
        def rec(item, worked, sales):
            shown = now - 2 * sc.DAY - (sc.WINDOW + 1) * sc.HOUR + item
            return [item, shown, 100, 2, 150, sales, worked, sc.FULL, shown + sc.WINDOW * sc.HOUR, 9.0, 5 if worked else 0]
        doc = sc.empty()
        doc["since"], doc["updated"] = since, now
        doc["app"] = {"since": since, "houses": {"eu-normal-horde": [rec(i, 1 if i <= 36 else 0, 80.0) for i in range(1, 41)], "eu-normal-alliance": [rec(1, 0, 6.0)]}}
        sc.write(os.path.join(self.tmp.name, "scorecard.json.gz"), doc)
        return since

    def test_how_the_bargains_turned_out(self):
        docs = files(self.now)
        self.assertNotIn("proof=", self.run_script(docs), "no record: nothing")
        self.scorecard(2)
        self.assertNotIn("proof=", self.run_script(docs), "two days of results: nothing yet")
        since = self.scorecard(4)
        text = self.run_script(docs)
        # The house's own; elsewhere every house's of the group, or of all.
        self.assertIn(f'proof={{since={since},houses={{["eu/normal/alliance"]={{fast={{90,40,false}},steady={{88,41,false}}}},["eu/normal/horde"]={{fast={{90,40,true}},steady={{88,41,false}}}},'
                      '["eu/normal/neutral"]={fast={90,40,false},steady={88,41,false}}}},', text)
        self.assertEqual(set(read(text)), {"eu/normal/alliance", "eu/normal/horde", "eu/normal/neutral"}, "the prices as before")
        self.scorecard(8)
        self.assertIn("proof={houses=", self.run_script(docs), "a week of results: no first day to say")

    def test_where_the_bargains_come_back(self):
        docs = files(self.now)
        self.assertNotIn("spots=", self.run_script(docs), "nothing dipped in the week: no list")
        # The herb, sold 44 a day at 2s, on sale at half on three of the last
        # seven days; the sword too dear to have sold enough.
        docs["history"]["houses"]["eu-normal-horde"] = {**docs["history"]["houses"]["eu-normal-horde"],
                                                        "100": [[d, 20000 + d, 9000 if d in (5, 7, 9) else 19000, 50] for d in range(12)]}
        docs["current"]["houses"]["eu-normal-horde"] = {**docs["current"]["houses"]["eu-normal-horde"], "100": [20011, 19000, 50, 9, 44.0, [41.6, 25.4, 60.2, 210, 7]]}
        text = self.run_script(docs)
        self.assertIn('spots={["eu/normal/horde"]="C2s"},', text, "three days: C, then the item in base 36")
        self.assertEqual(set(read(text)), {"eu/normal/alliance", "eu/normal/horde", "eu/normal/neutral"}, "the prices as before")

    def test_a_hotfix_starts_the_price_again(self):
        """An item a hotfix moved four days ago counts the three days since."""
        hot = [{"id": "x", "date": (self.now.date() - DAY * 4).isoformat(), "from": (self.now.date() - DAY * 3).isoformat(), "regions": ["eu"],
                "title": "t", "source": "", "groups": [{"items": {100}, "class": None, "subclass": None, "except": set(), "note": "n"}]}]
        read_hotfixes = pp.market.read_hotfixes
        self.addCleanup(setattr, pp.market, "read_hotfixes", read_hotfixes)
        pp.market.read_hotfixes = lambda *a: hot
        items = read(self.run_script(files(self.now)))["eu/normal/alliance"]
        self.assertEqual(items[100][0], 210, "the median of 208…211")
        hot[0]["date"], hot[0]["from"] = (self.now.date() - DAY * 2).isoformat(), (self.now.date() - DAY).isoformat()
        self.assertNotIn(100, read(self.run_script(files(self.now)))["eu/normal/alliance"], "two days of the new level: no price yet")

    def test_pace_table(self):
        """The paces players measured (learned.json, docs/SHARED-RESULTS.md),
        only those that are there and in bounds."""
        def figure(hour, low, high):
            return {"hour": hour, "low": low, "high": high, "players": 12, "in_use": 60, "error": 0.1, "error_in_use": 0.2}
        self.assertEqual(
            pp.pace_table({"v": 1, "pace": {"c": {"35": figure(72.4, 50, 95), "36": figure(60, 40, 90), "40": figure(-3, 1, 2), "45": {"hour": 80, "players": 10}}, "o": figure(31, 20, 44), "f": {}}}),
            {"c": {35: [72, 50, 95], 45: [80, 53, 120]}, "o": [31, 20, 44]})
        self.assertEqual(pp.pace_table({"pace": {"o": figure(40, 30, 10 ** 400)}}), {"o": [40, 30, pp.PACE_BOUNDS[1]]}, "a number past any other")
        self.assertEqual(pp.pace_table({"pace": {"c": {"60": figure(70, 90, 60)}}}), {"c": {60: [70, 47, 105]}}, "a range that does not hold its figure is not one")
        self.assertIsNone(pp.pace_table({"pace": {"o": {**figure(31, 20, 44), "players": 9}}}), "nine players are too few for the addon")
        for none in (None, {}, [], {"pace": None}, {"pace": {}}, {"pace": {"c": {}, "o": {}, "f": {}}}, {"pace": {"c": 72, "o": 40}},
                     {"pace": {"c": {"35": {"hour": "72", "players": 12}}, "o": {"hour": True, "players": 12}, "f": {"hour": float("nan"), "players": 12}}},
                     {"pace": {"c": {"35": {"hour": 10 ** 400, "players": 12}}, "o": {"hour": float("inf"), "players": 12}, "f": {"hour": -10 ** 400, "players": 12}}}):
            self.assertIsNone(pp.pace_table(none), none)
        learned = os.path.join(self.tmp.name, "learned.json")
        for doc in (None, "{}", "no json", "[" * 100000):
            if doc:
                with open(learned, "w", encoding="utf-8") as f:
                    f.write(doc)
            self.assertNotIn("AzerothCapitalWorldPace", self.run_script(files(self.now), "--learned", learned), "the file goes out without them")
        with open(learned, "w", encoding="utf-8") as f:
            json.dump({"pace": {"c": {"40": {"hour": 80, "players": 10}, "35": {"hour": 72, "players": 31}}, "f": {"hour": 88, "players": 14}, "o": {"hour": 40, "players": 3}}}, f)
        self.assertIn("\nAzerothCapitalWorldPace={c={[35]={72,48,108},[40]={80,53,120}},f={88,59,132}}\n", self.run_script(files(self.now), "--learned", learned))

    def test_digits_round_once(self):
        self.assertEqual(pp.digits(999, 3), (999, 0))
        self.assertEqual(pp.digits(1004, 3), (100, 1))
        self.assertEqual(pp.digits(9995, 3), (100, 2), "a round up that takes a digit more")
        self.assertEqual(pp.digits(14449, 3), (144, 2), "not rounded twice")
        self.assertEqual(pp.base36(0), "0")
        self.assertEqual(pp.base36(1295), "zz")

    def test_over_the_budget_what_moves_least_gold_goes(self):
        whole = self.run_script(files(self.now))
        text = self.run_script(files(self.now), "--budget", str(len(whole) - 10))
        self.assertLessEqual(len(text), len(whole) - 10)
        kept = read(text)
        self.assertTrue(all(104 in items for items in kept.values()), "the dear sword stays")
        self.assertTrue(any(103 not in items for items in kept.values()), "the ring that sells twice a week goes")

    def test_it_refuses_data_that_says_little(self):
        old = self.now - DAY * 5
        self.refused(files(old), "days old")
        self.refused(files(self.now), "only 3 houses", "--min-houses", "12")
        self.refused(files(self.now), "lines for 3 houses", "--min-items", "300")
        os.unlink(os.path.join(self.tmp.name, "history.json.gz"))
        docs = files(self.now)
        del docs["history"]
        self.refused(docs, "missing")

    def test_the_prices_go_in_the_catalogues_file(self):
        """At its end, in the place of those of an earlier run; never in a
        file that is not a catalogue, nor something that is not prices."""
        text = self.run_script(files(self.now))
        world = os.path.join(self.tmp.name, "WorldData.lua")
        data = "-- Generated.\nAzerothCapitalWorldData = {\nformat=1,\n}\n"
        with open(world, "w", encoding="utf-8") as f:
            f.write(data)
        for prices in (text.replace('["eu/', '["us/'), text, text):
            with open(self.out, "w", encoding="utf-8") as f:
                f.write(prices)
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(pp.main(["--join", self.out, "--into", world]), 0)
            with open(world, encoding="utf-8") as f:
                self.assertEqual(f.read(), data + "\n" + prices)
        for prices, into, why in ((world, world, "is not a price pack"), (self.out, self.out, "is not a world pack"), (self.out, world + ".none", "comes first")):
            with self.assertRaises(SystemExit) as e:
                pp.main(["--join", prices, "--into", into])
            self.assertIn(why, str(e.exception.code))


def write_pack(path):
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    with tempfile.TemporaryDirectory() as tmp:
        write(tmp, files(now))
        with contextlib.redirect_stdout(io.StringIO()):
            pp.main(["--market", tmp, "--out", path, "--min-houses", "1", "--min-items", "1"])


if __name__ == "__main__":
    pack = sys.argv.pop(1) if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else None
    if pack:
        write_pack(pack)
    unittest.main()
