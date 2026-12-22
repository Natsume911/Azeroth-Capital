"""How old the hourly market data is (freshness.py): the limits the price
pages and the website's watchdog use, the collector's time read from its
file, the workflow step's outputs, and every built page that shows the
collection's time giving it to the script with those limits.

    python3 site/tests/test_freshness.py

Python's standard library only; the build test uses the market fixture.
"""
import contextlib
import datetime
import gzip
import io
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

import freshness  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")
UTC = datetime.timezone.utc
COLLECTED = "2026-12-14T08:00:00Z"
T0 = datetime.datetime(2026, 12, 14, 8, 0, tzinfo=UTC)


def at(**delta):
    return T0 + datetime.timedelta(**delta)


def write_gz(path, doc):
    with open(path, "wb") as f:
        f.write(gzip.compress(json.dumps(doc).encode()))


class Times(unittest.TestCase):
    def test_utc_and_offsets(self):
        self.assertEqual(freshness.parse_time(COLLECTED), T0)
        self.assertEqual(freshness.parse_time("2026-12-14T09:00:00+01:00"), T0)
        self.assertEqual(freshness.parse_time("2026-12-14T08:00Z"), T0)

    def test_what_is_not_a_time(self):
        for value in (None, "", 1765699200, "2026-12-14", "2026-12-14T08:00:00", "yesterday", " 2026-12-14T08:00:00Z", "2026-12-14T08:00:00Z\n"):
            self.assertIsNone(freshness.parse_time(value), value)

    def test_age(self):
        self.assertEqual(freshness.age_seconds(COLLECTED, at(minutes=12)), 720)
        self.assertEqual(freshness.age_seconds(COLLECTED, at(minutes=-5)), 0, "a clock a little ahead: no time to come")
        self.assertIsNone(freshness.age_seconds("garbage", T0))


class States(unittest.TestCase):
    def test_limits(self):
        self.assertEqual((freshness.LATE_AFTER, freshness.STALE_AFTER, freshness.ALERT_AFTER), (7200, 21600, 10800))

    def test_pages(self):
        cases = [(0, "fresh"), (12 * 60, "fresh"), (2 * 3600, "fresh"), (2 * 3600 + 1, "late"),
                 (6 * 3600, "late"), (6 * 3600 + 1, "stale"), (3 * 86400, "stale"), (None, "unknown")]
        for age, want in cases:
            self.assertEqual(freshness.state(age), want, age)

    def test_other_limits(self):
        self.assertEqual(freshness.state(3 * 3600 + 1, late=freshness.ALERT_AFTER), "late")
        self.assertEqual(freshness.state(3 * 3600, late=freshness.ALERT_AFTER), "fresh")


class File(unittest.TestCase):
    def test_the_fixture(self):
        self.assertEqual(freshness.read_updated(os.path.join(FIXTURE, "current.json.gz")), COLLECTED)

    def test_plain_json_missing_broken_or_without_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            plain = os.path.join(tmp, "current.json")
            with open(plain, "w", encoding="utf-8") as f:
                json.dump({"updated": COLLECTED, "houses": {}}, f)
            self.assertEqual(freshness.read_updated(plain), COLLECTED)
            self.assertIsNone(freshness.read_updated(os.path.join(tmp, "missing.json.gz")))
            broken = os.path.join(tmp, "broken.json.gz")
            with open(broken, "wb") as f:
                f.write(b"not gzip")
            self.assertIsNone(freshness.read_updated(broken))
            for doc in ({"houses": {}}, {"updated": "soon"}, ["2026-12-14T08:00:00Z"]):
                path = os.path.join(tmp, "x.json.gz")
                write_gz(path, doc)
                self.assertIsNone(freshness.read_updated(path), doc)

    def test_verdict(self):
        path = os.path.join(FIXTURE, "current.json.gz")
        self.assertEqual(freshness.verdict(path, at(minutes=50)), {"collection": "on-time", "hours": "0", "updated": COLLECTED})
        self.assertEqual(freshness.verdict(path, at(hours=3)), {"collection": "on-time", "hours": "3", "updated": COLLECTED})
        self.assertEqual(freshness.verdict(path, at(hours=3, seconds=1)), {"collection": "late", "hours": "3", "updated": COLLECTED})
        self.assertEqual(freshness.verdict(path, at(hours=26, minutes=59)), {"collection": "late", "hours": "26", "updated": COLLECTED})
        self.assertEqual(freshness.verdict(path + ".missing", T0), {"collection": "unknown", "hours": "", "updated": ""})


