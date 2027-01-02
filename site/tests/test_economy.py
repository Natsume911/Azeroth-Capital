"""The market index and the weekly report (economy.py): one absurd listing
leaves no trace, a level that stays is followed, a day once written is never
written again, a week is written once, a file that does not read stops the
build instead of starting the index again; and the pages built from the
market fixture.

    python3 site/tests/test_economy.py

Python's standard library only.
"""
import datetime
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

import economy  # noqa: E402
import market  # noqa: E402
import scorecard  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")
HOUSES = ("eu-normal-alliance", "eu-normal-horde", "us-normal-alliance", "us-normal-horde")
FIRST = datetime.date(2026, 12, 13)  # a Sunday
GOODS = 30


def made(prices, days, units=None, hours="08:00:00", houses=HOUSES, sales=200.0, goods=GOODS, cls="Trade Goods"):
    """A market of `days` days (the last one not over): prices(item, day
    index) in copper, the same at each house."""
    dates = [(FIRST + datetime.timedelta(days=d)).isoformat() for d in range(days)]
    updated = f"{dates[-1]}T{hours}Z"
    units = units or (lambda i, d: 100)
    index = {"version": 1, "updated": updated,
             "houses": [dict(zip(("region", "ruleset", "faction"), k.split("-")), key=k, updated=updated) for k in houses],
             "items": {str(i): {"name": f"Thing {i}", "quality": 1, "class": cls, "subclass": "Herb" if i <= 10 else "Metal & Stone"} for i in range(1, goods + 1)}}
    last = days - 1
    current = {"houses": {k: {str(i): [prices(i, last), prices(i, last), units(i, last), 10, sales] for i in range(1, goods + 1)} for k in houses}}
    hist = {"days": dates, "houses": {k: {str(i): [[d, prices(i, d), prices(i, d), units(i, d)] for d in range(days)] for i in range(1, goods + 1)} for k in houses}}
    return market.Market(index, current, hist)


def flat(_i, _d):
    return 100_000


def last(doc, key="all", column="all"):
    rows = doc["houses"][key]["levels"]
    return rows[max(rows)][economy.COLUMNS.index(column)]


