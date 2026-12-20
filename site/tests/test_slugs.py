"""The item pages' permanent addresses (market.assign_slugs and the slug
registry): the first run gives the slugs the pages had before the registry,
a slug never changes once given, a new item whose name is taken gets its id,
and an item no longer on sale keeps its page with the last price seen.

    python3 site/tests/test_slugs.py

Python's standard library only; the build test uses the market fixture.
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

FIXTURE = os.path.join(HERE, "fixtures", "market")
HOUSE = "eu-normal-alliance"
DAYS = ["2026-12-12", "2026-12-13", "2026-12-14"]


def old_rule(m):
    """The addresses before the registry: among the items listed, the lowest
    id keeps its name's slug, the others add their id."""
    groups = {}
    for i in m.listed:
        groups.setdefault(market.slug_of(m.items[i]["name"]), []).append(i)
    out = {}
    for base, ids in groups.items():
        for n, i in enumerate(sorted(ids)):
            out[i] = base if n == 0 else f"{base}-{i}"
    return out


def make(names, now=(), history=None, registry=None, updated="2026-12-14T08:00:00Z"):
    """A market of one house: `names` {id: name}; `now` the ids on sale now
    (100c, lowest 90c); `history` {id: [day index, …]} the days listed."""
    index = {"version": 1, "updated": updated, "houses": [{"key": HOUSE, "region": "eu", "ruleset": "normal", "faction": "alliance"}],
             "items": {str(i): {"name": n, "quality": 1} for i, n in names.items()}}
    current = {"houses": {HOUSE: {str(i): [100, 90, 5, 3, None] for i in now}}}
    hist = {"days": DAYS, "houses": {HOUSE: {str(i): [[d, 120 + d, 110, 4] for d in ds] for i, ds in (history or {}).items()}}}
    return market.Market(index, current, hist, registry)


def again(m):
    """The registry `m` would publish, as the next run reads it."""
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "slugs.json.gz")
        market.write_registry(path, m.registry_doc())
        return market.read_registry(path)


class Slugs(unittest.TestCase):
    def test_first_run_is_the_old_rule(self):
        m = make({5: "Linen Cloth", 3: "Linen Cloth", 9: "Traveler's Backpack", 12: "Linen Cloth"}, now=(5, 3, 9), history={12: [0]})
        self.assertEqual(m.slugs, {3: "linen-cloth", 5: "linen-cloth-5", 9: "travelers-backpack", 12: "linen-cloth-12"})
        self.assertEqual(m.slugs, old_rule(m))

    def test_first_run_on_the_fixture_is_the_old_rule(self):
        m = market.load(FIXTURE)
        self.assertEqual(m.slugs, old_rule(m))
        self.assertEqual(m.slugs[2589], "linen-cloth")
        self.assertEqual(m.slugs[2589000], "linen-cloth-2589000")
        self.assertEqual(len(set(m.slugs.values())), len(m.slugs))

    def test_a_new_item_whose_name_is_taken_gets_its_id(self):
        first = make({7: "Linen Cloth"}, now=(7,))
        m = make({7: "Linen Cloth", 9: "Linen Cloth", 11: "Wool Cloth"}, now=(7, 9, 11), registry=again(first))
        self.assertEqual(m.slugs, {7: "linen-cloth", 9: "linen-cloth-9", 11: "wool-cloth"})

    def test_a_lower_id_listed_later_does_not_take_the_slug(self):
        first = make({200: "Foo"}, now=(200,))
        self.assertEqual(first.slugs, {200: "foo"})
        m = make({100: "Foo", 200: "Foo"}, now=(100, 200), registry=again(first))
        self.assertEqual(m.slugs, {100: "foo-100", 200: "foo"})
        # Without the registry the old rule would have moved item 200.
        self.assertEqual(old_rule(m), {100: "foo", 200: "foo-200"})

    def test_a_slug_survives_a_new_name(self):
        first = make({5: "Old Name"}, now=(5,))
        m = make({5: "New Name"}, now=(5,), registry=again(first))
        self.assertEqual(m.slugs[5], "old-name")
        self.assertEqual(m.registry[5]["name"], "New Name")

    def test_an_id_slug_does_not_meet_a_plain_one(self):
        # "Foo 9" is "foo-9", the slug item 9 named "Foo" would get.
        m = make({3: "Foo", 5: "Foo 9", 9: "Foo"}, now=(3, 5, 9))
        self.assertEqual(len(set(m.slugs.values())), 3)
        self.assertEqual(m.slugs[3], "foo")
        self.assertEqual(m.slugs[5], "foo-9")
        self.assertEqual(m.slugs[9], "foo-9-9")

    def test_an_item_off_sale_keeps_its_page(self):
        first = make({42: "Arcane Crystal", 43: "Runecloth"}, now=(42, 43))
        self.assertIsNone(first.registry[42]["last_seen"])
        self.assertEqual(first.registry[42]["last"], {"market": 100, "min": 90, "house": HOUSE, "date": "2026-12-14"})
        # A later run, months on: the index, the snapshot and the history no
        # longer have item 42.
        m = make({43: "Runecloth"}, now=(43,), registry=again(first), updated="2027-04-01T08:00:00Z")
        self.assertIn(42, m.published)
        self.assertEqual(m.slugs[42], "arcane-crystal")
        self.assertEqual(m.items[42]["name"], "Arcane Crystal")
        self.assertFalse(m.on_sale(42))
        self.assertEqual(m.gone_since(42), "2026-12-14")
        self.assertEqual(m.lastmod(42), "2026-12-14")
        self.assertEqual(m.registry[42]["last"]["market"], 100)
        self.assertIsNone(m.stats(HOUSE, 42))
        # The run after that keeps it the same.
        m2 = make({43: "Runecloth"}, now=(43,), registry=again(m), updated="2027-04-02T08:00:00Z")
        self.assertEqual(m2.registry[42], m.registry[42])

    def test_last_seen_follows_the_listings(self):
        first = make({8: "Silk Cloth"}, now=(8,), history={8: [0, 1, 2]})
        self.assertIsNone(first.registry[8]["last_seen"])
        self.assertEqual(first.registry[8]["first"], "2026-12-12")
        # Off sale now, last listed on the 13th: a past price, said to be one.
        m = make({8: "Silk Cloth"}, history={8: [0, 1]}, registry=again(first))
        self.assertEqual(m.registry[8]["last_seen"], "2026-12-14")  # the snapshot earlier today
        s = m.stats(HOUSE, 8)
        self.assertFalse(s["now"])
        self.assertEqual(s["seen"], 1)
        self.assertIsNone(s["change7"])
        # Back on sale: the same address.
        m2 = make({8: "Silk Cloth"}, now=(8,), history={8: [0, 1, 2]}, registry=again(m))
        self.assertIsNone(m2.registry[8]["last_seen"])
        self.assertEqual(m2.slugs[8], "silk-cloth")
        self.assertEqual(m2.registry[8]["first"], "2026-12-12")

    def test_an_unlisted_item_is_not_registered(self):
        # Named but not on sale in the last 30 days and never published.
        m = make({1: "Rare Thing", 2: "Common Thing"}, now=(2,))
        self.assertNotIn(1, m.slugs)

    def test_a_registry_seeded_from_the_live_pages_keeps_them(self):
        # Live before the registry: item 200 at "foo" (item 100 had no name
        # then, so no page). The new data names item 100 too.
        live = [[200, "Foo", "foo", 1, ""], [7, "Linen Cloth", "linen-cloth", 1, ""]]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "slugs.json.gz")
            market.write_registry(path, market.registry_from_search(live, "2026-12-14"))
            seeded = market.read_registry(path)
        m = make({100: "Foo", 200: "Foo", 7: "Linen Cloth"}, now=(100, 200, 7), registry=seeded)
        self.assertEqual(m.slugs, {200: "foo", 7: "linen-cloth", 100: "foo-100"})
        self.assertEqual(old_rule(m)[100], "foo")  # what a fresh start would have done

    def test_the_registry_reads_back_and_refuses_damage(self):
        m = make({1: "A", 2: "B"}, now=(1, 2))
        self.assertEqual(again(m), m.registry)
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "slugs.json.gz")
            self.assertIsNone(market.read_registry(path))
            for doc in ({"version": 2, "items": {}},
                        {"version": 1, "items": {"1": {"slug": "a", "first": "2026-12-14"}, "2": {"slug": "a", "first": "2026-12-14"}}},
                        {"version": 1, "items": {"1": {"slug": "Not A Slug", "first": "2026-12-14"}}},
                        {"version": 1, "items": {"1": {"slug": "a", "first": "yesterday"}}}):
                with open(path, "wb") as f:
                    f.write(gzip.compress(json.dumps(doc).encode()))
                with self.assertRaises(market.DataError):
                    market.read_registry(path)


