"""The market data behind the public price pages (/prices/, /items/<slug>/).

The hourly collector publishes three gzip JSON files in one folder
(MARKET_DATA): index.json.gz (the houses and the items' names),
current.json.gz (each house's latest snapshot) and history.json.gz (each
house's daily values, up to 90 days). This module reads and checks them and
works out what the pages show: per item and house the market value, the
lowest price, the quantity, sales a day, the 30-day median and the change
over 7 days; per house the lists of the hub page; the items' addresses.

It also reads the optional relations.json.gz (recipes, merchants, drops)
and works out the daily reports (/reports/<day>/): each complete day
against the one before.

The price regime rule: the repository's calendar of the hotfixes that moved
prices overnight (data/hotfixes.json, docs/MARKET-DATA.md) starts an
affected item's price level again the day after the hotfix; the days before
do not count toward its 30-day median, its 7-day change, the lists built on
them or a new high or low, and until three days exist since it has no
median (read_hotfixes, Market.level).

The items' addresses are permanent: the slug registry (slugs.json.gz,
SLUG_REGISTRY, kept on the market-data release) gives every item that ever
had a page its slug for good, with the last price it was seen at, so its
page stays when it is no longer on sale. See assign_slugs().

Without MARKET_DATA nothing here runs and the site has no market pages.
Python's standard library only.
"""
import bisect
import datetime
import gzip
import heapq
import json
import os
import re
import statistics
import sys
import unicodedata

REGIONS = {"us": "US", "eu": "EU", "kr": "Korea", "tw": "Taiwan"}
RULESETS = {"normal": "Normal", "pvp": "PvP", "rp": "RP", "rp-pvp": "RP-PvP", "hardcore": "Hardcore"}
FACTIONS = {"alliance": "Alliance", "horde": "Horde", "blackwater": "Blackwater"}
ORDER_REGION = list(REGIONS)
ORDER_RULESET = list(RULESETS)
ORDER_FACTION = list(FACTIONS)
# The auction house's cut on a sale: 15% at the neutral Blackwater houses,
# 5% at the faction houses (capital-core's fee schedule).
CUT = {"blackwater": 0.15}
FACTION_CUT = 0.05
LIST_SIZE = 15
# An item enters the hub's lists only with this many auctions and units on
# sale (one high ask is no market); its own page shows it whatever.
LIST_MIN_AUCTIONS = 3
LIST_MIN_QUANTITY = 3
# Goods traded like commodities when the data has no stack size.
COMMODITY_CLASSES = {"Trade Goods", "Consumable", "Reagent", "Projectile"}
# The daily report: the houses it covers (regions and rulesets, every
# faction and Blackwater); an item ranks among the risers and fallers only
# with this many units listed on both days and both days' market values at
# least the floor (20 silver: below it, a few copper are a big percentage),
# and moved by 1% at least;
# a new high or low needs this many earlier points in the last 30 days.
REPORT_REGIONS = ("eu", "us")
REPORT_RULESETS = ("normal", "pvp")
REPORT_MIN_UNITS = 3
REPORT_FLOOR = 2000
# What ranks among the risers and fallers (lists, reports) where sales are
# measured: goods, not gear (two swords with one name are not the same
# thing), with this many sold a day and this much gold a day behind them, and
# no price at either end further than this from their own median of the last
# 7 days (one absurd listing makes a "+76,260%" of something nobody buys).
MOVER_SALES = 5.0
MOVER_GOLD = 50 * 10_000
MOVER_HELD = 4.0
GEAR = ("weapon", "armor")
REPORT_MIN_MOVE = 1.0
REPORT_TOP = 10
REPORT_EXTREMES = 5
REPORT_WINDOW = 30
REPORT_MIN_POINTS = 7
REPORT_ARCHIVE = 90
# An item counts as listed when it was on sale at some house in this many
# last days.
LISTED_DAYS = 30
# The Blackwater arbitrage page: auctions needed on both sides, the least
# net gain a unit (a share of the buying price, and in copper), and the rows
# per region and ruleset.
ARB_MIN_AUCTIONS = 3
ARB_MIN_GAIN = 0.10
ARB_FLOOR = 100
ARB_TOP = 12
# A gap is left out when the selling price is more than ARB_MAX_REF times the
# item's median market value across the houses that list it (ARB_REF_HOUSES
# at least), or the return over ARB_MAX_RETURN %: almost always a few high
# asks nobody buys, not a market.
ARB_MAX_REF = 2.0
ARB_REF_HOUSES = 3
ARB_MAX_RETURN = 300
# The best flip (buy below what a merchant pays) counts up to this many units.
FLIP_UNITS = 50
# A flip still there, collection after collection, for this many hours is
# said so on its card; from FLIP_STALE hours on it is left out of the best
# spot. A real flip is bought out within the hour (every unit under the
# merchant's price pays): units still on sale under it hours later, however
# their prices and counts moved meanwhile (sellers undercutting each other
# under the merchant's price, players buying a few to use), hint that the
# merchant does not pay that in game, or that the listings cannot be
# bought. The memory of when each became a flip is kept between builds
# (FLIP_MEMORY, flips.json.gz on the market-data release); an item that is
# no flip at one build starts again.
FLIP_NOTE = 2
FLIP_STALE = 6
REGISTRY_VERSION = 1
KEY_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
ISO_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})$")
DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
# An icon's file name on Blizzard's image service.
ICON_RE = re.compile(r"^[a-z0-9_-]{1,96}$")
# The living guides' files (capital market-data guides).
GUIDES = ("leveling", "dungeons", "farming")
# The calendar of the hotfixes that moved prices overnight, and how long an
# item's page says one moved its price level: while its 30-day median still
# looks back before it.
HOTFIXES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "hotfixes.json")
HOTFIX_REGIONS = ("us", "eu", "kr", "tw")
LEVEL_NOTE_DAYS = 30
MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


class DataError(Exception):
    pass


def cut(faction):
    return CUT.get(faction, FACTION_CUT)


def clean_text(value, limit=120):
    """A name from the data, as text: no control characters, one line, and
    none of the signs that make a tag, a link or a table's cell. No name in
    the game has them, and the pages' plain text copies are read as Markdown."""
    if not isinstance(value, str):
        return ""
    value = "".join(ch for ch in value if unicodedata.category(ch)[0] != "C" and ch not in "<>[]|`\\")
    return re.sub(r"\s+", " ", value).strip()[:limit]


def clean_deep(value, limit=600):
    """Every text of a JSON document through clean_text: the names a guide
    file holds (creatures, zones, steps) come from the same feeds."""
    if isinstance(value, str):
        return clean_text(value, limit)
    if isinstance(value, list):
        return [clean_deep(v, limit) for v in value]
    if isinstance(value, dict):
        return {k: clean_deep(v, limit) for k, v in value.items()}
    return value


def slug_of(name):
    """An address-friendly form of an English name: "Traveler's Backpack"
    → "travelers-backpack"."""
    text = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode("ascii").lower()
    text = re.sub(r"['’]", "", text)
    return re.sub(r"[^a-z0-9]+", "-", text).strip("-") or "item"


