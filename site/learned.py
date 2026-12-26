"""What the shared results teach (docs/SHARED-RESULTS.md): reads the weekly
cards of the players who chose to share (GET /api/share with the job's key),
works out figures from them and writes `learned.json`:

- "pace": kills, nodes or casts an hour, by kind ("c", "o", "f") and, for
  creatures, by the character's level in bands of five;
- "advice": by kind of advice, the gold that came over the gold said and the
  minutes taken over the minutes said;
- "goals": how often a goal with a chance said was reached, by tenths;
- "crates": the Merchant's Favor of each sealed crate;
- "spots": at a place, the pace and the loot of a hundred kills (nodes, casts).

Cards come from anybody, so no card is believed on its own:

1. A card that breaks the bounds the site and the app hold it to is dropped.
2. One voice a player: a player's weeks are one value for each figure,
   however much they played or sent.
3. The middle value of the players counts (for a goal, a share between 0 and
   1, the mean of one voice each). Nothing under MIN_PLAYERS players.
4. The value is drawn toward the figure in use, as if SHRINK players had
   said it; under FEW players it moves it by CAP_FEW times at most, and never
   by more than CAP. The range of a pace never goes past CAP either.
5. It is fitted on the weeks before the last closed one and tried on that
   one: it is kept only if it comes closer than the figure in use there, on
   at least MIN_PLAYERS players. Where no figure is in use (a crate's
   Favor, a place's loot) nothing holds it back, so it takes FEW players and
   the same found again on that week, within a tolerance.

What was tried and not kept is listed under "tried", never where a figure is
read from. Weeks still open (this one and the last) are not read at all.

    SHARE_READ_KEY=… python3 -I site/learned.py --out learned.json
    python3 -I site/learned.py --cards cards.json --out learned.json

It prints counts only, never a card. Python's standard library only.
"""
import argparse
import datetime
import http.client
import json
import math
import os
import re
import sys
import urllib.error
import urllib.request

VERSION = 1
ADDRESS = "https://azerothcapital.com/api/share"
MIN_PLAYERS = 3
FEW = 10
CAP_FEW = 1.3
CAP = 2.0
SHRINK = 5
PUBLIC_PLAYERS = 30  # the public page says nothing under them
# A player's own value needs this much behind it.
MIN_MINUTES = 30
MIN_CASES = 3
MIN_EVENTS = 20
# The figures in use (World.lua W.TYPICAL): what the learned ones must beat.
PACE = {"c": 60.0, "o": 30.0, "f": 90.0}
KINDS = ("sell", "craft", "deal", "resale", "vendor", "farm", "gather", "service", "disenchant")
# Where no figure is in use: how close the last closed week must come.
SAME_FAVOR = 0.10
SAME_LOOT = 0.25
MAX_SPOTS = 2000
WEEK_MINUTES = 7 * 1440
DAY = 86400
MAX_PAGES = 5000


# ----------------------------------------------------------------- the weeks