class Index(unittest.TestCase):
    def test_prices_that_stay_leave_it_at_100(self):
        doc = economy.update(economy.empty(), made(flat, 6))
        self.assertEqual(sorted(doc["houses"]), sorted(("all",) + HOUSES))
        self.assertEqual(sorted(doc["houses"]["all"]["levels"]), [f"2026-12-{d}" for d in range(13, 18)], "the days over, not today")
        self.assertAlmostEqual(last(doc), 100.0)
        self.assertAlmostEqual(last(doc, column="herb"), 100.0)
        self.assertIsNone(last(doc, column="cloth"), "no cloth in the basket")

    def test_everything_ten_per_cent_dearer(self):
        doc = economy.update(economy.empty(), made(lambda i, d: 100_000 if d < 3 else 110_000, 6))
        self.assertAlmostEqual(last(doc), 110.0)
        # Herbs alone: a third of the gold.
        doc = economy.update(economy.empty(), made(lambda i, d: 110_000 if d >= 3 and i <= 10 else 100_000, 6))
        self.assertAlmostEqual(last(doc, column="herb"), 110.0, places=5)
        self.assertAlmostEqual(last(doc, column="metal"), 100.0)
        self.assertTrue(102 < last(doc) < 104.5, last(doc))

    def test_an_absurd_listing_comes_and_goes_without_a_trace(self):
        doc = economy.update(economy.empty(), made(lambda i, d: 100_000 * (500 if i == 1 and d == 4 else 1), 9))
        levels = [v[0] for _d, v in sorted(doc["houses"]["all"]["levels"].items())]
        self.assertAlmostEqual(levels[-1], 100.0, msg="no trace left")
        self.assertLess(max(levels), 100 * 2 ** economy.CAP + 1e-6, "and on the day itself no more than one good can move")

    def test_a_level_that_stays_is_followed(self):
        doc = economy.update(economy.empty(), made(lambda i, d: 100_000 if d < 3 else 800_000, 14))
        self.assertAlmostEqual(last(doc), 800.0, msg="eight times the price, for good")

    def test_a_day_once_written_stays_as_it_is(self):
        doc = economy.update(economy.empty(), made(flat, 6))
        before = json.dumps(economy.to_json(doc)["houses"]["all"]["levels"])
        # The next day the same days read otherwise (the data was corrected).
        economy.update(doc, made(lambda i, d: 100_000 if d < 5 else 120_000, 7))
        after = economy.to_json(doc)["houses"]["all"]["levels"]
        self.assertEqual(json.dumps({d: after[d] for d in sorted(after)[:5]}), before)
        self.assertAlmostEqual(last(doc), 120.0)
        # The same data again changes nothing.
        said = json.dumps(economy.to_json(doc))
        economy.update(doc, made(lambda i, d: 100_000 if d < 5 else 120_000, 7))
        self.assertEqual(json.dumps(economy.to_json(doc)), said)

    def test_a_day_without_its_history_is_worked_out_once_it_is_back(self):
        """1 January 2027: the history began again that day, so the houses'
        levels were carried on without a step. With the days back the step
        is there."""
        price = lambda i, d: 100_000 if d < 5 else 120_000
        doc = economy.update(economy.empty(), made(price, 6))  # 13 to 17 December
        lost = made(price, 7)
        lost.days = lost.days[5:]
        lost.history = {h: {i: [[p[0] - 5, *p[1:]] for p in pts if p[0] >= 5] for i, pts in items.items()} for h, items in lost.history.items()}
        economy.update(doc, lost)
        self.assertAlmostEqual(last(doc, HOUSES[0]), 100.0)
        self.assertEqual(max(doc["houses"]["all"]["levels"]), "2026-12-17")
        economy.update(doc, made(price, 7))
        self.assertAlmostEqual(last(doc, HOUSES[0]), 120.0)
        self.assertEqual((max(doc["houses"]["all"]["levels"]), round(last(doc), 6)), ("2026-12-18", 120.0))

    def test_a_house_that_trades_little_has_no_index(self):
        doc = economy.update(economy.empty(), made(lambda i, d: 1_000, 6))
        self.assertEqual(doc["houses"], {}, "30 goods, 200 a day at 10 silver")
        doc = economy.update(economy.empty(), made(flat, 6, cls="Weapon"))
        self.assertEqual(doc["houses"], {}, "no gear in it")

    def test_no_good_weighs_more_than_its_cap(self):
        # One good moves 200 times the gold of the others.
        basket = economy.basket(made(lambda i, d: 20_000_000 if i == 1 else 100_000, 6, goods=60), HOUSES[0])
        self.assertAlmostEqual(sum(basket.values()), 1.0)
        self.assertAlmostEqual(max(basket.values()), economy.CAP)

    def test_today_and_the_changes(self):
        m = made(lambda i, d: 100_000 if d < 8 else 105_000, 9)
        doc = economy.update(economy.empty(), m)
        self.assertAlmostEqual(last(doc), 100.0)
        now = economy.today(doc, m)
        self.assertAlmostEqual(now["all"][0], 105.0, msg="today so far, not in the record")
        self.assertAlmostEqual(economy.change(doc, "all", 1, now), 5.0)
        self.assertAlmostEqual(economy.change(doc, "all", 7, now), 5.0)
        self.assertAlmostEqual(economy.change(doc, "all", 7), 0.0)
        self.assertIsNone(economy.change(doc, "all", 30, now))
        self.assertIsNone(economy.change(doc, "nowhere", 7, now))


