#!/usr/bin/env python3
"""Dates for the app's calendar, from Blizzard's World of Warcraft news.

Reads Blizzard's news page for World of Warcraft
(https://news.blizzard.com/en-us/feed/world-of-warcraft, an HTML page),
keeps the articles about WoW Forever ("forever" in the link or the title)
and reads each one not seen before, looking for the dates it announces for
raids, phases, patches and events ("raids go live December 9", "arrives
January 14", "Global Launch Date/Time: January 14 at 3:00 pm PST/23:00
GMT"). An article that announces one becomes a proposal: the events to add
to crates/capital-engine/data/events.json, each with the sentence it comes
from, for a pull request the owner reviews and merges
(.github/workflows/calendar-news.yml). The events need no items to watch:
the app takes what the last event of the kind measurably moved.

Standard library only; a few requests a run, with a generic User-Agent.

  calendar_news.py propose --events FILE [--seen FILE] [--skip-file FILE]
                           [--out DIR] [--today YYYY-MM-DD]
                           [--feed-file FILE --article-dir DIR]  (offline)
  calendar_news.py apply --events FILE --proposal FILE [--today YYYY-MM-DD]

`propose` writes, for each article with something to propose, `<id>.json`
(the events and the sentences), `<id>.title` and `<id>.body.md` (the pull
request's title and text), and lists the ids in `proposals.txt`. Articles
read with nothing to propose go in the `--seen` file and are not read
again; articles whose pull request exists already go in `--skip-file`.
`apply` adds a proposal's events to the calendar file and moves its
`updated` date to today, so the app takes the new file.
"""

import argparse
import datetime as dt
import html
import json
import os
import re
import sys
import urllib.request
from html.parser import HTMLParser

SITE = "https://news.blizzard.com"
FEED = SITE + "/en-us/feed/world-of-warcraft"
USER_AGENT = "Mozilla/5.0 (compatible)"
ARTICLE_PATH = re.compile(r"^/en-us/article/(\d{1,12})/([a-z0-9][a-z0-9-]{0,200})$")
# Articles read at most in one run, and the most bytes of a page.
MAX_ARTICLES = 6
MAX_PAGE = 8 * 1024 * 1024
# Articles remembered as seen.
MAX_SEEN = 500
# Dates further ahead than this are not proposed.
HORIZON_DAYS = 365
# The calendar file's rules, as the app reads it (events.rs).
KINDS = ("raid", "holiday", "faire", "patch")
EVENT_ID = re.compile(r"^[a-z0-9-]{1,64}$")
BRANCH_PREFIX = "calendar/news-"

