"""The reliability tables of the scorecard page (reliability.py): the file
the engine writes (reliability.json.gz, `capital market-data reliability`)
checked as read, a malformed row left out and a malformed file refused;
the page's section built from the market fixture: a share only with the
cases it needs ("too few cases" under them), a table with no case at all
said in words, and no section without the file. The fixture's
reliability.json.gz was written by the engine from the fictional market
fixture (`capital market-data reliability --from
site/tests/fixtures/market --out <dir> --goal-players 400`).

    python3 site/tests/test_reliability.py

Python's standard library only.
"""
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
sys.path.insert(0, SITE)

import reliability as rel  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")


def doc(**tables):
    base = {"version": 1, "updated": "2026-12-21T04:00:00Z", "data": "2026-12-21T03:23:00Z", "min_cases": 200, "goal_players": 0}
    for name in rel.TABLES:
        base[name] = tables.get(name, {"rows": [], "houses": 0, "days": 0})
    return base


def row(label="1 day ahead, 80 % band", group=1, said=0.8, came=0.79, cases=500, items=60, ci=(0.75, 0.83)):
    return {"label": label, "group": group, "said": said, "came": came, "cases": cases, "items": items, "ci": list(ci) if ci else None}


class File(unittest.TestCase):
    def test_the_fixture_reads(self):
        r = rel.read(os.path.join(FIXTURE, "reliability.json.gz"))
        self.assertIsNotNone(r)
        self.assertEqual(r["min_cases"], 200)
        self.assertEqual(len(r["forecast"]["rows"]), 6)
        self.assertEqual({x["group"] for x in r["forecast"]["rows"]}, {1, 3, 7})
        self.assertGreater(r["goal_players"], 0)

    def test_malformed_rows_and_files(self):
        good = row()
        bad = [row(said=1.5), row(came=-0.1), row(ci=(0.9, 0.8)), {"label": 3}, row(cases=-1), dict(row(), group=True)]
        r = rel.check(doc(forecast={"rows": [good] + bad, "houses": 3, "days": 30}))
        self.assertEqual(len(r["forecast"]["rows"]), 1)
        self.assertEqual(r["forecast"]["rows"][0]["ci"], (0.75, 0.83))
        self.assertIsNone(rel.check(dict(doc(), version=2)))
        self.assertIsNone(rel.check(dict(doc(), min_cases=0)))
        broken = doc()
        del broken["sales_range"]
        self.assertIsNone(rel.check(broken))
        self.assertIsNone(rel.read(os.path.join(FIXTURE, "missing.json.gz")))
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "reliability.json.gz")
            with open(path, "wb") as f:
                f.write(b"not gzip")
            self.assertIsNone(rel.read(path))

    def test_too_few_is_never_a_share(self):
        r = rel.check(doc(forecast={"rows": [row(cases=150)], "houses": 1, "days": 20}))
        self.assertFalse(rel.enough(r["forecast"]["rows"][0], r))
        self.assertEqual(rel.pct(0.795), "80%")
        self.assertEqual(rel.interval(r["forecast"]["rows"][0]), "75-83%")
        self.assertEqual(rel.interval(dict(r["forecast"]["rows"][0], ci=None)), "")


def build(dist, data):
    env = dict(os.environ, MARKET_DATA=data, SITE_DIST=dist)
    for k in ("SCORECARD", "SCORECARD_OUT", "SCORECARD_LIVE"):
        env.pop(k, None)
    subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
    subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=dict(env, SITE_DIST=dist), check=True, capture_output=True)


def page(dist):
    with open(os.path.join(dist, "markets/bargain-scorecard", "index.html"), encoding="utf-8") as f:
        return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", f.read()))


class Page(unittest.TestCase):
    def test_the_section_from_the_fixture(self):
        with tempfile.TemporaryDirectory() as tmp:
            dist = os.path.join(tmp, "dist")
            build(dist, FIXTURE)
            text = page(dist)
            self.assertIn("How often our ranges hold", text)
            self.assertIn("1 day ahead, 80% range", text)
            # The goal's rows have fewer cases than a share needs.
            self.assertIn("too few cases", text)
            # No case of the usual day yet: said in words, no table.
            self.assertIn("Not enough days of measured sales yet (0 so far)", text)
            with open(os.path.join(dist, "markets/bargain-scorecard", "index.html.md"), encoding="utf-8") as f:
                md = f.read()
            self.assertIn("## How often our ranges hold", md)
            with open(os.path.join(dist, "prices", "reliability.json"), encoding="utf-8") as f:
                self.assertEqual(json.load(f)["min_cases"], 200)

    def test_a_share_with_its_cases_and_no_section_without_the_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = os.path.join(tmp, "market")
            shutil.copytree(FIXTURE, data)
            d = doc(forecast={"rows": [row(), row(label="x", group=3, said=0.95, came=0.0, cases=0, items=0, ci=None)], "houses": 2, "days": 40},
                    goal_odds={"rows": [row(label="likely (7-8)", group=0, said=0.74, came=0.71, cases=300, items=300)], "houses": 0, "days": 0})
            d["goal_players"] = 3000
            with gzip.open(os.path.join(data, "reliability.json.gz"), "wt", encoding="utf-8") as f:
                json.dump(d, f)
            dist = os.path.join(tmp, "dist")
            build(dist, data)
            text = page(dist)
            self.assertIn("1 day ahead, 80% range 80% 79% 75-83% 500 60", text)
            self.assertIn("3 days ahead, 95% range 95% too few cases 0 0", text)
            self.assertIn("likely (7-8) 74% 71%", text)
            self.assertIn("3,000 simulated players", text)
            os.remove(os.path.join(data, "reliability.json.gz"))
            shutil.rmtree(dist)
            build(dist, data)
            self.assertNotIn("How often our ranges hold", page(dist))
            self.assertFalse(os.path.exists(os.path.join(dist, "prices", "reliability.json")))


if __name__ == "__main__":
    unittest.main()
