"""What search engines and language models read: the guides' Markdown
(tables, heading ids, the answer under the title), the structured data (one
addon entity, the app apart, Article, Dataset, ItemPage with its date), the
titles' length, the pages that answer a search (/professions/, the prices by
category), the item pages' answers and questions, the thin pages kept out of
the index, llms.txt, the headers of the Markdown twins and IndexNow.

    python3 site/tests/test_search.py

Python's standard library only; the build tests use the market fixture.
"""
import html
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
sys.path.insert(0, SITE)

import build  # noqa: E402
import indexnow  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "market")
URL = "https://azerothcapital.com/"
# Kinds the site may use; never Product, ratings or HowTo.
TYPES = {"Organization", "WebSite", "WebPage", "ItemPage", "CollectionPage", "BreadcrumbList", "ListItem", "SoftwareApplication", "Offer",
         "VideoObject", "Article", "FAQPage", "Question", "Answer", "ItemList", "Dataset", "DataDownload", "VideoGame", "Thing", "ImageObject"}


class Markdown(unittest.TestCase):
    def test_a_table(self):
        out = build.markdown("| Method | Pays |\n|---|---:|\n| **Gathering** | 3s |\n| Farming \\| creatures | 2s |", "../")
        self.assertIn('<table class="guide-table">', out)
        self.assertIn('<th scope="col">Method</th>', out)
        self.assertIn('<th scope="row"><strong>Gathering</strong></th>', out)
        self.assertIn('<td style="text-align:right">3s</td>', out)
        self.assertIn("Farming | creatures", out)

    def test_heading_ids_once_each_and_without_accents(self):
        out = build.markdown("## Perché?\n\ntext\n\n## Perché?\n\n### A [link](/x/)", anchors=True)
        self.assertIn('<h2 id="perche">', out)
        self.assertIn('<h2 id="perche-2">', out)
        self.assertIn('<h3 id="a-link">', out)

    def test_live_lines(self):
        out = build.markdown("text\n\n<!-- live:x -->\n\nmore", live={"x": "<p>LIVE</p>"})
        self.assertIn("<p>LIVE</p>", out)
        self.assertEqual(build.markdown("<!-- live:none -->"), "")

    def test_the_lead_is_the_first_paragraph(self):
        lead, rest = build.split_lead("The answer,\nin two lines.\n\n## Next\n\nbody")
        self.assertEqual(lead, "The answer, in two lines.")
        self.assertTrue(rest.startswith("## Next"))
        self.assertEqual(build.split_lead("- a list\n\ntext")[0], "")


class IndexNow(unittest.TestCase):
    def test_what_changed(self):
        before = {URL + "a/": "2026-12-19", URL + "b/": "2026-12-19", URL: ""}
        after = {URL + "a/": "2026-12-19", URL + "b/": "2026-12-20", URL: "", URL + "new/": ""}
        self.assertEqual(indexnow.changed(before, after), [URL + "b/", URL + "new/"])

    def test_the_sitemaps_through_an_index(self):
        files = {
            URL + "sitemap.xml": f'<sitemapindex><sitemap><loc>{URL}sitemap-pages.xml</loc></sitemap><sitemap><loc>{URL}sitemap-items.xml</loc></sitemap></sitemapindex>',
            URL + "sitemap-pages.xml": f"<urlset><url><loc>{URL}</loc></url><url><loc>{URL}guides/x/</loc><lastmod>2026-12-19</lastmod></url></urlset>",
            URL + "sitemap-items.xml": f"<urlset><url><loc>{URL}items/y/</loc><lastmod>2026-12-20</lastmod></url></urlset>",
        }
        got = indexnow.read_sitemaps(files.__getitem__, URL)
        self.assertEqual(got, {URL: "", URL + "guides/x/": "2026-12-19", URL + "items/y/": "2026-12-20"})

    def test_no_snapshot_sends_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            before = os.path.join(tmp, "before.json")
            with open(before, "w") as f:
                json.dump(None, f)
            self.assertEqual(indexnow.main(["ping", "--before", before, "--dist", tmp, "--site", URL, "--dry-run"]), 0)

    def test_the_key_is_build_pys(self):
        self.assertEqual(indexnow.key(), build.INDEXNOW_KEY)
        self.assertRegex(build.INDEXNOW_KEY, r"^[0-9a-f]{32}$")


def read(dist, rel):
    with open(os.path.join(dist, rel), encoding="utf-8") as f:
        return f.read()


def graph(page):
    nodes = []
    for block in re.findall(r'<script type="application/ld\+json">(.*?)</script>', page, re.S):
        nodes += json.loads(block)["@graph"]
    return nodes