def money_text(c):
    """Copper as the game writes it, as plain text (1g 20s, 35s 4c, 1,240g):
    the same as the site's money()."""
    g, rest = divmod(int(round(c)), 10000)
    s, k = divmod(rest, 100)
    if g >= 100:
        return f"{g:,}g"
    if g:
        return f"{g}g" + (f" {s}s" if s else "")
    if s:
        return f"{s}s" + (f" {k}c" if k else "")
    return f"{k}c"


def pct_text(v):
    """+3.5% / −2.0%."""
    return ("+" if v > 0 else "−" if v < 0 else "") + f"{abs(v):.1f}%"


def _next_day(day):
    return (datetime.date.fromisoformat(day) + datetime.timedelta(days=1)).isoformat()


def _int(v, lo=0):
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    v = int(round(v))
    return v if v >= lo else None


def _num(v):
    """A finite number at or above zero, or None."""
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v in (float("inf"), float("-inf")) or v < 0:
        return None
    return float(v)


def _week(v):
    """A row's sixth element, the sales a day over the last seven days
    (docs/MARKET-DATA.md): (median, low, high, auctions, days) with low and
    high None under three days, or None when absent (files written before
    it) or not readable."""
    if not isinstance(v, list) or len(v) < 5:
        return None
    median, low, high, auctions, days = _num(v[0]), _num(v[1]), _num(v[2]), _int(v[3]), _int(v[4], 1)
    if median is None or auctions is None or days is None or days > 7:
        return None
    if low is None or high is None or not low <= median <= high:
        low = high = None
    return (median, low, high, auctions, days)


# Sales a day are said with the precision they have: a number of two
# significant digits with the week's range, and a word under SALES_FEW sales
# (auctions bought from) in the days counted. Mirrored by the apps'
# Fmt.sales (desktop/src/format.ts, apple/…/Support/Format.swift).
SALES_FEW = 10


def nice(x):
    """A count of two significant digits: 7, 43, 440, 1,200."""
    if x < 1:
        return "0" if x < 0.5 else "1"
    n = int(round(x))
    if n >= 100:
        digits = len(str(n)) - 2
        n = int(round(n, -digits))
    return f"{n:,}"


def sales_words(sales, week):
    """How the pages say an item's sales a day: (cell, inline, sentence)
    for a table under "Sold a day", a list ("about 40 a day (25–60)") and
    the line under the item's name (", about 40 sold a day (25–60)"); None
    while not measured. `sales`: the last 24 hours' figure (files without
    the week's); `week`: _week()'s tuple."""
    if week:
        median, low, high, auctions, days = week
        if auctions == 0:
            return ("none", "none seen", ", none seen sold today" if days == 1 else f", none seen sold in {days} days")
        if auctions < SALES_FEW:
            if auctions >= days:
                return ("a few", "a few a day", ", a few sold a day")
            return ("rarely", "rarely", ", sold rarely")
        n = nice(max(median, 1))
        rng = f" ({nice(low)}–{nice(high)})" if low is not None and nice(low) != nice(high) else ""
        return (f"{n}{rng}", f"about {n} a day{rng}", f", about {n} sold a day{rng}")
    if sales is None:
        return None
    if sales == 0:
        return ("none", "none seen", ", none seen sold in the last day")
    if sales < 1:
        return ("under 1", "under one a day", ", under one sold a day")
    n = nice(sales)
    return (n, f"about {n} a day", f", about {n} sold a day")


def _read(path):
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        raise DataError(f"{path}: {e}") from e


def load(folder, registry=None):
    """The market in `folder`, or None when there is no folder to read.
    relations.json.gz (recipes, merchants, drops) is optional; `registry`:
    the slug registry's path (a missing file: the first run, the slugs of
    the items listed now)."""
    if not folder:
        return None
    folder = os.path.abspath(folder)
    paths = {name: os.path.join(folder, name + ".json.gz") for name in ("index", "current", "history")}
    missing = [p for p in paths.values() if not os.path.isfile(p)]
    if missing:
        raise DataError("MARKET_DATA: missing " + ", ".join(missing))
    reg = read_registry(registry) if registry else None
    m = Market(_read(paths["index"]), _read(paths["current"]), _read(paths["history"]), reg)
    rel = os.path.join(folder, "relations.json.gz")
    if os.path.isfile(rel):
        try:
            m.set_relations(_read(rel))
        except DataError as e:
            print(f"relations.json.gz left out: {e}", file=sys.stderr)
    for name in GUIDES:
        path = os.path.join(folder, name + ".json.gz")
        if os.path.isfile(path):
            try:
                m.set_guide(name, _read(path))
            except DataError as e:
                print(f"{name}.json.gz left out: {e}", file=sys.stderr)
    return m


def read_hotfixes(path=HOTFIXES):
    """The hotfixes that moved prices overnight (data/hotfixes.json), oldest
    first: [{"id", "date" (ISO), "from" (the new level's first day, the day
    after), "regions", "title", "source", "groups": [{"items", "class",
    "subclass", "except", "note"}]}]; [] without the file. A calendar that
    does not read stops the build (scripts/gen-hotfixes.py --check says
    why)."""
    if not path or not os.path.isfile(path):
        return []
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError) as e:
        raise DataError(f"{path}: {e}") from e
    if not isinstance(doc, dict) or doc.get("version") != 1 or not isinstance(doc.get("hotfixes"), list):
        raise DataError(f"{path}: not a calendar of version 1")
    out = []
    for h in doc["hotfixes"]:
        try:
            date = h["date"]
            if not DAY_RE.match(date):
                raise ValueError(date)
            groups = []
            for g in h["affects"]:
                ids = {int(i["id"]) for i in g.get("items") or []}
                cls, sub = g.get("class"), g.get("subclass")
                groups.append({"items": ids, "class": cls["name"].lower() if cls else None, "subclass": sub["name"].lower() if sub else None,
                               "except": {int(i["id"]) for i in g.get("except") or []}, "note": clean_text(g["note"]["en"], 80)})
            out.append({"id": str(h["id"]), "date": date, "from": _next_day(date), "regions": set(h["regions"]),
                        "title": clean_text(h["title"], 200), "source": h["source"] if str(h["source"]).startswith("https://") else "", "groups": groups})
        except (KeyError, TypeError, ValueError, AttributeError) as e:
            raise DataError(f"{path}: hotfix {h.get('id') if isinstance(h, dict) else h!r}: {e!r}") from e
    return sorted(out, key=lambda h: h["date"])


def short_date(iso):
    """2026-12-17 as "17 Dec"."""
    t = datetime.date.fromisoformat(iso)
    return f"{t.day} {MONTHS[t.month - 1]}"


def assign_slugs(held, candidates, names):
    """Every item's address. `held`: {id: slug} from the registry, kept as
    they are for good; each id of `candidates` without one, the lowest id
    first, gets its name's slug ("Traveler's Backpack" →
    "travelers-backpack") when no other id holds it, else the slug with its
    id ("linen-cloth-2589000"). On the first run (`held` empty) this is the
    rule the pages had before the registry: among the items listed, the
    lowest id keeps the plain slug."""
    out = dict(held)
    taken = set(out.values())
    for item in sorted(candidates):
        if item in out:
            continue
        base = slug_of(names[item])
        slug = base
        if slug in taken:
            slug = f"{base}-{item}"
            while slug in taken:
                slug = f"{slug}-{item}"
        out[item] = slug
        taken.add(slug)
    return out


