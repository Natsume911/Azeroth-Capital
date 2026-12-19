"""The bargain scorecard (scorecard.py): each bargain the pages show
recorded once, followed hour by hour and scored after 72 hours (worked,
did not, not scored when the data has gaps); the 7- and 30-day counts,
house by house and by sales a day; what the pages say before and after
there are results; the file kept between builds; and the pages built from
the market fixture with and without results.

    python3 site/tests/test_scorecard.py

Python's standard library only.
"""
import gzip
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
sys.path.insert(0, SITE)

import market  # noqa: E402
import scorecard as sc  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")
HOUSE = "eu-normal-alliance"
OTHER = "us-pvp-horde"
H = sc.HOUR
T0 = 1797235200  # 2026-12-14T08:00:00Z, the fixture's collection


def row(low, sales=40.0, qty=100):
    """An item at a house: (market, lowest, units, auctions, sales a day)."""
    return (max(low, 100), low, qty, 10, sales)


def seen(t, rows, bargains=(), key=HOUSE):
    return {key: (t, rows, list(bargains))}


def follow(hours, rows_at, bargain=(1, 80, 100, 100, 40.0), start=T0):
    """A bargain shown at `start`, then the house's collection at each hour
    of `hours` (rows_at(k): {item: row} that hour), and the build after the
    window: the record."""
    doc = sc.update(sc.empty(), seen(start, {1: row(80)}, [bargain]), start)
    for k in hours:
        sc.update(doc, seen(start + k * H, rows_at(k)), start + k * H)
    sc.update(doc, {}, start + (sc.WINDOW + 1) * H)
    return doc["houses"][HOUSE][0]


