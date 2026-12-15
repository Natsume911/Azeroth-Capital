"""The best flip of a house (market.best_flip) and its memory between
builds: an item that stays a flip build after build is said so after
FLIP_NOTE hours and passed over after FLIP_STALE hours, for the next best,
however its prices and units moved meanwhile; an item that was no flip at
one build starts counting again.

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
        # Item 2 is no flip for one build (bought out, or listed above the
        # merchant's price), then back: it counts again from there and
        # takes the spot.
        gone = {1: ROWS[1]}
        m = make(gone, "2026-12-15T07:25:00Z")
        m.use_flip_memory(memory)
        m.best_flip(HOUSE)
        memory = carry(m)
        m = make(ROWS, "2026-12-15T08:25:00Z")
        m.use_flip_memory(memory)
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (2, 0.0))

    def test_prices_and_units_moving_under_the_merchant_still_count(self):
        # 20 units at 2g, then 10 at 2g, then 12 at 1g 99s (sellers
        # undercutting each other under the merchant's 2g 88s): nobody
        # bought it out, it stayed a flip all along.
        memory = {}
        for hour, row in ((0, (20000, 20000, 20, 20, 28853)), (3, (20000, 20000, 10, 10, 28853)), (7, (19900, 19900, 12, 12, 28853))):
            rows = {1: row, 2: (5000 + hour, 5000 + hour, 10, 10, 6500) if hour < 7 else (5100, 5100, 9, 9, 6500)}
            m = make(rows, f"2026-12-15T{hour:02d}:25:00Z")
            m.use_flip_memory(memory)
            b = m.best_flip(HOUSE)
            memory = carry(m)
            if hour == 3:
                self.assertEqual((b[0], b[6]), (1, 3.0), "three hours a flip: shown, with the note")
        # Seven hours a flip: both have been flips since 00:25; nothing left.
        self.assertIsNone(b)
        # A flip new at this build takes the spot.
        rows = {1: (19900, 19900, 12, 12, 28853), 3: (4000, 4000, 5, 5, 5000)}
        m = make(rows, "2026-12-15T08:25:00Z")
        m.use_flip_memory(memory)
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (3, 0.0))

    def test_the_days_hourly_values_count_from_the_first(self):
        # No memory (the rule changed, or the file was lost), but the day's
        # collections saw the talisman under the merchant's 2g 88s at each
        # of the last eight: eight hours a flip, passed over.
        m = make(ROWS, "2026-12-15T08:25:00Z")
        m.use_flip_memory({})
        m.use_flip_samples({HOUSE: {1: [30000, 22200, 22200, 20733, 20000, 20000, 20000, 19950, 19900],
                                    2: [5000, 5000]}})
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (2, 1.0), "the talisman gives way; item 2 a flip for an hour")
        # The memory carries what the values said.
        m2 = make(ROWS, "2026-12-15T09:25:00Z")
        m2.use_flip_memory(carry(m))
        b = m2.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (2, 2.0))

    def test_a_value_over_the_merchant_breaks_the_run(self):
        m = make(ROWS, "2026-12-15T08:25:00Z")
        m.use_flip_samples({HOUSE: {1: [20000, 20000, 20000, 20000, 20000, 20000, 30000, 20000, 20000]}})
        b = m.best_flip(HOUSE)
        self.assertEqual((b[0], b[6]), (1, 1.0), "only the two values after the one over the merchant count")

    def test_samples_read_from_the_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "state.json.gz")
            market.write_registry(path, {"version": 1, "houses": {HOUSE: {"day": "2026-12-15", "samples": {"18340": [[20000, 20], [19900, 12]], "x": [[1, 1]]}}}})
            self.assertEqual(market.read_flip_samples(path), {HOUSE: {18340: [20000, 19900]}})
            self.assertEqual(market.read_flip_samples(os.path.join(tmp, "missing.json.gz")), {})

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
