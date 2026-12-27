"""The bargain scorecard (/markets/bargain-scorecard/): of the bargains the
price pages show, how many reached the price they were counted on to resell
at within three days. Worked out from the site's own hourly data, by a rule
fixed in advance; every bargain shown is counted, none is picked.

The bargains are the items of each house's "Bargains to resell" list, found
by the app's own rule (app_bargains: capital-core's trading::find_flips on
the published files). Each build records the ones it shows (scorecard.json.gz,
SCORECARD, kept on the market-data release between builds; the record "app"):
the house, the item, the collection it first appears in, its lowest price
(the price paid), its units, the resale price counted on and the sales a day
then. An item stays one bargain while it stays on the list; it can be
recorded again once its three days are over.

Until OLD_LIST_UNTIL the pages listed something else, whatever was on sale
under 85% of its 30-day median however little of it sold, and it resold far
less often. What that list showed is in the file's first record ("houses"):
nothing enters it any more, what is in it is followed to its end and leaves
the page with the 30 days.

Every later build adds what the house's new hourly collection says of each
bargain still open, and WINDOW + 1 hours after it was first shown the bargain
is scored:

- it **worked** when, in at least one hour seen, the item's lowest price at
  the house stood at or above the resale price, and the units sold over the
  hours seen (each hour's published sales a day, over the time since the
  last one counted, a day at most) cover its units;
- it **did not** otherwise;
- it is **not scored** when the data has gaps: no sales a day measured when
  it was shown, or fewer than MIN_SEEN of its WINDOW hours seen, however
  the missed ones fall. An hour is seen when the house's collection of that
  hour was read with the item's sales a day measured, or with no auction of
  the item at all (no price reached, no sale counted). A missed hour can
  hide a price reached, never make one up: a bargain that did not reach its
  price in the hours seen did not work, whatever the gaps hide.

A bargain's units: a quarter of the units sold a day when it was shown (the
share of a market the engine's bargains plan to resell, capital-core's
FlipParams::max_share), at least one and no more than the units on sale.

The page splits the results by the sales a day when shown (BUCKETS): the
site gives its bargains no confidence level.

A price that fell often comes back by itself, so a share says little alone.
With each bargain the build also records an item taken by chance among those
that sell as much a day at the same house (the record "chance"), and asks of
it the same rise in the same three days, by the same score.

And of the bargains on sale at a collection it counts how many still were
some hours later (STAY; the file's "stay"): the lowest price at or under the
most the rule paid for them then.

Python's standard library only.
"""
import datetime
import gzip
import hashlib
import json
import math
import os
import statistics

import market

VERSION = 1
HOUR = 3600
DAY = 86400
# The hours a bargain has to reach its resale price.
WINDOW = 72
# Of those, the hours that must be seen for a score.
MIN_SEEN = 60
# A bargain's units: this share of a day's sales (capital-core's
# FlipParams::max_share), at least one.
SHARE = 0.25
# The last day the pages showed the list before this one, whose bargains'
# results stay on the page for the 30 days they are kept.
OLD_LIST_UNTIL = "2026-12-26"
# The app's rule (capital-core's FlipParams, bargain_ceiling, bargain_worth
# and FeeSchedule; capital-engine's references): the usual price is the
# median of the last 14 days, of 5 at least; 5 sold a day at least; 20 %
# under the lowest of the usual price, today's and the one expected in a
# day (half-way between the two, in log price); resold 2 % under it; 20 %
# earned on the cost, and on 5 silver at least, after the house's cut and
# the deposits (24 hours, up to three listings) expected to be lost.
APP_DAYS, APP_MIN_DAYS = 14, 5
APP_SALES = 5.0
APP_RETURN = 0.20
APP_RESALE = 0.98
APP_LEAST = 500
APP_DEPOSIT = {"blackwater": 3.0}
APP_FACTION_DEPOSIT = 0.6
APP_LISTINGS = 3
# The bargains of the app's rule followed at each house: those that would
# earn the most, as many as the pages' own list holds.
APP_LIST = 15
# The periods the page shows (days), and how long a result is kept: the
# longest period, after the bargain's own three days.
PERIODS = (7, 30)
KEEP_DAYS = 30
# At most this many bargains a house are kept (the newest).
MAX_PER_HOUSE = 3000
# A share is given with at least this many bargains scored; under it the
# page says there are too few.
MIN_SCORED = 20
# How many hours later the bargains of a collection are looked for again,
# how far from the hour a collection may be, and the fewest looked for that
# give a share.
STAY = (1, 2, 3, 6, 12, 24)
STAY_SLACK = 20 * 60
MIN_STAY = 100
# The split by sales a day when shown: under 5 (the least the engine's own
# bargains need, FlipParams::min_sold_per_day), 5 to 50, 50 or more, and
# not measured.
BUCKETS = ("slow", "steady", "fast", "unmeasured")
# A record: [item, shown (unix s), price, units, resale, sales a day,
# outcome, hours seen (bit k-1 for hour k), last (unix s), sold, reached].
ITEM, SHOWN, PRICE, UNITS, RESALE, SALES, OUTCOME, SEEN, LAST, SOLD, REACHED = range(11)
FULL = (1 << WINDOW) - 1


