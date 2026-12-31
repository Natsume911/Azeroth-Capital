"""Method against method (/markets/bargain-methods/): the app's rule for
finding bargains and the classical ones on the same evenings, at the same
auction houses, with the same gold. Worked out once a day by the engine
(`capital market-data rivals`, crates/capital-cli/src/rivals.rs, written as
rivals.json.gz beside the market data) and only read here: this module checks
the file and picks what the page may say.

The evenings before `set` are those the app's rule was measured on: they
favour it. As soon as LEAST_EVENINGS of the later ones can be judged the page
shows those alone, and before that it says so.

Python's standard library only.
"""
import datetime
import gzip
import json
import math
import os

VERSION = 1
LEAST_EVENINGS = 3
OURS = "app"
ALONE = "app_alone"
CLASSICAL = ("weighted_average", "plain_average", "week_median", "today")
KINDS = ("sure", "comeback", "risen")


def _count(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _day(v):
    try:
        return datetime.date.fromisoformat(v)
    except (TypeError, ValueError):
        return None


def _line(r):
    """A line of the comparison, checked, or None: gold an evening."""
    if not isinstance(r, dict) or r.get("method") not in (OURS, ALONE) + CLASSICAL:
        return None
    counts = [_count(r.get(k)) for k in ("purse", "evenings", "bought", "paid", "spent", "lost")]
    if None in counts or not isinstance(r.get("earned"), int) or not counts[1] or not counts[2] or counts[3] > counts[2]:
        return None
    purse, evenings, bought, paid, spent, lost = counts
    under = r.get("under")
    if (under is None) != (r["method"] in (OURS, ALONE)) or (under is not None and not (isinstance(under, float) and 0 < under < 1)):
        return None
    gold = 10_000 * evenings
    return {"method": r["method"], "under": under, "purse": purse, "bought": bought / evenings, "paid": paid / bought,
            "earned": r["earned"] / gold, "lost": lost / gold, "spent": spent / gold}


def _part(p):
    if not isinstance(p, dict) or not _day(p.get("first")) or not _day(p.get("last")) or not _count(p.get("houses")) or not _count(p.get("evenings")):
        return None
    lines = [x for x in map(_line, p.get("lines") or []) if x]
    purses = sorted({x["purse"] for x in lines})
    # Every purse with ours and one of the others at least.
    purses = [s for s in purses if any(x["method"] == OURS and x["purse"] == s for x in lines) and any(x["method"] in CLASSICAL and x["purse"] == s for x in lines)]
    if not purses:
        return None
    misses = {}
    for r in p.get("misses") or []:
        if isinstance(r, dict) and r.get("method") in (OURS,) + CLASSICAL and r.get("days") in (1, 2, 3) and _count(r.get("cases")) and isinstance(r.get("error"), (int, float)):
            misses.setdefault(r["method"], {})[r["days"]] = math.exp(r["error"]) - 1
    kinds = {r["kind"]: (r["found"], r["paid"]) for r in p.get("kinds") or []
             if isinstance(r, dict) and r.get("kind") in KINDS and _count(r.get("found")) and _count(r.get("paid")) is not None and r["paid"] <= r["found"]}
    # `known`: judged with the sales a day known the day before, not the latest.
    return {"first": p["first"], "last": p["last"], "houses": p["houses"], "evenings": p["evenings"], "known": p.get("known") is True, "purses": purses, "lines": lines,
            "misses": {k: v for k, v in misses.items() if len(v) == 3}, "kinds": kinds}


def check(doc):
    """The file's content, checked, or None: {"updated", "set", "tested"
    (whether the evenings shown are later than the rule), "part", "from" (the
    day the page starts to show later evenings)}."""
    if not isinstance(doc, dict) or doc.get("version") != VERSION or not _day(doc.get("set")) or not isinstance(doc.get("updated"), str):
        return None
    since, before = _part(doc.get("since")), _part(doc.get("before"))
    tested = bool(since) and since["evenings"] >= LEAST_EVENINGS
    part = since if tested else before
    if not part:
        return None
    # The last of the evenings asked for, its three days over, the file made.
    # (An evening may be lost: never a day already gone by.)
    due = _day(doc["set"]) + datetime.timedelta(days=LEAST_EVENINGS - 1 + 3 + 1)
    made = _day(doc["updated"][:10])
    if made and due <= made:
        due = made + datetime.timedelta(days=1)
    return {"updated": doc["updated"], "set": doc["set"], "tested": tested, "part": part, "from": due.isoformat()}


def read(path):
    if not path or not os.path.exists(path):
        return None
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return check(json.load(f))
    except (OSError, ValueError, EOFError, AttributeError, TypeError, KeyError):
        return None


def at_best(part, purse):
    """The lines of a purse: ours, ours that looks at one house, and each
    classical method at the share of its price that earned it the most (the
    benefit of hindsight, for them)."""
    of = [x for x in part["lines"] if x["purse"] == purse]
    out = [x for x in of if x["method"] == OURS] + [x for x in of if x["method"] == ALONE]
    for method in CLASSICAL:
        mine = [x for x in of if x["method"] == method]
        if mine:
            out.append(max(mine, key=lambda x: x["earned"]))
    return out


def duel(part, purse):
    """(ours, the best of the classical ones) with a purse."""
    lines = at_best(part, purse)
    return lines[0], max((x for x in lines if x["method"] in CLASSICAL), key=lambda x: x["earned"])
