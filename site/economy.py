"""The market index (/markets/market-index/) and the weekly report
(/reports/<week>/): how the price of the goods players really trade moves,
house by house, in one number that does not change once it is published.

**The basket.** At each house, the BASKET goods (everything but weapons and
armor, whose pieces differ) that move the most gold a day: sales a day times
price, SALES sold a day and AUCTIONS auctions at least. Each weighs its share
of that gold, CAP at most. A house has an index when its goods move
MIN_TRADED a day: under it a handful of listings would be the whole number.

**A day's step.** The weighted mean of the goods' price changes (in logs)
from the day before to the day, with the basket chosen when the day before
was over: what traded then, not what turned out to rise. Goods missing on
either day are left out; a day with less than COVER of the basket's weight
has no step. A good's price is its daily market value held within HELD times
its median of the last WINDOW days, both ways: an absurd listing of one day
comes and goes without a trace, and a level that stays is followed as soon as
the median does. No price is dropped, so the steps add up to the change
between any two days and a spike never leaves the index lower or higher.

**The levels.** 100 on the first day of the record. A day enters once it is
over (UTC) and its level is never written again, so a figure quoted from the
page stays true. "All houses" is the mean of the houses' steps, each house
the same. Every step is worked out for all the goods and for each group
(GROUPS), with GROUP_MIN goods of it in the basket.

**The week.** A calendar week (Monday to Sunday, UTC) against the Sunday
before: the index by house and group, the goods that moved the most (the
median of their changes over the houses, held prices, in at least half the
houses), with what happened to the units on sale in the same week and the
hotfix that moved them, and how the bargains scored that week did. Written
once, the first time its Sunday is over, then kept as it is.

The record (economy.json.gz: ECONOMY, kept on the market-data release
between builds, and published as /prices/market-index.json, which can be
quoted and read back) holds the levels, each house's basket for the next day
and the weeks. It has no price of any single day.

Python's standard library only.
"""
import datetime
import gzip
import json
import math
import os
import re
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # noqa: E402

VERSION = 1
BASKET = 200
SALES = 5.0
AUCTIONS = 3
CAP = 0.05
MIN_TRADED = 20_000 * 10_000
COVER = 0.5
HELD = 2.0
WINDOW = 7
GEAR = market.GEAR
# The groups with a step of their own: (key, class, subclass or None for the
# whole class), as Blizzard's API names them, lower case.
GROUPS = (
    ("herb", "trade goods", "herb"),
    ("metal", "trade goods", "metal & stone"),
    ("cloth", "trade goods", "cloth"),
    ("leather", "trade goods", "leather"),
    ("enchanting", "trade goods", "enchanting"),
    ("elemental", "trade goods", "elemental"),
    ("consumable", "consumable", None),
)
COLUMNS = ("all",) + tuple(g[0] for g in GROUPS)
GROUP_MIN = 5
# The houses "all houses" needs on a day.
MIN_HOUSES = 3
KEEP_DAYS = 800
KEEP_WEEKS = 120
MOVES = 10
MOVE_LEAST = 5.0
DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
WEEK_RE = re.compile(r"^\d{4}-w\d{2}$")
KEY_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")


# ------------------------------------------------------------- the record

def empty():
    return {"version": VERSION, "updated": "", "houses": {}, "weeks": {}}


def _number(v, lo=None, hi=None):
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v):
        return None
    if (lo is not None and v < lo) or (hi is not None and v > hi):
        return None
    return float(v)


def _levels(rows):
    """{day: [level or None, a column each]} of the file, checked, in order."""
    out = {}
    for d, row in sorted(rows.items()) if isinstance(rows, dict) else ():
        if DAY_RE.match(str(d)) and isinstance(row, list) and len(row) == len(COLUMNS):
            levels = [_number(v, 1e-6, 1e9) for v in row]
            if levels[0] is not None:
                out[d] = levels
    return out


