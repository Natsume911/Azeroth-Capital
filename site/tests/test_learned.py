"""What the shared results teach (learned.py): invented players and invented
attackers. One voice a player, the middle value, nothing under three
players, no figure moved more than 1.3 times under ten, a figure kept only
when it comes closer than the one in use on the last closed week; the
results page, which shows nothing under thirty players.

    python3 site/tests/test_learned.py

Python's standard library only.
"""
import contextlib
import copy
import io
import json
import os
import random
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
sys.path.insert(0, SITE)

import learned  # noqa: E402

NOW = 1798027200  # Wednesday 23 December 2026, 12:00 UTC
THIS = learned.week_index(NOW)
LAST = THIS - 2  # the last closed week

with open(os.path.join(SITE, "..", "fixtures", "share_body.json"), encoding="utf-8") as f:
    CARDS = json.load(f)["cards"]


def card(week, kills=None, minutes=60, level=35, loot=None, advice=(), goals=(), crates=(), key="c117", zone=1429, group=False):
    farm = []
    if kills is not None:
        farm = [{"zone": zone, "level": level, "group": group, "sessions": 1, "minutes": minutes, "coins": 0, "kills": 0, "nodes": 0, "casts": 0, **{learned.TOTALS[learned._kind(key)]: kills}, "sources": {key: kills}, "loot": loot or {}}]
    return {"week": learned.week_name(week), "build": 71400, "version": "0.20.0", "region": "eu", "house": "normal", "level": level,
            "farm": farm, "advice": list(advice), "lots": [], "goals": list(goals), "disenchants": [], "crates": list(crates)}


def honest(n, weeks=(LAST - 2, LAST - 1, LAST), pace=80, seed=1, prefix="p", **kw):
    """`n` players who kill `pace` an hour, give or take a tenth."""
    rng = random.Random(seed)
    rows = []
    for i in range(n):
        own = rng.uniform(0.9, 1.1)
        rows += [{"player": f"{prefix}{i}", "card": card(w, kills=round(pace * own * rng.uniform(0.95, 1.05)), **kw)} for w in weeks]
    return rows


def pace(rows, band="35"):
    e = learned.learn(rows, NOW)["pace"]["c"].get(band)
    return e and e["hour"]


class Voices(unittest.TestCase):
    def test_the_shared_card_is_possible_and_read(self):
        self.assertTrue(all(map(learned.possible, CARDS)))
        v = learned.voices([("me", CARDS[1])])
        self.assertEqual(v[("goal", 6)], {"me": 0.5})
        self.assertEqual(v[("crate", 248767)], {"me": 10})
        self.assertAlmostEqual(v[("pace", "c", "35")]["me"], 62 * 60 / 45)
        self.assertNotIn(("pace", "c", "60"), v, "twelve minutes say no pace")
        self.assertNotIn(("advice", "sell", "gold"), v, "one case says no ratio")

    def test_weeks_are_the_calendars(self):
        for i in range(THIS - 300, THIS + 300):
            self.assertEqual(learned.parse_week(learned.week_name(i)), i)
        self.assertEqual(learned.week_name(THIS), "2026-W52")
        self.assertIsNone(learned.parse_week("2026-W54"))

    def test_impossible_cards_are_dropped(self):
        def spoil(change):
            c = copy.deepcopy(CARDS[1])
            change(c)
            return learned.possible(c)
        self.assertFalse(spoil(lambda c: c["farm"][0]["sources"].update(c117=5000)))
        self.assertFalse(spoil(lambda c: c["farm"][0].update(minutes=20000)))
        for key in ("h" + "0" * 125000 + "1", "h0", "o000", "f\u0661", "h1234567890"):
            self.assertIsNone(learned.SOURCE.match(key), key[:20])
        for key in ("c117", "x1", "s0", "h1", "o001", "m000000001", "f123456789"):
            self.assertIsNotNone(learned.SOURCE.match(key), key)
        self.assertFalse(spoil(lambda c: c["farm"][0]["loot"].update({"2589": 10 ** 6})))
        self.assertFalse(spoil(lambda c: c["advice"][0].update(come=10 ** 12)))
        self.assertFalse(spoil(lambda c: c.update(goals=[{"chance": 6, "reached": True, "missed": 0}])))
        self.assertFalse(spoil(lambda c: c.update(farm="x")))
        self.assertFalse(spoil(lambda c: c.pop("crates")))
        for bad in (None, 3, [], {}, {"week": "x"}):
            self.assertFalse(learned.possible(bad))
        d = learned.learn([{"player": "a", "card": {}}, {"player": 4, "card": CARDS[0]}, {}], NOW)
        self.assertEqual((d["dropped"], d["players"], d["shared"]), (3, 0, 0))