MONTHS = {
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
    "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
}
MONTHS_IT = ["", "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
MONTHS_EN = ["", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
MONTH = r"(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?"
DATE_MD = re.compile(r"\b" + MONTH + r"\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4}))?", re.I)
DATE_DM = re.compile(r"\b(\d{1,2})(?:st|nd|rd|th)?\s+" + MONTH + r"(?:,?\s+(\d{4}))?\b", re.I)
ZONE = r"(PST|PDT|PT|CET|CEST|GMT|UTC|EST|EDT|ET|KST)"
TIME_UTC = re.compile(r"\b(\d{1,2}):(\d{2})\s*(?:GMT|UTC)\b", re.I)
TIME_12H = re.compile(r"\b(\d{1,2})(?::(\d{2}))?\s*([ap])\.?\s*m\.?(?:\s*\(?" + ZONE + r"\b)?", re.I)
TIME_24H = re.compile(r"\b(\d{1,2}):(\d{2})\s*" + ZONE + r"\b", re.I)
ZONES = {"PST": -8, "PDT": -7, "CET": 1, "CEST": 2, "GMT": 0, "UTC": 0, "EST": -5, "EDT": -4, "KST": 9}

# A sentence announces a date when it says something starts...
ANNOUNCES = re.compile(
    r"\b(go(?:es)? live|arriv(?:e|es|ing)|launch(?:es|ing)?|begin(?:s|ning)?|start(?:s|ing)?|open(?:s|ing)?|unlock(?:s|ing)?|"
    r"releas(?:e|es|ing)|available|return(?:s|ing)?|kicks? off|comes? to)\b",
    re.I,
)
# ...and nothing that is over, ends, or is for sale.
NOT_AN_ANNOUNCEMENT = re.compile(
    r"\b(now live|went live|is live|are live|ended|ends|ending|until|through|last day|expir(?:e|es|ed)|hotfix(?:es)?|maintenance|"
    r"sale|discount|twitch|drops?|bundle|trading post|celebration pass|shop|purchase|pre-?order|subscription)\b",
    re.I,
)
# What a sentence (or the article's title, or its lead) is about.
KIND_WORDS = [
    ("faire", re.compile(r"\b(darkmoon|faire)\b", re.I)),
    ("raid", re.compile(r"\b(raids?|onyxia|hyjal|barrow deeps|molten core|blackwing|naxxramas|ahn'?qiraj|zul'?gurub)\b", re.I)),
    ("patch", re.compile(r"\b(patch|phase|content update)\b", re.I)),
    ("holiday", re.compile(r"\b(holiday|festival|feast|celebration|winter veil|hallow'?s end|lunar|brewfest|midsummer)\b", re.I)),
]
DEFAULT_TITLES = {
    "raid": ("Aprono i raid", "Raids open"),
    "patch": ("Aggiornamento dei contenuti", "Content update"),
    "faire": ("Fiera di Lunacupa", "Darkmoon Faire"),
    "holiday": ("Evento del gioco", "In-game event"),
}
# Plain Italian for the titles that are simple enough.
ITALIAN = [
    (re.compile(r"^raids? (?:go(?:es)? live|open|opens|unlock|unlocks|arrive|arrives)$", re.I), "Aprono i raid"),
    (re.compile(r"^phase (\d+)(?: (?:arrives|begins|goes live|launches|is here))?$", re.I), r"Fase \1"),
    (re.compile(r"^content update(?: (?:arrives|goes live))?$", re.I), "Aggiornamento dei contenuti"),
    (re.compile(r"^patch ([0-9.]+)(?: (?:arrives|goes live))?$", re.I), r"Patch \1"),
    (re.compile(r"^darkmoon faire(?: (?:returns|arrives|opens))?$", re.I), "Fiera di Lunacupa"),
]
TITLE_PREFIX = re.compile(r"^\s*(?:world of warcraft|wow)\s*:?\s*forever\b\s*[:\-–—]?\s*", re.I)
TITLE_DATE = re.compile(r"\s*(?:[:\-–—,]\s*|\bon\s+)?(?:" + MONTH + r"\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?)\s*[!.]?\s*$", re.I)


def clean(text, limit):
    """Plain text: entities decoded, control characters and runs of blanks
    gone, at most `limit` characters."""
    text = html.unescape(text or "")
    text = "".join(" " if ord(c) < 32 or 127 <= ord(c) < 160 else c for c in text)
    text = re.sub(r"\s+", " ", text).strip()
    return text[:limit].rstrip()


# ------------------------------------------------------------------ pages


class _Feed(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.cards, self.card, self.depth, self.field = [], None, 0, None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "a":
            if self.card is not None:
                self.depth += 1
                return
            classes = (a.get("class") or "").split()
            m = ARTICLE_PATH.match(a.get("href") or "")
            if "news-card-link" in classes and m:
                self.card = {"id": m.group(1), "slug": m.group(2), "path": a["href"], "title": "", "description": ""}
                self.depth = 1
        elif self.card is not None and tag in ("h1", "p") and a.get("slot") in ("heading", "description"):
            self.field = "title" if a.get("slot") == "heading" else "description"

    def handle_endtag(self, tag):
        if self.card is None:
            return
        if tag in ("h1", "p"):
            self.field = None
        if tag == "a":
            self.depth -= 1
            if self.depth == 0:
                self.card["title"] = clean(self.card["title"], 200)
                self.card["description"] = clean(self.card["description"], 400)
                self.cards.append(self.card)
                self.card = None

    def handle_data(self, data):
        if self.card is not None and self.field:
            self.card[self.field] += data


def parse_feed(page):
    """The articles the news page lists, in its order, once each:
    id, slug, path, title, description."""
    parser = _Feed()
    parser.feed(page)
    out, seen = [], set()
    for card in parser.cards:
        if card["id"] not in seen:
            seen.add(card["id"])
            out.append(card)
    # A page laid out otherwise: the article links alone.
    if not out:
        for m in re.finditer(r'href="(/en-us/article/(\d{1,12})/([a-z0-9][a-z0-9-]{0,200}))"', page):
            if m.group(2) not in seen:
                seen.add(m.group(2))
                out.append({"id": m.group(2), "slug": m.group(3), "path": m.group(1), "title": m.group(3).replace("-", " "), "description": ""})
    return out


def is_forever(card):
    return "forever" in card["slug"].lower() or "forever" in card["title"].lower()


BLOCKS = {"p", "li", "blockquote", "h1", "td", "th", "tr", "div", "br", "ul", "ol", "table"}
# An article about more than WoW Forever (the weekly round-up, other
# versions of the game): there only what is said under a heading, or in a
# sentence, that names Forever counts.
MIXED = re.compile(r"\b(midnight|classic|bcca|mists|pandaria|season of discovery|hardcore|weekly|anniversary|war within|plunderstorm)\b", re.I)


HEADINGS = {"h2", "h3", "h4", "h5", "h6"}


class _Article(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.ld, self.in_ld, self.h1, self.in_h1, self.title, self.in_title = [], False, "", False, "", False
        self.section, self.blocks, self.buf = 0, [], []
        # The heading each block of text stands under.
        self.heading, self.in_heading, self.under = "", False, []

    def flush(self):
        text = clean("".join(self.buf), 2000)
        if text:
            if self.in_heading:
                self.heading = text
            self.blocks.append(text)
            self.under.append(self.heading)
        self.buf = []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "script" and a.get("type") == "application/ld+json":
            self.in_ld = True
            self.ld.append("")
        elif tag == "title":
            self.in_title = True
        elif tag == "h1" and a.get("slot") == "heading" and not self.h1:
            self.in_h1 = True
        elif tag == "section":
            if self.section or "blog" in (a.get("class") or "").split():
                self.section += 1
        elif self.section and (tag in BLOCKS or tag in HEADINGS):
            self.flush()
            self.in_heading = tag in HEADINGS

    def handle_endtag(self, tag):
        if tag == "script":
            self.in_ld = False
        elif tag == "title":
            self.in_title = False
        elif tag == "h1":
            self.in_h1 = False
        elif tag == "section" and self.section:
            self.section -= 1
            if not self.section:
                self.flush()
        elif self.section and (tag in BLOCKS or tag in HEADINGS):
            self.flush()
            self.in_heading = False

    def handle_data(self, data):
        if self.in_ld:
            self.ld[-1] += data
        elif self.in_title:
            self.title += data
        elif self.in_h1:
            self.h1 += data
        elif self.section:
            self.buf.append(data)


def parse_article(page):
    """An article's title, when it was published (UTC) and its text, block
    by block."""
    parser = _Article()
    parser.feed(page)
    parser.flush()
    title, published = "", None
    for raw in parser.ld:
        try:
            data = json.loads(raw)
        except ValueError:
            continue
        if isinstance(data, dict) and data.get("@type") == "NewsArticle":
            title = clean(str(data.get("headline") or ""), 200)
            try:
                published = dt.datetime.strptime(str(data.get("datePublished"))[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=dt.timezone.utc)
            except ValueError:
                published = None
            break
    title = title or clean(parser.h1, 200) or clean(re.sub(r"\s+—\s+.*$", "", parser.title), 200)
    return {"title": title, "published": published, "blocks": parser.blocks, "under": parser.under}


def sentences(text):
    return [s.strip() for s in re.split(r"(?<=[.!?])\s+(?=[A-Z“\"‘'(])", text) if s.strip()]


# ------------------------------------------------------------------ dates


def _nth_sunday(year, month, n):
    first = dt.date(year, month, 1)
    return first + dt.timedelta(days=(6 - first.weekday()) % 7 + 7 * (n - 1))


def us_summer(day):
    """Whether US daylight saving time is on that day (second Sunday of
    March to the first of November)."""
    return _nth_sunday(day.year, 3, 2) <= day < _nth_sunday(day.year, 11, 1)


def _offset(zone, day):
    zone = (zone or "PT").upper()
    if zone == "PT":
        return -7 if us_summer(day) else -8
    if zone == "ET":
        return -4 if us_summer(day) else -5
    return ZONES.get(zone, 0)


def _time_after(rest, day):
    """The time said right after a date, in UTC: (hour, minute) or None."""
    rest = rest[:60]
    m = TIME_UTC.search(rest)
    if m and int(m.group(1)) < 24 and int(m.group(2)) < 60:
        return int(m.group(1)), int(m.group(2))
    m = TIME_12H.search(rest)
    if m and 1 <= int(m.group(1)) <= 12:
        hour = int(m.group(1)) % 12 + (12 if m.group(3).lower() == "p" else 0)
        local = dt.datetime.combine(day, dt.time(hour, int(m.group(2) or 0)))
        utc = local - dt.timedelta(hours=_offset(m.group(4), day))
        return utc.hour, utc.minute, (utc.date() - day).days
    m = TIME_24H.search(rest)
    if m and int(m.group(1)) < 24 and int(m.group(2)) < 60:
        local = dt.datetime.combine(day, dt.time(int(m.group(1)), int(m.group(2))))
        utc = local - dt.timedelta(hours=_offset(m.group(3), day))
        return utc.hour, utc.minute, (utc.date() - day).days
    return None


def find_dates(sentence, published):
    """The dates a sentence names, in UTC: (when, time_given, text). A date
    without a year is the next one on or after a week before publication;
    one without a time is at 15:00 Pacific, Blizzard's usual launch time."""
    found = []
    spans = []
    for pattern, month_group, day_group in ((DATE_MD, 1, 2), (DATE_DM, 2, 1)):
        for m in pattern.finditer(sentence):
            if any(a < m.end() and m.start() < b for a, b in spans):
                continue
            month = MONTHS.get(m.group(month_group)[:3].lower())
            day_of_month = int(m.group(day_group))
            year = int(m.group(3)) if m.group(3) else None
            if not month or not 1 <= day_of_month <= 31:
                continue
            base = (published or dt.datetime.now(dt.timezone.utc)).date()
            if year is None:
                year = base.year
                try:
                    if dt.date(year, month, day_of_month) < base - dt.timedelta(days=7):
                        year += 1
                except ValueError:
                    continue
            try:
                day = dt.date(year, month, day_of_month)
            except ValueError:
                continue
            spans.append((m.start(), m.end()))
            time = _time_after(sentence[m.end():], day)
            if time is None:
                local = dt.datetime.combine(day, dt.time(15, 0))
                when = local - dt.timedelta(hours=_offset("PT", day))
                found.append((when.replace(tzinfo=dt.timezone.utc), False, m.group(0)))
            else:
                shift = time[2] if len(time) > 2 else 0
                when = dt.datetime.combine(day + dt.timedelta(days=shift), dt.time(time[0], time[1]))
                found.append((when.replace(tzinfo=dt.timezone.utc), True, m.group(0)))
    return found


def kind_of(text):
    for kind, words in KIND_WORDS:
        if words.search(text or ""):
            return kind
    return None


# --------------------------------------------------------------- proposals


def subject(title):
    """What an article's title announces, without the game's name and the
    date: "World of Warcraft: Forever Raids Go Live December 9" → "Raids Go
    Live"."""
    text = TITLE_PREFIX.sub("", title or "")
    text = TITLE_DATE.sub("", text)
    return text.strip(" :-–—!.")


def italian(english):
    """A plain Italian title, or None when it is not simple."""
    for pattern, replacement in ITALIAN:
        if pattern.match(english.strip()):
            return pattern.sub(replacement, english.strip())
    return None


def _date_words(day, language):
    if language == "it":
        return "%d %s %d" % (day.day, MONTHS_IT[day.month], day.year)
    return "%d %s %d" % (day.day, MONTHS_EN[day.month], day.year)


def found_in(article, today):
    """The dated announcements of an article: one per kind and day, the
    sentence that gives a time preferred."""
    title, published = article["title"], article["published"]
    lead = article["blocks"][0] if article["blocks"] else ""
    base_kind = kind_of(title) or kind_of(lead)
    mixed = bool(MIXED.search(title))
    under = article.get("under") or [""] * len(article["blocks"])
    said = [(title, title)] + [(s, heading) for block, heading in zip(article["blocks"], under) for s in sentences(block)]
    found = {}
    for text, heading in said:
        if not ANNOUNCES.search(text) or NOT_AN_ANNOUNCEMENT.search(text):
            continue
        if mixed and "forever" not in (text + " " + heading).lower():
            continue
        kind = kind_of(text) or base_kind
        if kind not in KINDS:
            continue
        for when, timed, said in find_dates(text, published):
            if when.date() < today or when.date() > today + dt.timedelta(days=HORIZON_DAYS):
                continue
            key = (kind, when.date())
            # The same day said twice: the sentence with a time wins.
            if key not in found or (timed and not found[key]["timed"]):
                found[key] = {"kind": kind, "when": when, "timed": timed, "sentence": clean(text, 600), "date_text": said}
    return sorted(found.values(), key=lambda f: (f["when"], f["kind"]))


def _existing(events_text):
    data = json.loads(events_text)
    return data.get("events", [])


def _taken(existing, kind, when):
    for e in existing:
        try:
            at = dt.datetime.strptime(e.get("at", ""), "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc)
        except ValueError:
            continue
        if e.get("kind") == kind and abs((at - when).total_seconds()) <= 86_400:
            return True
    return False


def event_for(found, article, url, ids, title_kind):
    """The calendar file's entry for one announcement."""
    day = found["when"].date()
    kind = found["kind"]
    told = subject(article["title"])
    en = told if (told and kind == title_kind and not re.search(r"\d{4}", told)) else DEFAULT_TITLES[kind][1]
    it = italian(en) or (DEFAULT_TITLES[kind][0] if en == DEFAULT_TITLES[kind][1] else None)
    base = "%s-%s" % (kind, day.strftime("%Y-%m-%d"))
    event_id, n = base, 2
    while event_id in ids:
        event_id, n = "%s-%d" % (base, n), n + 1
    ids.add(event_id)
    published = (article["published"] or found["when"]).date()
    detail_en = "Announced by Blizzard on %s: “%s”" % (_date_words(published, "en"), found["sentence"])
    detail_it = "Annunciato da Blizzard il %s: «%s»" % (_date_words(published, "it"), found["sentence"])
    if not found["timed"]:
        detail_en += " No time was given: 15:00 Pacific, Blizzard's usual launch time, is assumed."
        detail_it += " L'ora non è detta: si prendono le 15:00 del Pacifico, l'ora abituale dei lanci di Blizzard."
    # The article's title and link, within the 200 characters the app
    # keeps (the link without its words when it is too long).
    if len(url) > 120:
        url = "%s/en-us/article/%s" % (SITE, ARTICLE_PATH.match(url[len(SITE):]).group(1))
    source_title = clean(article["title"], max(20, 200 - len(url) - 14))
    return {
        "id": event_id,
        "kind": kind,
        "at": found["when"].strftime("%Y-%m-%dT%H:%M:%SZ"),
        "announced": True,
        "source": "Blizzard: %s (%s)" % (source_title, url),
        "title": {"it": clean(it or en, 160), "en": clean(en, 160)},
        "detail": {"it": clean(detail_it, 800), "en": clean(detail_en, 800)},
        "watch": [],
    }, it is None


def check_event(e):
    """The rules the app's calendar reader applies (events.rs): what it
    would leave out is not proposed."""
    assert EVENT_ID.match(e["id"]), e["id"]
    assert e["kind"] in KINDS, e["kind"]
    dt.datetime.strptime(e["at"], "%Y-%m-%dT%H:%M:%SZ")
    assert e["title"]["it"] and e["title"]["en"] and e["detail"]["en"]
    assert len(e["source"]) <= 200


def pr_text(article, url, events, finds, copied_italian):
    first = events[0]
    when = lambda e: e["at"][:16].replace("T", " ")
    if len(events) == 1:
        title = "Calendar: %s (%s UTC), from Blizzard's news" % (first["title"]["en"], when(first))
    else:
        title = "Calendar: %d dates from Blizzard's news (%s)" % (len(events), clean(article["title"], 80))
    rows = "\n".join(
        "| %s | %s | %s | %s | “%s” |" % (e["title"]["en"], e["kind"], when(e), "yes" if f["timed"] else "no (15:00 Pacific assumed)", f["sentence"].replace("|", "/"))
        for e, f in zip(events, finds)
    )
    checks = ["- the date and the time against the article;"]
    if any(not f["timed"] for f in finds):
        checks.append("- a date given without a time was set to 15:00 Pacific, Blizzard's usual launch time: correct it if the article says otherwise;")
    if copied_italian:
        checks.append("- the Italian title: no plain translation was found, so it is the English one;")
    checks.append("- the items to watch are left empty on purpose: the app watches what the last event of the same kind measurably moved on each auction house.")
    body = "\n".join([
        "Proposed from Blizzard's news: [%s](%s), published %s." % (article["title"], url, _date_words((article["published"] or first_when(events)).date(), "en")),
        "",
        "| Event | Kind | When (UTC) | Time given | From the sentence |",
        "|---|---|---|---|---|",
        rows,
        "",
        "Check before merging:",
        *checks,
        "",
        "Once merged, the app takes the calendar file the next time it checks it (once a day); no new version is needed.",
        "",
        "Opened by the daily *Calendar from Blizzard news* workflow (`.github/workflows/calendar-news.yml`). Closing this pull request without merging leaves the article aside for good.",
    ])
    return clean(title, 200), body


def first_when(events):
    return dt.datetime.strptime(events[0]["at"], "%Y-%m-%dT%H:%M:%SZ")


def propose(feed_page, fetch, events_text, seen, skip, today, max_articles=MAX_ARTICLES, log=None):
    """The proposals of the news page's articles not seen before, and the
    articles to remember as seen. `fetch(path)` returns an article's page;
    one that fails is tried again next time."""
    log = log or (lambda *_: None)
    existing = _existing(events_text)
    ids = {e.get("id") for e in existing}
    sources = " ".join(str(e.get("source", "")) for e in existing)
    proposals, newly_seen, read = [], [], 0
    for card in parse_feed(feed_page):
        aid = card["id"]
        if not is_forever(card) or aid in seen or aid in skip or re.search(r"/article/%s\b" % aid, sources):
            continue
        if re.search(r"\bhotfix", card["title"] + " " + card["slug"], re.I):
            newly_seen.append(aid)
            log("skip %s: hotfixes" % aid)
            continue
        if read >= max_articles:
            break
        read += 1
        try:
            page = fetch(card["path"])
        except Exception as e:  # noqa: BLE001 - one article must not stop the others
            log("article %s not read: %s" % (aid, e))
            continue
        article = parse_article(page)
        article["title"] = article["title"] or card["title"]
        url = SITE + card["path"]
        finds = [f for f in found_in(article, today) if not _taken(existing, f["kind"], f["when"])]
        if not finds:
            newly_seen.append(aid)
            log("article %s: no date to propose" % aid)
            continue
        title_kind = kind_of(article["title"])
        events, copied = [], False
        for f in finds:
            event, no_italian = event_for(f, article, url, ids, title_kind)
            check_event(event)
            events.append(event)
            copied = copied or no_italian
        pr_title, body = pr_text(article, url, events, finds, copied)
        proposals.append({
            "article_id": aid,
            "url": url,
            "article_title": article["title"],
            "branch": BRANCH_PREFIX + aid,
            "events": events,
            "sentences": [f["sentence"] for f in finds],
            "pr_title": pr_title,
            "pr_body": body,
        })
        log("article %s: %d date(s) proposed" % (aid, len(events)))
    return proposals, newly_seen


# -------------------------------------------------------------- the file


def apply(events_text, proposal, today):
    """The calendar file with a proposal's events added (after the last
    one, as written by hand) and its date moved to today."""
    data = json.loads(events_text)
    ids = {e.get("id") for e in data.get("events", [])}
    added = []
    for e in proposal["events"]:
        check_event(e)
        if e["id"] in ids:
            continue
        ids.add(e["id"])
        added.append(e)
    text = events_text
    if added:
        end = text.rstrip().rfind("]")
        if end < 0:
            raise ValueError("no list of events")
        before = text[:end].rstrip()
        blocks = []
        for e in added:
            lines = json.dumps(e, ensure_ascii=False, indent=2).splitlines()
            blocks.append("\n".join("    " + line for line in lines))
        joiner = ",\n" if before.endswith("}") else "\n"
        text = before + joiner + ",\n".join(blocks) + "\n  " + text[end:].lstrip()
    text = re.sub(r'("updated"\s*:\s*")\d{4}-\d{2}-\d{2}(")', lambda m: m.group(1) + today.isoformat() + m.group(2), text, count=1)
    check = json.loads(text)
    assert len(check["events"]) == len(data["events"]) + len(added)
    return text


# ------------------------------------------------------------------ main


def fetch_page(path):
    if path != "/en-us/feed/world-of-warcraft" and not ARTICLE_PATH.match(path):
        raise ValueError("not a news page: %r" % path)
    request = urllib.request.Request(SITE + path, headers={"User-Agent": USER_AGENT, "Accept": "text/html"})
    with urllib.request.urlopen(request, timeout=30) as response:
        body = response.read(MAX_PAGE + 1)
    if len(body) > MAX_PAGE:
        raise ValueError("page too large")
    return body.decode("utf-8", errors="replace")


def _today(value):
    return dt.date.fromisoformat(value) if value else dt.datetime.now(dt.timezone.utc).date()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("propose")
    p.add_argument("--events", required=True)
    p.add_argument("--seen")
    p.add_argument("--skip-file")
    p.add_argument("--out", default=".")
    p.add_argument("--today")
    p.add_argument("--feed-file")
    p.add_argument("--article-dir")
    a = sub.add_parser("apply")
    a.add_argument("--events", required=True)
    a.add_argument("--proposal", required=True)
    a.add_argument("--today")
    args = parser.parse_args(argv)
    today = _today(args.today)
    log = lambda message: print(message, file=sys.stderr)

    if args.command == "apply":
        with open(args.events, encoding="utf-8") as f:
            text = f.read()
        with open(args.proposal, encoding="utf-8") as f:
            proposal = json.load(f)
        with open(args.events, "w", encoding="utf-8") as f:
            f.write(apply(text, proposal, today))
        return 0

    with open(args.events, encoding="utf-8") as f:
        events_text = f.read()
    seen = {}
    if args.seen and os.path.exists(args.seen):
        with open(args.seen, encoding="utf-8") as f:
            seen = json.load(f).get("articles", {})
    skip = set()
    if args.skip_file and os.path.exists(args.skip_file):
        with open(args.skip_file, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line.startswith(BRANCH_PREFIX):
                    line = line[len(BRANCH_PREFIX):]
                if line.isdigit():
                    skip.add(line)
    if args.feed_file:
        with open(args.feed_file, encoding="utf-8") as f:
            feed = f.read()

        def fetch(path):
            aid = ARTICLE_PATH.match(path).group(1)
            with open(os.path.join(args.article_dir, "article-%s.html" % aid), encoding="utf-8") as f:
                return f.read()
    else:
        feed, fetch = fetch_page("/en-us/feed/world-of-warcraft"), fetch_page
    proposals, newly_seen = propose(feed, fetch, events_text, seen, skip, today, log=log)
    os.makedirs(args.out, exist_ok=True)
    for prop in proposals:
        base = os.path.join(args.out, prop["article_id"])
        with open(base + ".json", "w", encoding="utf-8") as f:
            json.dump(prop, f, ensure_ascii=False, indent=2)
        with open(base + ".title", "w", encoding="utf-8") as f:
            f.write(prop["pr_title"] + "\n")
        with open(base + ".body.md", "w", encoding="utf-8") as f:
            f.write(prop["pr_body"] + "\n")
    with open(os.path.join(args.out, "proposals.txt"), "w", encoding="utf-8") as f:
        f.write("".join(p["article_id"] + "\n" for p in proposals))
    if args.seen:
        for aid in newly_seen:
            seen[aid] = today.isoformat()
        kept = dict(sorted(seen.items(), key=lambda kv: kv[1])[-MAX_SEEN:])
        os.makedirs(os.path.dirname(os.path.abspath(args.seen)), exist_ok=True)
        with open(args.seen, "w", encoding="utf-8") as f:
            json.dump({"articles": kept}, f, indent=1, sort_keys=True)
    print("%d proposal(s)" % len(proposals))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