def _week(w):
    """One week of the file, checked, or None."""
    if not isinstance(w, dict) or not all(DAY_RE.match(str(w.get(k, ""))) for k in ("base", "from", "to")):
        return None
    index = {}
    for key, row in (w.get("index") if isinstance(w.get("index"), dict) else {}).items():
        if KEY_RE.match(str(key)) and isinstance(row, list) and len(row) == len(COLUMNS):
            index[key] = [_number(v, -100, 1e6) for v in row]
    if index.get("all", [None])[0] is None:
        return None
    moves = {}
    for way in ("up", "down"):
        rows = []
        for r in (w.get("moves") or {}).get(way) or []:
            item = market._int(r.get("item"), 1) if isinstance(r, dict) else None
            name = market.clean_text(r.get("name")) if item else ""
            change, supply = (_number(r.get("change"), -100, 1e6), _number(r.get("supply"), -100, 1e6)) if item else (None, None)
            houses, same, now = ((market._int(r.get(k), lo) for k, lo in (("houses", 1), ("same", 0), ("now", 1))) if item else (None, None, None))
            if name and None not in (change, supply, houses, same, now):
                rows.append({"item": item, "name": name, "change": change, "supply": supply, "houses": houses, "same": same, "now": now,
                             "hotfix": market.clean_text(r.get("hotfix"), 120) or None})
        moves[way] = rows
    score = w.get("score")
    good = isinstance(score, list) and len(score) == 2 and all(market._int(x) is not None for x in score) and score[1] <= score[0]
    return {"base": w["base"], "from": w["from"], "to": w["to"], "index": index, "moves": moves, "score": [int(x) for x in score] if good else None}


class Damaged(Exception):
    """The record is there and does not read. Never the same as no record:
    an index that started again would rewrite what was published."""


def read(path):
    """The record at `path` (gzip or plain, the release's copy or the one
    published with the site), checked; a new one without a file; Damaged when
    it does not read."""
    if not path or not os.path.isfile(path):
        return empty()
    try:
        with open(path, "rb") as f:
            raw = f.read()
        doc = json.loads(gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw)
    except (OSError, EOFError, ValueError) as e:
        raise Damaged(f"{path}: {e}") from e
    if not isinstance(doc, dict) or doc.get("version") != VERSION or not isinstance(doc.get("houses"), dict):
        raise Damaged(f"{path}: not the market index's record")
    out = empty()
    out["updated"] = doc.get("updated") if market.ISO_RE.match(str(doc.get("updated", ""))) else ""
    for key, h in doc["houses"].items():
        if not KEY_RE.match(str(key)) or not isinstance(h, dict):
            continue
        levels = _levels(h.get("levels"))
        basket = {}
        for row in h.get("basket") or []:
            if isinstance(row, list) and len(row) == 2 and market._int(row[0], 1) and _number(row[1], 0, 1):
                basket[int(row[0])] = float(row[1])
        if levels:
            out["houses"][key] = {"levels": levels, "basket": basket}
    for key, w in (doc.get("weeks") if isinstance(doc.get("weeks"), dict) else {}).items():
        week = _week(w) if WEEK_RE.match(str(key)) else None
        if week:
            out["weeks"][key] = week
    return out


def to_json(doc, labels=None):
    """The file's content, in order; `labels`: the houses' names, for the
    copy published with the site."""
    def level(v):
        return None if v is None else round(v, 3)

    houses = {}
    for key in sorted(doc["houses"]):
        h = doc["houses"][key]
        houses[key] = {**({"name": labels[key]} if labels and key in labels else {}),
                       "levels": {d: [level(v) for v in row] for d, row in sorted(h["levels"].items())},
                       "basket": [[i, round(w, 5)] for i, w in sorted(h["basket"].items(), key=lambda x: (-x[1], x[0]))]}
    return {"version": VERSION, "updated": doc["updated"], "columns": list(COLUMNS), "houses": houses,
            "weeks": {k: doc["weeks"][k] for k in sorted(doc["weeks"])}}


def write(path, doc):
    market.write_registry(path, to_json(doc))


# ------------------------------------------------------------- the basket

def group_of(meta):
    cls, sub = (meta.get("class") or "").lower(), (meta.get("subclass") or "").lower()
    for key, c, s in GROUPS:
        if cls == c and (s is None or sub == s):
            return key
    return None


def held_prices(points):
    """{day index: the price that counts} of an item's daily points: the
    market value held within HELD times the median of the last WINDOW days
    with it on sale."""
    out = {}
    days = [(d, m) for d, m, _low, qty in points if qty > 0]
    for n, (d, value) in enumerate(days):
        ref = statistics.median(m for e, m in days[max(0, n - WINDOW + 1):n + 1] if e > d - WINDOW)
        out[d] = min(max(value, ref / HELD), ref * HELD)
    return out