def of_type(page, kind):
    return [n for n in graph(page) if n["@type"] == kind]


class Trailer(unittest.TestCase):
    """A cut that shows a version's new things waits for that version."""

    def serve(self, version):
        with mock.patch.object(build, "version", lambda: version), mock.patch.dict(os.environ):
            os.environ.pop("SITE_PREVIEW", None)
            return [os.path.basename(build.video_file(f"promo-{n}.mp4")) for n in ("en", "it", "vertical-en", "vertical-it")], build.video_words("en")[0], build.video_ld("it")

    def test_before_and_after_the_release(self):
        files, title, ld = self.serve("0.25.0")
        self.assertEqual(files, ["promo-en.mp4", "promo-it.mp4", "promo-vertical-en.mp4", "promo-vertical-it.mp4"])
        self.assertIn("45 seconds", title)
        self.assertEqual(ld["duration"], "PT44S")
        files, title, ld = self.serve("0.26.0")
        self.assertEqual(files, ["trailer-en.mp4", "trailer-it.mp4", "trailer-vertical-en.mp4", "trailer-vertical-it.mp4"])
        self.assertIn("48 seconds", title)
        self.assertEqual((ld["duration"], ld["name"]), ("PT48S", "L'addon e l'app in 48 secondi"))
        self.assertTrue(ld["contentUrl"].endswith("/assets/video/promo-it.mp4"))