class Build(unittest.TestCase):
    """The fixture built with a registry that has an item no longer on sale."""

    def test_a_retired_item_is_built_and_checked_but_not_indexed_with_nothing_linking_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            reg = os.path.join(tmp, "slugs.json.gz")
            doc = {"version": 1, "items": {"13452": {
                "slug": "elixir-of-the-mongoose", "name": "Elixir of the Mongoose", "quality": 1, "first": "2026-09-01", "last_seen": "2026-10-20",
                "last": {"market": 25000, "min": 23000, "house": HOUSE, "date": "2026-10-20"}}}}
            with open(reg, "wb") as f:
                f.write(gzip.compress(json.dumps(doc).encode()))
            dist = os.path.join(tmp, "dist")
            env = dict(os.environ, MARKET_DATA=FIXTURE, SLUG_REGISTRY=reg, SITE_DIST=dist)
            subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
            subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=env, check=True, capture_output=True)
            with open(os.path.join(dist, "items", "elixir-of-the-mongoose", "index.html"), encoding="utf-8") as f:
                page = f.read()
            self.assertIn("Elixir of the Mongoose has not been on sale at any WoW Forever auction house since 20 October 2026", page)
            self.assertIn("<title>Elixir of the Mongoose Price · WoW Forever Auction House</title>", page)
            # No recipe, drop or merchant links it and it is not on sale:
            # the page stays at its address for visitors, out of the index.
            self.assertIn('<meta name="robots" content="noindex, follow">', page)
            self.assertNotIn('rel="canonical"', page)
            with open(os.path.join(dist, "sitemap-items.xml"), encoding="utf-8") as f:
                sitemap = f.read()
            self.assertNotIn("items/elixir-of-the-mongoose/", sitemap)
            self.assertIn("<loc>https://azerothcapital.com/items/linen-cloth/</loc>", sitemap)
            # The registry written back: the retired item kept, the fixture's
            # items added with the slugs of the old rule.
            out = market.read_registry(reg)
            self.assertEqual(out[13452]["slug"], "elixir-of-the-mongoose")
            self.assertEqual(out[2589]["slug"], "linen-cloth")
            self.assertEqual(out[2589000]["slug"], "linen-cloth-2589000")
            with open(os.path.join(dist, "prices", "slugs.json"), encoding="utf-8") as f:
                self.assertEqual(json.load(f)["items"]["13452"]["slug"], "elixir-of-the-mongoose")


if __name__ == "__main__":
    unittest.main(verbosity=1)
