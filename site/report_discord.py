"""The Discord post of the daily market report: one embed with the top 5
risers and fallers of EU and US Normal Alliance and a link to the report
page (/reports/<day>/), printed as the webhook's JSON on stdout.

    MARKET_DATA=<folder> python3 site/report_discord.py [--today YYYY-MM-DD]

It reports yesterday (UTC) against the day before, and only when the price
history reaches today: the day reported is then over. Otherwise, or with
fewer than two complete days of history, it prints nothing on stdout and
says why on stderr. On Mondays, with the market index's record in the same
folder (economy.json.gz), it opens with the week that is over. It never posts: .github/workflows/market-report.yml
sends what it prints. Python's standard library only.
"""
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import economy  # noqa: E402
import market  # noqa: E402

SITE = (os.environ.get("SITE_URL") or "https://azerothcapital.com/").rstrip("/") + "/"
HOUSES = ("eu-normal-alliance", "us-normal-alliance")
TOP = 5
COLOR = 13145663  # the brand's gold, as the other posts
MONTHS = ("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")


def skip(why):
    print(f"::notice::No market report posted: {why}", file=sys.stderr)
    return None


def plain(text):
    """A name as Discord shows it, without its Markdown meaning."""
    return re.sub(r"([\\*_~`|\[\]()<>#])", r"\\\1", text)


def long_day(iso):
    d = datetime.date.fromisoformat(iso)
    return f"{d.day} {MONTHS[d.month - 1]} {d.year}"


def lines(m, rows):
    if not rows:
        return "No item listed in quantity moved enough."
    out = []
    for item, _before, now, change in rows[:TOP]:
        name = plain(m.items[item]["name"])
        link = f"[{name}]({SITE}items/{m.slugs[item]}/)" if item in m.slugs else name
        out.append(f"{link} **{market.pct_text(change)}** · {market.money_text(now)}")
    return "\n".join(out)[:1024]


def week_line(record, yesterday):
    """The week that ended `yesterday` in one line with its page, "" on any
    other day or when it is not written (the page is the site's own)."""
    w = record["weeks"].get(economy.week_id(yesterday)) if record else None
    if not w or w["to"] != yesterday:
        return ""
    n = sum(1 for k in w["index"] if k != "all")
    out = f"**The week on the market:** prices {market.pct_text(w['index']['all'][0])} across {n} auction houses"
    for way, words in (("up", "up the most"), ("down", "down the most")):
        if w["moves"][way]:
            r = w["moves"][way][0]
            out += f"; {words} {plain(r['name'])} {market.pct_text(r['change'])}"
    return f"{out}. {SITE}reports/{economy.week_id(yesterday)}/\n\n"


def payload(m, today, record=None):
    if m.days[-1] != today:
        return skip(f"the price history ends on {m.days[-1]}, not today ({today}).")
    yesterday = (datetime.date.fromisoformat(today) - datetime.timedelta(days=1)).isoformat()
    d = len(m.days) - 2
    if d < 1 or m.days[d] != yesterday or d not in m.report_days():
        return skip("fewer than two complete days of price history.")
    rep = m.reports([d])[d]
    keys = [k for k in HOUSES if k in rep] or m.report_featured(rep)
    if not keys:
        return skip(f"no house of the report has prices on {yesterday}.")
    url = f"{SITE}reports/{yesterday}/"
    fields = []
    for k in keys:
        label = m.label(k)
        fields += [
            {"name": f"{label} · top risers", "value": lines(m, rep[k]["risers"]), "inline": True},
            {"name": f"{label} · top fallers", "value": lines(m, rep[k]["fallers"]), "inline": True},
            {"name": "​", "value": "​", "inline": True},
        ]
    lead = " ".join(m.report_sentence(rep[k], k, plain) for k in keys)
    return {
        "username": "Azeroth Capital",
        "allowed_mentions": {"parse": []},
        "embeds": [{
            "title": f"The day on the market: {long_day(yesterday)}",
            "url": url,
            "color": COLOR,
            "description": f"{week_line(record, yesterday)}{lead}\n\n**Every house, most listed items and 30-day highs and lows:** {url}",
            "fields": fields[:25],
            "footer": {"text": "Prices from Blizzard's World of Warcraft API, collected hourly by Azeroth Capital"},
        }],
    }


def main():
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    if "--today" in sys.argv:
        today = sys.argv[sys.argv.index("--today") + 1]
    folder = os.environ.get("MARKET_DATA")
    if not folder:
        skip("MARKET_DATA is not set.")
        return
    try:
        m = market.load(folder)
    except market.DataError as e:
        skip(f"the market data could not be read ({e}).")
        return
    try:
        record = economy.read(os.path.join(folder, "economy.json.gz"))
    except economy.Damaged:
        record = None
    out = payload(m, today, record)
    if out:
        print(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
