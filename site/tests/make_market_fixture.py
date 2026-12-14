"""Writes the synthetic market fixture in site/tests/fixtures/market/: the
three files the hourly collector publishes (index.json.gz, current.json.gz,
history.json.gz), with a few dozen items, six houses in two regions and 30
days, so the market pages can be built and checked without real data.

    python3 site/tests/make_market_fixture.py

The numbers are invented (a seeded random walk around plausible prices);
the fixture is only for tests and is never published.
"""
import gzip
import json
import math
import os
import random

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fixtures", "market")

# id, name, Italian name, quality, class, subclass, vendor price, stack, base price (copper)
ITEMS = [
    (2589, "Linen Cloth", "Stoffa di lino", 1, "Trade Goods", "Cloth", 13, 20, 40),
    (2592, "Wool Cloth", "Stoffa di lana", 1, "Trade Goods", "Cloth", 33, 20, 120),
    (4306, "Silk Cloth", "Stoffa di seta", 1, "Trade Goods", "Cloth", 150, 20, 450),
    (4338, "Mageweave Cloth", "Stoffa di magitrama", 1, "Trade Goods", "Cloth", 250, 20, 900),
    (14047, "Runecloth", "Stoffa runica", 1, "Trade Goods", "Cloth", 400, 20, 1600),
    (2770, "Copper Ore", "Minerale di rame", 1, "Trade Goods", "Metal & Stone", 5, 20, 150),
    (2771, "Tin Ore", "Minerale di stagno", 1, "Trade Goods", "Metal & Stone", 25, 20, 300),
    (2772, "Iron Ore", "Minerale di ferro", 1, "Trade Goods", "Metal & Stone", 150, 20, 900),
    (3858, "Mithril Ore", "Minerale di mithril", 1, "Trade Goods", "Metal & Stone", 250, 20, 1200),
    (10620, "Thorium Ore", "Minerale di torio", 1, "Trade Goods", "Metal & Stone", 250, 20, 2400),
    (2840, "Copper Bar", "Barra di rame", 1, "Trade Goods", "Metal & Stone", 10, 20, 180),
    (3575, "Iron Bar", "Barra di ferro", 1, "Trade Goods", "Metal & Stone", 200, 20, 1000),
    (12359, "Thorium Bar", "Barra di torio", 1, "Trade Goods", "Metal & Stone", 600, 20, 2600),
    (2447, "Peacebloom", "Fiorpace", 1, "Trade Goods", "Herb", 5, 20, 60),
    (765, "Silverleaf", "Fogliargento", 1, "Trade Goods", "Herb", 5, 20, 50),
    (785, "Mageroyal", "Magiregale", 1, "Trade Goods", "Herb", 20, 20, 250),
    (3356, "Kingsblood", "Sangue di re", 1, "Trade Goods", "Herb", 30, 20, 450),
    (8831, "Purple Lotus", "Loto viola", 1, "Trade Goods", "Herb", 75, 20, 1500),
    (13463, "Dreamfoil", "Fogliasogno", 1, "Trade Goods", "Herb", 100, 20, 2200),
    (10940, "Strange Dust", "Polvere strana", 1, "Trade Goods", "Enchanting", 0, 20, 200),
    (11083, "Soul Dust", "Polvere dell'anima", 1, "Trade Goods", "Enchanting", 0, 20, 450),
    (11137, "Vision Dust", "Polvere della visione", 1, "Trade Goods", "Enchanting", 0, 20, 700),
    (11176, "Dream Dust", "Polvere del sogno", 1, "Trade Goods", "Enchanting", 0, 20, 1100),
    (16204, "Illusion Dust", "Polvere dell'illusione", 1, "Trade Goods", "Enchanting", 0, 20, 2500),
    (10938, "Lesser Magic Essence", "Essenza magica inferiore", 2, "Trade Goods", "Enchanting", 0, 10, 300),
    (16202, "Lesser Eternal Essence", "Essenza eterna inferiore", 2, "Trade Goods", "Enchanting", 0, 10, 5500),
    (14344, "Large Brilliant Shard", "Grande frammento brillante", 3, "Trade Goods", "Enchanting", 0, 20, 30000),
    (20725, "Nexus Crystal", "Cristallo del Nexus", 4, "Trade Goods", "Enchanting", 0, 20, 90000),
    (12363, "Arcane Crystal", "Cristallo arcano", 2, "Trade Goods", "Metal & Stone", 2500, 20, 75000),
    (7078, "Essence of Fire", "Essenza del fuoco", 2, "Trade Goods", "Elemental", 1000, 10, 22000),
    (7080, "Essence of Water", "Essenza dell'acqua", 2, "Trade Goods", "Elemental", 1000, 10, 14000),
    (12808, "Essence of Undeath", "Essenza della non morte", 2, "Trade Goods", "Elemental", 1000, 10, 9000),
    (13444, "Major Mana Potion", "Pozione di mana maggiore", 1, "Consumable", "Potion", 1000, 5, 6500),
    (13446, "Major Healing Potion", "Pozione di cura maggiore", 1, "Consumable", "Potion", 1000, 5, 4000),
    (3928, "Superior Healing Potion", "Pozione di cura superiore", 1, "Consumable", "Potion", 250, 5, 600),
    (14530, "Heavy Runecloth Bandage", "Benda pesante di stoffa runica", 1, "Consumable", "Bandage", 500, 20, 900),
    (8932, "Alterac Swiss", "Formaggio di Alterac", 1, "Consumable", "Food & Drink", 25, 20, 30),
    (2318, "Light Leather", "Cuoio leggero", 1, "Trade Goods", "Leather", 15, 20, 90),
    (4234, "Heavy Leather", "Cuoio pesante", 1, "Trade Goods", "Leather", 50, 20, 500),
    (8170, "Rugged Leather", "Cuoio robusto", 1, "Trade Goods", "Leather", 75, 20, 700),
    (15407, "Cured Rugged Hide", "Pelle robusta conciata", 1, "Trade Goods", "Leather", 1500, 10, 8000),
    (11291, "Star Wood", "Legno stellare", 1, "Trade Goods", "Parts", 3600, 20, 3200),
    (4500, "Traveler's Backpack", "Zaino da viaggiatore", 2, "Container", "Bag", 3750, 1, 45000),
    (14046, "Runecloth Bag", "Borsa di stoffa runica", 2, "Container", "Bag", 6250, 1, 70000),
    (2589000, "Linen Cloth", None, 0, "Quest", "Quest", None, 1, 10),  # a name collision, for the slugs
]