def epoch(iso):
    """An ISO time (…Z) as unix seconds, or None."""
    try:
        return int(datetime.datetime.fromisoformat(str(iso).replace("Z", "+00:00")).timestamp())
    except ValueError:
        return None


def empty():
    return {"version": VERSION, "since": None, "updated": None, "houses": {}, "app": {"since": None, "houses": {}},
            "chance": {"since": None, "houses": {}}, "stay": {"sets": {}, "days": {}}}


def _int(v, lo=0):
    return v if isinstance(v, int) and not isinstance(v, bool) and v >= lo else None


def _num(v):
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) and v >= 0 else None


def _record(row):
    """One record of the file, checked, or None."""
    if not isinstance(row, list) or len(row) != 11:
        return None
    item, shown, price, resale = _int(row[ITEM], 1), _int(row[SHOWN], 1), _int(row[PRICE], 1), _int(row[RESALE], 1)
    units = row[UNITS] if row[UNITS] is None else _int(row[UNITS], 1)
    sales = row[SALES] if row[SALES] is None else _num(row[SALES])
    outcome = row[OUTCOME]
    last, sold, reached = _int(row[LAST], 1), _num(row[SOLD]), _int(row[REACHED])
    if None in (item, shown, price, resale, last, sold, reached) or reached > WINDOW:
        return None
    if (row[UNITS] is not None and units is None) or (row[SALES] is not None and sales is None):
        return None
    if isinstance(outcome, bool) or outcome not in (None, -1, 0, 1):
        return None
    try:
        seen = int(row[SEEN], 16) if isinstance(row[SEEN], str) and len(row[SEEN]) <= 18 else None
    except ValueError:
        seen = None
    if seen is None or seen > FULL:
        return None
    return [item, shown, price, units, resale, sales, outcome, seen, last, sold, reached]


def read(path):
    """scorecard.json.gz at `path`, checked; a new one when there is no file
    or it does not read (the record starts again: only the scorecard page
    depends on it). A malformed record is left out."""
    if not path or not os.path.isfile(path):
        return empty()
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return empty()
    if not isinstance(doc, dict) or doc.get("version") != VERSION or not isinstance(doc.get("houses"), dict):
        return empty()
    out = empty()
    out["updated"] = _int(doc.get("updated"), 1)
    out["since"], out["houses"] = _houses(doc)
    # A file from before the app's rule was followed has none of its own,
    # one from before chance was has none of that.
    for name in ("app", "chance"):
        one = doc.get(name)
        if isinstance(one, dict) and isinstance(one.get("houses"), dict):
            out[name]["since"], out[name]["houses"] = _houses(one)
    out["stay"] = _stay(doc.get("stay"))
    return out