class Built(unittest.TestCase):
    """The fixture built once."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dist = os.path.join(cls.tmp.name, "dist")
        # (SITE_PREVIEW: the pages waiting for a release too, before it is out.)
        env = dict(os.environ, MARKET_DATA=FIXTURE, SITE_DIST=cls.dist, SITE_PREVIEW="1")
        env.pop("SITE_URL", None)
        subprocess.run([sys.executable, os.path.join(SITE, "build.py")], env=env, check=True, capture_output=True)
        subprocess.run([sys.executable, os.path.join(SITE, "check.py")], env=env, check=True, capture_output=True)
        cls.pages = {}
        for folder, _dirs, files in os.walk(cls.dist):
            for name in files:
                if name.endswith(".html"):
                    full = os.path.join(folder, name)
                    cls.pages[os.path.relpath(full, cls.dist).replace(os.sep, "/")] = read(cls.dist, full)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_every_structured_data_block_parses_and_uses_known_types(self):
        for rel, page in self.pages.items():
            for node in graph(page):
                self.assertIn("@type", node, rel)
                self.assertIn(node["@type"], TYPES, f"{rel}: {node['@type']}")
            self.assertNotIn("aggregateRating", page, rel)
            self.assertNotIn('"Product"', page, rel)

    def test_one_addon_entity_and_the_app_apart(self):
        addon = of_type(self.pages["addon/index.html"], "SoftwareApplication")
        self.assertEqual(len(addon), 1)
        a = addon[0]
        self.assertEqual(a["@id"], URL + "#addon")
        self.assertEqual(a["operatingSystem"], "World of Warcraft: Forever")
        self.assertEqual(a["offers"]["price"], "0")
        self.assertEqual(a["installUrl"], build.CURSEFORGE)
        self.assertEqual(set(a["inLanguage"]), {"en", "de", "fr", "es", "it"})
        self.assertTrue(a["softwareVersion"])
        for rel in ("index.html", "download/index.html", "it/addon/index.html"):
            self.assertIn(URL + "#addon", [n["@id"] for n in of_type(self.pages[rel], "SoftwareApplication")], rel)
        app = of_type(self.pages["app/index.html"], "SoftwareApplication")
        self.assertEqual([n["@id"] for n in app], [URL + "#app"])
        self.assertIn("macOS", app[0]["operatingSystem"])
        org = of_type(self.pages["index.html"], "Organization")[0]
        self.assertTrue(org["description"].startswith("Azeroth Capital is a free addon for World of Warcraft: Forever"))

    def test_guides_are_articles_with_dates_and_their_answer_first(self):
        page = self.pages["guides/how-to-make-gold-in-wow-forever/index.html"]
        art = of_type(page, "Article")[0]
        self.assertEqual(art["author"], {"@id": URL + "#organization"})
        self.assertEqual(art["publisher"], {"@id": URL + "#organization"})
        self.assertTrue(art["datePublished"] and art["dateModified"])
        self.assertEqual(art["about"]["@type"], "VideoGame")
        lead = re.search(r"</h1>\s*<p class=\"lead\">(.*?)</p>", page, re.S).group(1)
        self.assertTrue(lead.startswith("To make gold in WoW Forever"))
        self.assertIn('<table class="guide-table">', page)
        self.assertIn('class="guide-toc"', page)
        self.assertIn('<h2 id="what-is-the-best-way-to-make-gold-in-wow-forever">', page)

    def test_titles_fit_in_a_search_result(self):
        # Pages whose titles are written elsewhere (content.py's pages).
        others = {"enchanting/index.html", "it/enchanting/index.html"}
        for rel, page in self.pages.items():
            if 'content="noindex' in page or rel in others:
                continue
            title = html.unescape(re.search(r"<title>(.*?)</title>", page).group(1))
            self.assertLessEqual(len(title), 60, f"{rel}: {title}")
        self.assertNotIn("· Azeroth Capital", self.pages["guides/bait-listings/index.html"].split("</title>")[0])

    def test_the_best_professions_page(self):
        for rel in ("professions/index.html", "it/professions/index.html"):
            page = self.pages[rel]
            self.assertIn('hreflang="it"', page)
            self.assertIn("UTC", re.search(r'<p class="lead">(.*?)</p>', page).group(1))
            self.assertIn('class="houses prof-hub"', page)
        self.assertNotIn("/professions/ ", read(self.dist, "_redirects"))
        self.assertIn(f"<loc>{URL}professions/</loc>", read(self.dist, "sitemap-pages.xml"))
        self.assertIn(f"<loc>{URL}it/professions/</loc>", read(self.dist, "sitemap-pages.xml"))

    def test_the_crafters_page(self):
        for home, rel, link in (("index.html", "crafters/index.html", "crafters/"), ("it/index.html", "it/crafters/index.html", "../it/crafters/")):
            page = self.pages[rel]
            self.assertEqual(len(of_type(page, "FAQPage")[0]["mainEntity"]), 7, rel)
            self.assertIn("/ac network on", page)
            self.assertIn('hreflang="x-default"', page)
            for where in (self.pages[home], page):
                # The drawing: the question, five players, the two who can make it.
                net = re.search(r'<figure class="net".*?</figure>', where, re.S).group(0)
                self.assertEqual((net.count("<li class="), net.count('<li class="yes"'), net.count('pathLength="1" d="M')), (5, 2, 7), rel)
            self.assertIn('id="network"', self.pages[home])
            self.assertIn(f'href="{link}"', self.pages[home])
        for rel in ("enchanting/index.html", "it/enchanting/index.html"):
            # Untrue since the network is there.
            self.assertNotIn("no hidden network", self.pages[rel])
            self.assertNotIn("nessuna rete nascosta", self.pages[rel])
        self.assertIn(f"<loc>{URL}crafters/</loc>", read(self.dist, "sitemap-pages.xml"))
        self.assertIn(f"{URL}crafters/index.html.md", read(self.dist, "llms.txt"))

    def test_prices_by_category(self):
        page = self.pages["prices/herbs/index.html"]
        self.assertEqual(of_type(page, "CollectionPage")[0]["dateModified"], "2026-12-14T08:00:00Z")
        names = [x["name"] for x in of_type(page, "ItemList")[0]["itemListElement"]]
        self.assertIn("Peacebloom", names)
        self.assertNotIn("Linen Cloth", names)
        self.assertIn("Fiorpace", self.pages["it/prices/herbs/index.html"])
        self.assertIn(f"<loc>{URL}prices/herbs/</loc>", read(self.dist, "sitemap-pages.xml"))
        self.assertIn('href="../prices/herbs/"', self.pages["prices/index.html"])

    def test_the_price_hub_is_a_dataset(self):
        ds = of_type(self.pages["prices/index.html"], "Dataset")[0]
        self.assertIn("develop.battle.net", ds["isBasedOn"])
        self.assertEqual(ds["dateModified"], "2026-12-14T08:00:00Z")
        self.assertEqual(ds["distribution"][0]["contentUrl"], URL + "prices/data.json")
        self.assertIn("every hour", ds["description"])

    def test_an_item_page_answers(self):
        page = self.pages["items/dreamfoil/index.html"]
        lead = html.unescape(re.search(r'<p class="lead" id="ip-answer">(.*?)</p>', page).group(1))
        self.assertTrue(lead.startswith("Dreamfoil sells for about"))
        self.assertIn("WoW Forever auction house", lead)
        self.assertIn("UTC on 14 December 2026", lead)
        self.assertIn("How much is Dreamfoil worth in WoW Forever?", page)
        self.assertIn("It is gathered with Herbalism.", page)
        self.assertIn('href="../../addon/">the free auction house addon for WoW Forever</a>', page)
        self.assertIn('href="../../prices/herbs/"', page)
        item = of_type(page, "ItemPage")[0]
        self.assertEqual(item["dateModified"], "2026-12-14T08:00:00Z")
        self.assertEqual(item["about"], {"@type": "Thing", "name": "Dreamfoil"})

    def test_an_item_page_says_which_quests_ask_for_it(self):
        page = self.pages["items/runecloth/index.html"]
        block = re.search(r'<section class="section tight" id="quests">(.*?)</section>', page, re.S).group(1)
        self.assertIn("Quests that ask for it", block)
        self.assertRegex(block, r"from level \d+")
        self.assertIn("not how many players do it", block)
        self.assertRegex(page, r"\d+ quests ask for it, such as ")
        self.assertNotIn('id="quests"', self.pages["items/dreamfoil/index.html"])

    def test_thin_pages_are_kept_out_of_the_index(self):
        page = self.pages["items/linen-cloth-2589000/index.html"]
        self.assertIn('<meta name="robots" content="noindex, follow">', page)
        self.assertNotIn("items/linen-cloth-2589000/", read(self.dist, "sitemap-items.xml"))
        noindex_dungeons = [rel for rel, p in self.pages.items() if rel.startswith("dungeons/") and 'content="noindex' in p]
        for rel in noindex_dungeons:
            self.assertNotIn(rel[:-len("index.html")], read(self.dist, "sitemap-pages.xml"))
        for rel, page in self.pages.items():
            desc = html.unescape(re.search(r'<meta name="description" content="([^"]*)"', page).group(1)) if 'name="description"' in page else ""
            self.assertNotRegex(desc, r"(?<![\dgs] )\b0c\b", rel)

    def test_llms_txt(self):
        text = read(self.dist, "llms.txt")
        self.assertIn("> Azeroth Capital is a free addon for World of Warcraft: Forever that shows the move that makes your character the most gold right now.", text)
        self.assertIn("the addon in English, German, French, Spanish and Italian", text)
        self.assertNotIn("Languages: English and Italian", text)
        self.assertNotIn("(0.12)", text)
        self.assertIn("## Short answers", text)
        for q in ("best gold-making addon", "1 to 300", "auction house prices", "Auctionator", "free", "safe"):
            self.assertIn(q, text.split("## Short answers")[1].split("## Pages")[0])
        self.assertIn(f"{URL}professions/", text)

    def test_markdown_twins_point_to_their_page(self):
        headers = read(self.dist, "_headers")
        self.assertIn('/:a/:b/index.html.md\n  Content-Type: text/markdown; charset=utf-8\n  Link: <https://azerothcapital.com/:a/:b/>; rel="canonical"', headers)
        self.assertIn("/llms-full.txt\n  Content-Type: text/plain; charset=utf-8\n  X-Robots-Tag: noindex", headers)
        self.assertLessEqual(len(re.findall(r"^\S", headers, re.M)), 100, "Cloudflare Pages takes 100 rules")
        self.assertEqual(read(self.dist, build.INDEXNOW_KEY + ".txt").strip(), build.INDEXNOW_KEY)

    def test_the_new_guides(self):
        auc = self.pages["guides/auctionator-wow-forever/index.html"]
        self.assertIn("0.16.3", auc)
        # What is not released yet is not described.
        self.assertNotIn("Buy today", auc)
        tsm = self.pages["guides/tsm-wow-forever/index.html"]
        self.assertIn("4.15", tsm)
        self.assertIn('<table class="guide-table">', self.pages["guides/first-100-gold/index.html"])
        for rel in ("it/guides/auctionator-wow-forever/index.html", "it/guides/tsm-wow-forever/index.html", "it/guides/first-100-gold/index.html"):
            self.assertIn(rel, self.pages)
        hub = self.pages["guides/index.html"]
        for slug in ("auctionator-wow-forever", "tsm-wow-forever", "first-100-gold"):
            self.assertIn(f'href="../guides/{slug}/"', hub)
        self.assertIn('href="../professions/"', hub)

    def test_the_leveling_guide_leaves_the_query_to_the_live_page(self):
        guide = self.pages["guides/profession-leveling/index.html"]
        live = self.pages["professions/leveling/index.html"]
        self.assertNotIn("1-300", re.search(r"<title>(.*?)</title>", guide).group(1))
        self.assertIn("Profession Leveling 1-300", re.search(r"<title>(.*?)</title>", live).group(1))
        self.assertIn('href="../../professions/first-aid/leveling/"', guide)

    def test_no_name_that_must_not_appear(self):
        for folder, _dirs, files in os.walk(self.dist):
            for name in files:
                if name.endswith((".html", ".md", ".txt", ".xml", ".json")):
                    text = read(self.dist, os.path.join(folder, name)).lower()
                    for word in ("foreverbase", "wowfah"):
                        self.assertNotIn(word, text, os.path.join(folder, name))


if __name__ == "__main__":
    unittest.main(verbosity=1)