class Week(unittest.TestCase):
    """The week of 14-20 December, against Sunday the 13th."""

    def market(self, days=9):
        def prices(i, d):
            return 100_000 if d < 5 else {1: 150_000, 11: 70_000}.get(i, 100_000)
        return made(prices, days, units=lambda i, d: 50 if i == 1 and d >= 5 else 100)

    def test_written_when_over_and_once(self):
        doc = economy.update(economy.empty(), self.market(8))
        self.assertEqual(doc["weeks"], {}, "Sunday is not over yet")
        economy.update(doc, self.market(9))
        self.assertEqual(list(doc["weeks"]), ["2026-w51"])
        w = doc["weeks"]["2026-w51"]
        self.assertEqual((w["base"], w["from"], w["to"]), ("2026-12-13", "2026-12-14", "2026-12-20"))
        up, down = w["moves"]["up"], w["moves"]["down"]
        self.assertEqual([(r["name"], r["change"], r["supply"], r["now"], r["same"], r["houses"]) for r in up], [("Thing 1", 50.0, -50.0, 150_000, 4, 4)])
        self.assertEqual([(r["name"], r["change"], r["supply"]) for r in down], [("Thing 11", -30.0, 0.0)])
        self.assertIsNone(w["score"], "no bargain scored")
        said = json.dumps(w)
        economy.update(doc, made(lambda i, d: 100_000, 10))
        self.assertEqual(json.dumps(doc["weeks"]["2026-w51"]), said, "written once")

    def test_the_bargains_scored_that_week(self):
        end = int(datetime.datetime(2026, 12, 17, tzinfo=datetime.timezone.utc).timestamp())

        def rec(item, ended, outcome):
            return [item, ended - scorecard.WINDOW * scorecard.HOUR, 80, 5, 100, 20.0, outcome, scorecard.FULL, ended, 60.0, 5]
        recs = [rec(i, end, 1 if i <= 15 else 0) for i in range(1, 21)]
        recs += [rec(30, end, -1), rec(31, end - 6 * 86400, 1), rec(32, end + 5 * 86400, 1)]
        doc = economy.update(economy.empty(), self.market(9), {"app": {"houses": {HOUSES[0]: recs}}})
        self.assertEqual(doc["weeks"]["2026-w51"]["score"], [20, 15], "scored ones whose three days ended in the week")

    def test_a_week_that_crosses_the_year(self):
        self.assertEqual(economy.week_id("2027-01-03"), "2026-w53")
        self.assertEqual(economy.week_id("2027-01-04"), "2027-w01")


class File(unittest.TestCase):
    def doc(self):
        return economy.update(economy.empty(), Week().market(9))

    def test_round_trip_and_the_published_copy(self):
        doc = self.doc()
        with tempfile.TemporaryDirectory() as tmp:
            path, live = os.path.join(tmp, "economy.json.gz"), os.path.join(tmp, "market-index.json")
            economy.write(path, doc)
            self.assertEqual(economy.to_json(economy.read(path)), economy.to_json(doc))
            with open(live, "w", encoding="utf-8") as f:
                json.dump(economy.to_json(doc, {HOUSES[0]: "EU Normal Alliance"}), f)
            self.assertEqual(economy.to_json(economy.read(live)), economy.to_json(doc), "the copy the site publishes can stand in")
            self.assertEqual(economy.read(os.path.join(tmp, "missing")), economy.empty())
            self.assertEqual(economy.read(None), economy.empty())

    def test_a_file_that_does_not_read_never_starts_the_index_again(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "economy.json.gz")
            for raw in (b"", b"not gzip", gzip.compress(b"[1]"), gzip.compress(json.dumps({"version": 99, "houses": {}}).encode()),
                        gzip.compress(json.dumps(economy.to_json(self.doc())).encode())[:200]):
                with open(path, "wb") as f:
                    f.write(raw)
                with self.assertRaises(economy.Damaged):
                    economy.read(path)
                self.assertEqual(subprocess.run([sys.executable, os.path.join(SITE, "economy.py"), "check", path], capture_output=True).returncode, 1)
            economy.write(path, self.doc())
            self.assertEqual(subprocess.run([sys.executable, os.path.join(SITE, "economy.py"), "check", path], capture_output=True).returncode, 0)

    def test_what_is_wrong_in_it_is_left_out(self):
        raw = economy.to_json(self.doc())
        raw["houses"]["../x"] = raw["houses"]["all"]
        raw["houses"]["all"]["levels"]["2026-12-14"] = [1, 2]
        raw["houses"]["all"]["levels"]["soon"] = [100.0] * len(economy.COLUMNS)
        raw["weeks"]["2026-w50"] = {"base": "x"}
        raw["weeks"]["2026-w51"]["moves"]["up"].append({"item": 1, "name": "", "change": 5})
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "live.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(raw, f)
            back = economy.read(path)
        self.assertNotIn("../x", back["houses"])
        self.assertNotIn("soon", back["houses"]["all"]["levels"])
        self.assertNotIn("2026-12-14", back["houses"]["all"]["levels"])
        self.assertEqual(list(back["weeks"]), ["2026-w51"])
        self.assertEqual(len(back["weeks"]["2026-w51"]["moves"]["up"]), 1)