def week_index(epoch):
    """Whole weeks (from Monday, UTC) since the one of 1 January 1970."""
    return (int(epoch // DAY) + 3) // 7


def week_name(index):
    year, week, _ = (datetime.date(1970, 1, 1) + datetime.timedelta(days=index * 7)).isocalendar()
    return f"{year:04}-W{week:02}"


def parse_week(name):
    m = re.fullmatch(r"(\d{4})-W(\d{2})", name) if isinstance(name, str) else None
    if not m:
        return None
    try:
        day = datetime.date.fromisocalendar(int(m[1]), int(m[2]), 4)
    except ValueError:
        return None
    return (day - datetime.date(1970, 1, 1)).days // 7


# ----------------------------------------------------------------- the cards

SOURCE = re.compile(r"(?:[csx][0-9]{1,9}|[ohmf](?!0+\Z)[0-9]{1,9})\Z")
ITEM = re.compile(r"[1-9]\d{0,6}\Z")
BAND = re.compile(r"[234]:(?:armor|weapon|any):(?:top|[1-9]\d{0,2})\Z")


# A place's totals in a card, by kind of pace.
TOTALS = {"c": "kills", "o": "nodes", "f": "casts"}


class Impossible(Exception):
    pass


def _need(good):
    if not good:
        raise Impossible


def _int(row, key, lo, hi):
    v = row.get(key)
    _need(isinstance(v, int) and not isinstance(v, bool) and lo <= v <= hi)
    return v


def _rows(card, key, most):
    v = card.get(key)
    _need(isinstance(v, list) and len(v) <= most and all(isinstance(r, dict) for r in v))
    return v


def _counts(row, key, pattern, most, lo, hi):
    v = row.get(key)
    _need(isinstance(v, dict) and len(v) <= most)
    for k, n in v.items():
        _need(isinstance(k, str) and pattern.match(k) and isinstance(n, int) and not isinstance(n, bool) and lo <= n <= hi)
    return v


def _level(row):
    v = row.get("level")
    _need(v is None or (isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= 100 and v % 5 == 0))


def possible(card):
    """Whether a card is one a week of play can make: the bounds of
    crates/capital-core/src/share.rs, checked again here."""
    try:
        _need(isinstance(card, dict) and parse_week(card.get("week")) is not None)
        _level(card)
        total = 0
        for r in _rows(card, "farm", 40):
            minutes = _int(r, "minutes", 10, WEEK_MINUTES)
            total += minutes
            _int(r, "zone", 1, 999_999)
            _int(r, "sessions", 1, minutes)
            _int(r, "coins", 0, 100_000 * minutes)
            _level(r)
            _need(r.get("group") in (None, True, False))
            sources = _counts(r, "sources", SOURCE, 8, 5, 30 * minutes)
            _need(0 < sum(sources.values()) <= 30 * minutes)
            # All of those minutes: never fewer than the ones named.
            totals = {k: _int(r, what, 0, 30 * minutes) for k, what in TOTALS.items()}
            _need(sum(totals.values()) <= 30 * minutes)
            _need(all(n >= sum(v for key, v in sources.items() if _kind(key) == k) for k, n in totals.items()))
            _counts(r, "loot", ITEM, 24, 3, 100 * minutes)
        _need(total <= 2 * WEEK_MINUTES)
        for r in _rows(card, "advice", len(KINDS)):
            _need(r.get("kind") in KINDS)
            _int(r, "n", 0, 5000)
            timed = _int(r, "timed", 0, 5000)
            _int(r, "said", 0, 10 ** 11)
            _int(r, "come", -10 ** 11, 10 ** 11)
            _int(r, "minutes_said", 0, timed * 60 * 1440)
            _int(r, "minutes", 0, timed * 60 * 1440)
        for r in _rows(card, "goals", 10):
            _int(r, "chance", 0, 9)
            _int(r, "reached", 0, 5000)
            _int(r, "missed", 0, 5000)
        for r in _rows(card, "disenchants", 40):
            _need(isinstance(r.get("band"), str) and BAND.match(r["band"]))
            _counts(r, "units", ITEM, 8, 1, 20 * _int(r, "n", 1, 5000))
        for r in _rows(card, "crates", 24):
            _int(r, "crate", 1, 9_999_999)
            _int(r, "favor", 1, 1000)
            _int(r, "n", 1, 5000)
        return True
    except Impossible:
        return False


# ------------------------------------------------- one voice for each player

def median(values):
    v = sorted(values)
    n = len(v)
    return v[n // 2] if n % 2 else (v[n // 2 - 1] + v[n // 2]) / 2


def quantile(values, q):
    v = sorted(values)
    at = q * (len(v) - 1)
    low = math.floor(at)
    return v[low] + (v[min(low + 1, len(v) - 1)] - v[low]) * (at - low)


def _kind(key):
    """The kind of pace a source counts for: kills, nodes (herbs and
    veins), casts; None for a skinning, a chest and the rest."""
    return {"c": "c", "o": "o", "h": "o", "m": "o", "f": "f"}.get(key[0])


def _farmed(row):
    """A place's kind, all its events of that kind and what most of them
    were (None: nothing seen often enough to be named). None for a place
    farmed in a group (its pace is not one player's)."""
    if row["group"]:
        return None
    by = {k: row[what] for k, what in TOTALS.items()}
    kind = max(sorted(by), key=lambda k: by[k])
    if not by[kind]:
        return None
    named = sorted(k for k in row["sources"] if _kind(k) == kind)
    return kind, by[kind], max(named, key=lambda k: row["sources"][k]) if named else None


def voices(cards):
    """{ figure: { player: value } } of some weeks' cards, one value for each
    player and figure. A figure is a tuple: ("pace", "c", "35"),
    ("advice", "craft", "gold"), ("goal", 6), ("crate", 248767),
    ("spot", "1429:c117", "pace"), ("spot", "1429:c117", 2589)."""
    sums = {}

    def add(figure, player, *values):
        s = sums.setdefault(figure, {}).setdefault(player, [0] * len(values))
        for k, v in enumerate(values):
            s[k] += v

    favor = {}
    for player, card in cards:
        for r in card["farm"]:
            f = _farmed(r)
            if not f:
                continue
            kind, events, top = f
            if kind != "c":
                add(("pace", kind, ""), player, events, r["minutes"])
            elif r["level"] is not None:
                add(("pace", kind, str(r["level"])), player, events, r["minutes"])
            if top is None:
                continue
            spot = f"{r['zone']}:{top}"
            add(("spot", spot, "pace"), player, events, r["minutes"])
            for item, units in r["loot"].items():
                add(("spot", spot, int(item)), player, units, 0)
        for r in card["advice"]:
            if r["n"] and r["said"] > 0:
                add(("advice", r["kind"], "gold"), player, r["come"], r["said"], r["n"])
            if r["timed"] and r["minutes_said"] > 0:
                add(("advice", r["kind"], "minutes"), player, r["minutes"], r["minutes_said"], r["timed"])
        for r in card["goals"]:
            add(("goal", r["chance"]), player, r["reached"], r["reached"] + r["missed"])
        for r in card["crates"]:
            favor.setdefault(r["crate"], {}).setdefault(player, []).extend([r["favor"]] * min(r["n"], 50))

    out = {}
    for figure, players in sums.items():
        for player, s in players.items():
            value = None
            if figure[0] == "pace" or (figure[0] == "spot" and figure[2] == "pace"):
                if s[1] >= MIN_MINUTES:
                    value = s[0] * 60 / s[1]
            elif figure[0] == "spot":
                events = sums[(figure[0], figure[1], "pace")][player][0]
                if events >= MIN_EVENTS:
                    value = s[0] * 100 / events
            elif figure[0] == "advice":
                if s[2] >= MIN_CASES:
                    # A kind that lost gold counts as a tenth of what was said.
                    value = min(max(s[0] / s[1], 0.1), 10.0)
            elif figure[0] == "goal" and s[1] > 0:
                value = s[0] / s[1]
            if value is not None:
                out.setdefault(figure, {})[player] = value
    # An item a player of the place did not name came under the card's
    # least: none, in the middle value's count.
    for figure in [f for f in out if f[0] == "spot" and f[2] != "pace"]:
        for player, s in sums[(figure[0], figure[1], "pace")].items():
            if s[0] >= MIN_EVENTS:
                out[figure].setdefault(player, 0.0)
    for crate, players in favor.items():
        out[("crate", crate)] = {player: median(v) for player, v in players.items()}
    return out


# ------------------------------------------------- the figures, and the check

def fitted(values, base):
    """The figure of the players' values: the middle one, drawn toward the
    one in use and never too far from it."""
    n = len(values)
    middle = median(values)
    if base is None:
        return middle
    x = math.exp((n * math.log(max(middle, base / 100)) + SHRINK * math.log(base)) / (n + SHRINK))
    cap = CAP_FEW if n < FEW else CAP
    return min(max(x, base / cap), base * cap)


def off(values, figure):
    """How far a figure is from the players' values: the middle of the
    distances, in times (0: the same; 0.1: 10 % off)."""
    return median([abs(math.log(max(v, figure / 100) / figure)) for v in values])


def base_of(figure):
    if figure[0] == "pace":
        return PACE[figure[1]]
    if figure[0] == "spot" and figure[2] == "pace":
        return PACE[_kind(figure[1].split(":")[1])]
    return 1.0 if figure[0] == "advice" else None


def judge(figure, fit, held):
    """A figure's entry: its value, how it did on the last closed week, and
    whether it is kept. None: too few players to say anything."""
    values, there = list(fit.values()), list(held.values())
    if len(values) < MIN_PLAYERS:
        return None
    e = {"players": len(values)}
    if figure[0] == "goal":
        # A share: one voice each, their mean, drawn toward the chance said.
        said = (figure[1] + 0.5) / 10
        came = (sum(values) + SHRINK * said) / (len(values) + SHRINK)
        cap = CAP_FEW if len(values) < FEW else CAP
        e.update(value=min(max(came, said / cap), said * cap, 0.99), in_use=said)
        if len(there) >= MIN_PLAYERS:
            e["error"] = sum((v - e["value"]) ** 2 for v in there) / len(there)
            e["error_in_use"] = sum((v - said) ** 2 for v in there) / len(there)
    else:
        base = base_of(figure)
        e.update(value=fitted(values, base), in_use=base)
        if len(there) >= MIN_PLAYERS and e["value"] > 0:
            e["error"] = off(there, e["value"])
            if base is not None:
                e["error_in_use"] = off(there, base)
    if "error" not in e:
        e["kept"] = False
    elif e["in_use"] is None:
        e["kept"] = len(values) >= FEW and e["error"] <= (SAME_FAVOR if figure[0] == "crate" else SAME_LOOT)
    else:
        e["kept"] = e["error"] < e["error_in_use"]
    return e


def _round(x, digits=4):
    return None if x is None else round(x, digits)


def learn(rows, now):
    """learned.json's content from the cards ([{player, card}]) at `now`
    (Unix time)."""
    this = week_index(now)
    last = this - 2  # the last closed week: the one before is still open
    seen, shared, fit, held, dropped = set(), set(), [], [], 0
    for r in rows:
        player, card = r.get("player"), r.get("card")
        if not isinstance(player, str) or not possible(card):
            dropped += 1
            continue
        week = parse_week(card["week"])
        if week > this or (player, week) in seen:
            dropped += 1
            continue
        seen.add((player, week))
        shared.add(player)
        if week < last:
            fit.append((week, player, card))
        elif week == last:
            held.append((week, player, card))
    before = voices([(p, c) for _w, p, c in sorted(fit, key=lambda x: (x[0], x[1]))])
    after = voices([(p, c) for _w, p, c in sorted(held, key=lambda x: (x[0], x[1]))])
    used = fit + held
    out = {
        "v": VERSION,
        "made": datetime.datetime.fromtimestamp(now, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "shared": len(shared), "players": len({p for _w, p, _c in used}),
        "weeks": [week_name(w) for w in sorted({w for w, _p, _c in used})], "checked": week_name(last), "dropped": dropped,
        "pace": {"c": {}, "o": {}, "f": {}}, "advice": {}, "goals": {}, "crates": {}, "spots": {}, "tried": [],
    }
    for figure in sorted(before, key=lambda f: tuple(map(str, f))):
        e = judge(figure, before[figure], after.get(figure, {}))
        if not e:
            continue
        entry = {"players": e["players"], "in_use": _round(e["in_use"]), "error": _round(e.get("error")), "error_in_use": _round(e.get("error_in_use"))}
        if not e["kept"]:
            # (An item of a place is not worth a line of its own.)
            if figure[0] != "spot":
                out["tried"].append({"what": ":".join(map(str, figure)).rstrip(":"), "value": _round(e["value"]), **entry})
            continue
        value = e["value"]
        if figure[0] == "pace":
            values = list(before[figure].values())
            low, high = max(quantile(values, 0.25), e["in_use"] / CAP), min(quantile(values, 0.75), e["in_use"] * CAP)
            entry = {"hour": round(value, 1), "low": round(min(low, value), 1), "high": round(max(high, value), 1), **entry}
            if figure[1] == "c":
                out["pace"]["c"][figure[2]] = entry
            else:
                out["pace"][figure[1]] = entry
        elif figure[0] == "advice":
            out["advice"].setdefault(figure[1], {})[figure[2]] = {"factor": round(value, 3), **entry}
        elif figure[0] == "goal":
            out["goals"][str(figure[1])] = {"said": e["in_use"], "came": round(value, 3), **entry}
        elif figure[0] == "crate":
            out["crates"][str(figure[1])] = {"favor": round(value), **entry}
        elif figure[2] == "pace":
            out["spots"].setdefault(figure[1], {"loot": {}}).update({"hour": round(value, 1), "players": e["players"]})
        else:
            spot = out["spots"].setdefault(figure[1], {"loot": {}})
            spot["loot"][str(figure[2])] = round(value, 1)
            spot.setdefault("players", e["players"])
    best = sorted(out["spots"], key=lambda k: (-out["spots"][k]["players"], k))[:MAX_SPOTS]
    out["spots"] = {k: out["spots"][k] for k in sorted(best)}
    return out


# ------------------------------------------------------------ the site's side

def read(path):
    """learned.json at `path` as the pages use it, or None (no file, another
    format, or one that does not read)."""
    if not path or not os.path.isfile(path):
        return None
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        if d["v"] != VERSION or not all(isinstance(d[k], int) and d[k] >= 0 for k in ("shared", "players")):
            return None
        if not (isinstance(d["weeks"], list) and parse_week(d["checked"]) is not None and isinstance(d["crates"], dict)):
            return None
        # Every figure a page shows: one that is not a figure must not stop
        # the whole site from being built.
        pace, advice, goals = d["pace"], d["advice"], d["goals"]
        figures = [(e, "hour") for e in (*pace["c"].values(), *(pace[k] for k in ("o", "f") if pace.get(k)))]
        figures += [(e, "factor") for by in advice.values() for e in by.values()] + [(e, "came") for e in goals.values()]
        good = (all(re.fullmatch(r"0|[1-9]?5|[1-9]0|100", b) for b in pace["c"]) and all(re.fullmatch(r"[0-9]", k) for k in goals)
                and all(kind in KINDS and set(by) <= {"gold", "minutes"} for kind, by in advice.items())
                and all(math.isfinite(e[k]) and e[k] >= 0 and isinstance(e["players"], int) for e, k in figures))
        return d if good else None
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_a, **_k):
        return None


def fetch(address, key):
    """Every card on the site, page by page. The key goes to that address
    alone: a redirect is an error."""
    if not address.startswith("https://"):
        raise SystemExit("The cards are read over HTTPS only.")
    opener = urllib.request.build_opener(_NoRedirect)
    rows, after = [], ""
    for _ in range(MAX_PAGES):
        request = urllib.request.Request(address + (f"?after={after}" if after else ""), headers={"Authorization": f"Bearer {key}", "Accept": "application/json", "User-Agent": "AzerothCapital/learned"})
        with opener.open(request, timeout=60) as r:
            page = json.load(r)
        rows += page["cards"]
        after = page["next"]
        if after is None:
            return rows
        if not re.fullmatch(r"[0-9a-f]{40}:\d{1,6}", after):
            raise ValueError("a page without its next")
    raise ValueError("too many pages")


def main():
    a = argparse.ArgumentParser(description="Learns figures from the shared results.")
    a.add_argument("--out", required=True)
    a.add_argument("--cards", help="a file of cards ([{player, card}]) in place of the site's")
    a.add_argument("--now", type=float, help="the time it is worked out for (Unix time)")
    args = a.parse_args()
    now = args.now if args.now is not None else datetime.datetime.now(datetime.timezone.utc).timestamp()
    if args.cards:
        with open(args.cards, encoding="utf-8") as f:
            rows = json.load(f)
    else:
        # (A secret pasted with the end of its line is the same key.)
        key = os.environ.get("SHARE_READ_KEY", "").strip()
        if not key:
            sys.exit("SHARE_READ_KEY is not set.")
        try:
            rows = fetch(os.environ.get("SHARE_ADDRESS") or ADDRESS, key)
        except urllib.error.HTTPError as e:
            why = {403: "it does not know this key: run the Website workflow, which gives it the one in SHARE_READ_KEY (at least 32 characters)",
                   503: "it has no database, or the database did not answer"}.get(e.code)
            sys.exit(f"The site answered HTTP {e.code}" + (f": {why} (docs/SHARED-RESULTS.md)." if why else "."))
        except (OSError, http.client.HTTPException, ValueError, KeyError, TypeError) as e:
            sys.exit(f"The cards could not be read ({type(e).__name__}).")
    d = learn(rows, now)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
        f.write("\n")
    kept = sum(len(d["pace"][k]) if k == "c" else bool(d["pace"][k]) for k in "cof") + sum(map(len, d["advice"].values())) + len(d["goals"]) + len(d["crates"])
    print(f"{len(rows)} cards read, {d['dropped']} dropped; {d['shared']} players, {d['players']} in closed weeks; "
          f"figures kept: {kept}, places: {len(d['spots'])}, tried and not kept: {len(d['tried'])}.")


if __name__ == "__main__":
    main()
