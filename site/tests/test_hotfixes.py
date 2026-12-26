"""The price regime rule on the website (market.Market.level and stats):
after a hotfix that moved an item's price overnight, its 30-day median, its
7-day change and the lists built on them count only the days from the day
after the hotfix; until three of them exist it has no median, so it is no
bargain against the old level. The repository's calendar reads, and its
page says why.

    python3 site/tests/test_hotfixes.py

Python's standard library only.
"""
import datetime
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import market  # noqa: E402

HOUSE = "eu-normal-alliance"
HERB, BAR, WILD = 13463, 12359, 8153
CALENDAR = [{
    "id": "herbs", "date": "2026-12-17", "from": "2026-12-18", "regions": {"us", "eu", "kr", "tw"}, "title": "t",
    "source": "https://news.blizzard.com/x",
    "groups": [{"items": set(), "class": "trade goods", "subclass": "herb", "except": {WILD}, "note": "twice the herbs per node"}],
}]


def make(last, hotfixes=CALENDAR):
    """Twenty days to `last` (ISO): a herb at 75s that halves from the 18th,
    a bar and an excepted herb that stay; today's prices are the last day's,
    with a cheap listing of each herb."""
    end = datetime.date.fromisoformat(last)
    days = [(end - datetime.timedelta(days=19 - k)).isoformat() for k in range(20)]
    herb = [3_700 if d >= "2026-12-18" else 7_500 for d in days]
    meta = {"quality": 1, "class": "Trade Goods", "vendor": 1}
    index = {"version": 1, "updated": last + "T08:00:00Z",
             "houses": [{"key": HOUSE, "region": "eu", "ruleset": "normal", "faction": "alliance", "updated": last + "T08:00:00Z"}],
             "items": {str(HERB): dict(meta, name="Dreamfoil", subclass="Herb"), str(BAR): dict(meta, name="Thorium Bar", subclass="Metal & Stone"),
                       str(WILD): dict(meta, name="Wildvine", subclass="Herb")}}
    current = {"houses": {HOUSE: {str(HERB): [herb[-1], 2_000, 900, 40, 300.0], str(BAR): [1_450, 1_400, 900, 40, 300.0],
                                  str(WILD): [herb[-1], 2_000, 900, 40, 300.0]}}}
    hist = {"days": days, "houses": {HOUSE: {str(HERB): [[k, p, p, 900] for k, p in enumerate(herb)],
                                             str(BAR): [[k, 1_450, 1_450, 900] for k in range(20)],
                                             str(WILD): [[k, p, p, 900] for k, p in enumerate(herb)]}}}
    return market.Market(index, current, hist, hotfixes=hotfixes)


class Regime(unittest.TestCase):
    def test_two_days_after_the_hotfix_there_is_no_median_and_no_bargain(self):
        m = make("2026-12-19")
        herb, wild = m.stats(HOUSE, HERB), m.stats(HOUSE, WILD)
        self.assertIsNone(herb["median"])
        self.assertIsNone(herb["change7"])
        # Excepted: the old median, and a bargain against it.
        self.assertEqual(wild["median"], 7_500)
        self.assertEqual(wild["change7"], -50.7)
        lists = m.lists(HOUSE)
        cheap = [i for i, _l, _m in lists["cheap"]]
        self.assertNotIn(HERB, cheap)
        self.assertIn(WILD, cheap)
        self.assertNotIn(HERB, [i for i, _c, _m in lists["fallers"]])
        self.assertEqual(m.level_note(HERB), ("New price level since 17 Dec (hotfix: twice the herbs per node).", "https://news.blizzard.com/x"))
        self.assertIsNone(m.level_note(WILD))
        self.assertIsNone(m.level_note(BAR))

    def test_three_days_after_it_the_median_is_the_new_levels(self):
        m = make("2026-12-20")
        self.assertEqual(m.stats(HOUSE, HERB)["median"], 3_700)
        self.assertEqual(m.stats(HOUSE, BAR)["median"], 1_450)
        # A week and two days on, the change is against the new level.
        self.assertEqual(make("2026-12-27").stats(HOUSE, HERB)["change7"], 0.0)

    def test_on_the_hotfix_day_nothing_counts_yet_and_before_it_nothing_changes(self):
        m = make("2026-12-17")
        self.assertIsNone(m.stats(HOUSE, HERB)["median"])
        before = make("2026-12-16")
        self.assertEqual(before.stats(HOUSE, HERB)["median"], 7_500)
        self.assertIsNone(before.level_note(HERB))

    def test_the_note_goes_after_a_month(self):
        self.assertIsNotNone(make("2027-01-16").level_note(HERB))
        self.assertIsNone(make("2027-01-17").level_note(HERB))

    def test_a_hotfix_of_another_region_changes_nothing_here(self):
        other = [dict(CALENDAR[0], regions={"us"})]
        m = make("2026-12-19", other)
        self.assertEqual(m.stats(HOUSE, HERB)["median"], 7_500)
        self.assertIsNone(m.level_note(HERB))

    def test_the_repositorys_calendar_reads(self):
        cal = market.read_hotfixes()
        self.assertGreaterEqual(len(cal), 2)
        herbs = next(h for h in cal if h["date"] == "2026-12-17")
        self.assertTrue(any(g["subclass"] == "herb" and 8153 in g["except"] for g in herbs["groups"]))
        self.assertTrue(all(h["source"].startswith("https://news.blizzard.com/") for h in cal))


if __name__ == "__main__":
    unittest.main()
