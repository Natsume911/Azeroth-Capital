"""How old the hourly market data is: on time, late or stopped.

The collector (.github/workflows/market.yml) runs every hour and each run
starts the next; a run cancelled or a start that fails stops the chain, and
the prices then only grow older. Two readers use the limits below:

- the price pages, through assets/market.js (build.py passes it LATE_AFTER
  and STALE_AFTER): the collection's time in the visitor's own time, how
  long ago, and a note past each limit;
- the website's workflow (site.yml), through this script on the collector's
  current.json.gz: past ALERT_AFTER it warns, alerts the owner and starts
  the collection again (see `main`).

    python3 site/freshness.py market/current.json.gz           # prints the verdict
    python3 site/freshness.py market/current.json.gz --github  # and writes the step's outputs

Python's standard library only.
"""
import argparse
import datetime
import gzip
import json
import os
import sys

# The pages' notes: "late" past 2 hours (a collection or two missed), then
# "stopped" past 6.
LATE_AFTER = 2 * 3600
STALE_AFTER = 6 * 3600
# The workflow's watchdog: an alert and a new collection past 3 hours.
ALERT_AFTER = 3 * 3600


def parse_time(value):
    """An ISO time (2026-12-14T09:23:00Z, or with an offset) as an aware
    datetime, or None. A time without a zone is not trusted."""
    if not isinstance(value, str) or "T" not in value or value != value.strip():
        return None
    try:
        t = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return t if t.tzinfo is not None else None


def age_seconds(updated, now):
    """Seconds from `updated` (ISO) to `now` (an aware datetime), never
    below 0 (a clock a little ahead); None when `updated` is not a time."""
    t = parse_time(updated)
    if t is None:
        return None
    return max(0, int((now - t).total_seconds()))


def state(age, late=LATE_AFTER, stale=STALE_AFTER):
    """"unknown" (no time), "fresh", "late" (older than `late` seconds) or
    "stale" (older than `stale`)."""
    if age is None:
        return "unknown"
    if age > stale:
        return "stale"
    if age > late:
        return "late"
    return "fresh"


def read_updated(path):
    """The "updated" time of a collector file (.json.gz or .json), or None
    when the file is missing, unreadable or has none."""
    try:
        opener = gzip.open if path.endswith(".gz") else open
        with opener(path, "rt", encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError, EOFError):
        return None
    value = doc.get("updated") if isinstance(doc, dict) else None
    return value if parse_time(value) else None


def verdict(path, now, alert=ALERT_AFTER):
    """{"collection": "on-time" | "late" | "unknown", "hours": whole hours
    since the collection (or ""), "updated": its time (or "")} for the
    workflow: "late" past `alert` seconds."""
    updated = read_updated(path)
    age = age_seconds(updated, now)
    if age is None:
        return {"collection": "unknown", "hours": "", "updated": ""}
    return {"collection": "late" if age > alert else "on-time", "hours": str(age // 3600), "updated": updated}


def main(argv=None):
    """Prints the verdict on the collector's file. With --github, also
    writes it as the step's outputs (collection, hours, updated: the file
    named by GITHUB_OUTPUT) and, when late, a warning on the run. Always
    exits 0: old prices are still published."""
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("file", help="the collector's current.json.gz")
    ap.add_argument("--github", action="store_true", help="write the step's outputs and annotations")
    ap.add_argument("--now", help="the time to compare with (ISO, for tests; default: now)")
    ap.add_argument("--alert-hours", type=float, default=ALERT_AFTER / 3600, help="late past this many hours (default 3)")
    args = ap.parse_args(argv)
    now = parse_time(args.now) if args.now else datetime.datetime.now(datetime.timezone.utc)
    if now is None:
        ap.error("--now: not an ISO time with a zone")
    v = verdict(args.file, now, int(args.alert_hours * 3600))
    if v["collection"] == "unknown":
        msg = f"{args.file}: no collection time found."
        print(f"::notice::{msg}" if args.github else msg)
    elif v["collection"] == "late":
        msg = (f"The hourly price collection is late: the last one was {v['hours']} hours ago ({v['updated']}). "
               "The site is built with those prices.")
        print(f"::warning::{msg}" if args.github else msg)
    else:
        print(f"Prices collected {v['updated']}, {v['hours']} hours ago: on time.")
    if args.github and os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f:
            for k in ("collection", "hours", "updated"):
                f.write(f"{k}={v[k]}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