def _capped(weights):
    """Shares summing to 1, none over CAP (what is over it goes to the
    others in proportion); as they are when CAP cannot hold."""
    total = sum(weights.values())
    w = {i: v / total for i, v in weights.items()}
    if len(w) * CAP <= 1:
        return w
    full = set()
    while True:
        over = {i for i, v in w.items() if i not in full and v > CAP + 1e-12}
        if not over:
            return w
        full |= over
        rest = sum(v for i, v in w.items() if i not in full)
        left = 1 - CAP * len(full)
        w = {i: CAP if i in full else v * left / rest for i, v in w.items()}


def basket(m, key):
    """The house's basket now ({item: weight}), or None when its goods move
    less than MIN_TRADED a day."""
    rows = []
    for item in m.current.get(key, {}):
        meta = m.items[item]
        if (meta["class"] or "").lower() in GEAR or item not in m.slugs:
            continue
        s = m.stats(key, item)
        if s["sales"] and s["sales"] >= SALES and s["auctions"] >= AUCTIONS:
            prices = held_prices(m.history.get(key, {}).get(item, ()))
            if prices:
                rows.append((s["sales"] * min(s["market"], prices[max(prices)]), -item))
    rows.sort(reverse=True)
    rows = rows[:BASKET]
    if sum(v for v, _i in rows) < MIN_TRADED:
        return None
    return _capped({-i: v for v, i in rows})


# ------------------------------------------------------------- the steps

class Prices:
    """The held prices of a house's goods, worked out once."""

    def __init__(self, m):
        self.m, self._kept = m, {}

    def of(self, key, item):
        k = (key, item)
        if k not in self._kept:
            self._kept[k] = held_prices(self.m.history.get(key, {}).get(item, ()))
        return self._kept[k]


def step(m, prices, key, weights, d0, d1):
    """The step from day index d0 to d1 of a house: [log change or None, a
    column each]."""
    total = sum(weights.values())
    sums = {c: [0.0, 0.0, 0] for c in COLUMNS}
    for item, w in weights.items():
        p = prices.of(key, item)
        a, b = p.get(d0), p.get(d1)
        if not a or not b:
            continue
        change = math.log(b / a)
        for c in ("all", group_of(m.items.get(item) or {})):
            if c:
                sums[c][0] += w * change
                sums[c][1] += w
                sums[c][2] += 1
    if not total or sums["all"][1] < COVER * total:
        return [None] * len(COLUMNS)
    return [sums[c][0] / sums[c][1] if sums[c][1] and (c == "all" or sums[c][2] >= GROUP_MIN) else None for c in COLUMNS]


def _next(levels, steps):
    """The levels after `steps`, from the last level each column had: a
    column without a step has no level that day."""
    last = [None] * len(COLUMNS)
    for d in sorted(levels):
        last = [v if v is not None else last[n] for n, v in enumerate(levels[d])]
    return [None if s is None else (last[n] if last[n] is not None else 100.0) * math.exp(s) for n, s in enumerate(steps)]


def _mean(rows):
    """"All houses": the mean of the houses' steps, column by column."""
    out = []
    for n in range(len(COLUMNS)):
        have = [r[n] for r in rows if r[n] is not None]
        out.append(sum(have) / len(have) if len(have) >= MIN_HOUSES else None)
    return out