class Scoring(unittest.TestCase):
    def test_the_price_came_back_and_enough_sold(self):
        r = follow(range(1, 73), lambda k: {1: row(90 if k < 30 else 100)})
        self.assertEqual(r[sc.UNITS], 10, "a quarter of 40 a day")
        self.assertEqual(r[sc.REACHED], 30)
        self.assertAlmostEqual(r[sc.SOLD], 120.0)
        self.assertEqual(r[sc.OUTCOME], 1)

    def test_the_price_never_came_back(self):
        r = follow(range(1, 73), lambda k: {1: row(99)})
        self.assertEqual((r[sc.REACHED], r[sc.OUTCOME]), (0, 0))

    def test_the_price_came_back_but_too_few_sold(self):
        # 6 a day when shown: one unit; then nothing sold for three days.
        r = follow(range(1, 73), lambda k: {1: row(100, sales=0.0)}, bargain=(1, 80, 100, 100, 6.0))
        self.assertEqual(r[sc.UNITS], 1)
        self.assertEqual(r[sc.REACHED], 1)
        self.assertEqual(r[sc.OUTCOME], 0)

    def test_units_are_a_quarter_of_the_sales_within_what_is_on_sale(self):
        self.assertEqual(sc.units_of(100, 40.0), 10)
        self.assertEqual(sc.units_of(4, 40.0), 4, "no more than on sale")
        self.assertEqual(sc.units_of(100, 0.0), 1, "at least one")
        self.assertIsNone(sc.units_of(100, None))

    def test_a_few_missed_hours_are_tolerated(self):
        missed = {10, 11, 12, 13, 14, 15, 40, 41, 60, 61, 62, 70}
        r = follow([k for k in range(1, 73) if k not in missed], lambda k: {1: row(100 if k == 50 else 95)})
        self.assertEqual(bin(r[sc.SEEN]).count("1"), 60)
        self.assertEqual(sc.longest_missed(r[sc.SEEN]), 6)
        self.assertEqual(r[sc.OUTCOME], 1)
        # The missed hours' sales come from the next hour's sales a day.
        self.assertAlmostEqual(r[sc.SOLD], 120.0)

    def test_too_many_hours_missed_is_not_scored(self):
        # One hour in five missed: 58 seen, never two in a row.
        r = follow([k for k in range(1, 73) if k % 5], lambda k: {1: row(100)})
        self.assertEqual((bin(r[sc.SEEN]).count("1"), sc.longest_missed(r[sc.SEEN])), (58, 1))
        self.assertEqual(r[sc.REACHED], 1)
        self.assertEqual(r[sc.OUTCOME], -1, "a price reached does not make up for the hours missed")

    def test_seven_hours_in_a_row_missed_is_not_scored(self):
        r = follow([k for k in range(1, 73) if not 20 <= k < 27], lambda k: {1: row(100)})
        self.assertEqual(bin(r[sc.SEEN]).count("1"), 65)
        self.assertEqual(r[sc.OUTCOME], -1)

    def test_no_sales_measured_when_shown_is_not_scored(self):
        r = follow(range(1, 73), lambda k: {1: row(100)}, bargain=(1, 80, 100, 100, None))
        self.assertIsNone(r[sc.UNITS])
        self.assertEqual(r[sc.OUTCOME], -1)

    def test_an_hour_without_sales_measured_is_missed(self):
        r = follow(range(1, 73), lambda k: {1: row(100 if k == 5 else 95, sales=None if k == 5 else 40.0)})
        self.assertFalse(r[sc.SEEN] >> 4 & 1)
        self.assertEqual(r[sc.REACHED], 0, "a price in an hour not counted is not counted")
        self.assertEqual(r[sc.OUTCOME], 0)

    def test_an_hour_with_no_auction_is_seen_with_nothing_reached(self):
        r = follow(range(1, 73), lambda k: {} if 10 <= k < 20 else {1: row(95)})
        self.assertEqual(bin(r[sc.SEEN]).count("1"), 72)
        self.assertEqual(r[sc.REACHED], 0)
        self.assertAlmostEqual(r[sc.SOLD], 120.0, msg="the hour after counts the time since the last one")
        self.assertEqual(r[sc.OUTCOME], 0)

    def test_hours_after_the_window_do_not_count(self):
        doc = sc.update(sc.empty(), seen(T0, {1: row(80)}, [(1, 80, 100, 100, 40.0)]), T0)
        for k in range(1, 73):
            sc.update(doc, seen(T0 + k * H, {1: row(95)}), T0 + k * H)
        sc.update(doc, seen(T0 + 73 * H, {1: row(200)}), T0 + 73 * H)
        r = doc["houses"][HOUSE][0]
        self.assertEqual((r[sc.REACHED], r[sc.OUTCOME]), (0, 0))

    def test_the_same_collection_counts_once(self):
        doc = sc.update(sc.empty(), seen(T0, {1: row(80)}, [(1, 80, 100, 100, 40.0)]), T0)
        for _ in range(3):
            sc.update(doc, seen(T0 + H, {1: row(95)}, [(1, 80, 100, 100, 40.0)]), T0 + H)
        self.assertEqual(len(doc["houses"][HOUSE]), 1)
        self.assertAlmostEqual(doc["houses"][HOUSE][0][sc.SOLD], 40 / 24)

    def test_one_bargain_while_listed_a_new_one_after_its_three_days(self):
        bargain = [(1, 80, 100, 100, 40.0)]
        doc = sc.empty()
        for k in range(0, 74):
            sc.update(doc, seen(T0 + k * H, {1: row(80)}, bargain), T0 + k * H)
        recs = doc["houses"][HOUSE]
        self.assertEqual(len(recs), 2)
        self.assertEqual(recs[0][sc.OUTCOME], 0)
        self.assertEqual((recs[1][sc.SHOWN], recs[1][sc.OUTCOME]), (T0 + 73 * H, None))

    def test_a_house_that_stops_is_not_scored(self):
        doc = sc.update(sc.empty(), seen(T0, {1: row(80)}, [(1, 80, 100, 100, 40.0)]), T0)
        for k in range(1, 20):
            sc.update(doc, seen(T0 + k * H, {1: row(100)}), T0 + k * H)
        # The house's last collection again and again, while time goes on.
        for k in range(20, 80):
            sc.update(doc, seen(T0 + 19 * H, {1: row(100)}), T0 + k * H)
        self.assertEqual(doc["houses"][HOUSE][0][sc.OUTCOME], -1)


def closed(item, shown, outcome, sales=40.0):
    return [item, shown, 80, sc.units_of(100, sales), 100, sales, outcome, sc.FULL, shown + 72 * H, 120.0, 5 if outcome == 1 else 0]