HOUSES = [
    ("eu-normal-alliance", "eu", "normal", "alliance", 1.00),
    ("eu-normal-horde", "eu", "normal", "horde", 1.06),
    ("eu-normal-blackwater", "eu", "normal", "blackwater", 1.22),
    ("us-normal-alliance", "us", "normal", "alliance", 0.94),
    ("us-pvp-horde", "us", "pvp", "horde", 0.98),
    ("us-pvp-blackwater", "us", "pvp", "blackwater", 1.15),
]

DAYS = 30
LAST = "2026-12-14"


def day_list():
    import datetime
    end = datetime.date.fromisoformat(LAST)
    return [(end - datetime.timedelta(days=DAYS - 1 - i)).isoformat() for i in range(DAYS)]


def main():
    rng = random.Random(1301)
    days = day_list()
    index = {
        "version": 1,
        "updated": LAST + "T08:00:00Z",
        "houses": [{"key": k, "region": r, "ruleset": rs, "faction": f, "updated": LAST + "T08:00:00Z"} for k, r, rs, f, _ in HOUSES],
        "items": {
            str(i): {"name": n, "name_it": it, "quality": q, "class": c, "subclass": s, "vendor": v, "stack": st}
            for i, n, it, q, c, s, v, st, _ in ITEMS
        },
    }
    current = {"updated": LAST + "T08:00:00Z", "houses": {}}
    history = {"days": days, "houses": {}}
    for key, _r, _rs, faction, factor in HOUSES:
        current["houses"][key] = {}
        history["houses"][key] = {}
        for i, _n, _it, _q, _c, _s, vendor, _st, base in ITEMS:
            # Blackwater lists fewer items; the quest item only shows up in history.
            if faction == "blackwater" and rng.random() < 0.25:
                continue
            price = base * factor * rng.uniform(0.85, 1.15)
            drift = rng.uniform(-0.012, 0.014)
            series = []
            for d in range(DAYS):
                if rng.random() < 0.06:
                    continue  # a day without listings
                price *= math.exp(drift + rng.gauss(0, 0.04))
                market = max(1, round(price))
                low = max(1, round(market * rng.uniform(0.78, 0.98)))
                qty = max(1, int(rng.lognormvariate(math.log(max(2, 4000 / max(1, base) ** 0.5)), 0.5)))
                series.append([d, market, low, qty])
            if i == 2589000:
                series = [x for x in series if x[0] < 20]  # last seen ten days ago
            if series:
                history["houses"][key][str(i)] = series
            if i != 2589000 and series and series[-1][0] >= DAYS - 2:
                _d, market, low, qty = series[-1]
                auctions = max(1, qty // 8)
                sales = None if rng.random() < 0.15 else round(rng.uniform(0.2, 1.0) * max(1.0, 600 / max(1, base) ** 0.5), 1)
                if vendor and i == 2772 and key == "eu-normal-horde":
                    low = vendor - 20  # below what a merchant pays
                current["houses"][key][str(i)] = [market, low, qty, auctions, sales]
    os.makedirs(OUT, exist_ok=True)
    for name, data in (("index.json.gz", index), ("current.json.gz", current), ("history.json.gz", history)):
        raw = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        with open(os.path.join(OUT, name), "wb") as f:
            f.write(gzip.compress(raw, compresslevel=9, mtime=0))
    print("market fixture written in", OUT)


if __name__ == "__main__":
    main()