class Figures(unittest.TestCase):
    def test_nothing_under_three_players(self):
        d = learned.learn(honest(2), NOW)
        self.assertEqual((d["pace"]["c"], d["tried"], d["players"]), ({}, [], 2))
        self.assertIsNotNone(pace(honest(3)))

    def test_a_figure_is_drawn_toward_the_one_in_use(self):
        few, many = pace(honest(4)), pace(honest(60))
        self.assertTrue(60 < few < many < 82, (few, many))
        self.assertGreater(many, 76)
        e = learned.learn(honest(60), NOW)["pace"]["c"]["35"]
        self.assertTrue(e["low"] <= e["hour"] <= e["high"])
        self.assertLess(e["error"], e["error_in_use"])
        self.assertEqual((e["players"], e["in_use"]), (60, 60))

    def test_under_ten_players_no_figure_moves_more_than_a_third(self):
        self.assertAlmostEqual(pace(honest(9, pace=1500)), 78, delta=0.1)
        self.assertLessEqual(pace(honest(80, pace=1500)), 120, "and never past twice")

    def test_a_figure_no_closer_than_the_one_in_use_is_not_kept(self):
        # The last closed week plays at the pace in use.
        rows = honest(12, weeks=(LAST - 2, LAST - 1)) + honest(12, weeks=(LAST,), pace=60)
        d = learned.learn(rows, NOW)
        self.assertEqual(d["pace"]["c"], {})
        t = [x for x in d["tried"] if x["what"] == "pace:c:35"][0]
        self.assertGreater(t["error"], t["error_in_use"])
        # Nobody to check it on: not kept either.
        d = learned.learn(honest(12, weeks=(LAST - 2, LAST - 1)), NOW)
        self.assertEqual((d["pace"]["c"], len(d["tried"])), ({}, 1))

    def test_the_weeks_still_open_are_not_read(self):
        rows = honest(12) + honest(12, weeks=(THIS - 1, THIS), pace=1500, prefix="q")
        self.assertEqual(pace(rows), pace(honest(12)))
        d = learned.learn(rows, NOW)
        self.assertEqual((d["players"], d["shared"], d["checked"]), (12, 24, learned.week_name(LAST)))
        self.assertEqual(d["weeks"], [learned.week_name(w) for w in (LAST - 2, LAST - 1, LAST)])

    def test_a_group_and_an_unknown_level_say_no_pace(self):
        self.assertIsNone(pace(honest(12, group=True)))
        self.assertIsNone(pace(honest(12, level=None), "None"))

    def test_nodes_and_casts_have_a_pace_of_their_own(self):
        rows = honest(12, pace=45, key="h2447") + honest(12, pace=120, key="f1429", prefix="f")
        d = learned.learn(rows, NOW)
        self.assertTrue(30 < d["pace"]["o"]["hour"] < 46 and 90 < d["pace"]["f"]["hour"] < 121, d["pace"])
        self.assertEqual(d["pace"]["c"], {})

    def test_a_pace_counts_what_was_too_few_to_be_named(self):
        """Six kinds of herb in a half hour: only one is seen five times and
        named, and the minutes are those of them all."""
        def gatherers(weeks):
            rng, rows = random.Random(4), []
            for i in range(20):
                for w in weeks:
                    c = card(w, kills=6, minutes=30, key="h2447", loot={"2447": 12})
                    c["farm"][0]["nodes"] = rng.randint(18, 22)
                    rows.append({"player": f"p{i}", "card": c})
            return rows
        d = learned.learn(gatherers((LAST - 2, LAST - 1, LAST)), NOW)
        self.assertTrue(36 < d["pace"]["o"]["hour"] < 41, d["pace"])
        # Mostly herbs, with more wolves than any one herb: still gathering.
        mixed = card(LAST, kills=8)["farm"][0]
        self.assertEqual(learned._farmed({**mixed, "kills": 8, "nodes": 12, "sources": {"c117": 8, "h2447": 6, "h765": 6}}), ("o", 12, "h2447"))

    def test_the_range_of_a_pace_stays_within_twice_as_well(self):
        e = learned.learn(honest(5) + honest(3, pace=1500, prefix="x", seed=9), NOW)["pace"]["c"]["35"]
        self.assertTrue(30 <= e["low"] <= e["hour"] <= e["high"] <= 120, e)

    def test_advice_goals_crates_and_loot(self):
        rng = random.Random(5)
        rows = []
        for i in range(20):
            for w in (LAST - 2, LAST - 1, LAST):
                come = rng.randint(7000, 8000)
                rows.append({"player": f"p{i}", "card": card(
                    w, kills=80, loot={"2589": 40, "2592": 4} if i % 5 else {"2589": 40},
                    advice=[{"kind": "farm", "n": 4, "said": 10000, "come": come, "timed": 4, "minutes_said": 100, "minutes": 130}],
                    goals=[{"chance": 9, "reached": 1 if i % 2 else 0, "missed": 0 if i % 2 else 1}],
                    crates=[{"crate": 248767, "favor": 10, "n": 3}, {"crate": 248765, "favor": rng.choice((2, 5, 40)), "n": 1}])})
        d = learned.learn(rows, NOW)
        self.assertAlmostEqual(d["advice"]["farm"]["gold"]["factor"], 0.8, delta=0.03)
        self.assertAlmostEqual(d["advice"]["farm"]["minutes"]["factor"], 1.23, delta=0.03)
        self.assertAlmostEqual(d["goals"]["9"]["came"], 0.59, delta=0.02)
        self.assertEqual(d["crates"]["248767"]["favor"], 10)
        self.assertNotIn("248765", d["crates"], "a crate that pays what it likes has no figure")
        self.assertEqual(d["spots"]["1429:c117"]["loot"], {"2589": 50.0, "2592": 5.0})