class Summary(unittest.TestCase):
    NOW = T0 + 40 * sc.DAY

    def doc(self, houses, since=None):
        return {"version": 1, "since": since or T0, "updated": self.NOW, "houses": houses}

    def test_periods_houses_and_buckets(self):
        now = self.NOW
        recs = [closed(1, now - 4 * sc.DAY, 1), closed(2, now - 5 * sc.DAY, 0, sales=3.0), closed(3, now - 6 * sc.DAY, -1, sales=None),
                closed(4, now - 20 * sc.DAY, 1, sales=80.0), closed(5, now - 40 * sc.DAY, 1)]
        recs.append([6, now - 3600, 80, 10, 100, 40.0, None, 0, now - 3600, 0.0, 0])
        s = sc.summary(self.doc({HOUSE: recs, OTHER: [closed(7, now - 5 * sc.DAY, 1, sales=60.0)]}), now)
        self.assertEqual(s["open"], 1)
        self.assertEqual(sc.counts(s, 7), [4, 3, 2])
        self.assertEqual(sc.counts(s, 7, HOUSE), [3, 2, 1])
        self.assertEqual(sc.counts(s, 7, HOUSE, "steady"), [1, 1, 1])
        self.assertEqual(sc.counts(s, 7, HOUSE, "slow"), [1, 1, 0])
        self.assertEqual(sc.counts(s, 7, HOUSE, "unmeasured"), [1, 0, 0])
        self.assertEqual(sc.counts(s, 7, OTHER, "fast"), [1, 1, 1])
        self.assertEqual(sc.counts(s, 30), [5, 4, 3], "the 40-day-old one is out")
        self.assertEqual(sc.counts(s, 30, "all", "fast"), [2, 2, 2])
        self.assertEqual(sc.counts(s, 30, "nowhere"), [0, 0, 0])
        self.assertIsNone(sc.share(sc.counts(s, 7)), "fewer than 20 scored: no share")

    def test_what_the_pages_say(self):
        now = self.NOW
        # Nothing recorded before: the first results 73 hours on.
        s = sc.summary(sc.empty(), now)
        self.assertEqual(sc.headline(s), ("waiting", now + 73 * H))
        s = sc.summary(self.doc({}, since=now - 10 * H), now)
        self.assertEqual(sc.headline(s), ("waiting", now + 63 * H))
        # Bargains closed, none could be scored.
        s = sc.summary(self.doc({HOUSE: [closed(1, now - 4 * sc.DAY, -1)]}, since=now - 5 * sc.DAY), now)
        self.assertEqual(sc.headline(s), ("none", None))
        # Scored, but fewer than 7 days of results.
        s = sc.summary(self.doc({HOUSE: [closed(1, now - 4 * sc.DAY, 1)]}, since=now - 5 * sc.DAY), now)
        self.assertEqual(sc.headline(s), ("pending", now - 5 * sc.DAY + 73 * H + 7 * sc.DAY))
        # Seven days of results, too few scored.
        s = sc.summary(self.doc({HOUSE: [closed(1, now - 4 * sc.DAY, 1)]}), now)
        self.assertEqual(sc.headline(s), ("few", [1, 1, 1]))
        # Enough: the share, for every house and for one.
        recs = [closed(i, now - 4 * sc.DAY, 1 if i < 13 else 0) for i in range(1, 21)]
        s = sc.summary(self.doc({HOUSE: recs}), now)
        self.assertEqual(sc.headline(s), ("share", [20, 20, 12]))
        self.assertEqual(sc.headline(s, HOUSE), ("share", [20, 20, 12]))
        self.assertEqual(sc.headline(s, OTHER), ("few", [0, 0, 0]))
        self.assertEqual(sc.in_ten(12, 20), "6 in 10")

    def test_in_ten(self):
        self.assertEqual(sc.in_ten(0, 30), "none")
        self.assertEqual(sc.in_ten(30, 30), "all")
        self.assertEqual(sc.in_ten(29, 30), "more than 9 in 10")
        self.assertEqual(sc.in_ten(1, 30), "fewer than 1 in 10")
        self.assertEqual(sc.in_ten(19, 30), "6 in 10")
        self.assertEqual(sc.in_ten(15, 20), "8 in 10")


