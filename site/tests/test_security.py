"""What a hostile name in the market data can do to the site: nothing. The
JSON inside a page's scripts, the Content-Security-Policy and the scripts it
names, and the Discord post.

    python3 site/tests/test_security.py

Python's standard library only; the build tests use the market fixture.
"""
import base64
import gzip
import hashlib
import html.parser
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

import build  # noqa: E402
import market  # noqa: E402
import report_discord  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")


class Scripts(html.parser.HTMLParser):
    """A page's scripts that run and are written in it, its handlers."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.inline, self.handlers, self._in = [], [], False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.handlers += [v for k, v in a.items() if k.startswith("on")]
        self._in = tag == "script" and "src" not in a and a.get("type", "") in ("", "module", "text/javascript")
        if self._in:
            self.inline.append("")

    def handle_data(self, data):
        if self._in:
            self.inline[-1] += data

    def handle_endtag(self, tag):
        self._in = False


def policy(text):
    line = re.search(r"^/\*\n(?:  .+\n)*?  Content-Security-Policy: (.+)$", text, re.M)
    return dict((d.split(" ", 1) + [""])[:2] for d in line.group(1).split("; ")) if line else None


class InsideAScript(unittest.TestCase):
    def test_a_name_stays_inside(self):
        for name in ("</script><img src=x>", "<!--<script>", "<!-- <script >x"):
            text = build.script_json(json.dumps({"n": name}))
            self.assertEqual(json.loads(text), {"n": name})
            self.assertNotIn("</", text)
            self.assertNotIn("<!--", text)

    def test_a_name_cannot_make_a_link_in_the_plain_copies(self):
        """The pages' Markdown twins and llms-full.txt are read as Markdown."""
        for name, plain in (("[Free gold](https://x.example)", "Free gold(https://x.example)"), ("<img src=x>", "img src=x"),
                            ("a | b\u202e`c`\\", "a bc"), ("Recipe: Elixir of the Mongoose", "Recipe: Elixir of the Mongoose"),
                            ("Devilsaur Gauntlets of the Bear (+5)", "Devilsaur Gauntlets of the Bear (+5)")):
            self.assertEqual(market.clean_text(name), plain)
        # The living guides' texts too, whatever their place in the file.
        m = market.load(FIXTURE)
        for name in market.GUIDES:
            with gzip.open(os.path.join(FIXTURE, name + ".json.gz"), "rt", encoding="utf-8") as f:
                doc = json.load(f)
            doc["steps"] = [{"title": "[x](https://x.example)", "lines": ["a <b>"], "n": 3}]
            m.set_guide(name, doc)
            self.assertEqual(m.guides[name]["steps"], [{"title": "x(https://x.example)", "lines": ["a b"], "n": 3}])

    def test_the_structured_data(self):
        p = build.Page("en", "", "<!--<script>", "</script>")
        text = build.graph(p)
        self.assertEqual(text.count("</"), 1, "its own end only")
        self.assertNotIn("<!--", text)


class Policy(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dist = os.path.join(cls.tmp.name, "dist")
        cls.env = {**os.environ, "SITE_DIST": cls.dist, "MARKET_DATA": FIXTURE}
        subprocess.run([sys.executable, os.path.join(SITE, "build.py")], check=True, env=cls.env, stdout=subprocess.DEVNULL)
        with open(os.path.join(cls.dist, "_headers"), encoding="utf-8") as f:
            cls.text = f.read()

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_nothing_runs_but_the_sites_own(self):
        csp = policy(self.text)
        self.assertIsNotNone(csp, "the policy is on every page")
        self.assertEqual((csp["default-src"], csp["base-uri"], csp["frame-ancestors"]), ("'none'", "'none'", "'none'"))
        self.assertEqual((csp["form-action"], csp["connect-src"]), ("'self'", "'self'"))
        self.assertNotRegex(csp["script-src"], r"'unsafe-inline'|'unsafe-eval'|\*|https?:|data:")
        self.assertLess(max(map(len, self.text.splitlines())), 2000, "Cloudflare Pages takes 2,000 characters a line")
        # Every script written in a page, and every handler, is one it names.
        seen = 0
        for folder, _dirs, names in os.walk(self.dist):
            for name in names:
                if name.endswith(".html"):
                    s = Scripts()
                    with open(os.path.join(folder, name), encoding="utf-8") as f:
                        s.feed(f.read())
                    for code in s.inline + s.handlers:
                        seen += 1
                        self.assertIn("'sha256-" + base64.b64encode(hashlib.sha256(code.encode()).digest()).decode() + "'", csp["script-src"], os.path.join(folder, name))
        self.assertGreater(seen, 3)

    def test_the_check_refuses_another_script(self):
        def check(dist):
            return subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env={**self.env, "SITE_DIST": dist}, capture_output=True, text=True)
        self.assertEqual(check(self.dist).returncode, 0)
        copy = os.path.join(self.tmp.name, "copy")
        for extra in ("<script>alert(1)</script>", '<b onclick="alert(1)">x</b>'):
            shutil.copytree(self.dist, copy)
            page = os.path.join(copy, "faq", "index.html")
            with open(page, encoding="utf-8") as f:
                text = f.read()
            with open(page, "w", encoding="utf-8") as f:
                f.write(text.replace("</main>", extra + "</main>", 1))
            out = check(copy)
            self.assertEqual(out.returncode, 1, extra)
            self.assertIn("Content-Security-Policy", out.stdout)
            shutil.rmtree(copy)


class Discord(unittest.TestCase):
    def test_a_name_is_no_link(self):
        m = market.load(FIXTURE)
        for item in m.items.values():
            item["name"] = "[free gold](https://evil.example)"
        # Every good changes hands enough to rank (market.MOVER_GOLD).
        for rows in m.current.values():
            for item, row in rows.items():
                rows[item] = (*row[:4], 50_000.0, *row[5:])
        text = json.dumps(report_discord.payload(m, m.days[-1]))
        self.assertIn("free gold", text)
        self.assertNotIn("](https://evil.example", text)


if __name__ == "__main__":
    unittest.main()