def _stay(doc):
    """The file's "stay", checked: {"sets": {house: [(collection, {item:
    the most to pay})]}, "days": {ISO day: {hours: [looked for, still
    there]}}}; empty when it does not read."""
    out = {"sets": {}, "days": {}}
    if not isinstance(doc, dict) or not isinstance(doc.get("sets"), dict) or not isinstance(doc.get("days"), dict):
        return out
    for key, sets in doc["sets"].items():
        for one in sets if isinstance(sets, list) else ():
            if isinstance(one, list) and len(one) == 2 and _int(one[0], 1) and isinstance(one[1], list):
                items = {p[0]: p[1] for p in one[1] if isinstance(p, list) and len(p) == 2 and _int(p[0], 1) and _int(p[1], 1)}
                out["sets"].setdefault(str(key), []).append((one[0], items))
    for d, by in doc["days"].items():
        for k, c in by.items() if isinstance(by, dict) else ():
            if k.isdigit() and int(k) in STAY and isinstance(c, list) and len(c) == 2 and None not in map(_int, c) and c[1] <= c[0]:
                out["days"].setdefault(str(d), {})[int(k)] = c
    return out


def _houses(doc):
    """(since, {house: records}) of one record of the file, checked."""
    houses = {}
    for key, rows in doc["houses"].items():
        if not isinstance(key, str) or not isinstance(rows, list):
            continue
        recs = [r for r in (_record(x) for x in rows) if r]
        if recs:
            houses[key] = recs
    since = _int(doc.get("since"), 1)
    if since is None and houses:
        since = min(r[SHOWN] for recs in houses.values() for r in recs)
    return since, houses


def to_json(doc):
    """The file's content: compact, houses and records in order."""
    def rows(houses):
        return {key: [r[:SEEN] + [format(r[SEEN], "x")] + [r[LAST], round(r[SOLD], 2), r[REACHED]] for r in houses[key]]
                for key in sorted(houses)}

    return {"version": VERSION, "since": doc["since"], "updated": doc["updated"], "houses": rows(doc["houses"]),
            **{name: {"since": doc[name]["since"], "houses": rows(doc[name]["houses"])} for name in ("app", "chance")},
            "stay": {"sets": {key: [[t, [[i, c] for i, c in sorted(items.items())]] for t, items in sets] for key, sets in sorted(doc["stay"]["sets"].items())},
                     "days": {d: {str(k): c for k, c in sorted(by.items())} for d, by in sorted(doc["stay"]["days"].items())}}}


def write(path, doc):
    """Writes the file (gzip, the same bytes for the same content) in place,
    through a temporary file."""
    raw = json.dumps(to_json(doc), ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "wb") as f:
        f.write(gzip.compress(raw, compresslevel=9, mtime=0))
    os.replace(tmp, path)


def from_market(m):
    """What this build's data says, house by house: {house: (collection time
    (unix s), rows {item: (market, lowest, units, auctions, sales a day)},
    [], bargains [(item, lowest, resale, units on sale, sales a day)], every
    item under the rule {item: the most to pay})}, the bargains being the
    house's list as the pages show it (the empty one is the list before it,
    which nothing enters any more). A house without a collection time is
    left out."""
    out = {}
    for h in m.houses:
        t = epoch(h.get("updated")) if h.get("updated") else None
        if t is None:
            continue
        out[h["key"]] = (t, m.current.get(h["key"], {}), [], app_bargains(m, h["key"]), app_ceilings(m, h["key"]))
    return out


def usual_of(m, key, item):
    """The usual price of the app's rule: the median of the daily market
    values of the last APP_DAYS days, of APP_MIN_DAYS at least (an item a
    hotfix moved counts only those since), or None."""
    since = max(m.last - APP_DAYS + 1, m.level_index(item, m.house[key]["region"], m.last))
    days = [p[1] for p in m.history.get(key, {}).get(item, ()) if p[0] >= since and p[1] > 0]
    return int(statistics.median(days)) if len(days) >= APP_MIN_DAYS else None