def _last_ok(v):
    return (isinstance(v, dict) and _int(v.get("market"), 1) and _int(v.get("min"), 1) and isinstance(v.get("house"), str)
            and KEY_RE.match(v["house"]) and DAY_RE.match(str(v.get("date", ""))))


def read_registry(path):
    """The slug registry at `path` as {id: entry}, or None when there is no
    file (the first run). A registry that does not read whole stops the
    build: dropping an entry would change or drop a published address.

    slugs.json: {"version": 1, "items": {"<id>": {"slug", "name", "quality",
    "first": day first listed, "last_seen": the last day on sale, null while
    on sale, "last": {"market", "min", "house", "date"} the last price seen,
    or null}}}"""
    if not os.path.isfile(path):
        return None
    doc = _read(path)
    if not isinstance(doc, dict) or doc.get("version") != REGISTRY_VERSION or not isinstance(doc.get("items"), dict):
        raise DataError(f"{path}: not a slug registry of version {REGISTRY_VERSION}")
    out, seen = {}, {}
    for sid, e in doc["items"].items():
        if not str(sid).isdigit() or not isinstance(e, dict):
            raise DataError(f"{path}: bad entry {sid!r}")
        slug = e.get("slug")
        if not isinstance(slug, str) or not KEY_RE.match(slug):
            raise DataError(f"{path}: item {sid}: bad slug {slug!r}")
        if slug in seen:
            raise DataError(f"{path}: items {seen[slug]} and {sid} share the slug {slug}")
        seen[slug] = sid
        if not DAY_RE.match(str(e.get("first", ""))) or not (e.get("last_seen") is None or DAY_RE.match(str(e["last_seen"]))):
            raise DataError(f"{path}: item {sid}: bad dates")
        if e.get("last") is not None and not _last_ok(e["last"]):
            raise DataError(f"{path}: item {sid}: bad last price")
        entry = {"slug": slug, "name": clean_text(e.get("name")) or None, "quality": min(max(_int(e.get("quality")) or 0, 0), 5),
                 "first": e["first"], "last_seen": e.get("last_seen"), "last": None}
        if e.get("last") is not None:
            entry["last"] = {"market": _int(e["last"]["market"]), "min": _int(e["last"]["min"]), "house": e["last"]["house"], "date": e["last"]["date"]}
        out[int(sid)] = entry
    return out


def registry_from_search(doc, day):
    """A first registry from a published /prices/search.json ([[id, name,
    slug, quality, Italian name], …]: every item page live before the
    registry), so the addresses already live are kept as they are."""
    if not isinstance(doc, list):
        raise DataError("search.json: not a list")
    items = {}
    for row in doc:
        if not isinstance(row, list) or len(row) < 4 or not _int(row[0], 1) or not isinstance(row[2], str) or not KEY_RE.match(row[2]):
            raise DataError(f"search.json: bad row {row!r:.80}")
        items[str(_int(row[0], 1))] = {"slug": row[2], "name": clean_text(row[1]) or None, "quality": min(max(_int(row[3]) or 0, 0), 5),
                                       "first": day, "last_seen": None, "last": None}
    return {"version": REGISTRY_VERSION, "items": items}


def _epoch(iso):
    """An ISO time (…Z) as unix seconds, or None."""
    try:
        return int(datetime.datetime.fromisoformat(str(iso).replace("Z", "+00:00")).timestamp())
    except ValueError:
        return None


def read_flip_memory(path):
    """flips.json.gz: {"version": 1, "houses": {house: {"<item>": [lowest,
    units, auctions, first seen so (unix)]}}}; {} when there is no file or
    it does not read (the memory starts again: no page depends on it)."""
    if not path or not os.path.isfile(path):
        return {}
    try:
        doc = _read(path)
    except (DataError, OSError, ValueError):
        return {}
    out = {}
    houses = doc.get("houses") if isinstance(doc, dict) and doc.get("version") == 1 else None
    for key, rows in (houses if isinstance(houses, dict) else {}).items():
        if not isinstance(rows, dict):
            continue
        for sid, row in rows.items():
            if str(sid).isdigit() and isinstance(row, list) and len(row) == 4 and all(isinstance(x, int) and not isinstance(x, bool) for x in row):
                out.setdefault(key, {})[int(sid)] = tuple(row)
    return out


def read_flip_samples(path):
    """The day's hourly market values of each item at each house, from the
    collector's state.json.gz ({"houses": {house: {"samples": {"<item>":
    [[market value, units], ...]}}}): {house: {item: [market value, ...]}},
    oldest first. {} when there is no file or it does not read (the flip
    memory alone counts then)."""
    if not path or not os.path.isfile(path):
        return {}
    try:
        doc = _read(path)
    except (DataError, OSError, ValueError):
        return {}
    out = {}
    houses = doc.get("houses") if isinstance(doc, dict) else None
    for key, h in (houses if isinstance(houses, dict) else {}).items():
        samples = h.get("samples") if isinstance(h, dict) else None
        for sid, rows in (samples if isinstance(samples, dict) else {}).items():
            if str(sid).isdigit() and isinstance(rows, list):
                values = [r[0] for r in rows if isinstance(r, list) and r and isinstance(r[0], int) and not isinstance(r[0], bool)]
                if values:
                    out.setdefault(key, {})[int(sid)] = values
    return out


def write_registry(path, doc):
    """Writes the registry (gzip, the same bytes for the same content) in
    place, through a temporary file."""
    raw = json.dumps(doc, ensure_ascii=False, separators=(",", ":"), sort_keys=False).encode("utf-8")
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "wb") as f:
        f.write(gzip.compress(raw, compresslevel=9, mtime=0))
    os.replace(tmp, path)