class Step(unittest.TestCase):
    """The workflow step: `freshness.py <file> --github`."""

    def run_step(self, path, now):
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "output")
            old = os.environ.get("GITHUB_OUTPUT")
            os.environ["GITHUB_OUTPUT"] = out
            try:
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    code = freshness.main([path, "--github", "--now", now])
            finally:
                if old is None:
                    del os.environ["GITHUB_OUTPUT"]
                else:
                    os.environ["GITHUB_OUTPUT"] = old
            with open(out, encoding="utf-8") as f:
                outputs = dict(line.split("=", 1) for line in f.read().splitlines())
            return code, buf.getvalue(), outputs

    def test_late(self):
        code, printed, outputs = self.run_step(os.path.join(FIXTURE, "current.json.gz"), "2026-12-14T13:30:00Z")
        self.assertEqual(code, 0)
        self.assertEqual(outputs, {"collection": "late", "hours": "5", "updated": COLLECTED})
        self.assertTrue(printed.startswith("::warning::The hourly price collection is late: the last one was 5 hours ago"), printed)

    def test_on_time(self):
        code, printed, outputs = self.run_step(os.path.join(FIXTURE, "current.json.gz"), "2026-12-14T09:10:00+01:00")
        self.assertEqual(code, 0)
        self.assertEqual(outputs["collection"], "on-time")
        self.assertNotIn("::warning::", printed)

    def test_unknown_never_fails_the_build(self):
        code, printed, outputs = self.run_step(os.path.join(FIXTURE, "missing.json.gz"), "2026-12-14T13:30:00Z")
        self.assertEqual(code, 0)
        self.assertEqual(outputs, {"collection": "unknown", "hours": "", "updated": ""})
        self.assertTrue(printed.startswith("::notice::"), printed)

    def test_command_line(self):
        r = subprocess.run([sys.executable, os.path.join(SITE, "freshness.py"), os.path.join(FIXTURE, "current.json.gz"), "--now", "2026-12-15T08:00:00Z"],
                           capture_output=True, text=True, check=True, env={k: v for k, v in os.environ.items() if k != "GITHUB_OUTPUT"})
        self.assertIn("late: the last one was 24 hours ago", r.stdout)


class Build(unittest.TestCase):
    """Every page built from the fixture (with a retired item) that shows
    when the prices were collected gives market.js the time and the limits."""

    def test_every_collection_time_reaches_the_script(self):
        with tempfile.TemporaryDirectory() as tmp:
            reg = os.path.join(tmp, "slugs.json.gz")
            write_gz(reg, {"version": 1, "items": {"13452": {
                "slug": "elixir-of-the-mongoose", "name": "Elixir of the Mongoose", "quality": 1, "first": "2026-09-01", "last_seen": "2026-10-20",
                "last": {"market": 25000, "min": 23000, "house": "eu-normal-alliance", "date": "2026-10-20"}}}})
            dist = os.path.join(tmp, "dist")
            env = dict(os.environ, MARKET_DATA=FIXTURE, SLUG_REGISTRY=reg, SITE_DIST=dist)
            subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
            seen = set()
            for folder, _dirs, files in os.walk(dist):
                if "index.html" not in files:
                    continue
                with open(os.path.join(folder, "index.html"), encoding="utf-8") as f:
                    page = f.read()
                lines = re.findall(r"<p class=\"(?:updated|hint)\"[^>]*>(?:Prices collected|Prezzi raccolti) [^<]*</p>", page)
                if not lines:
                    continue
                rel = os.path.relpath(folder, dist)
                seen.add(rel.split(os.sep)[0] if rel != "." else ".")
                for line in lines:
                    self.assertIn(f'data-collected="{COLLECTED}"', line, rel)
                cfg = re.search(r'<script type="application/json" id="ac-market">(.*?)</script>', page)
                self.assertIsNotNone(cfg, f"{rel}: the collection's time without the script")
                # The words are in the script the page names, by its language.
                src = re.search(r'<script src="([^"]*assets/build/market-[0-9a-f]+\.js)" defer></script>', page)
                self.assertIsNotNone(src, rel)
                with open(os.path.normpath(os.path.join(folder, src.group(1))), encoding="utf-8") as f:
                    shared = json.loads(re.match(r"var AC_MARKET = (.*);\n", f.readline()).group(1))
                fresh = shared["fresh"][json.loads(cfg.group(1).replace("<\\/", "</"))["lang"]]
                self.assertEqual((fresh["lateAfter"], fresh["staleAfter"]), (freshness.LATE_AFTER, freshness.STALE_AFTER), rel)
                self.assertIn("{when}", fresh["line"])
                self.assertIn("{ago}", fresh["line"])
                if rel.split(os.sep)[0] == "it":
                    self.assertIn("ora locale", fresh["line"], rel)
                else:
                    self.assertIn("your time", fresh["line"], rel)
            # The hub, the houses and the arbitrage page, the items (the
            # retired one too), the professions, both home pages.
            self.assertTrue({"prices", "markets", "items", "professions", ".", "it"} <= seen, seen)
            with open(os.path.join(dist, "items", "elixir-of-the-mongoose", "index.html"), encoding="utf-8") as f:
                self.assertIn('id="ac-market"', f.read())
            with open(os.path.join(dist, "markets", "blackwater-arbitrage", "index.html"), encoding="utf-8") as f:
                self.assertIn('id="ac-market"', f.read())


if __name__ == "__main__":
    unittest.main()
