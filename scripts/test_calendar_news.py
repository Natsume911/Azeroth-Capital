#!/usr/bin/env python3
"""Tests of calendar_news.py on saved pages of Blizzard's news
(fixtures/news, see its README): the Forever articles found and the others
left alone, dates and times read, nothing proposed twice, the calendar file
written as the app reads it.

  python3 scripts/test_calendar_news.py
"""

import datetime as dt
import importlib.util
import json
import os
import re
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
FIXTURES = os.path.join(ROOT, "fixtures", "news")
EVENTS = os.path.join(ROOT, "crates", "capital-engine", "data", "events.json")

# No bytecode cache left beside the scripts.
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("calendar_news", os.path.join(HERE, "calendar_news.py"))
news = importlib.util.module_from_spec(spec)
spec.loader.exec_module(news)

UTC = dt.timezone.utc
EMPTY = '{\n  "version": 1,\n  "updated": "2026-11-01",\n  "events": [\n  ]\n}\n'
SAMPLE = "/en-us/article/90000001/world-of-warcraft-forever-raids-go-live-december-9"


def page(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return f.read()


class Fetcher:
    """The saved articles, with the paths asked for."""

    def __init__(self):
        self.asked = []

    def __call__(self, path):
        self.asked.append(path)
        aid = news.ARTICLE_PATH.match(path).group(1)
        return page("article-%s.html" % aid)


def at(text):
    return dt.datetime.strptime(text, "%Y-%m-%dT%H:%M").replace(tzinfo=UTC)


class Feed(unittest.TestCase):
    def test_the_articles_and_which_are_about_forever(self):
        cards = news.parse_feed(page("feed.html"))
        self.assertEqual([c["id"] for c in cards], ["24315749", "24315281", "24320506", "90000001", "24316572", "24317679", "24317684", "24315283"])
        self.assertEqual({c["id"] for c in cards if news.is_forever(c)}, {"24315281", "90000001", "24320506", "24317684"})
        raids = next(c for c in cards if c["id"] == "24320506")
        self.assertEqual(raids["title"], "World of Warcraft: Forever Raids Now Live!")
        self.assertTrue(raids["description"].startswith("Barrow Deeps, Hyjal Summit"))
        bcca = next(c for c in cards if c["id"] == "24316572")
        self.assertFalse(news.is_forever(bcca), "Burning Crusade Classic is not Forever, though it announces a date")

    def test_a_page_laid_out_otherwise_still_gives_its_links(self):
        cards = news.parse_feed('<div><a href="/en-us/article/123/wow-forever-phase-2-arrives">x</a><a href="/en-us/article/123/wow-forever-phase-2-arrives">x</a><a href="/elsewhere">y</a></div>')
        self.assertEqual([(c["id"], c["title"]) for c in cards], [("123", "wow forever phase 2 arrives")])
        self.assertTrue(news.is_forever(cards[0]))


class Article(unittest.TestCase):
    def test_title_publication_and_text(self):
        a = news.parse_article(page("article-90000001.html"))
        self.assertEqual(a["title"], "World of Warcraft: Forever Raids Go Live December 9")
        self.assertEqual(a["published"], at("2026-12-02T18:00"))
        self.assertIn("Global Launch Date/Time: December 9 at 3:00 pm PST/23:00 GMT", a["blocks"])
        self.assertIn("Three raids open for level 60 adventurers next week: the Barrow Deeps, Hyjal Summit and Onyxia's Lair.", a["blocks"])
        bcca = news.parse_article(page("article-24316572.html"))
        self.assertEqual(bcca["published"], at("2026-12-03T18:00"))
        i = bcca["blocks"].index("When: January 19 (with weekly realm restarts)")
        self.assertEqual(bcca["under"][i], "Conquer Arena Season 4", "each block knows its heading")

    def test_sentences(self):
        self.assertEqual(news.sentences("Raids open on December 9. Bring potions! “Ready?” he asked."), ["Raids open on December 9.", "Bring potions!", "“Ready?” he asked."])


class Dates(unittest.TestCase):
    PUBLISHED = at("2026-12-02T18:00")

    def one(self, sentence, published=None):
        found = news.find_dates(sentence, published or self.PUBLISHED)
        self.assertEqual(len(found), 1, found)
        return found[0][0], found[0][1]

    def test_the_time_in_utc_wins(self):
        self.assertEqual(self.one("Global Launch Date/Time: December 9 at 3:00 pm PST/23:00 GMT"), (at("2026-12-09T23:00"), True))

    def test_pacific_and_european_times(self):
        self.assertEqual(self.one("Phase 2 begins June 3 at 10 a.m. PDT."), (at("2027-06-03T17:00"), True))
        self.assertEqual(self.one("The raids open December 9 at 3 pm PT."), (at("2026-12-09T23:00"), True))
        self.assertEqual(self.one("Servers open January 14 at 5:00 pm CET."), (at("2027-01-14T16:00"), True))
        self.assertEqual(self.one("It opens Dec. 30 at 11:00 pm PST."), (at("2026-12-31T07:00"), True), "the UTC day after")

    def test_a_date_without_a_time_is_at_three_pacific(self):
        self.assertEqual(self.one("The update arrives January 14."), (at("2027-01-14T23:00"), False), "winter: PST")
        self.assertEqual(self.one("The festival returns June 21."), (at("2027-06-21T22:00"), False), "summer: PDT")

    def test_the_year(self):
        self.assertEqual(self.one("Raids open Dec. 9, 2026.")[0], at("2026-12-09T23:00"))
        self.assertEqual(self.one("Raids open 9 December 2026.")[0], at("2026-12-09T23:00"), "day before month")
        self.assertEqual(self.one("It arrives January 14.")[0].year, 2027, "the next January after a December article")
        self.assertEqual(self.one("It arrived November 30.")[0].year, 2026, "a few days before publication: that year")

    def test_no_date(self):
        self.assertEqual(news.find_dates("It opens February 30.", self.PUBLISHED), [])
        self.assertEqual(news.find_dates("Raids reset Tuesdays at 7:00 am PST.", self.PUBLISHED), [])
        self.assertEqual(news.find_dates("Bring 40 players.", self.PUBLISHED), [])

    def test_pacific_summer_time(self):
        self.assertFalse(news.us_summer(dt.date(2027, 3, 13)))
        self.assertTrue(news.us_summer(dt.date(2027, 3, 14)), "second Sunday of March")
        self.assertTrue(news.us_summer(dt.date(2027, 11, 6)))
        self.assertFalse(news.us_summer(dt.date(2027, 11, 7)), "first Sunday of November")


class Kinds(unittest.TestCase):
    def test_words(self):
        self.assertEqual(news.kind_of("The Darkmoon Faire returns"), "faire")
        self.assertEqual(news.kind_of("Onyxia's Lair opens"), "raid")
        self.assertEqual(news.kind_of("Phase 2 arrives"), "patch")
        self.assertEqual(news.kind_of("the next content update"), "patch")
        self.assertEqual(news.kind_of("The Lunar Festival begins"), "holiday")
        self.assertIsNone(news.kind_of("Watch the podcast"))

    def test_titles(self):
        self.assertEqual(news.subject("World of Warcraft: Forever Raids Go Live December 9"), "Raids Go Live")
        self.assertEqual(news.subject("WoW: Forever – Phase 2 Arrives on January 14!"), "Phase 2 Arrives")
        self.assertEqual(news.italian("Raids Go Live"), "Aprono i raid")
        self.assertEqual(news.italian("Phase 2 Arrives"), "Fase 2")
        self.assertIsNone(news.italian("The Ashen Vault Opens Its Doors"), "not simple: left to the owner")


class Proposals(unittest.TestCase):
    TODAY = dt.date(2026, 12, 2)

    def run_once(self, events=EMPTY, seen=None, skip=(), today=None):
        fetch = Fetcher()
        proposals, newly_seen = news.propose(page("feed.html"), fetch, events, seen or {}, set(skip), today or self.TODAY)
        return proposals, newly_seen, fetch.asked

    def test_the_sample_page(self):
        proposals, newly_seen, asked = self.run_once()
        self.assertEqual(asked, ["/en-us/article/24320506/world-of-warcraft-forever-raids-now-live", SAMPLE, "/en-us/article/24317684/watch-the-wow-forever-podcast-get-ready-for-raiding"],
                         "only Forever articles are read, never the hotfixes, never another game's")
        self.assertEqual(newly_seen, ["24315281", "24320506", "24317684"], "read with nothing to propose: not read again")
        self.assertEqual(len(proposals), 1)
        p = proposals[0]
        self.assertEqual((p["article_id"], p["branch"]), ("90000001", "calendar/news-90000001"))
        raid, faire = p["events"]
        self.assertEqual(raid, {
            "id": "raid-2026-12-09",
            "kind": "raid",
            "at": "2026-12-09T23:00:00Z",
            "announced": True,
            "source": "Blizzard: World of Warcraft: Forever Raids Go Live December 9 (https://news.blizzard.com%s)" % SAMPLE,
            "title": {"it": "Aprono i raid", "en": "Raids Go Live"},
            "detail": {
                "it": "Annunciato da Blizzard il 2 dicembre 2026: «Global Launch Date/Time: December 9 at 3:00 pm PST/23:00 GMT»",
                "en": "Announced by Blizzard on 2 December 2026: “Global Launch Date/Time: December 9 at 3:00 pm PST/23:00 GMT”",
            },
            "watch": [],
        })
        self.assertEqual((faire["id"], faire["kind"], faire["at"]), ("faire-2027-01-04", "faire", "2027-01-04T23:00:00Z"))
        self.assertEqual(faire["title"], {"it": "Fiera di Lunacupa", "en": "Darkmoon Faire"})
        self.assertIn("No time was given", faire["detail"]["en"])
        self.assertLessEqual(len(faire["source"]), 200)
        # What is over, ends, or is for sale is not an announcement.
        self.assertFalse(any("arena" in s.lower() or "twitch" in s.lower() for s in p["sentences"]), p["sentences"])
        # The pull request: the link and each sentence, for review.
        self.assertEqual(p["pr_title"], "Calendar: 2 dates from Blizzard's news (World of Warcraft: Forever Raids Go Live December 9)")
        self.assertIn("(https://news.blizzard.com%s)" % SAMPLE, p["pr_body"])
        self.assertIn("“Global Launch Date/Time: December 9 at 3:00 pm PST/23:00 GMT”", p["pr_body"])
        self.assertIn("15:00 Pacific", p["pr_body"])

    def test_another_games_article_is_never_read(self):
        bcca = news.parse_article(page("article-24316572.html"))
        # Its launch date reads well...
        self.assertEqual(news.find_dates("Global Launch Date/Time: January 14 at 3:00 pm PST/23:00 GMT", bcca["published"])[0][:2], (at("2027-01-14T23:00"), True))
        # ...but the page is not read (its link and title do not say
        # Forever), and read all the same it gives nothing: the article is
        # another version's.
        _, _, asked = self.run_once()
        self.assertFalse(any("24316572" in path for path in asked))
        self.assertEqual(news.found_in(bcca, self.TODAY), [])
        # Were it Forever's, only the launch: not the season that ends, not
        # the maintenance.
        bcca["title"] = "WoW: Forever: Fury of the Sunwell Arrives January 14"
        found = news.found_in(bcca, self.TODAY)
        self.assertEqual([(f["kind"], f["when"]) for f in found], [("patch", at("2027-01-14T23:00"))])

    def test_nothing_is_proposed_twice(self):
        proposals, newly_seen, _ = self.run_once()
        seen = {aid: "2026-12-02" for aid in newly_seen}
        # Its pull request exists (open, merged or closed): not read again.
        again, _, asked = self.run_once(seen=seen, skip={"90000001"})
        self.assertEqual((again, asked), ([], []))
        # Merged: the calendar names the article; nothing to read either.
        merged = news.apply(EMPTY, proposals[0], self.TODAY)
        again, _, asked = self.run_once(events=merged, seen=seen)
        self.assertEqual((again, asked), ([], []))

    def test_what_the_calendar_has_already_is_not_proposed(self):
        with open(EVENTS, encoding="utf-8") as f:
            calendar = f.read()
        proposals, _, _ = self.run_once(events=calendar)
        self.assertEqual([e["id"] for e in proposals[0]["events"]], ["faire-2027-01-04"], "the built-in calendar has the raid opening of December 9")

    def test_dates_already_past_are_not_proposed(self):
        proposals, _, _ = self.run_once(today=dt.date(2026, 12, 12))
        self.assertEqual([e["id"] for e in proposals[0]["events"]], ["faire-2027-01-04"])
        proposals, newly_seen, _ = self.run_once(today=dt.date(2027, 2, 1))
        self.assertEqual(proposals, [])
        self.assertIn("90000001", newly_seen)

    def test_a_round_up_counts_only_what_it_says_of_forever(self):
        article = news.parse_article(
            '<script type="application/ld+json">{"@type":"NewsArticle","headline":"WoW: Forever Phase 2, Midnight Season 3, and More in WoW Weekly","datePublished":"2026-12-10T18:00:00Z"}</script>'
            '<section class="blog"><h2>Midnight</h2><p>Season 3 begins January 20.</p>'
            '<h2>WoW: Forever</h2><p>Phase 2 arrives January 13 at 3:00 pm PST/23:00 GMT.</p>'
            '<h2>Also</h2><p>The Lunar Festival begins in Forever on February 1.</p></section>'
        )
        found = news.found_in(article, dt.date(2026, 12, 10))
        self.assertEqual([(f["kind"], f["when"]) for f in found], [("patch", at("2027-01-13T23:00")), ("holiday", at("2027-02-01T23:00"))])

    def test_rules_of_the_calendar_file(self):
        good = {"id": "raid-2026-12-09", "kind": "raid", "at": "2026-12-09T23:00:00Z", "source": "s", "title": {"it": "a", "en": "a"}, "detail": {"it": "d", "en": "d"}}
        news.check_event(good)
        for bad in ({"id": "Raid!"}, {"kind": "tournament"}, {"at": "2026-12-09"}, {"title": {"it": "", "en": "a"}}):
            with self.assertRaises((AssertionError, ValueError)):
                news.check_event(dict(good, **bad))


class Apply(unittest.TestCase):
    def test_the_events_are_added_as_written_by_hand(self):
        with open(EVENTS, encoding="utf-8") as f:
            original = f.read()
        proposals, _ = news.propose(page("feed.html"), Fetcher(), EMPTY, {}, set(), dt.date(2026, 12, 2))
        today = dt.date(2026, 12, 3)
        text = news.apply(original, proposals[0], today)
        before, after = json.loads(original), json.loads(text)
        self.assertEqual(after["updated"], "2026-12-03", "the app takes a file newer than the one it has")
        self.assertEqual(after["events"][: len(before["events"])], before["events"], "the events there stay as they are")
        self.assertEqual([e["id"] for e in after["events"][len(before["events"]):]], ["raid-2026-12-09", "faire-2027-01-04"])
        # Only the date and the new events change in the text.
        head = original[: original.rstrip().rfind("]")].rstrip()
        self.assertTrue(text.startswith(re.sub(r'"updated": "[^"]+"', '"updated": "2026-12-03"', head, count=1)))
        self.assertTrue(text.endswith("  ]\n}\n"))
        # Applied again: nothing more.
        self.assertEqual(json.loads(news.apply(text, proposals[0], today))["events"], after["events"])
        # An empty calendar.
        self.assertEqual(len(json.loads(news.apply(EMPTY, proposals[0], today))["events"]), 2)


class CommandLine(unittest.TestCase):
    def test_offline_run_and_seen_state(self):
        tmp = tempfile.mkdtemp()
        try:
            events = os.path.join(tmp, "events.json")
            with open(events, "w", encoding="utf-8") as f:
                f.write(EMPTY)
            seen, out = os.path.join(tmp, "state", "seen.json"), os.path.join(tmp, "out")
            skip = os.path.join(tmp, "skip.txt")
            with open(skip, "w", encoding="utf-8") as f:
                f.write("calendar/news-24320506\nsomething-else\n")
            args = ["propose", "--events", events, "--seen", seen, "--skip-file", skip, "--out", out, "--today", "2026-12-02",
                    "--feed-file", os.path.join(FIXTURES, "feed.html"), "--article-dir", FIXTURES]
            quiet = open(os.devnull, "w")
            stdout, stderr, sys.stdout, sys.stderr = sys.stdout, sys.stderr, quiet, quiet
            try:
                self.assertEqual(news.main(args), 0)
            finally:
                sys.stdout, sys.stderr = stdout, stderr
                quiet.close()
            with open(os.path.join(out, "proposals.txt"), encoding="utf-8") as f:
                self.assertEqual(f.read(), "90000001\n")
            with open(os.path.join(out, "90000001.title"), encoding="utf-8") as f:
                self.assertTrue(f.read().startswith("Calendar: 2 dates"))
            with open(seen, encoding="utf-8") as f:
                self.assertEqual(sorted(json.load(f)["articles"]), ["24315281", "24317684"], "the skipped one is not marked seen")
            self.assertEqual(news.main(["apply", "--events", events, "--proposal", os.path.join(out, "90000001.json"), "--today", "2026-12-03"]), 0)
            with open(events, encoding="utf-8") as f:
                self.assertEqual(len(json.load(f)["events"]), 2)
        finally:
            shutil.rmtree(tmp)


if __name__ == "__main__":
    unittest.main(verbosity=1)