class Relations:
    """relations.json (docs/MARKET-DATA.md): recipes from Blizzard's API;
    merchants, drops and farming zones from Efficient Games' world data
    (CC BY 4.0). Read leniently: a malformed entry is skipped."""

    def __init__(self, doc):
        if not isinstance(doc, dict) or doc.get("version") != 1:
            raise DataError("relations.json: unknown version")
        self.credit = clean_text(doc.get("credit"), 200)
        names = doc.get("names") if isinstance(doc.get("names"), dict) else {}

        def table(key):
            t = names.get(key) if isinstance(names.get(key), dict) else {}
            return {int(k): clean_text(v) for k, v in t.items() if str(k).isdigit() and clean_text(v)}

        self.npc, self.object, self.zone, self.item = table("npc"), table("object"), table("zone"), table("item")
        self.recipes = {}
        for rid, r in (doc.get("recipes") or {}).items():
            if not str(rid).isdigit() or not isinstance(r, dict):
                continue
            reagents = [(int(x[0]), int(x[1])) for x in r.get("r") or [] if isinstance(x, list) and len(x) == 2 and _int(x[0], 1) and _int(x[1], 1)]
            made = r.get("q") if isinstance(r.get("q"), list) and len(r.get("q")) == 2 else [1, 1]
            lo, hi = _int(made[0], 1) or 1, _int(made[1], 1) or 1
            if not reagents or not clean_text(r.get("n")):
                continue
            self.recipes[int(rid)] = {"id": int(rid), "name": clean_text(r.get("n")), "profession": clean_text(r.get("p"), 40),
                                      "category": clean_text(r.get("c"), 60), "item": _int(r.get("i"), 1), "made": (lo, max(lo, hi)), "reagents": reagents}
        self.made_by, self.used_in = {}, {}
        for r in sorted(self.recipes.values(), key=lambda r: r["id"]):
            if r["item"]:
                self.made_by.setdefault(r["item"], []).append(r)
            for item, _n in r["reagents"]:
                self.used_in.setdefault(item, []).append(r)

        def per_item(key):
            t = doc.get(key) if isinstance(doc.get(key), dict) else {}
            return {int(k): v for k, v in t.items() if str(k).isdigit() and isinstance(v, list)}

        self.sold, self.drops, self.farm = per_item("sold"), per_item("drops"), per_item("farm")

    def zone_name(self, m):
        return self.zone.get(m) if isinstance(m, int) else None

    def merchants(self, item):
        """[(name, zone or None, side or None, price, units)], cheapest a unit first."""
        out = []
        for e in self.sold.get(item, ()):
            if not isinstance(e, list) or len(e) < 5:
                continue
            npc, price, units = _int(e[0], 1), _int(e[1], 1), _int(e[2], 1) or 1
            name = self.npc.get(npc) if npc else None
            if not name or not price:
                continue
            side = e[4] if e[4] in ("alliance", "horde") else None
            out.append((name, self.zone_name(_int(e[3], 1)), side, price, units))
        return out

    def merchant_unit_price(self, item):
        """The cheapest a merchant sells one unit for, or None."""
        prices = [price / units for _n, _z, _s, price, units in self.merchants(item)]
        return round(min(prices)) if prices else None

    def sources(self, item):
        """[(kind, name, zone or None, chance or None, drops, windows, gathering)], likeliest first."""
        out = []
        for e in self.drops.get(item, ()):
            if not isinstance(e, list) or len(e) < 7 or e[0] not in ("npc", "object", "fishing", "item"):
                continue
            kind, sid = e[0], _int(e[1], 1)
            zone = self.zone_name(_int(e[2], 1))
            if kind == "npc":
                name = self.npc.get(sid)
            elif kind == "object":
                name = self.object.get(sid)
            elif kind == "fishing":
                name, zone = self.zone_name(sid), None
            else:
                name = None
            if not name and kind != "item":
                continue
            chance = e[3] if isinstance(e[3], (int, float)) and not isinstance(e[3], bool) and 0 < e[3] <= 50 else None
            drops, windows = _int(e[4]) or 0, _int(e[5]) or 0
            gathering = e[6] if e[6] in ("herbalism", "mining", "skinning") else None
            out.append((kind, name, zone, chance, drops, windows, gathering, sid))
        return out

    def zones(self, item):
        return [z for z in (self.zone_name(m) for m in self.farm.get(item, ()) if isinstance(m, int)) if z]