class Attackers(unittest.TestCase):
    """Someone sends invented cards that break no bound: 1500 kills an hour."""

    def liars(self, n, **kw):
        return honest(n, pace=1500, prefix="x", seed=9, **kw)

    def test_one_among_honest_players_moves_nearly_nothing(self):
        self.assertLess(abs(pace(honest(12) + self.liars(1)) / pace(honest(12)) - 1), 0.04)
        # Ten weeks of it, and thousands of kills, are still one voice.
        many = self.liars(1, weeks=range(LAST - 9, LAST + 1), minutes=5000)
        self.assertLess(abs(pace(honest(12) + many) / pace(honest(12)) - 1), 0.04)

    def test_three_among_honest_players_stay_inside_what_players_do(self):
        moved = pace(honest(12) + self.liars(3))
        self.assertTrue(60 < moved < 88, moved)
        self.assertLessEqual(pace(honest(5) + self.liars(3)), 78)

    def test_one_or_two_alone_say_nothing_and_three_little(self):
        self.assertIsNone(pace(self.liars(1)))
        self.assertIsNone(pace(self.liars(2)))
        self.assertLessEqual(pace(self.liars(3)), 78)

    def test_a_crate_or_a_drop_takes_ten_players(self):
        def rows(n):
            return honest(n, loot={"2589": 400}, crates=[{"crate": 248767, "favor": 1000, "n": 9}])
        d = learned.learn(rows(9), NOW)
        self.assertEqual((d["crates"], [s["loot"] for s in d["spots"].values()]), ({}, [{}]))
        self.assertEqual(learned.learn(rows(10), NOW)["crates"]["248767"]["favor"], 1000)

    def test_a_goal_is_a_share_whoever_sends_it(self):
        def rows(n, prefix, reached, times):
            return [{"player": f"{prefix}{i}", "card": card(w, goals=[{"chance": 5, "reached": reached * times, "missed": (1 - reached) * times}])} for i in range(n) for w in (LAST - 1, LAST)]
        fair = rows(6, "a", 1, 1) + rows(6, "b", 0, 1)
        d = learned.learn(fair + rows(1, "x", 0, 5000), NOW)
        came = (d["goals"].get("5") or {"came": d["tried"][0].get("value")})["came"]
        self.assertGreater(came, 0.48)

    def test_a_goal_too_never_moves_past_twice(self):
        rows = [{"player": f"x{i}", "card": card(w, goals=[{"chance": c, "reached": int(c == 0), "missed": int(c == 9)} for c in (0, 9)])} for i in range(40) for w in (LAST - 1, LAST)]
        goals = learned.learn(rows, NOW)["goals"]
        self.assertAlmostEqual(goals["0"]["came"], 0.1, delta=0.001)
        self.assertAlmostEqual(goals["9"]["came"], 0.475, delta=0.001)