class File(unittest.TestCase):
    def test_round_trip(self):
        doc = sc.empty()
        sc.update(doc, seen(T0, {1: row(80), 2: row(50)}, [(1, 80, 100, 100, 40.0), (2, 50, 70, 30, None)]), T0)
        sc.update(doc, seen(T0 + H, {1: row(95)}), T0 + H)
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "scorecard.json.gz")
            sc.write(path, doc)
            with open(path, "rb") as f:
                first = f.read()
            back = sc.read(path)
            self.assertEqual(sc.to_json(back), sc.to_json(doc))
            sc.write(path, back)
            with open(path, "rb") as f:
                self.assertEqual(f.read(), first, "the same bytes for the same content")
            raw = json.loads(gzip.decompress(first))
            self.assertEqual(raw["houses"][HOUSE][0], [1, T0, 80, 10, 100, 40.0, None, "1", T0 + H, 1.67, 0])

    def test_what_does_not_read_starts_again(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "scorecard.json.gz")
            self.assertEqual(sc.read(os.path.join(tmp, "missing.json.gz")), sc.empty())
            with open(path, "wb") as f:
                f.write(b"not gzip")
            self.assertEqual(sc.read(path), sc.empty())
            with open(path, "wb") as f:
                f.write(gzip.compress(json.dumps({"version": 2, "houses": {}}).encode()))
            self.assertEqual(sc.read(path), sc.empty())
            good = [1, T0, 80, 10, 100, 40.0, 1, "ffffffffffffffffff", T0, 120.0, 5]
            bad = [good[:10], good[:6] + [2] + good[7:], good[:7] + ["zz"] + good[8:], good[:7] + ["1" * 19] + good[8:],
                   [True] + good[1:], good[:3] + [0] + good[4:], good[:10] + [73], good[:6] + [True] + good[7:]]
            with open(path, "wb") as f:
                f.write(gzip.compress(json.dumps({"version": 1, "houses": {HOUSE: [good] + bad, OTHER: "x"}}).encode()))
            back = sc.read(path)
            self.assertEqual(back["houses"], {HOUSE: [good[:7] + [sc.FULL] + good[8:]]})
            self.assertEqual(back["since"], T0, "the oldest bargain when the file does not say")

    def test_kept_thirty_days_and_bounded(self):
        now = T0 + 60 * sc.DAY
        old = closed(1, now - 34 * sc.DAY, 1)
        kept = closed(2, now - 33 * sc.DAY, 1)
        doc = {"version": 1, "since": T0, "updated": None, "houses": {HOUSE: [old, kept], OTHER: [closed(3, now - 50 * sc.DAY, 0)]}}
        sc.update(doc, {}, now)
        self.assertEqual(doc["houses"], {HOUSE: [kept]})
        many = [closed(i, now - sc.DAY - i, 1) for i in range(1, sc.MAX_PER_HOUSE + 11)]
        doc = {"version": 1, "since": T0, "updated": None, "houses": {HOUSE: many}}
        sc.update(doc, {}, now)
        recs = doc["houses"][HOUSE]
        self.assertEqual(len(recs), sc.MAX_PER_HOUSE)
        self.assertEqual(min(r[sc.ITEM] for r in recs), 1, "the newest kept")


class Published(unittest.TestCase):
    def test_the_summary_read_back_and_checked(self):
        now = T0 + 40 * sc.DAY
        doc = {"version": 1, "since": T0, "updated": now, "houses": {HOUSE: [closed(1, now - 4 * sc.DAY, 1), closed(2, now - 9 * sc.DAY, 0, sales=None)]}}
        s = sc.summary(doc, now)
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "scorecard.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(sc.summary_json(s), f)
            self.assertEqual(sc.read_summary(path), s)
            for broken in ({"version": 1}, {**sc.summary_json(s), "open": -1}, {**sc.summary_json(s), "periods": {"7": {"all": {"all": [1, 2]}}, "30": {}}},
                           {**sc.summary_json(s), "periods": {"7": {"all": {"sometimes": [1, 1, 1]}}, "30": {}}}, ["not", "a", "summary"]):
                with open(path, "w", encoding="utf-8") as f:
                    json.dump(broken, f)
                self.assertIsNone(sc.read_summary(path), broken)
            self.assertIsNone(sc.read_summary(os.path.join(tmp, "missing.json")))


class FromMarket(unittest.TestCase):
    def test_the_bargains_are_the_cheaper_than_usual_list(self):
        days = [f"2026-12-{d:02d}" for d in range(1, 15)]
        updated = "2026-12-14T08:00:00Z"
        index = {"version": 1, "updated": updated,
                 "houses": [{"key": HOUSE, "region": "eu", "ruleset": "normal", "faction": "alliance", "updated": updated}],
                 "items": {"1": {"name": "Cheap Thing", "quality": 1}, "2": {"name": "Usual Thing", "quality": 1}}}
        current = {"houses": {HOUSE: {"1": [90, 80, 40, 6, 20.0], "2": [100, 99, 40, 6, None]}}}
        hist = {"days": days, "houses": {HOUSE: {"1": [[d, 100, 95, 40] for d in range(14)], "2": [[d, 100, 95, 40] for d in range(14)]}}}
        m = market.Market(index, current, hist)
        out = sc.from_market(m)
        t, rows, bargains = out[HOUSE]
        self.assertEqual(t, T0)
        self.assertEqual(bargains, [(1, 80, 100, 40, 20.0)])
        doc = sc.update(sc.empty(), out, t)
        self.assertEqual(doc["houses"][HOUSE][0][:7], [1, T0, 80, 5, 100, 20.0, None])


