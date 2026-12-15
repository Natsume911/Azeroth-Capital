"""The best flip of a house (market.best_flip) and its memory between
builds: a flip whose lowest price stands still is said so after FLIP_NOTE
hours and passed over after FLIP_STALE hours, for the next best, even when
some units came and went meanwhile; a flip whose lowest price moved starts
counting again.

    python3 site/tests/test_flips.py

Python's standard library only.
"""
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import market  # noqa: E402

HOUSE = "eu-normal-alliance"
DAYS = ["2026-12-13", "2026-12-14"]


def make(rows, updated):
    """One house at `updated` (ISO); `rows` {id: (market, lowest, units,
    auctions, merchant price)}."""
    index = {"version": 1, "updated": updated,
             "houses": [{"key": HOUSE, "region": "eu", "ruleset": "normal", "faction": "alliance", "updated": updated}],
             "items": {str(i): {"name": f"Item {i}", "quality": 2, "vendor": r[4]} for i, r in rows.items()}}
    current = {"houses": {HOUSE: {str(i): [r[0], r[1], r[2], r[3], None] for i, r in rows.items()}}}
    hist = {"days": DAYS, "houses": {HOUSE: {str(i): [[1, r[0], r[1], r[2]]] for i, r in rows.items()}}}
    return market.Market(index, current, hist)


def carry(m):
    """The memory `m` leaves, as the next build reads it."""
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "flips.json.gz")
        market.write_registry(path, m.flip_memory_doc())
        return market.read_flip_memory(path)


# Two flips: 1 pays more than 2.
ROWS = {1: (20000, 20000, 20, 20, 28853), 2: (5000, 5000, 10, 10, 6500)}


class Flips(unittest.TestCase):
    def test_first_seen_now(self):
        m = make(ROWS, "2026-12-15T00:25:00Z")
        b = m.best_flip(HOUSE)
        self.assertEqual(b[0], 1)
        self.assertEqual(b[6], 0.0)

    def test_standing_still_is_counted_and_said(self):
        first = make(ROWS, "2026-12-15T00:25:00Z")
        first.best_flip(HOUSE)
        m = make(ROWS, "2026-12-15T03:25:00Z")
        m.use_flip_memory(carry(first))
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (1, 3.0))
        self.assertGreaterEqual(b[6], market.FLIP_NOTE)

    def test_stale_flip_gives_way_to_the_next(self):
        memory = {}
        for hour in range(0, 7):
            m = make(ROWS, f"2026-12-15T{hour:02d}:25:00Z")
            m.use_flip_memory(memory)
            b = m.best_flip(HOUSE)
            memory = carry(m)
        # Six hours still: both are stale now, nothing is the best.
        self.assertIsNone(b)
        # Item 2's cheapest units bought: its lowest price moved, it is fresh
        # again and takes the spot.
        moved = dict(ROWS)
        moved[2] = (5100, 5100, 9, 9, 6500)
        m = make(moved, "2026-12-15T07:25:00Z")
        m.use_flip_memory(memory)
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (2, 0.0))

    def test_units_coming_and_going_at_the_same_price_still_count(self):
        # 20 units at 2g, then 10 at 2g hours later (some bought by players
        # who wanted the item, or cancelled): nobody bought it out, the
        # price stood still.
        first = make(ROWS, "2026-12-15T00:25:00Z")
        first.best_flip(HOUSE)
        fewer = dict(ROWS)
        fewer[1] = (20000, 20000, 10, 10, 28853)
        fewer[2] = (5100, 5100, 9, 9, 6500)  # item 2's price moved: fresh
        m = make(fewer, "2026-12-15T07:25:00Z")
        m.use_flip_memory(carry(first))
        b = m.best_flip(HOUSE)
        self.assertEqual(b[0], 2, "the talisman at the same price for 7 hours gives way")
        # Two hours in, it is still shown, with the note.
        m = make(fewer, "2026-12-15T02:25:00Z")
        m.use_flip_memory(carry(first))
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (1, 2.0))

    def test_without_memory_nothing_changes(self):
        m = make(ROWS, "2026-12-15T09:25:00Z")
        b = m.best_flip(HOUSE)
        self.assertEqual(b[0], 1)

    def test_a_broken_memory_starts_again(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "flips.json.gz")
            with open(path, "wb") as f:
                f.write(b"not gzip")
            self.assertEqual(market.read_flip_memory(path), {})
            self.assertEqual(market.read_flip_memory(os.path.join(tmp, "missing.json.gz")), {})


if __name__ == "__main__":
    unittest.main()