def app_terms(row, usual, vendor, cut, deposit):
    """What the app's rule says of an item whatever its lowest price: (resale
    price, what it nets, the most to pay for it), or None when it has no
    usual price or sells too little. The arguments are app_bargain's."""
    value, low, qty, _auctions, sales = row[:5]
    if sales is None or sales < APP_SALES or low <= 0 or value <= 0 or not usual:
        return None
    base = min(usual, value, int(math.exp((math.log(value) + math.log(usual)) / 2) + 0.5))
    resale = int(base * APP_RESALE)
    # The deposits lost: the chance a listing expires, up to three times.
    expires = 1 - min(max(sales / max(qty + sales, 1), 0.05), 0.95)
    lost = int((vendor or 0) * deposit + 1e-9) * sum(expires ** k for k in range(1, APP_LISTINGS + 1))
    net = resale - int(resale * cut + 1e-9) - int(lost + 0.5)
    return resale, net, min(int(base * (1 - APP_RETURN)), int(net / (1 + APP_RETURN) + 1e-9))


def app_bargain(row, usual, vendor, cut, deposit):
    """(resale price, net profit of its units) of an item under the app's
    rule, or None when it is no bargain. `row`: (market, lowest, units,
    auctions, sales a day); `vendor`: what a merchant pays, or None; `cut`,
    `deposit`: the house's, as shares (the deposit's of `vendor`)."""
    terms = app_terms(row, usual, vendor, cut, deposit)
    low, qty, sales = row[1], row[2], row[4]
    if not terms or low > terms[2]:
        return None
    resale, net, _most = terms
    units = units_of(qty, sales)
    profit = (net - low) * units
    if profit < APP_RETURN * max(APP_LEAST, low * units) - 1e-9:
        return None
    return resale, profit


def app_bargains(m, key):
    """The house's bargains by the app's rule: [(item, lowest, resale, units
    on sale, sales a day)], the APP_LIST that would earn the most. What the
    published data do not carry is the auctions one by one: a bargain's
    units are a quarter of a day's sales within what is on sale, where the
    app counts those under its price."""
    found = [(-got[1], item, (item, row[1], got[0], row[2], row[4])) for item, row, _terms, got in _under(m, key)]
    return [b for _p, _i, b in sorted(found)[:APP_LIST]]


def app_ceilings(m, key):
    """Every item of the house under the app's rule: {item: the most to pay}."""
    return {item: terms[2] for item, _row, terms, _got in _under(m, key)}


def _under(m, key):
    """The house's items under the app's rule, as (item, row, app_terms,
    app_bargain)."""
    faction = m.house[key]["faction"]
    cut, deposit = market.cut(faction), APP_DEPOSIT.get(faction, APP_FACTION_DEPOSIT)
    for item, row in m.current.get(key, {}).items():
        if item not in m.slugs or row[4] is None or row[4] < APP_SALES:
            continue
        rule = (row, usual_of(m, key, item), m.items[item]["vendor"], cut, deposit)
        got = app_bargain(*rule)
        if got:
            yield item, row, app_terms(*rule), got


def units_of(qty, sales):
    """A bargain's units: a quarter of a day's sales, at least one, at most
    the units on sale; None while sales a day are not measured."""
    if sales is None:
        return None
    return max(1, min(qty, int(sales * SHARE)))


