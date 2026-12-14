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

Without MARKET_DATA nothing here runs and the site has no market pages.
Python's standard library only.
"""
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
REPORT_MIN_MOVE = 1.0
REPORT_TOP = 10
REPORT_EXTREMES = 5
REPORT_WINDOW = 30
REPORT_MIN_POINTS = 7
REPORT_ARCHIVE = 90
# An item counts as listed when it was on sale at some house in this many
# last days.
LISTED_DAYS = 30
KEY_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
ISO_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})$")
DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


class DataError(Exception):
    pass


def cut(faction):
    return CUT.get(faction, FACTION_CUT)


def clean_text(value, limit=120):
    """A name from the data, as text: no control characters, one line."""
    if not isinstance(value, str):
        return ""
    value = "".join(ch for ch in value if unicodedata.category(ch)[0] != "C")
    return re.sub(r"\s+", " ", value).strip()[:limit]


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


def _read(path):
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        raise DataError(f"{path}: {e}") from e


def load(folder):
    """The market in `folder`, or None when there is no folder to read.
    relations.json.gz (recipes, merchants, drops) is optional."""
    if not folder:
        return None
    folder = os.path.abspath(folder)
    paths = {name: os.path.join(folder, name + ".json.gz") for name in ("index", "current", "history")}
    missing = [p for p in paths.values() if not os.path.isfile(p)]
    if missing:
        raise DataError("MARKET_DATA: missing " + ", ".join(missing))
    m = Market(_read(paths["index"]), _read(paths["current"]), _read(paths["history"]))
    rel = os.path.join(folder, "relations.json.gz")
    if os.path.isfile(rel):
        try:
            m.set_relations(_read(rel))
        except DataError as e:
            print(f"relations.json.gz left out: {e}", file=sys.stderr)
    return m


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
    def __init__(self, index, current, history):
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
                "quality": min(max(quality or 0, 0), 5),
                "class": clean_text(meta.get("class"), 60),
                "subclass": clean_text(meta.get("subclass"), 60),
                "vendor": _int(meta.get("vendor")) or None,
                "stack": _int(meta.get("stack"), 1),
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
                out[int(sid)] = (market, low, qty, auctions or 0, None if sales is None else round(float(sales), 1))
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
        self.relations = None
        self.listed = sorted(i for i in self.items if self._listed(i))
        self.slugs = self._make_slugs()
        # The default house: the largest market (units on sale).
        self.default = max(self.houses, key=lambda h: (sum(r[2] for r in self.current.get(h["key"], {}).values()), -self.houses.index(h)))["key"]

    def set_relations(self, doc):
        self.relations = Relations(doc)

    # ---------------------------------------------------------- items

    def _listed(self, item):
        since = self.last - (LISTED_DAYS - 1)
        for key in self.house:
            if item in self.current.get(key, {}):
                return True
            if any(d >= since and q > 0 for d, _m, _l, q in self.history.get(key, {}).get(item, ())):
                return True
        return False

    def _make_slugs(self):
        """Each listed item's address: its English name; when names collide
        the lowest id keeps the plain form and the others add their id."""
        groups = {}
        for item in self.listed:
            groups.setdefault(slug_of(self.items[item]["name"]), []).append(item)
        out = {}
        for base, ids in groups.items():
            for n, item in enumerate(sorted(ids)):
                out[item] = base if n == 0 else f"{base}-{item}"
        return out

    def collides(self, item):
        return self.slugs[item] != slug_of(self.items[item]["name"])

    def label(self, key):
        h = self.house[key]
        return f"{REGIONS.get(h['region'], h['region'].upper())} {RULESETS.get(h['ruleset'], h['ruleset'].title())} {FACTIONS[h['faction']]}"

    def stats(self, key, item):
        """One item at one house: {market, low, qty, auctions, sales, median,
        change7, now (on sale now), seen (last day with a listing)}, or None."""
        cache = self._stats.get((key, item), False)
        if cache is not False:
            return cache
        cur = self.current.get(key, {}).get(item)
        series = self.history.get(key, {}).get(item, ())
        if not cur and not series:
            self._stats[(key, item)] = None
            return None
        if cur:
            market, low, qty, auctions, sales = cur
        else:
            _d, market, low, qty = series[-1]
            auctions, sales = 0, None
        recent = [m for d, m, _l, _q in series if d >= self.last - 29]
        median = round(statistics.median(recent)) if len(recent) >= 3 else None
        then = [m for d, m, _l, _q in series if self.last - 9 <= d <= self.last - 7]
        change7 = round((market / then[-1] - 1) * 100, 1) if then and then[-1] else None
        out = {"market": market, "low": low, "qty": qty, "auctions": auctions, "sales": sales, "median": median, "change7": change7,
               "now": bool(cur), "seen": series[-1][0] if series else self.last}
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
        (by sales a day) is empty while sales are not measured, and "listed"
        (by units on sale) stands in for it."""
        house = self.house[key]
        rows = []
        for item in self.current.get(key, {}):
            if item in self.slugs:
                s = self.stats(key, item)
                if s["auctions"] >= LIST_MIN_AUCTIONS and s["qty"] >= LIST_MIN_QUANTITY:
                    rows.append((item, s))
        net = 1 - cut(house["faction"])

        def liquid(s):
            return (s["sales"] or 0) >= 1 or s["qty"] >= 10

        traded = sorted((r for r in rows if r[1]["sales"]), key=lambda r: (-r[1]["sales"], -r[1]["market"], r[0]))
        # The most auctions, then units: counted in units, ammunition and
        # stacks of junk bury the goods players actually trade.
        listed = sorted(rows, key=lambda r: (-r[1]["auctions"], -r[1]["qty"], r[0]))
        moving = [r for r in rows if r[1]["change7"] is not None and r[1]["median"] and liquid(r[1]) and r[1]["market"] >= 10]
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
        cheap = sorted(
            (r for r in rows if r[1]["median"] and liquid(r[1]) and r[1]["low"] < r[1]["median"] * 0.85),
            key=lambda r: (r[1]["low"] / r[1]["median"], r[0]))
        return {
            "traded": [(i, s["sales"], s["market"]) for i, s in traded[:LIST_SIZE]],
            "listed": [(i, s["auctions"], s["market"]) for i, s in listed[:LIST_SIZE]],
            "risers": [(i, s["change7"], s["market"]) for i, s in risers[:LIST_SIZE]],
            "fallers": [(i, s["change7"], s["market"]) for i, s in fallers[:LIST_SIZE]],
            "vendor": [(i, s["market"], self.items[i]["vendor"]) for i, s, _g in vendor[:LIST_SIZE]],
            "under": [(i, s["low"], self.items[i]["vendor"]) for i, s, _g in under[:LIST_SIZE]],
            "cheap": [(i, s["low"], s["median"]) for i, s in cheap[:LIST_SIZE]],
        }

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
            per_day = {d: {"risers": [], "fallers": [], "listed": [], "highs": [], "lows": [], "changes": [], "count": 0, "count_before": 0} for d in days}
            for item, series in self.history.get(key, {}).items():
                if item not in self.slugs:
                    continue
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
                    if n >= 1 and series[n - 1][0] == d - 1:
                        _pd, before, _pl, pqty = series[n - 1]
                        if pqty >= REPORT_MIN_UNITS and before >= REPORT_FLOOR:
                            change = (market / before - 1) * 100
                            r["changes"].append(change)
                            if change >= REPORT_MIN_MOVE:
                                r["risers"].append((change, item, before, market))
                            elif change <= -REPORT_MIN_MOVE:
                                r["fallers"].append((-change, item, before, market))
                    if n - lo >= REPORT_MIN_POINTS:
                        high, low = max(markets[lo:n]), min(markets[lo:n])
                        if market > high:
                            r["highs"].append((market / high, item, market, high))
                        elif market < low:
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

    def report_sentence(self, r, key):
        """One house's day in one sentence (the pages and the Discord post)."""
        head = "On " + self.label(key)
        up, down = r["risers"][:1], r["fallers"][:1]

        def name(i):
            return self.items[i]["name"]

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
        """[[id, name, slug, quality, Italian name or ""], …], for /prices/search.json."""
        return [[i, self.items[i]["name"], self.slugs[i], self.items[i]["quality"], self.items[i]["name_it"] or ""] for i in self.listed]