class Page(unittest.TestCase):
    def build(self, rows, tag=None, opened="true"):
        self.led = {}
        with tempfile.TemporaryDirectory() as tmp:
            source, path, dist = (os.path.join(tmp, x) for x in ("cards.json", "learned.json", "dist"))
            env = {k: v for k, v in os.environ.items() if k not in ("MARKET_DATA", "SHARE_READ_KEY", "LEARNED")}
            env["SHARE_OPEN"] = opened
            if rows is not None:
                with open(source, "w", encoding="utf-8") as f:
                    json.dump(rows, f)
                said = subprocess.run([sys.executable, "-I", os.path.join(SITE, "learned.py"), "--cards", source, "--out", path, "--now", str(NOW)], check=True, capture_output=True, text=True, env=env).stdout
                self.assertNotIn("c117", said)
                env["LEARNED"] = path
            if tag:
                env["RELEASE_JSON"] = os.path.join(tmp, "release.json")
                with open(env["RELEASE_JSON"], "w", encoding="utf-8") as f:
                    json.dump({"tag": tag, "assets": [{"name": n, "url": f"https://github.com/Natsume911/Azeroth-Capital/releases/download/{tag}/{n}", "size": 1} for n in (f"AzerothCapital-{tag[1:]}-macOS.dmg", "AzerothCapital-Windows-Setup.exe", "AzerothCapital-addon.zip")]}, f)
            subprocess.run([sys.executable, os.path.join(SITE, "build.py")], check=True, capture_output=True, env={**env, "SITE_DIST": dist})
            subprocess.run([sys.executable, os.path.join(SITE, "check.py")], check=True, capture_output=True, env={**env, "SITE_DIST": dist})
            out = []
            for name in ("index.html", "llms.txt", "sitemap.xml", "sitemap-pages.xml"):
                path = os.path.join(dist, name)
                if os.path.exists(path):
                    with open(path, encoding="utf-8") as f:
                        text = f.read()
                    self.led[name] = [x for x in ("share/", "results/") if x + '"' in text or x + "index.md" in text or x + "<" in text]
            for lang in ("", "it/"):
                with open(os.path.join(dist, lang, "results", "index.html"), encoding="utf-8") as f:
                    out.append(f.read().split("<main", 1)[-1])
            return out

    def test_under_thirty_players_only_how_many_are_missing(self):
        en, it = self.build(None)
        self.assertIn("30 more are needed", en)
        self.assertIn("Ne mancano 30", it)
        en, it = self.build(honest(29))
        self.assertIn("One more is needed", en)
        self.assertIn("Ne manca uno", it)
        self.assertNotIn("<table", en)

    def test_no_page_leads_there_before_the_version_that_can_share(self):
        def led(rows, tag, opened="true"):
            self.build(rows, tag, opened)
            return sorted({x for found in self.led.values() for x in found})
        self.assertEqual(led(honest(30), "v0.19.0"), [])
        self.assertEqual(led(None, "v0.20.0"), ["share/"])
        self.assertEqual(self.led["index.html"], ["share/"])
        self.assertEqual(led(honest(30), "v0.20.0"), ["results/", "share/"])
        # Nor while the collection is not set up.
        self.assertEqual(led(None, "v0.20.0", "false"), [])

    def test_from_thirty_players_the_figures(self):
        en, it = self.build(honest(30))
        self.assertIn("From 30 players over 3 weeks", en)
        self.assertIn("35-39", en)
        self.assertIn("Creature", it)
        # Thirty have shared, but in weeks still open: said.
        en, _ = self.build(honest(30, weeks=(THIS,)))
        self.assertIn("first figures come when", en)
        self.assertNotIn("<table", en)