def update(doc, m, score_doc=None):
    """The record with every day over since the last one written, and the
    weeks over with them. A house begins with the days the history still
    has, at the basket of now."""
    prices = Prices(m)
    over = m.complete_days()
    baskets = {h["key"]: basket(m, h["key"]) for h in m.houses}
    index = {day: d for d, day in enumerate(m.days)}
    days = {}  # day index -> the houses' steps
    fresh = not doc["houses"]
    for h in m.houses:
        key = h["key"]
        rec = doc["houses"].get(key)
        if rec is None:
            if not baskets[key] or not over:
                continue
            groups = {}
            for i in baskets[key]:
                g = group_of(m.items[i])
                groups[g] = groups.get(g, 0) + 1
            start = [100.0 if c == "all" or groups.get(c, 0) >= GROUP_MIN else None for c in COLUMNS]
            rec = doc["houses"][key] = {"levels": {m.days[over[0]]: start}, "basket": baskets[key]}
        last = max(rec["levels"])
        # A level carried on without a step (below) is worked out after all
        # once the days nobody saw are back in the history.
        before = max((d for d in rec["levels"] if d < last), default=None)
        if before in index and last in index and rec["levels"][before] == rec["levels"][last]:
            del rec["levels"][last]
            last = before
        weights = rec["basket"] or baskets[key]
        if weights and last in index:
            before = index[last]
            for d in over:
                if d <= before:
                    continue
                steps = step(m, prices, key, weights, before, d)
                if steps[0] is None:
                    continue
                rec["levels"][m.days[d]] = _next(rec["levels"], steps)
                days.setdefault(d, []).append(steps)
                before = d
        elif over and last < m.days[over[0]]:
            # Not seen for longer than the history: it goes on from the level
            # it had, with no step for the days nobody saw.
            rec["levels"][m.days[over[-1]]] = list(rec["levels"][last])
        if baskets[key]:
            rec["basket"] = baskets[key]
    if days or fresh:
        rec = doc["houses"].setdefault("all", {"levels": {}, "basket": {}})
        if not rec["levels"] and over and days:
            rec["levels"][m.days[over[0]]] = [100.0] * len(COLUMNS)
        for d in sorted(days):
            steps = _mean(days[d])
            if steps[0] is not None and m.days[d] not in rec["levels"]:
                rec["levels"][m.days[d]] = _next(rec["levels"], steps)
        if not rec["levels"]:
            del doc["houses"]["all"]
    weeks(doc, m, prices, score_doc)
    for h in doc["houses"].values():
        for d in sorted(h["levels"])[:-KEEP_DAYS]:
            del h["levels"][d]
    for w in sorted(doc["weeks"])[:-KEEP_WEEKS]:
        del doc["weeks"][w]
    doc["updated"] = m.updated or ""
    return doc


def today(doc, m):
    """The day not over yet: {house: [level or None, …]} from the last level
    of each house to the prices of now, for the pages only (never written)."""
    prices, out, rows = Prices(m), {}, []
    index = {day: d for d, day in enumerate(m.days)}
    if m.last in m.complete_days():
        return out
    for key, rec in doc["houses"].items():
        last = max(rec["levels"])
        if key == "all" or last not in index or key not in m.house:
            continue
        steps = step(m, prices, key, rec["basket"], index[last], m.last)
        if steps[0] is not None:
            out[key] = _next(rec["levels"], steps)
            rows.append(steps)
    if "all" in doc["houses"] and rows:
        steps = _mean(rows)
        if steps[0] is not None:
            out["all"] = _next(doc["houses"]["all"]["levels"], steps)
    return out


def change(doc, key, days, now=None, column="all"):
    """The change % of a column over `days` days: from the level of that day
    to `now` (today()'s levels) or, without it, to the last one written; None
    when either is missing."""
    rec = doc["houses"].get(key)
    if not rec:
        return None
    n = COLUMNS.index(column)
    last = max(rec["levels"])
    end, row = last, rec["levels"][last]
    if now and key in now:
        end, row = (datetime.date.fromisoformat(last) + datetime.timedelta(days=1)).isoformat(), now[key]
    then = rec["levels"].get((datetime.date.fromisoformat(end) - datetime.timedelta(days=days)).isoformat())
    if not then or then[n] is None or row[n] is None:
        return None
    return (row[n] / then[n] - 1) * 100


# ------------------------------------------------------------- the weeks

def week_id(day):
    """2026-12-21 as "2026-w52" (the ISO week)."""
    y, w, _d = datetime.date.fromisoformat(day).isocalendar()
    return f"{y}-w{w:02d}"


