"""What each item did in the whole world (moves.py, /prices/moves.json).

    python3 site/tests/test_moves.py
"""
import math
import os
import sys
import types
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "site"))
sys.dont_write_bytecode = True
import moves  # noqa: E402

LAST = 10


def world(today, weeks=None):
    """A market of len(today) houses with one item, 7: today's price at each,
    and the days before it (100 for a week when not given)."""
    keys = [f"eu-r{i}-horde" for i in range(len(today))]
    weeks = weeks or [[(d, 100, 90, 50) for d in range(4, LAST)]] * len(today)
    return types.SimpleNamespace(
        houses=[{"key": k} for k in keys], house={k: {"key": k, "region": "eu", "faction": "horde"} for k in keys}, last=LAST,
        slugs={7: "seven"}, updated="2026-12-27T03:00:00Z", level_index=lambda item, region, last: 0,
        current={k: {7: [v, v, 50, 9, 20.0, None], 8: [v, v, 50, 9, 20.0, None]} for k, v in zip(keys, today)},
        history={k: {7: w + [(LAST, v, v, 50)]} for k, v, w in zip(keys, today, weeks)})


class Moves(unittest.TestCase):
    def test_the_median_house(self):
        w = moves.world(world([50, 100, 110, 121, 400]))
        self.assertEqual(list(w), [7], "an item without a page is left out")
        self.assertAlmostEqual(w[7], math.log(1.1), msg="a house that moved alone does not move the world")
        self.assertAlmostEqual(moves.world(world([80, 90, 110, 120]))[7], (math.log(0.9) + math.log(1.1)) / 2)

    def test_too_few_houses_say_nothing(self):
        self.assertEqual(moves.world(world([80, 90, 110])), {})
        short = [(9, 100, 90, 50)]  # a day before today: no usual price
        full = [(d, 100, 90, 50) for d in range(4, LAST)]
        self.assertEqual(moves.world(world([80, 90, 110, 120], [short, full, full, full])), {})

    def test_the_file(self):
        self.assertEqual(moves.to_json(world([50, 100, 110, 121, 400])), {"version": 1, "updated": 1798340400, "items": [[7, 95]]})


if __name__ == "__main__":
    unittest.main()
