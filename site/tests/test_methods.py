"""The comparison of methods (methods.py) and its page: a file that is not
right gives no page, the evenings after the rule was set take the place of
the others as soon as there are enough, and the page says who earned more
whoever it is. The fixture's rivals.json.gz was written by the engine from
the real collection of 27 December 2026 (`capital market-data rivals`: sums
over the houses, nothing of any player).

    python3 site/tests/test_methods.py

Python's standard library only.
"""
import copy
import gzip
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
FIXTURE = os.path.join(HERE, "fixtures", "market")
sys.path.insert(0, SITE)

import methods  # noqa: E402


def doc():
    with gzip.open(os.path.join(FIXTURE, "rivals.json.gz"), "rt", encoding="utf-8") as f:
        return json.load(f)


def later(d, evenings):
    """The same with `evenings` evenings after the rule was set."""
    d["since"] = dict(copy.deepcopy(d["before"]), first=d["set"], last="2026-12-29", evenings=evenings)
    return d


class Check(unittest.TestCase):
    def test_the_engines_file(self):
        c = methods.check(doc())
        self.assertEqual((c["tested"], c["from"], c["part"]["purses"]), (False, "2027-01-02", [100_000, 1_000_000, 10_000_000]))
        ours, best = methods.duel(c["part"], 100_000)
        self.assertEqual((ours["method"], best["method"]), ("app", "weighted_average"))
        self.assertAlmostEqual(ours["earned"], 17.5, delta=0.1)
        self.assertAlmostEqual(best["earned"], 16.1, delta=0.1)
        names = [x["method"] for x in methods.at_best(c["part"], 10_000_000)]
        self.assertEqual(names, ["app", "app_alone", "weighted_average", "plain_average", "week_median", "today"])
        ours, best = methods.duel(c["part"], 10_000_000)
        self.assertTrue(best["earned"] > ours["earned"] and best["under"] == 0.8, "the others win with the full purse")
        self.assertEqual(sorted(c["part"]["misses"]), sorted(("app",) + methods.CLASSICAL))
        self.assertEqual(list(c["part"]["kinds"]), list(methods.KINDS))

    def test_the_evenings_after_the_rule_take_over(self):
        self.assertFalse(methods.check(later(doc(), methods.LEAST_EVENINGS - 1))["tested"])
        c = methods.check(later(doc(), methods.LEAST_EVENINGS))
        self.assertTrue(c["tested"])
        self.assertEqual(c["part"]["first"], "2026-12-27")
        only = later(doc(), 3)
        only["before"] = None
        self.assertTrue(methods.check(only)["tested"])

    def test_the_day_promised_is_never_one_gone_by(self):
        d = dict(doc(), set="2026-12-31", updated="2027-01-01T04:30:00Z")
        self.assertEqual(methods.check(d)["from"], "2027-01-06")
        # An evening lost: on the 6th there are not three yet.
        self.assertEqual(methods.check(dict(d, updated="2027-01-06T04:30:00Z"))["from"], "2027-01-07")

    def test_a_file_that_is_not_right_gives_nothing(self):
        self.assertIsNone(methods.check(dict(doc(), version=2)))
        self.assertIsNone(methods.check(dict(doc(), before=None)))
        self.assertIsNone(methods.check(dict(doc(), set="soon")))
        d = doc()
        d["before"]["lines"] = [x for x in d["before"]["lines"] if x["method"] != "app"]
        self.assertIsNone(methods.check(d), "no comparison without ours")
        d = doc()
        for x in d["before"]["lines"]:
            if x["method"] == "app" and x["purse"] == 100_000:
                x["paid"] = x["bought"] + 1
        self.assertEqual(methods.check(d)["part"]["purses"], [1_000_000, 10_000_000], "a broken line leaves its purse out")
        self.assertIsNone(methods.read(os.path.join(FIXTURE, "missing.json.gz")))
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "rivals.json.gz")
            with open(path, "wb") as f:
                f.write(b"not gzip")
            self.assertIsNone(methods.read(path))


def build(dist, data, preview="1"):
    env = dict(os.environ, MARKET_DATA=data, SITE_DIST=dist, SITE_PREVIEW=preview)
    for k in ("SCORECARD", "SCORECARD_OUT", "SCORECARD_LIVE"):
        env.pop(k, None)
    subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
    subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=env, check=True, capture_output=True)


def text(dist, name="index.html"):
    with open(os.path.join(dist, "markets/bargain-methods", name), encoding="utf-8") as f:
        return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", f.read()))


class Page(unittest.TestCase):
    def test_the_page(self):
        with tempfile.TemporaryDirectory() as tmp:
            dist = os.path.join(tmp, "dist")
            build(dist, FIXTURE)
            page = text(dist)
            self.assertIn("With 10g to spend the app earned 17.5g an evening, the best of the others 16.1g.", page)
            self.assertIn("With 1,000g the best of the others earned more: 86.9g an evening against 80.1g, spending 334g against 155g.", page)
            self.assertIn("Not a test yet", page)
            self.assertIn("from 2 January 2027 this page shows only those", page)
            self.assertIn("Weighted two-week average, under 80%", page)
            self.assertIn("## With 100g to spend", text(dist, "index.html.md"))
            # Later evenings: those alone, and the warning goes.
            data = os.path.join(tmp, "data")
            shutil.copytree(FIXTURE, data)
            with gzip.open(os.path.join(data, "rivals.json.gz"), "wt", encoding="utf-8") as f:
                json.dump(later(doc(), 3), f)
            build(dist, data)
            page = text(dist)
            self.assertIn("it knew nothing of them", page)
            self.assertNotIn("Not a test yet", page)


if __name__ == "__main__":
    unittest.main()