def weeks(doc, m, prices=None, score_doc=None):
    """Writes each week that is over and not written yet, when its Sunday and
    the one before are both in the index and in the history."""
    rec = doc["houses"].get("all")
    if not rec:
        return
    prices = prices or Prices(m)
    index = {day: d for d, day in enumerate(m.days)}
    over = {m.days[d] for d in m.complete_days()}
    for to in sorted(rec["levels"]):
        d = datetime.date.fromisoformat(to)
        base = (d - datetime.timedelta(days=7)).isoformat()
        key = week_id(to)
        if d.isoweekday() != 7 or key in doc["weeks"] or to not in over or base not in rec["levels"] or base not in index:
            continue
        table = {}
        for house, h in doc["houses"].items():
            a, b = h["levels"].get(base), h["levels"].get(to)
            if a and b:
                table[house] = [round((y / x - 1) * 100, 1) if x is not None and y is not None else None for x, y in zip(a, b)]
        doc["weeks"][key] = {
            "base": base, "from": (d - datetime.timedelta(days=6)).isoformat(), "to": to, "index": table,
            "moves": moves(doc, m, prices, index[base], index[to]), "score": week_score(score_doc, base, to),
        }


def moves(doc, m, prices, d0, d1):
    """The goods that moved the most from day index d0 to d1: {"up", "down":
    [{"item", "name", "change" (the median over the houses, %), "same" (the
    houses it moved the same way at), "houses", "now" (the median price, copper),
    "supply" (the median change of the units on sale, %), "hotfix" (what one
    in those days did to it, or None)}]}."""
    keys = [k for k in doc["houses"] if k != "all" and k in m.house and doc["houses"][k]["basket"]]
    traded = {}
    for k in keys:
        for item in doc["houses"][k]["basket"]:
            traded.setdefault(item, []).append(k)
    found = []
    for item, where in traded.items():
        if len(where) * 2 < len(keys) or item not in m.items:
            continue
        rows = []
        for k in where:
            p = prices.of(k, item)
            units = {d: q for d, _m, _l, q in m.history.get(k, {}).get(item, ()) if d in (d0, d1)}
            if p.get(d0) and p.get(d1) and min(units.get(d0, 0), units.get(d1, 0)) >= market.REPORT_MIN_UNITS:
                rows.append((math.log(p[d1] / p[d0]), math.log(units[d1] / units[d0]), p[d1]))
        if len(rows) * 2 < len(keys) or len(rows) < MIN_HOUSES:
            continue
        price = statistics.median(r[2] for r in rows)
        if price < market.REPORT_FLOOR:
            continue
        log = statistics.median(r[0] for r in rows)
        pct = (math.exp(log) - 1) * 100
        if abs(pct) < MOVE_LEAST:
            continue
        fix = next((g["note"] for h, g in reversed(m.changes(item)) if m.days[d0] <= h["date"] <= m.days[d1]), None)
        found.append((abs(log), item, {
            "item": item, "name": m.items[item]["name"], "change": round(pct, 1), "same": sum(1 for r in rows if (r[0] > 0) == (log > 0) and r[0]),
            "houses": len(rows), "now": round(price), "supply": round((math.exp(statistics.median(r[1] for r in rows)) - 1) * 100, 1), "hotfix": fix}))
    found.sort(key=lambda x: (-x[0], x[1]))
    return {"up": [r for _l, _i, r in found if r["change"] > 0][:MOVES], "down": [r for _l, _i, r in found if r["change"] < 0][:MOVES]}


def week_score(score_doc, base, to):
    """[scored, worked] of the app's bargains whose three days ended in the
    week (after `base`, by the end of `to`), or None without any."""
    if not score_doc:
        return None
    import scorecard

    def end(day):
        d = datetime.date.fromisoformat(day) + datetime.timedelta(days=1)
        return int(datetime.datetime(d.year, d.month, d.day, tzinfo=datetime.timezone.utc).timestamp())

    lo, hi = end(base), end(to)
    scored = worked = 0
    for recs in score_doc["app"]["houses"].values():
        for r in recs:
            if r[scorecard.OUTCOME] in (0, 1) and lo <= r[scorecard.SHOWN] + scorecard.WINDOW * scorecard.HOUR < hi:
                scored += 1
                worked += r[scorecard.OUTCOME]
    return [scored, worked] if scored >= scorecard.MIN_SCORED else None


def main():
    """economy.py check <file>: exit 0 when the record reads (site.yml)."""
    if len(sys.argv) != 3 or sys.argv[1] != "check":
        sys.exit("usage: economy.py check <file>")
    if not os.path.isfile(sys.argv[2]):
        sys.exit(f"{sys.argv[2]}: missing")
    try:
        read(sys.argv[2])
    except Damaged as e:
        sys.exit(str(e))


if __name__ == "__main__":
    main()