def fixture(folder):
    """The market fixture with its houses' trade raised enough for an index:
    50,000 sales a day of each good."""
    shutil.copytree(FIXTURE, folder)
    path = os.path.join(folder, "current.json.gz")
    with gzip.open(path) as f:
        doc = json.load(f)
    for rows in doc["houses"].values():
        for row in rows.values():
            row[4:] = [50_000.0]
    with gzip.open(path, "wb") as f:
        f.write(json.dumps(doc).encode())


class Pages(unittest.TestCase):
    def build(self, tmp, data, **extra):
        dist = os.path.join(tmp, "dist")
        env = {k: v for k, v in os.environ.items() if k not in ("SCORECARD", "ECONOMY", "ECONOMY_OUT", "SLUG_REGISTRY", "FLIP_MEMORY")}
        env.update(MARKET_DATA=data, SITE_DIST=dist, **extra)
        out = subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr[-2000:])
        out = subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=env, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stdout[-2000:])
        return dist

    def text(self, dist, key):
        with open(os.path.join(dist, key, "index.html"), encoding="utf-8") as f:
            return f.read()

    def test_with_an_index_and_a_week(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = os.path.join(tmp, "market")
            fixture(data)
            path = os.path.join(tmp, "economy.json.gz")
            dist = self.build(tmp, data, ECONOMY=path)
            doc = economy.read(path)
            self.assertIn("all", doc["houses"])
            self.assertTrue(doc["weeks"])
            page = self.text(dist, "markets/market-index")
            self.assertRegex(page, r"Over the last 7 days prices (rose|fell|barely moved)")
            self.assertIn('class="chart index-chart"', page)
            self.assertIn("application/json", page)
            with open(os.path.join(dist, "prices", "market-index.json"), encoding="utf-8") as f:
                live = json.load(f)
            self.assertEqual(live["houses"]["all"]["levels"], economy.to_json(doc)["houses"]["all"]["levels"])
            week = max(doc["weeks"])
            text = self.text(dist, "reports/" + week)
            self.assertIn("Share the week", text)
            self.assertIn(f"https://azerothcapital.com/reports/{week}/", text)
            self.assertIn(f'reports/{week}/', self.text(dist, "reports"))
            with open(os.path.join(dist, "sitemap.xml"), encoding="utf-8") as f:
                self.assertTrue(re.search(rf"reports/{week}/|sitemap-", f.read()))
            # The next build reads the record back and writes the same.
            self.build(tmp, data, ECONOMY=path)
            self.assertEqual(economy.to_json(economy.read(path)), economy.to_json(doc))

    def test_without_an_index_the_page_says_so(self):
        with tempfile.TemporaryDirectory() as tmp:
            dist = self.build(tmp, FIXTURE)
            self.assertIn("The index starts once", self.text(dist, "markets/market-index"))
            self.assertNotIn("Week by week", self.text(dist, "reports"))


if __name__ == "__main__":
    unittest.main()
