"""The market data behind the public price pages (/prices/, /items/<slug>/).

The hourly collector publishes three gzip JSON files in one folder
(MARKET_DATA): index.json.gz (the houses and the items' names),
current.json.gz (each house's latest snapshot) and history.json.gz (each
house's daily values, up to 90 days). This module reads and checks them and
works out what the pages show: per item and house the market value, the
lowest price, the quantity, sales a day, the 30-day median and the change
over 7 days; per house the lists of the hub page; the items' addresses.

Without MARKET_DATA nothing here runs and the site has no market pages.
Python's standard library only.
"""
import gzip
import json
import os
import re
import statistics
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
    """The market in `folder`, or None when there is no folder to read."""
    if not folder:
        return None
    folder = os.path.abspath(folder)
    paths = {name: os.path.join(folder, name + ".json.gz") for name in ("index", "current", "history")}
    missing = [p for p in paths.values() if not os.path.isfile(p)]
    if missing:
        raise DataError("MARKET_DATA: missing " + ", ".join(missing))
    return Market(_read(paths["index"]), _read(paths["current"]), _read(paths["history"]))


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
        self.listed = sorted(i for i in self.items if self._listed(i))
        self.slugs = self._make_slugs()
        # The default house: the largest market (units on sale).
        self.default = max(self.houses, key=lambda h: (sum(r[2] for r in self.current.get(h["key"], {}).values()), -self.houses.index(h)))["key"]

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

    def search_index(self):
        """[[id, name, slug, quality, Italian name or ""], …], for /prices/search.json."""
        return [[i, self.items[i]["name"], self.slugs[i], self.items[i]["quality"], self.items[i]["name_it"] or ""] for i in self.listed]
