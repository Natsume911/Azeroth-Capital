"""How the price pages say sales a day (market.py): the seven days' figure
read from current.json's sixth element, files without it still read, and
the words: a number of two significant digits with the usual days' range,
a word under 10 sales, never a decimal.

    python3 site/tests/test_sales.py

Python's standard library only.
"""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import market  # noqa: E402


def data(rows):
    index = {"version": 1, "updated": "2026-12-14T08:00:00Z",
             "houses": [{"key": "eu-normal-alliance", "region": "eu", "ruleset": "normal", "faction": "alliance", "updated": "2026-12-14T08:00:00Z"}],
             "items": {str(i): {"name": f"Item {i}", "quality": 1} for i in rows}}
    current = {"updated": "2026-12-14T08:00:00Z", "houses": {"eu-normal-alliance": {str(i): r for i, r in rows.items()}}}
    history = {"days": ["2026-12-14"], "houses": {}}
    return market.Market(index, current, history)


class Sales(unittest.TestCase):
    def test_numbers_have_two_significant_digits(self):
        self.assertEqual([market.nice(x) for x in (0.2, 0.6, 7.4, 43.4, 99.6, 437, 1234, 25_555)],
                         ["0", "1", "7", "43", "100", "440", "1,200", "26,000"])

    def test_the_week_is_said_with_its_range_or_a_word(self):
        words = market.sales_words
        self.assertEqual(words(55.0, (41.0, 25.4, 60.2, 210, 7)), ("41 (25–60)", "about 41 a day (25–60)", ", about 41 sold a day (25–60)"))
        self.assertEqual(words(55.0, (41.0, None, None, 30, 2))[1], "about 41 a day", "no range under three days")
        self.assertEqual(words(9.0, (8.6, 8.6, 8.6, 60, 7))[1], "about 9 a day", "no range when its ends are one")
        self.assertEqual(words(3.0, (2.0, 0.0, 4.0, 9, 7)), ("a few", "a few a day", ", a few sold a day"), "9 sales in 7 days")
        self.assertEqual(words(3.0, (0.0, 0.0, 1.0, 4, 7)), ("rarely", "rarely", ", sold rarely"))
        self.assertEqual(words(0.0, (0.0, 0.0, 0.0, 0, 7)), ("none", "none seen", ", none seen sold in 7 days"))
        self.assertEqual(words(0.0, (0.0, None, None, 0, 1))[2], ", none seen sold today")
        # Files without the week: the last 24 hours, as a whole number.
        self.assertEqual(words(48.3, None), ("48", "about 48 a day", ", about 48 sold a day"))
        self.assertEqual(words(0.4, None)[1], "under one a day")
        self.assertIsNone(words(None, None))
        for case in ((12.25, (12.25, 3.5, 30.75, 80, 7)), (1.5, None), (0.04, (0.04, 0.0, 0.3, 12, 7))):
            for text in words(*case):
                self.assertNotRegex(text, r"\d\.\d", "never a decimal")

    def test_rows_with_and_without_the_week(self):
        m = data({
            1: [100, 90, 50, 5, 48.3],
            2: [100, 90, 50, 5, 80.0, [41.0, 25.0, 60.0, 210, 7]],
            3: [100, 90, 50, 5, None, [40.0, 30.0, 20.0, 210, 7]],
            4: [100, 90, 50, 5, None, "?"],
            5: [100, 90, 50, 5, 1.0, [3.0, 1.0, 5.0, 9, 9]],
        })
        s = m.stats("eu-normal-alliance", 1)
        self.assertEqual((s["sales"], s["week"], s["words"][0]), (48.3, None, "48"))
        s = m.stats("eu-normal-alliance", 2)
        self.assertEqual((s["sales"], s["week"], s["words"][1]), (41.0, (41.0, 25.0, 60.0, 210, 7), "about 41 a day (25–60)"),
                         "the week's median first")
        self.assertEqual(m.stats("eu-normal-alliance", 3)["week"], (40.0, None, None, 210, 7), "ends out of order are dropped")
        self.assertIsNone(m.stats("eu-normal-alliance", 4)["words"])
        self.assertIsNone(m.stats("eu-normal-alliance", 5)["week"], "more than seven days is not this format")
        traded = m.lists("eu-normal-alliance")["traded"]
        self.assertEqual([t[0] for t in traded], [1, 2, 3, 5], "by the figure the pages count on")
        self.assertEqual(traded[1][1], "about 41 a day (25–60)")


if __name__ == "__main__":
    unittest.main()