def _observe(r, t, row):
    """What collection `t` of the house says of open bargain `r`; `row`:
    the item's (market, lowest, units, auctions, sales a day) then, or None
    with no auction of it. A collection already counted changes nothing."""
    if t <= r[LAST]:
        return
    k = (t - r[SHOWN] + HOUR // 2) // HOUR
    if k < 1 or k > WINDOW:
        return
    if row is None:
        # Seen, with nothing on sale: no price reached, no sale counted (the
        # next hour with sales measured counts the time since the last).
        r[SEEN] |= 1 << (k - 1)
        return
    sales = row[4]
    if sales is None:
        return  # sales a day not measured: a missed hour
    r[SEEN] |= 1 << (k - 1)
    r[SOLD] += sales * min(t - r[LAST], DAY) / DAY
    r[LAST] = t
    if not r[REACHED] and row[1] >= r[RESALE]:
        r[REACHED] = k


def score(r):
    """1 worked, 0 did not, -1 not scored (see the module's notes)."""
    if r[UNITS] is None or r[SALES] is None:
        return -1
    if bin(r[SEEN]).count("1") < MIN_SEEN:
        return -1
    return 1 if r[REACHED] and r[SOLD] + 1e-9 >= r[UNITS] else 0


def update(doc, seen, now):
    """The scorecard after this build, the bargains the pages show and what is
    left of the list before them: each open bargain followed with its house's collection (`seen`,
    from_market), those whose WINDOW hours are over scored, the bargains
    shown now and not followed yet recorded, the results older than
    KEEP_DAYS (after their own three days) and those over MAX_PER_HOUSE a
    house dropped. `now`: the data's time (unix s)."""
    _follow(doc, {key: v[:3] for key, v in seen.items()}, now)
    new = _follow(doc["app"], {key: (v[0], v[1], v[3]) for key, v in seen.items() if len(v) > 3}, now)
    # With each, an item taken by chance, asked for the same rise.
    _follow(doc["chance"], {key: (v[0], v[1], by_chance(new.get(key, ()), v, doc["chance"]["houses"].get(key, ()))) for key, v in seen.items() if len(v) > 3}, now)
    _follow_stay(doc["stay"], {key: (v[0], v[1], v[4]) for key, v in seen.items() if len(v) > 4}, now)
    doc["updated"] = now
    return doc


def by_chance(new, house, followed):
    """For each bargain just recorded (`new`), an item of the house that is
    no bargain and sells as much a day (bucket), as a bargain that asks for
    the same rise: [(item, lowest, resale, units on sale, sales a day)]. The
    draw follows from the bargain and its collection: a build made twice
    takes the same. `house`: the house's `seen`; `followed`: its records."""
    t, rows, bargains = house[0], house[1], house[3]
    out = {r[ITEM] for r in followed if r[OUTCOME] is None} | {b[0] for b in bargains} | set(house[4] if len(house) > 4 else ())
    kinds, taken = {}, []
    for item in sorted(rows):
        row = rows[item]
        if item not in out and row[1] > 0 and row[2] > 0 and row[4] is not None and row[4] >= APP_SALES:
            kinds.setdefault(bucket(row[4]), []).append(item)
    for r in new:
        among = kinds.get(bucket(r[SALES]))
        if not among:
            continue
        draw = int.from_bytes(hashlib.sha256(f"{r[ITEM]}:{t}".encode()).digest()[:8], "big")
        item = among.pop(draw % len(among))
        low = rows[item][1]
        taken.append((item, low, max(low + 1, math.ceil(low * r[RESALE] / r[PRICE])), rows[item][2], rows[item][4]))
    return taken


def _follow_stay(stay, seen, now):
    """Looks again for the bargains of the collections STAY hours before
    each house's of `seen` ({house: (collection, rows, {item: the most to
    pay})}) and keeps this one's for the builds to come. A collection
    already counted changes nothing."""
    day = datetime.datetime.fromtimestamp(now, datetime.timezone.utc).date()
    for key, (t, rows, ceilings) in seen.items():
        sets = stay["sets"].get(key, [])
        if sets and t <= sets[-1][0]:
            continue
        for k in STAY:
            then = min(sets, key=lambda s: abs(t - s[0] - k * HOUR), default=None)
            if not then or abs(t - then[0] - k * HOUR) > STAY_SLACK or not then[1]:
                continue
            c = stay["days"].setdefault(day.isoformat(), {}).setdefault(k, [0, 0])
            c[0] += len(then[1])
            c[1] += sum(1 for item, most in then[1].items() if item in rows and 0 < rows[item][1] <= most)
        stay["sets"][key] = [s for s in sets if t - s[0] <= STAY[-1] * HOUR + STAY_SLACK] + [(t, dict(ceilings))]
    for key in [k for k, sets in stay["sets"].items() if now - sets[-1][0] > 2 * DAY]:
        del stay["sets"][key]
    oldest = (day - datetime.timedelta(days=KEEP_DAYS)).isoformat()
    for d in [d for d in stay["days"] if d <= oldest]:
        del stay["days"][d]


def stays(doc):
    """{hours: [bargains looked for that much later, still there]} over the
    days kept."""
    out = {}
    for by in doc["stay"]["days"].values():
        for k, c in by.items():
            o = out.setdefault(k, [0, 0])
            o[0] += c[0]
            o[1] += c[1]
    return dict(sorted(out.items()))


def _follow(doc, seen, now):
    """update() of one record: the pages' list, the one before it, or the
    items taken by chance. Returns what it recorded now: {house: records}."""
    houses, new = doc["houses"], {}
    if doc.get("since") is None:
        doc["since"] = now
    for key, (t, rows, _bargains) in seen.items():
        for r in houses.get(key, ()):
            if r[OUTCOME] is None:
                _observe(r, t, rows.get(r[ITEM]))
    for recs in houses.values():
        for r in recs:
            # One not scored is looked at again: every bargain of the
            # record is judged by one rule, today's.
            if r[OUTCOME] in (None, -1) and now - r[SHOWN] >= (WINDOW + 1) * HOUR:
                r[OUTCOME] = score(r)
    for key, (t, _rows, bargains) in seen.items():
        recs = houses.setdefault(key, [])
        followed = {r[ITEM] for r in recs if r[OUTCOME] is None}
        for item, low, resale, qty, sales in bargains:
            if item in followed or low <= 0 or resale <= 0:
                continue
            recs.append([item, t, low, units_of(qty, sales), resale, sales, None, 0, t, 0.0, 0])
            new.setdefault(key, []).append(recs[-1])
            followed.add(item)
    oldest = now - KEEP_DAYS * DAY - (WINDOW + 1) * HOUR
    for key in list(houses):
        recs = sorted((r for r in houses[key] if r[SHOWN] >= oldest), key=lambda r: (r[SHOWN], r[ITEM]))[-MAX_PER_HOUSE:]
        if recs:
            houses[key] = recs
        else:
            del houses[key]
    return new


def bucket(sales):
    if sales is None:
        return "unmeasured"
    if sales < 5:
        return "slow"
    if sales < 50:
        return "steady"
    return "fast"


def first_results(doc):
    """When the first bargains are scored: WINDOW + 1 hours after the
    record started."""
    return doc["since"] + (WINDOW + 1) * HOUR if doc.get("since") else None


def summary(doc, now):
    """The scorecard's numbers at `now`: {"since", "first" (first results),
    "open" (bargains still followed), "scored" (ever, in the kept results),
    "periods": {days: {house or "all": {bucket or "all": [shown, scored,
    worked]}}}} of the list before, and "app": the same of the bargains the
    pages show now. A period holds the bargains whose WINDOW hours ended in
    its last `days` days. "chance": {"since", "first", "app", "chance"}, the
    [shown, scored, worked] of the bargains and of the items taken by chance
    since these are followed; "stay": stays()."""
    return {**_summary(doc, now), "app": _summary(doc["app"], now), "chance": _against(doc, now), "stay": stays(doc)}


def _against(doc, now):
    """summary()'s "chance"; None before anything was taken by chance."""
    since = doc["chance"].get("since")
    if since is None or not doc["chance"]["houses"]:
        return None

    def count(one):
        c = [0, 0, 0]
        for recs in one["houses"].values():
            for r in recs:
                if r[OUTCOME] is not None and r[SHOWN] >= since and r[SHOWN] + WINDOW * HOUR > now - KEEP_DAYS * DAY:
                    c = [c[0] + 1, c[1] + (r[OUTCOME] >= 0), c[2] + (r[OUTCOME] == 1)]
        return c

    return {"since": since, "first": first_results(doc["chance"]), "app": count(doc["app"]), "chance": count(doc["chance"])}


def _summary(doc, now):
    """summary() of one record."""
    periods = {d: {} for d in PERIODS}
    open_n = scored_n = 0
    for key, recs in doc["houses"].items():
        for r in recs:
            if r[OUTCOME] is None:
                open_n += 1
                continue
            scored_n += r[OUTCOME] >= 0
            end = r[SHOWN] + WINDOW * HOUR
            for d in PERIODS:
                if end > now - d * DAY:
                    for where in ("all", key):
                        for b in ("all", bucket(r[SALES])):
                            c = periods[d].setdefault(where, {}).setdefault(b, [0, 0, 0])
                            c[0] += 1
                            c[1] += r[OUTCOME] >= 0
                            c[2] += r[OUTCOME] == 1
    return {"since": doc.get("since"), "first": first_results(doc), "open": open_n, "scored": scored_n, "now": now, "periods": periods}


def summary_json(s):
    """The summary as published with the pages (/prices/scorecard.json)."""
    def numbers(x):
        return {"since": x["since"], "first": x["first"], "now": x["now"], "open": x["open"], "scored": x["scored"],
                "periods": {str(d): x["periods"][d] for d in PERIODS}}

    return {"version": VERSION, **numbers(s), **({"app": numbers(s["app"])} if s.get("app") else {}),
            **({"chance": s["chance"]} if s.get("chance") else {}), **({"stay": {str(k): c for k, c in s["stay"].items()}} if s.get("stay") else {})}


def read_summary(path):
    """A summary published with the pages (summary_json), checked, or None:
    the numbers a build shows when the record itself cannot be read."""
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(doc, dict) or doc.get("version") != VERSION:
        return None
    out = _numbers(doc)
    if out:
        # None in a file from before the app's rule was followed.
        out["app"] = _numbers(doc["app"]) if isinstance(doc.get("app"), dict) else None
        out["chance"], out["stay"] = None, {}
        one = doc.get("chance")
        if isinstance(one, dict) and _int(one.get("since"), 1) and _int(one.get("first"), 1) and all(_three(one.get(k)) for k in ("app", "chance")):
            out["chance"] = {k: one[k] for k in ("since", "first", "app", "chance")}
        for k, c in doc["stay"].items() if isinstance(doc.get("stay"), dict) else ():
            if k.isdigit() and int(k) in STAY and isinstance(c, list) and len(c) == 2 and None not in map(_int, c):
                out["stay"][int(k)] = c
    return out


def _three(c):
    return isinstance(c, list) and len(c) == 3 and all(_int(x) is not None for x in c)


def _numbers(doc):
    """read_summary() of one record's numbers."""
    if not isinstance(doc.get("periods"), dict):
        return None
    out = {k: _int(doc.get(k), 0) for k in ("since", "first", "now", "open", "scored")}
    if None in out.values():
        return None
    out["periods"] = {}
    for d in PERIODS:
        rows = doc["periods"].get(str(d))
        if not isinstance(rows, dict):
            return None
        out["periods"][d] = {}
        for where, by in rows.items():
            if not isinstance(by, dict):
                return None
            for b, c in by.items():
                if b not in BUCKETS + ("all",) or not isinstance(c, list) or len(c) != 3 or any(_int(x) is None for x in c):
                    return None
                out["periods"][d].setdefault(str(where), {})[b] = c
    return out


def counts(s, days, where="all", b="all"):
    """[shown, scored, worked] of a period, a house (or "all") and a bucket."""
    return list(s["periods"].get(days, {}).get(where, {}).get(b, [0, 0, 0]))


def share(c):
    """The share that worked, or None with fewer than MIN_SCORED scored."""
    return c[2] / c[1] if c[1] >= MIN_SCORED else None


def headline(s, where="all"):
    """What the pages say of the last 7 days for `where` (a house or "all"):
    ("waiting", first results time) before the first is scored;
    ("none", None) when none could be scored yet (gaps); ("pending", the
    day the first 7-day figure appears) before 7 days are scored; ("few",
    [shown, scored, worked]) with too few scored; ("share", [shown, scored,
    worked])."""
    first = s["first"]
    if first is None or s["now"] < first:
        return ("waiting", first if first is not None else s["now"] + (WINDOW + 1) * HOUR)
    if not s["scored"]:
        return ("none", None)
    if s["now"] < first + PERIODS[0] * DAY:
        return ("pending", first + PERIODS[0] * DAY)
    c = counts(s, PERIODS[0], where)
    return ("share", c) if share(c) is not None else ("few", c)


def in_ten(worked, scored):
    """The share as "6 in 10" (never "10 in 10" unless every one worked, nor
    "0 in 10" unless none did)."""
    if not worked:
        return "none"
    if worked == scored:
        return "all"
    n = int(worked * 10 / scored + 0.5)
    if n >= 10:
        return "more than 9 in 10"
    if n < 1:
        return "fewer than 1 in 10"
    return f"{n} in 10"
