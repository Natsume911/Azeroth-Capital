"""The reliability tables of the scorecard page (/markets/bargain-scorecard/):
when the app or the pages say 80 %, how often it happens. Worked out once a
day by the engine's own tests on the collection (`capital market-data
reliability`, crates/capital-cli/src/reliability.rs, written as
reliability.json.gz beside the market data) and only read here: this module
checks the file and says what each row allows. Nothing is computed or filled
in on the site's side; a row with fewer cases than the file's `min_cases` is
shown as too few, and a missing file shows no section at all.

The tables:

- "forecast": the app's 7-day forecast's 80 % and 95 % bands, 1, 3 and 7 days
  ahead, on the walk-forward test of the collection's daily market values
  (each forecast knows only the prices before it);
- "sales_range": the usual day of sales the price pages give ("about 40 a day
  (25-60)"), scored on the day after the days counted, by days counted (3 to
  7; the share such a range holds on days that vary at random is said);
- "goal_odds": the app's odds of a gold goal by word, on simulated players
  whose outcome is known (no record of real players' goals is public).

Python's standard library only.
"""
import gzip
import json
import os

VERSION = 1
TABLES = ("forecast", "sales_range", "goal_odds")


def _num(v, lo=0.0, hi=None):
    if isinstance(v, bool) or not isinstance(v, (int, float)) or v != v or v < lo or (hi is not None and v > hi):
        return None
    return float(v)


def _int(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= 0 else None


def _row(r):
    """A row of a table, checked, or None."""
    if not isinstance(r, dict) or not isinstance(r.get("label"), str):
        return None
    said, came = _num(r.get("said"), 0.0, 1.0), _num(r.get("came"), 0.0, 1.0)
    cases, items, group = _int(r.get("cases")), _int(r.get("items")), _int(r.get("group"))
    if None in (said, came, cases, items, group):
        return None
    ci = r.get("ci")
    if ci is not None:
        if not (isinstance(ci, list) and len(ci) == 2 and all(_num(x, 0.0, 1.0) is not None for x in ci) and ci[0] <= ci[1]):
            return None
        ci = (float(ci[0]), float(ci[1]))
    return {"label": r["label"], "group": group, "said": said, "came": came, "cases": cases, "items": items, "ci": ci}


def check(doc):
    """The file's content, checked, or None. A malformed row is left out."""
    if not isinstance(doc, dict) or doc.get("version") != VERSION:
        return None
    min_cases = _int(doc.get("min_cases"))
    if not min_cases:
        return None
    out = {"updated": doc.get("updated") if isinstance(doc.get("updated"), str) else None, "min_cases": min_cases,
           "goal_players": _int(doc.get("goal_players")) or 0}
    for name in TABLES:
        t = doc.get(name)
        if not isinstance(t, dict) or not isinstance(t.get("rows"), list):
            return None
        rows = [x for x in (_row(r) for r in t["rows"]) if x]
        out[name] = {"rows": rows, "houses": _int(t.get("houses")) or 0, "days": _int(t.get("days")) or 0}
    return out


def read(path):
    """reliability.json.gz at `path`, checked, or None (no file, or one that
    does not read)."""
    if not path or not os.path.isfile(path):
        return None
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return check(json.load(f))
    except (OSError, ValueError):
        return None


def enough(row, doc):
    """Whether a row has the cases to be read."""
    return row["cases"] >= doc["min_cases"]


def pct(x):
    """A share as a whole percentage."""
    return f"{x * 100:.0f}%"


def interval(row):
    """The 95 % interval of a row's share as "76-83%", or ""."""
    if not row["ci"]:
        return ""
    lo, hi = row["ci"]
    return f"{lo * 100:.0f}-{hi * 100:.0f}%"