def build(dist, scorecard_path=None, **extra):
    env = dict(os.environ, MARKET_DATA=FIXTURE, SITE_DIST=dist)
    for k in ("SCORECARD", "SCORECARD_OUT", "SCORECARD_LIVE"):
        env.pop(k, None)
    if scorecard_path:
        env["SCORECARD"] = scorecard_path
    env.update(extra)
    subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
    subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=dict(env, SITE_DIST=dist), check=True, capture_output=True)


def page(dist, key):
    with open(os.path.join(dist, key, "index.html"), encoding="utf-8") as f:
        return re.sub(r"<[^>]+>", "", f.read())


class Pages(unittest.TestCase):
    """The pages built from the market fixture (collected 14 December 2026,
    08:00 UTC)."""

    def test_before_any_result_no_number(self):
        with tempfile.TemporaryDirectory() as tmp:
            dist = os.path.join(tmp, "dist")
            build(dist)
            text = page(dist, "markets/bargain-scorecard")
            self.assertIn("First results after 17 December 2026, 09:00 UTC.", text)
            self.assertNotIn("Last 7 days", text)
            self.assertNotIn("being followed", text)
            self.assertFalse(re.search(r"\d+ bargains", text), "no count before the first result")
            self.assertNotIn("%", text.split("How a bargain is scored")[0].split("Bargain scorecard")[-1])
            hub = page(dist, "prices")
            self.assertIn("first results after 17 December 2026, 09:00 UTC (how we score).", hub)

    def test_with_results(self):
        now = T0
        recs = [closed(i, now - 4 * sc.DAY, 1 if i <= 18 else 0) for i in range(1, 31)]
        recs += [closed(100 + i, now - 20 * sc.DAY, 0) for i in range(10)]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "scorecard.json.gz")
            sc.write(path, {"version": 1, "since": now - 25 * sc.DAY, "updated": now - H, "houses": {HOUSE: recs}})
            dist = os.path.join(tmp, "dist")
            build(dist, path)
            text = page(dist, "markets/bargain-scorecard")
            self.assertIn("Over the last 7 days, 6 in 10 of the bargains scored reached their resale price within 3 days: 18 of 30 (60%).", text)
            self.assertIn("Last 7 days", text)
            self.assertIn("Since 22 Nov 2026", text, "the 30 days not all scored yet")
            # 7 days: 30 shown, 30 scored, 18 worked; since then: 40, 40, 18.
            self.assertIn("All bargains30301860%40401845%", text)
            self.assertIn("5 to 50 sold a day30301860%40401845%", text)
            hub = page(dist, "prices")
            self.assertIn("Of the bargains shown here over the last 7 days, 6 in 10 reached their resale price within 3 days: 18 of 30 scored (how we score).", hub)
            self.assertIn("Of the bargains shown for this house over the last 7 days, 6 in 10", page(dist, "markets/" + HOUSE))
            self.assertIn("Across all houses, of the bargains shown over the last 7 days, 6 in 10", page(dist, "markets/" + OTHER))
            # The build followed the bargains it showed and wrote the file back.
            back = sc.read(path)
            self.assertEqual(len([r for r in back["houses"][HOUSE] if r[sc.OUTCOME] is not None]), 40)
            self.assertTrue(any(r[sc.OUTCOME] is None for r in back["houses"][OTHER]))
            # The numbers are published with the pages; a build that cannot
            # read the record shows them again and writes nothing.
            live = os.path.join(dist, "prices", "scorecard.json")
            published = sc.read_summary(live)
            self.assertEqual(sc.counts(published, 7), [30, 30, 18])
            again = os.path.join(tmp, "again")
            build(again, SCORECARD_LIVE=live, SCORECARD_OUT=os.path.join(tmp, "none.json.gz"))
            self.assertIn("18 of 30 (60%)", page(again, "markets/bargain-scorecard"))
            self.assertFalse(os.path.exists(os.path.join(tmp, "none.json.gz")))
            with open(os.path.join(again, "prices", "scorecard.json"), encoding="utf-8") as f, open(live, encoding="utf-8") as g:
                self.assertEqual(json.load(f), json.load(g))


if __name__ == "__main__":
    unittest.main()