class Reading(unittest.TestCase):
    def test_a_file_that_is_not_one_is_none(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "learned.json")
            self.assertIsNone(learned.read(path))
            for text in ("", "[]", "{}", '{"v": 2}', "null"):
                with open(path, "w", encoding="utf-8") as f:
                    f.write(text)
                self.assertIsNone(learned.read(path), text)
            # A figure that is not one: no file, rather than no site.
            with open(path, "w", encoding="utf-8") as f:
                json.dump(learned.learn(honest(30), NOW), f)
            good = learned.read(path)
            self.assertEqual(list(good["pace"]["c"]), ["35"])
            for change in ({"pace": {}}, {"pace": {"c": {"35": 5}}}, {"pace": {"c": {"35": {"hour": "80", "players": 3}}}}, {"pace": {"c": {"x": {"hour": 80, "players": 3}}}},
                           {"pace": {"c": {}, "o": 3}}, {"goals": {"6": {}}}, {"goals": {"10": {"came": 0.5, "players": 3}}}, {"advice": {"luck": {}}}, {"advice": {"craft": {"gold": {"factor": float("nan"), "players": 3}}}}, {"goals": []}):
                with open(path, "w", encoding="utf-8") as f:
                    json.dump({**good, **change}, f)
                self.assertIsNone(learned.read(path), change)

    def test_the_key_goes_to_https_alone(self):
        with self.assertRaises(SystemExit):
            learned.fetch("http://azerothcapital.com/api/share", "k")

    def test_a_key_pasted_with_the_end_of_its_line_is_the_same_key(self):
        given = []
        with tempfile.TemporaryDirectory() as tmp:
            fetch, argv, env = learned.fetch, sys.argv, dict(os.environ)
            learned.fetch = lambda address, key: given.append(key) or []
            sys.argv = ["learned.py", "--out", os.path.join(tmp, "learned.json")]
            os.environ["SHARE_READ_KEY"] = "0123456789abcdef0123456789abcdef\n"
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    learned.main()
            finally:
                learned.fetch, sys.argv = fetch, argv
                os.environ.clear()
                os.environ.update(env)
            # (No card at all: a file, with nothing in it.)
            self.assertEqual(learned.read(os.path.join(tmp, "learned.json"))["shared"], 0)
        self.assertEqual(given, ["0123456789abcdef0123456789abcdef"])


if __name__ == "__main__":
    unittest.main()