class Market:
    def __init__(self, index, current, history, registry=None, hotfixes=None):
        if not isinstance(index, dict) or index.get("version") != 1:
            raise DataError("index.json: unknown version")
        self.updated = index.get("updated") if ISO_RE.match(str(index.get("updated", ""))) else ""
        self.houses = []
        for h in index.get("houses") or []:
            if not isinstance(h, dict):
                continue
            key, region, ruleset, faction = (str(h.get(k, "")) for k in ("key", "region", "ruleset", "faction"))
            if not KEY_RE.match(key) or faction not in FACTIONS or not KEY_RE.match(region) or not KEY_RE.match(ruleset):
                continue
            self.houses.append({"key": key, "region": region, "ruleset": ruleset, "faction": faction,
                                "updated": h.get("updated") if ISO_RE.match(str(h.get("updated", ""))) else ""})

        def rank(order, value):
            return (order.index(value), value) if value in order else (len(order), value)

        self.houses.sort(key=lambda h: (rank(ORDER_REGION, h["region"]), rank(ORDER_RULESET, h["ruleset"]), rank(ORDER_FACTION, h["faction"])))
        self.house = {h["key"]: h for h in self.houses}
        if not self.houses:
            raise DataError("index.json: no houses")

        self.items = {}
        for sid, meta in (index.get("items") or {}).items():
            if not str(sid).isdigit() or not isinstance(meta, dict):
                continue
            name = clean_text(meta.get("name"))
            if not name:
                continue
            quality = _int(meta.get("quality"))
            self.items[int(sid)] = {
                "name": name,
                "name_it": clean_text(meta.get("name_it")) or None,
                # German, French and Spanish: only published for the app's
                # item names (/prices/names.json), never shown on the pages.
                "name_de": clean_text(meta.get("name_de")) or None,
                "name_fr": clean_text(meta.get("name_fr")) or None,
                "name_es": clean_text(meta.get("name_es")) or None,
                "quality": min(max(quality or 0, 0), 5),
                "class": clean_text(meta.get("class"), 60),
                "subclass": clean_text(meta.get("subclass"), 60),
                "vendor": _int(meta.get("vendor")) or None,
                "stack": _int(meta.get("stack"), 1),
                # The icon's file name on Blizzard's image service, only as
                # a plain name (it goes into an address).
                "icon": meta.get("icon") if isinstance(meta.get("icon"), str) and ICON_RE.match(meta.get("icon")) else None,
            }

        days = history.get("days") if isinstance(history, dict) else None
        if not isinstance(days, list) or not days or not all(isinstance(d, str) and DAY_RE.match(d) for d in days):
            raise DataError("history.json: no days")
        self.days = days[-90:]
        shift = len(days) - len(self.days)
        self.last = len(self.days) - 1

        self.current = {}
        for key, rows in ((current or {}).get("houses") or {}).items():
            if key not in self.house or not isinstance(rows, dict):
                continue
            out = {}
            for sid, row in rows.items():
                if not str(sid).isdigit() or int(sid) not in self.items or not isinstance(row, list) or len(row) < 5:
                    continue
                market, low, qty, auctions = (_int(x) for x in row[:4])
                sales = row[4] if isinstance(row[4], (int, float)) and not isinstance(row[4], bool) and row[4] >= 0 else None
                if not market or not low or not qty:
                    continue
                # (…, the last 24 hours' sales a day, the last seven days'):
                # the sixth element only in files written since it exists.
                out[int(sid)] = (market, low, qty, auctions or 0, None if sales is None else round(float(sales), 1),
                                 _week(row[5]) if len(row) > 5 else None)
            self.current[key] = out
        self.history = {}
        for key, rows in (history.get("houses") or {}).items():
            if key not in self.house or not isinstance(rows, dict):
                continue
            out = {}
            for sid, series in rows.items():
                if not str(sid).isdigit() or int(sid) not in self.items or not isinstance(series, list):
                    continue
                points = []
                for p in series:
                    if not isinstance(p, list) or len(p) < 4:
                        continue
                    d, market, low, qty = (_int(x) for x in p[:4])
                    if d is None or market is None or not market:
                        continue
                    d -= shift
                    if 0 <= d <= self.last:
                        points.append((d, market, low or market, qty or 0))
                if points:
                    points.sort()
                    out[int(sid)] = points
            self.history[key] = out

        self._stats = {}
        self._bargains = {}
        self._measured = {}
        # The hotfixes that moved prices (the repository's calendar unless
        # given), and each item's changes of level, by region.
        self.hotfixes = read_hotfixes() if hotfixes is None else hotfixes
        self._levels = {}
        self.relations = None
        # The living guides (leveling, dungeons, farming), when given.
        self.guides = {}
        # The data's day (UTC): the day a price seen now is dated.
        self.today = self.updated[:10] if self.updated else self.days[-1]
        self.listed = sorted(i for i in self.items if self._listed(i))
        self.registry = self._update_registry(registry)
        # Items the index no longer names (not on sale for longer than the
        # history): their page keeps the name the registry kept.
        for item, e in self.registry.items():
            if item not in self.items and e["name"]:
                self.items[item] = {"name": e["name"], "name_it": None, "quality": e["quality"], "class": "", "subclass": "", "vendor": None, "stack": None, "icon": None}
        self.slugs = {i: e["slug"] for i, e in self.registry.items() if i in self.items}
        # Every item with a page: the ones listed now and every one before.
        self.published = sorted(self.slugs)
        # The default house: the largest market (units on sale).
        self.default = max(self.houses, key=lambda h: (sum(r[2] for r in self.current.get(h["key"], {}).values()), -self.houses.index(h)))["key"]

    def set_relations(self, doc):
        self.relations = Relations(doc)

    def set_guide(self, name, doc):
        """A guide file (docs/MARKET-DATA.md): kept with only the houses
        this market has; its texts and numbers are checked as the pages use
        them."""
        if not isinstance(doc, dict) or doc.get("version") != 1:
            raise DataError(f"{name}.json: unknown version")
        houses = [h for h in doc.get("houses") or [] if isinstance(h, str) and h in self.house]
        if not houses:
            raise DataError(f"{name}.json: no house of this market")
        doc = clean_deep(doc)
        doc["houses"] = houses
        doc["updated"] = doc.get("updated") if ISO_RE.match(str(doc.get("updated", ""))) else ""
        self.guides[name] = doc

    # ---------------------------------------------------------- price levels

    def changes(self, item):
        """The hotfixes that moved an item, oldest first: [(hotfix, group)],
        the first group naming it (listed, or of its class and subclass and
        not excepted)."""
        if item not in self._levels:
            meta = self.items.get(item) or {}
            cls, sub = (meta.get("class") or "").lower(), (meta.get("subclass") or "").lower()
            out = []
            for h in self.hotfixes:
                for g in h["groups"]:
                    if item in g["items"] or (g["class"] and item not in g["except"] and cls == g["class"] and (g["subclass"] is None or sub == g["subclass"])):
                        out.append((h, g))
                        break
            self._levels[item] = out
        return self._levels[item]

    def level(self, item, region, day=None):
        """The latest hotfix that moved `item` in `region` by `day` (ISO, the
        data's day when None): (hotfix, group) or None."""
        day = day or self.today
        for h, g in reversed(self.changes(item)):
            if h["date"] <= day and (region is None or region in h["regions"]):
                return h, g
        return None

    def level_index(self, item, region, d):
        """The first day index whose prices count on day index `d`: that of
        the item's new level when a hotfix moved it (past `d` on the hotfix's
        own day: none count yet), else 0."""
        lv = self.level(item, region, self.days[d] if 0 <= d < len(self.days) else None)
        return bisect.bisect_left(self.days, lv[0]["from"]) if lv else 0

    def level_note(self, item):
        """The line an item's page shows while its 30-day median still looks
        back before a hotfix that moved it: "New price level since 17 Dec
        (hotfix: twice the herbs per node)", with the regions when the hotfix
        is not in all of the data's; and Blizzard's notes. (text, source) or
        None."""
        regions = sorted({h["region"] for h in self.houses}, key=lambda r: (ORDER_REGION.index(r) if r in ORDER_REGION else 9, r))
        found = [(lv, r) for r in regions for lv in [self.level(item, r)] if lv]
        if not found:
            return None
        h, g = max((lv for lv, _r in found), key=lambda lv: lv[0]["date"])
        if self.today >= (datetime.date.fromisoformat(h["from"]) + datetime.timedelta(days=LEVEL_NOTE_DAYS)).isoformat():
            return None
        text = f"New price level since {short_date(h['date'])} (hotfix: {g['note']})"
        where = [r for _lv, r in found if _lv[0] is h]
        if len(where) < len(regions):
            text += " in " + " and ".join(REGIONS.get(r, r.upper()) for r in where)
        return text + ".", h["source"]

    # ---------------------------------------------------------- items

    def _listed(self, item):
        since = self.last - (LISTED_DAYS - 1)
        for key in self.house:
            if item in self.current.get(key, {}):
                return True
            if any(d >= since and q > 0 for d, _m, _l, q in self.history.get(key, {}).get(item, ())):
                return True
        return False

    def on_sale(self, item):
        """On sale at some house in the last snapshot."""
        return any(item in self.current.get(h["key"], {}) for h in self.houses)

    def _observed(self, item):
        """(first day listed in the history, last day listed in it, the last
        price seen: {market, min, house, date} or None). A price on sale now
        is the house with the most units; else the last day listed, the
        house with the most units that day."""
        first = last_day = None
        last = None
        best = None
        for h in self.houses:
            row = self.current.get(h["key"], {}).get(item)
            if row and (best is None or row[2] > best[0][2]):
                best = (row, h["key"])
        if best:
            last = {"market": best[0][0], "min": best[0][1], "house": best[1], "date": self.today}
        top = None
        for h in self.houses:
            for d, m, low, q in self.history.get(h["key"], {}).get(item, ()):
                if q <= 0:
                    continue
                first = d if first is None else min(first, d)
                last_day = d if last_day is None else max(last_day, d)
                if top is None or (d, q) > (top[0], top[3]):
                    top = (d, m, low, q, h["key"])
        if last is None and top:
            last = {"market": top[1], "min": top[2], "house": top[4], "date": self.days[top[0]]}
        return (self.days[first] if first is not None else None, self.days[last_day] if last_day is not None else None, last)

    def _update_registry(self, prev):
        """The registry after this data: every id it had (slug unchanged,
        dates and last price brought up to date) and the items listed now
        that it did not have (assign_slugs)."""
        prev = prev or {}
        slugs = assign_slugs({i: e["slug"] for i, e in prev.items()}, [i for i in self.listed if i not in prev],
                             {i: self.items[i]["name"] for i in self.listed})
        out = {}
        for item in sorted(slugs):
            old = prev.get(item) or {}
            meta = self.items.get(item)
            first, last_day, last = self._observed(item) if meta else (None, None, None)
            now = bool(meta) and self.on_sale(item)
            old_last = old.get("last")
            if last is None or (old_last and not now and old_last["date"] > last["date"]):
                last = old_last
            firsts = [x for x in (old.get("first"), first, self.today if now else None) if x]
            seen = [x for x in (old.get("last_seen"), last_day, (old_last or {}).get("date")) if x]
            out[item] = {
                "slug": slugs[item],
                "name": meta["name"] if meta else old.get("name"),
                "quality": meta["quality"] if meta else old.get("quality", 0),
                "first": min(firsts) if firsts else self.today,
                "last_seen": None if now else (max(seen) if seen else self.today),
                "last": last,
            }
        return out

    def registry_doc(self):
        """The registry as slugs.json (ids in order)."""
        return {"version": REGISTRY_VERSION, "items": {str(i): e for i, e in sorted(self.registry.items())}}

    def gone_since(self, item):
        """The last day an item not on sale anywhere now was on sale, or None
        while it is on sale."""
        e = self.registry.get(item)
        return e["last_seen"] if e else None

    def lastmod(self, item):
        """An item page's last change: the data's day while it is on sale,
        else the last day it was."""
        return self.today if self.on_sale(item) else (self.gone_since(item) or self.today)

    def collides(self, item):
        return self.slugs[item] != slug_of(self.items[item]["name"])

    def label(self, key):
        h = self.house[key]
        return f"{REGIONS.get(h['region'], h['region'].upper())} {RULESETS.get(h['ruleset'], h['ruleset'].title())} {FACTIONS[h['faction']]}"

    def stats(self, key, item):
        """One item at one house: {market, low, qty, auctions, sales, week,
        words, median, change7, before (the price seven days ago), now (on sale now), seen (the day of market
        and low)}, or None. `sales`: the sales a day the pages count on (the
        median of the last seven days, else the last 24 hours'); `week`:
        the seven days' (median, low, high, auctions, days) or None;
        `words`: sales_words(). Not on sale there now: market and low are
        the last day's it was, with no quantity, sales or 7-day change."""
        cache = self._stats.get((key, item), False)
        if cache is not False:
            return cache
        cur = self.current.get(key, {}).get(item)
        series = self.history.get(key, {}).get(item, ())
        if not cur and not series:
            self._stats[(key, item)] = None
            return None
        if cur:
            market, low, qty, auctions, sales, week = cur
            if week:
                sales = week[0]
            seen = self.last
        else:
            # Not on sale there now: the last day it was (a past price, which
            # the pages say is one).
            listed = [p for p in series if p[3] > 0] or list(series)
            seen, market, low, qty = listed[-1]
            auctions, sales, week = 0, None, None
        # An item a hotfix moved counts only the days of its new level.
        lo = self.level_index(item, self.house[key]["region"], self.last)
        recent = [m for d, m, _l, _q in series if d >= max(self.last - 29, lo)]
        median = round(statistics.median(recent)) if len(recent) >= 3 else None
        then = [m for d, m, _l, _q in series if max(self.last - 9, lo) <= d <= self.last - 7]
        change7 = round((market / then[-1] - 1) * 100, 1) if cur and then and then[-1] else None
        out = {"market": market, "low": low, "qty": qty, "auctions": auctions, "sales": sales, "week": week,
               "words": sales_words(sales, week) if cur else None, "median": median, "change7": change7,
               "before": then[-1] if change7 is not None else None, "now": bool(cur), "seen": seen}
        self._stats[(key, item)] = out
        return out

    def series(self, key, item, days=90):
        """(day index, market value) for the chart, the last `days` days."""
        return [(d, m) for d, m, _l, _q in self.history.get(key, {}).get(item, ()) if d > self.last - days]

    def related(self, item, n=6):
        """Listed items of the same class and subclass, the most traded first."""
        meta = self.items[item]
        same = [i for i in self.listed if i != item and self.items[i]["class"] == meta["class"] and self.items[i]["subclass"] == meta["subclass"]]

        def weight(i):
            s = self.stats(self.default, i)
            return (-(s["sales"] or 0) if s else 0, -(s["market"] if s else 0), i)

        return sorted(same, key=weight)[:n]

    # ---------------------------------------------------------- the hub's lists

    def lists(self, key):
        """The hub's lists for one house: {name: [(item, a, b), …]}; "traded"
        (by sales a day, `a` the words that say them) is empty while sales
        are not measured, and "listed" (by units on sale) stands in for it."""
        house = self.house[key]
        rows = self._list_rows(key)
        net = 1 - cut(house["faction"])

        def liquid(s):
            return (s["sales"] or 0) >= 1 or s["qty"] >= 10

        traded = sorted((r for r in rows if r[1]["sales"]), key=lambda r: (-r[1]["sales"], -r[1]["market"], r[0]))
        # The most auctions, then units: counted in units, ammunition and
        # stacks of junk bury the goods players actually trade.
        listed = sorted(rows, key=lambda r: (-r[1]["auctions"], -r[1]["qty"], r[0]))
        measured = self.sales_measured(key)
        now = len(self.days) - 1
        moving = [r for r in rows if r[1]["change7"] is not None and r[1]["median"] and r[1]["market"] >= 10
                  and (self.mover(key, r[0], now, r[1]["before"], r[1]["market"]) if measured else liquid(r[1]))]
        risers = sorted((r for r in moving if r[1]["change7"] >= 5), key=lambda r: (-r[1]["change7"], r[0]))
        fallers = sorted((r for r in moving if r[1]["change7"] <= -5), key=lambda r: (r[1]["change7"], r[0]))
        vendor = []
        under = []
        for item, s in rows:
            v = self.items[item]["vendor"]
            if not v:
                continue
            gain = s["market"] * net - v
            if gain > 0 and liquid(s):
                # Goods that stack first (one high ask on a rare piece of gear
                # is no lesson), then the gain a unit weighted by the units on
                # sale, up to 50: what can really be sold so.
                meta = self.items[item]
                stacks = (meta["stack"] or 1) > 1 or meta["class"] in COMMODITY_CLASSES
                vendor.append((item, s, (1 if stacks else 0, gain * min(s["qty"], 50))))
            # Worth the trip to a merchant: at least 10c and 5% a unit.
            if v - s["low"] >= max(10, v * 0.05):
                under.append((item, s, v - s["low"]))
        vendor.sort(key=lambda r: (-r[2][0], -r[2][1], r[0]))
        under.sort(key=lambda r: (-r[2], r[0]))
        return {
            "traded": [(i, s["words"][1], s["market"]) for i, s in traded[:LIST_SIZE]],
            "listed": [(i, s["auctions"], s["market"]) for i, s in listed[:LIST_SIZE]],
            "risers": [(i, s["change7"], s["market"]) for i, s in risers[:LIST_SIZE]],
            "fallers": [(i, s["change7"], s["market"]) for i, s in fallers[:LIST_SIZE]],
            "vendor": [(i, s["market"], self.items[i]["vendor"]) for i, s, _g in vendor[:LIST_SIZE]],
            "under": [(i, s["low"], self.items[i]["vendor"]) for i, s, _g in under[:LIST_SIZE]],
            "cheap": self.bargains(key),
        }

    def mover(self, key, item, d, before, after):
        """Whether a change of price from `before` to `after` on day index
        `d` may rank among the risers and fallers (MOVER_*). The sales a day
        are those measured now: the history keeps none."""
        row = self.current.get(key, {}).get(item)
        sales = row[4] if row and row[4] else 0
        if sales < MOVER_SALES or sales * after < MOVER_GOLD or (self.items[item]["class"] or "").lower() in GEAR:
            return False
        week = [m for i, m, _low, _qty in self.history.get(key, {}).get(item, ()) if d - 7 < i <= d]
        if not week:
            return False
        mid = statistics.median(week)
        return all(mid / MOVER_HELD <= p <= mid * MOVER_HELD for p in (before, after))

    def sales_measured(self, key):
        """Whether the sales a day are measured on house `key`."""
        if key not in self._measured:
            self._measured[key] = any(row[4] for row in self.current.get(key, {}).values())
        return self._measured[key]

    def bargains(self, key):
        """The house's bargains to resell, by the app's own rule
        (scorecard.app_bargains): [(item, lowest price, the price it is
        counted on to resell at)], the most to earn first. Every one is
        followed and scored on the scorecard's page."""
        if key not in self._bargains:
            import scorecard  # which reads this module
            self._bargains[key] = [(i, low, resale) for i, low, resale, _qty, _sales in scorecard.app_bargains(self, key)]
        return self._bargains[key]

    def _list_rows(self, key):
        """(item, stats) of the items the lists may show on house `key`: on
        sale now with enough auctions and units."""
        rows = []
        for item in self.current.get(key, {}):
            if item in self.slugs:
                s = self.stats(key, item)
                if s["auctions"] >= LIST_MIN_AUCTIONS and s["qty"] >= LIST_MIN_QUANTITY:
                    rows.append((item, s))
        return rows

    def use_flip_memory(self, memory):
        """The memory of the flips seen at earlier builds (read_flip_memory)."""
        self.flip_memory = memory or {}
        self.flip_seen = {}

    def use_flip_samples(self, samples):
        """The day's hourly market values (read_flip_samples): a flip under
        the merchant's price at each of the day's latest collections counts
        from the first of them, even when the memory started later."""
        self.flip_samples = samples or {}

    def flip_memory_doc(self):
        """What the next build remembers: the flips worked out now."""
        return {"version": 1, "houses": {k: {str(i): list(v) for i, v in sorted(rows.items())} for k, rows in sorted(self.flip_seen.items())}}

    def _flip_hours(self, key, item, s, vendor=None):
        """How many hours an item has been a flip at every build: from the
        memory of the builds before, or from the day's hourly values when
        they go back further (0 when first seen now and unknown before);
        and the note for the next build (its lowest price, units and
        auctions now, for the record). `vendor`: what the merchant pays."""
        h = self.house.get(key) or {}
        now = _epoch(h.get("updated") or self.updated)
        if now is None:
            return 0.0
        mine = (s["low"], s["qty"], s["auctions"])
        before = getattr(self, "flip_memory", {}).get(key, {}).get(item)
        since = before[3] if before and before[3] <= now else now
        # The day's collections, newest last: under the merchant's price at
        # each of the latest n, it has been a flip for at least n - 1 hours
        # (a collection missed makes it longer, never shorter).
        values = getattr(self, "flip_samples", {}).get(key, {}).get(item) or []
        if vendor:
            n = 0
            for value in reversed(values):
                if value >= vendor:
                    break
                n += 1
            if n >= 2:
                since = min(since, now - (n - 1) * 3600)
        getattr(self, "flip_seen", {}).setdefault(key, {})[item] = mine + (since,)
        return round((now - since) / 3600, 1)

    def best_flip(self, key):
        """The best opportunity on house `key`: an item on sale below what a
        merchant pays, with its market value (the cheapest 15 to 30% of the
        units) below it too, so it is more than one cheap listing; the most
        to gain at the market value counting up to FLIP_UNITS units. One
        that has been a flip at every build for FLIP_STALE hours or more is
        passed over. (item, lowest, market value, merchant price, units,
        auctions, hours unchanged) or None."""
        if not hasattr(self, "flip_seen"):
            self.use_flip_memory({})
        best = None
        for item, s in self._list_rows(key):
            v = self.items[item]["vendor"]
            if not v or s["market"] >= v or v - s["low"] < max(10, v * 0.05):
                continue
            hours = self._flip_hours(key, item, s, v)
            if hours >= FLIP_STALE:
                continue
            score = (v - s["market"]) * min(s["qty"], FLIP_UNITS)
            if best is None or (score, -item) > (best[0], -best[1][0]):
                best = (score, (item, s["low"], s["market"], v, s["qty"], s["auctions"], hours))
        return best[1] if best else None

    def arbitrage(self):
        """Blackwater against each faction house of the same region and
        ruleset, both ways: [(region, ruleset, rows, count)], rows (the most
        gained a unit counting up to 10 auctions first, ARB_TOP of `count`): (item, buy house, sell
        house, buy price, sell price, net gain a unit, gain %, buy auctions,
        sell auctions). Bought at the market value (the cheapest 15 to 30% of
        the units); sold at the lower of the market value and its 30-day
        median, less the selling house's cut; ARB_MIN_AUCTIONS auctions on
        both sides; no selling price far above the item's usual value
        across houses (ARB_MAX_REF, ARB_MAX_RETURN)."""
        groups = {}
        for h in self.houses:
            groups.setdefault((h["region"], h["ruleset"]), []).append(h)
        refs = {}

        def ref(item):
            if item not in refs:
                values = [self.current[h["key"]][item][0] for h in self.houses
                          if item in self.current.get(h["key"], {}) and self.current[h["key"]][item][3] >= ARB_MIN_AUCTIONS]
                refs[item] = statistics.median(values) if len(values) >= ARB_REF_HOUSES else None
            return refs[item]

        out = []
        for (region, ruleset), hs in groups.items():
            bw = next((h for h in hs if h["faction"] == "blackwater"), None)
            if not bw:
                continue
            rows = []
            for f in hs:
                if f is bw:
                    continue
                for buy, sell in ((f, bw), (bw, f)):
                    at_sell = self.current.get(sell["key"], {})
                    for item, rb in self.current.get(buy["key"], {}).items():
                        rs = at_sell.get(item)
                        if not rs or item not in self.slugs or rb[3] < ARB_MIN_AUCTIONS or rs[3] < ARB_MIN_AUCTIONS:
                            continue
                        median = self.stats(sell["key"], item)["median"]
                        price = min(rs[0], median) if median else rs[0]
                        gain = price * (1 - cut(sell["faction"])) - rb[0]
                        if gain < max(ARB_FLOOR, rb[0] * ARB_MIN_GAIN) or gain > rb[0] * ARB_MAX_RETURN / 100:
                            continue
                        r = ref(item)
                        if r is None or price <= r * ARB_MAX_REF:
                            rows.append((item, buy["key"], sell["key"], rb[0], price, round(gain), round(gain / rb[0] * 100, 1), rb[3], rs[3]))
            # The most to gain counting up to 10 auctions on the thinner side:
            # a gap on a traded good before one on a single rare piece.
            rows.sort(key=lambda r: (-r[5] * min(r[7], r[8], 10), r[0], r[1]))
            out.append((region, ruleset, rows[:ARB_TOP], len(rows)))
        return out

    def spread(self, key, item):
        """Blackwater against the two faction houses of the same region and
        ruleset, after each house's cut: (buy house, sell house, net gain per
        unit) when buying at one and selling at another nets 10% or more."""
        h = self.house[key]
        group = [x for x in self.houses if x["region"] == h["region"] and x["ruleset"] == h["ruleset"]]
        if not any(x["faction"] == "blackwater" for x in group) or len(group) < 2:
            return None
        best = None
        for buy in group:
            sb = self.stats(buy["key"], item)
            if not sb or not sb["now"]:
                continue
            for sell in group:
                if sell is buy or "blackwater" not in (buy["faction"], sell["faction"]):
                    continue
                ss = self.stats(sell["key"], item)
                if not ss or not ss["now"]:
                    continue
                gain = ss["market"] * (1 - cut(sell["faction"])) - sb["low"]
                if gain >= sb["low"] * 0.10 and (best is None or gain > best[2]):
                    best = (buy["key"], sell["key"], round(gain))
        return best

    # ---------------------------------------------------------- daily reports

    def report_houses(self):
        """The houses the daily report covers, in the site's order."""
        return [h["key"] for h in self.houses if h["region"] in REPORT_REGIONS and h["ruleset"] in REPORT_RULESETS]

    def complete_days(self):
        """Indices of the days that are over: every day before the one the
        data was last updated on (today's point changes until midnight UTC)."""
        today = (self.updated or "")[:10]
        return [d for d, day in enumerate(self.days) if not today or day < today]

    def report_days(self):
        """The days a report can be written for, newest first: complete, and
        the calendar day before them in the history too."""
        out = []
        for d in self.complete_days():
            if d >= 1 and _next_day(self.days[d - 1]) == self.days[d]:
                out.append(d)
        return sorted(out, reverse=True)[:REPORT_ARCHIVE]

    def first_report(self):
        """(the first report's day, the day it is published) while there is
        none yet."""
        first = _next_day(self.days[0])
        return first, _next_day(first)

    def reports(self, days=None):
        """{day index: {house: report}} for `days` (default: every report
        day). A report: {"risers"/"fallers": [(item, before, now, change %)],
        "listed": [(item, units, market)], "highs"/"lows": [(item, now, the
        30-day high or low before)], "moved": items compared, "median": the
        median change % of those, "count": items listed, "count_before"}."""
        days = set(self.report_days() if days is None else days)
        out = {d: {} for d in days}
        for key in self.report_houses():
            region = self.house[key]["region"]
            measured = self.sales_measured(key)
            per_day = {d: {"risers": [], "fallers": [], "listed": [], "highs": [], "lows": [], "changes": [], "count": 0, "count_before": 0} for d in days}
            for item, series in self.history.get(key, {}).items():
                if item not in self.slugs:
                    continue
                # A new high or low counts only the days of the item's price
                # level, when a hotfix moved it (the day's move stays news).
                moved = bool(self.changes(item))
                markets = [m for _d, m, _l, _q in series]
                lo = 0
                for n, (d, market, _low, qty) in enumerate(series):
                    if d + 1 in per_day and qty > 0:
                        per_day[d + 1]["count_before"] += 1
                    if d not in per_day:
                        continue
                    r = per_day[d]
                    if qty > 0:
                        r["count"] += 1
                        r["listed"].append((qty, market, item))
                    if qty < REPORT_MIN_UNITS or market < REPORT_FLOOR:
                        continue
                    while series[lo][0] < d - REPORT_WINDOW:
                        lo += 1
                    if moved:
                        first = self.level_index(item, region, d)
                        while lo < n and series[lo][0] < first:
                            lo += 1
                    if n >= 1 and series[n - 1][0] == d - 1:
                        _pd, before, _pl, pqty = series[n - 1]
                        if pqty >= REPORT_MIN_UNITS and before >= REPORT_FLOOR:
                            change = (market / before - 1) * 100
                            r["changes"].append(change)
                            if abs(change) < REPORT_MIN_MOVE or (measured and not self.mover(key, item, d, before, market)):
                                pass
                            elif change > 0:
                                r["risers"].append((change, item, before, market))
                            else:
                                r["fallers"].append((-change, item, before, market))
                    if n - lo >= REPORT_MIN_POINTS:
                        high, low = max(markets[lo:n]), min(markets[lo:n])
                        if low <= market <= high or (measured and not self.mover(key, item, d, market, market)):
                            pass
                        elif market > high:
                            r["highs"].append((market / high, item, market, high))
                        else:
                            r["lows"].append((low / market, item, market, low))
            for d, r in per_day.items():
                if not r["count"]:
                    continue

                def top(rows, n):
                    return heapq.nlargest(n, rows, key=lambda x: (x[0], -x[1]))

                out[d][key] = {
                    "risers": [(i, b, m, round(c, 1)) for c, i, b, m in top(r["risers"], REPORT_TOP)],
                    "fallers": [(i, b, m, round(-c, 1)) for c, i, b, m in top(r["fallers"], REPORT_TOP)],
                    "listed": [(i, q, m) for q, m, i in heapq.nlargest(REPORT_TOP, r["listed"], key=lambda x: (x[0], -x[2]))],
                    "highs": [(i, m, h) for _x, i, m, h in top(r["highs"], REPORT_EXTREMES)],
                    "lows": [(i, m, h) for _x, i, m, h in top(r["lows"], REPORT_EXTREMES)],
                    "moved": len(r["changes"]),
                    "median": round(statistics.median(r["changes"]), 1) if r["changes"] else None,
                    "count": r["count"], "count_before": r["count_before"],
                }
        return out

    def report_featured(self, rep):
        """The houses a day's report leads with: EU and US Normal Alliance
        when they are in it, otherwise its first two."""
        keys = [k for k in ("eu-normal-alliance", "us-normal-alliance") if k in rep]
        return keys or list(rep)[:2]

    def report_sentence(self, r, key, shown=str):
        """One house's day in one sentence (the pages and the Discord post);
        `shown`: how an item's name is written there."""
        head = "On " + self.label(key)
        up, down = r["risers"][:1], r["fallers"][:1]

        def name(i):
            return shown(self.items[i]["name"])

        if up and down:
            s = f"{head}, {name(up[0][0])} rose the most ({pct_text(up[0][3])}) and {name(down[0][0])} fell the most ({pct_text(down[0][3])})"
        elif up:
            s = f"{head}, {name(up[0][0])} rose the most ({pct_text(up[0][3])})"
        elif down:
            s = f"{head}, {name(down[0][0])} fell the most ({pct_text(down[0][3])})"
        else:
            return f"{head}, no item listed in quantity moved in price."
        if r["median"] is not None and r["moved"] >= 10:
            s += f"; the median change over {r['moved']:,} items was {pct_text(r['median'])}"
        return s + "."

    def search_index(self):
        """[[id, name, slug, quality, Italian name or "", icon or ""], …], for
        /prices/search.json: every item with a page."""
        return [[i, self.items[i]["name"], self.slugs[i], self.items[i]["quality"], self.items[i]["name_it"] or "", self.items[i].get("icon") or ""] for i in self.published]


if __name__ == "__main__":
    # python3 site/market.py seed <search.json> <slugs.json.gz>: the first
    # registry, from the search index of the pages already live (site.yml).
    if len(sys.argv) == 4 and sys.argv[1] == "seed":
        with open(sys.argv[2], encoding="utf-8") as f:
            seeded = registry_from_search(json.load(f), datetime.datetime.now(datetime.timezone.utc).date().isoformat())
        write_registry(sys.argv[3], seeded)
        read_registry(sys.argv[3])  # the same checks as a build's
        print(f"slug registry seeded with {len(seeded['items'])} items in {sys.argv[3]}")
    else:
        sys.exit("usage: python3 site/market.py seed <search.json> <slugs.json.gz>")
