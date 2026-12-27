"""Where bargains come back (spots.py): which items of a house make the list,
in what order, and what /prices/spots.json says.

    python3 site/tests/test_spots.py
"""
import os
import sys
import types
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "site"))
sys.dont_write_bytecode = True
import market  # noqa: E402
import scorecard  # noqa: E402
import spots  # noqa: E402

LAST = 10  # today's index in the history
HOUSE = "eu-normal-alliance"


def days(low_on, value=20000, low=19000, dip=9000, since=0):
    """A history of eleven days, its lowest price at `dip` on `low_on`."""
    return [(d, value, dip if d in low_on else low, 50) for d in range(since, LAST + 1)]


def house(items):
    """A market of one house: {item: (history, units sold a day)}."""
    m = types.SimpleNamespace(
        house={HOUSE: {"key": HOUSE, "region": "eu", "faction": "alliance"}}, houses=[{"key": HOUSE}], last=LAST,
        slugs={i: str(i) for i in items}, items={i: {"vendor": 1} for i in items}, updated="2026-12-27T03:00:00Z",
        current={HOUSE: {i: [20000, 19000, 50, 9, sold, [sold, None, None, 100, 7]] for i, (_h, sold) in items.items()}},
        history={HOUSE: {i: h for i, (h, _s) in items.items()}},
        level_index=lambda item, region, last: 0)
    return m


class Spots(unittest.TestCase):
    def setUp(self):
        self.usual = scorecard.usual_of
        scorecard.usual_of = lambda m, key, item: 20000
        self.addCleanup(setattr, scorecard, "usual_of", self.usual)

    def test_the_days_with_a_bargain(self):
        m = house({
            1: (days({4, 5, 9}), 40.0),
            2: (days(set(range(3, 10))), 40.0),
            3: (days(set()), 40.0),             # never under the ceiling
            4: (days({4, 5}), 1.0),             # hardly sells
            5: (days({7}, since=7), 40.0),      # four days of prices
            6: (days({1, 2, 10}), 40.0),        # before the seven days, and today
        })
        self.assertEqual(spots.of_house(m, HOUSE), [(2, 7), (1, 3)], "the items under the ceiling in the last seven whole days, the likeliest first")
        self.assertEqual(spots.of_house(m, HOUSE, 1), [(2, 7)])

    def test_the_gold_counts_too(self):
        # Three days at half price against four days a quarter under: the
        # same chance more or less, twice and more the gold.
        m = house({1: (days({4, 5, 9}, low=19900, dip=4000), 40.0), 2: (days({4, 5, 8, 9}, low=19900, dip=15000), 40.0)})
        a, b = (dict(spots.of_house(m, HOUSE))[i] for i in (1, 2))
        self.assertEqual((a, b), (3, 4))
        self.assertGreater(spots.CHANCE[4], spots.CHANCE[3])
        self.assertEqual([i for i, _k in spots.of_house(m, HOUSE)], [1, 2], "what it earned weighs in the order")

    def test_a_hotfix_starts_again(self):
        m = house({1: (days({4, 5, 9}), 40.0)})
        m.level_index = lambda item, region, last: 8
        self.assertEqual(spots.of_house(m, HOUSE), [], "two days at the new level: too few")

    def test_the_file(self):
        doc = spots.to_json(house({1: (days({4, 5, 9}), 40.0)}))
        self.assertEqual(doc, {"version": 1, "updated": 1798340400, "days": 7, "houses": {HOUSE: [[1, 3]]}})
        self.assertEqual(len(spots.CHANCE), spots.DAYS + 1)
        self.assertEqual(list(spots.CHANCE), sorted(spots.CHANCE), "more days, more often one standing")


if __name__ == "__main__":
    unittest.main()
