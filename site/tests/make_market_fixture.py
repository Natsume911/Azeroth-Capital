"""Writes the synthetic market fixture in site/tests/fixtures/market/: the
three files the hourly collector publishes (index.json.gz, current.json.gz,
history.json.gz), with a few dozen items, six houses in two regions and 30
days, the daily relations.json.gz and small live guides (leveling,
dungeons, farming .json.gz), so the market pages can be built and checked
without real data.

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

# The German, French and Spanish names the collector keeps beside them
# (name_de, name_fr, name_es: docs/MARKET-DATA.md).
OTHER_NAMES = {
    2589: ("Leinenstoff", "Étoffe de lin", "Paño de lino"),
    2592: ("Wollstoff", "Étoffe de laine", "Paño de lana"),
    4306: ("Seidenstoff", "Étoffe de soie", "Paño de seda"),
    4338: ("Magiestoff", "Tisse-mage", "Paño de tejido mágico"),
    14047: ("Runenstoff", "Étoffe runique", "Paño rúnico"),
    2770: ("Kupfererz", "Minerai de cuivre", "Mena de cobre"),
    2771: ("Zinnerz", "Minerai d'étain", "Mena de estaño"),
    2772: ("Eisenerz", "Minerai de fer", "Mena de hierro"),
    3858: ("Mithrilerz", "Minerai de mithril", "Mena de mitril"),
    10620: ("Thoriumerz", "Minerai de thorium", "Mena de torio"),
    2840: ("Kupferbarren", "Barre de cuivre", "Barra de cobre"),
    3575: ("Eisenbarren", "Barre de fer", "Barra de hierro"),
    12359: ("Thoriumbarren", "Barre de thorium", "Barra de torio"),
    2447: ("Friedensblume", "Pacifique", "Flor de paz"),
    765: ("Silberblatt", "Feuillargent", "Hojaplata"),
    785: ("Maguskönigskraut", "Mage royal", "Marregal"),
    3356: ("Königsblut", "Sang-royal", "Sangrerregia"),
    8831: ("Lila Lotus", "Lotus pourpre", "Loto cárdeno"),
    13463: ("Traumblatt", "Feuillerêve", "Hojasueño"),
    10940: ("Seltsamer Staub", "Poussière étrange", "Polvo extraño"),
    11083: ("Seelenstaub", "Poussière d'âme", "Polvo de alma"),
    11137: ("Visionenstaub", "Poussière de vision", "Polvo de visión"),
    11176: ("Traumstaub", "Poussière de rêve", "Polvo onírico"),
    16204: ("Illusionsstaub", "Poussière d'illusion", "Polvo de ilusión"),
    10938: ("Geringe Magieessenz", "Essence magique inférieure", "Esencia mágica inferior"),
    16202: ("Geringe ewige Essenz", "Essence éternelle inférieure", "Esencia eterna inferior"),
    14344: ("Großer glänzender Splitter", "Grand éclat brillant", "Fragmento brillante grande"),
    20725: ("Nexuskristall", "Cristal de nexus", "Cristal de nexo"),
    12363: ("Arkankristall", "Cristal arcanique", "Cristal arcano"),
    7078: ("Essenz des Feuers", "Essence de feu", "Esencia de fuego"),
    7080: ("Essenz des Wassers", "Essence d'eau", "Esencia de agua"),
    12808: ("Essenz des Untods", "Essence de non-mort", "Esencia de no-muerte"),
    13444: ("Erheblicher Manatrank", "Potion de mana majeure", "Poción de maná sublime"),
    13446: ("Erheblicher Heiltrank", "Potion de soins majeure", "Poción de sanación sublime"),
    3928: ("Überragender Heiltrank", "Potion de soins excellente", "Poción de sanación excelente"),
    14530: ("Schwerer Runenstoffverband", "Bandage épais en étoffe runique", "Venda de paño rúnico grueso"),
    8932: ("Alteracer Schweizer", "Gruyère d'Alterac", "Queso suizo de Alterac"),
    2318: ("Leichtes Leder", "Cuir léger", "Cuero ligero"),
    4234: ("Schweres Leder", "Cuir lourd", "Cuero pesado"),
    8170: ("Unverwüstliches Leder", "Cuir robuste", "Cuero basto"),
    15407: ("Gegerbter unverwüstlicher Balg", "Peau robuste traitée", "Pellejo basto curtido"),
    11291: ("Sternenholz", "Bois étoilé", "Madera estelar"),
    4500: ("Reiserucksack", "Sac à dos de voyageur", "Mochila de viajero"),
    14046: ("Runenstofftasche", "Sac en étoffe runique", "Bolsa de paño rúnico"),
}


def other_names(i):
    names = OTHER_NAMES.get(i)
    return dict(zip(("name_de", "name_fr", "name_es"), names)) if names else {}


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

# relations.json (docs/MARKET-DATA.md) for a few of the items above: recipes,
# merchants, drops and farming zones. Invented for the tests, like the prices.
RELATIONS = {
    "version": 1,
    "updated": LAST + "T04:10:00Z",
    "credit": "World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
    "build": "1.60.1.71346",
    "recipes": {
        "2657": {"n": "Smelt Copper", "p": "Mining", "c": "Smelting", "i": 2840, "q": [1, 1], "r": [[2770, 1]]},
        "3307": {"n": "Smelt Iron", "p": "Mining", "c": "Smelting", "i": 3575, "q": [1, 1], "r": [[2772, 1]]},
        "16153": {"n": "Smelt Thorium", "p": "Mining", "c": "Smelting", "i": 12359, "q": [1, 1], "r": [[10620, 1]]},
        "18630": {"n": "Heavy Runecloth Bandage", "p": "First Aid", "i": 14530, "q": [1, 1], "r": [[14047, 2]]},
        "3276": {"n": "Heavy Linen Bandage", "p": "First Aid", "i": 2581, "q": [1, 1], "r": [[2589, 2]]},
        "18455": {"n": "Runecloth Bag", "p": "Tailoring", "c": "Bags", "i": 14046, "q": [1, 1], "r": [[14047, 5], [8170, 2], [14341, 1]]},
        "17580": {"n": "Major Mana Potion", "p": "Alchemy", "c": "Potions", "i": 13444, "q": [1, 1], "r": [[13463, 3], [8831, 2], [8925, 1]]},
        "17556": {"n": "Major Healing Potion", "p": "Alchemy", "c": "Potions", "i": 13446, "q": [1, 1], "r": [[13463, 2], [3356, 1], [8925, 1]]},
        "11457": {"n": "Superior Healing Potion", "p": "Alchemy", "c": "Potions", "i": 3928, "q": [1, 2], "r": [[3356, 1], [785, 1], [3372, 1]]},
        "17187": {"n": "Transmute: Arcanite", "p": "Alchemy", "c": "Transmutes", "i": 12360, "q": [1, 1], "r": [[12359, 1], [12363, 1]]},
        "7782": {"n": "Enchant Cloak - Minor Resistance", "p": "Enchanting", "r": [[10940, 1], [10938, 2]]},
    },
    "names": {
        "npc": {"6": "Kobold Vermin", "1817": "Diseased Wolf", "7438": "Winterfall Ursa", "7458": "Ice Thistle Yeti",
                "4878": "Alchemy Supplies", "1313": "Reagent Merchant", "3005": "Trade Supplies"},
        "object": {"1617": "Peacebloom", "176584": "Dreamfoil", "1731": "Copper Vein"},
        "zone": {"1429": "Elwynn Forest", "1411": "Durotar", "1420": "Tirisfal Glades", "1452": "Winterspring", "1423": "Eastern Plaguelands",
                 "1448": "Felwood", "1453": "Stormwind City", "1637": "Orgrimmar"},
        "item": {"14341": "Rune Thread", "8925": "Crystal Vial", "3372": "Leaded Vial", "2581": "Heavy Linen Bandage", "12360": "Arcanite Bar",
                 "4632": "Ornate Bronze Lockbox"},
    },
    "sold": {
        "14341": [[3005, 5000, 1, 1453, "alliance"]],
        "8925": [[4878, 400, 1, 1637, "horde"], [1313, 400, 1, 1453, "alliance"]],
        "3372": [[4878, 800, 5, 1637, "horde"]],
        "2589": [[3005, 900, 20, None, None]],
    },
    "drops": {
        "2447": [["object", 1617, 1429, 1.0, 840, 840, "herbalism"], ["object", 1617, 1411, 0.98, 400, 410, "herbalism"]],
        "13463": [["object", 176584, 1448, 1.0, 120, 120, "herbalism"]],
        "2770": [["object", 1731, 1429, 1.0, 500, 500, "mining"]],
        "14047": [["npc", 7438, 1452, 0.31, 310, 1000, None], ["npc", 1817, 1423, None, 2, 7, None]],
        "8170": [["npc", 7458, 1452, 0.62, 300, 480, "skinning"]],
        "2589": [["npc", 6, 1429, 0.18, 180, 1000, None], ["item", 4632, None, 0.35, 35, 100, None]],
    },
    "farm": {"2447": [1429, 1411, 1420], "14047": [1452, 1423], "2589": [1429, 9999], "13463": [1448], "8170": [1452]},
}


# Icons (file names on Blizzard's image service) for a few items; the
# others have none, as items the collector has not asked yet.
ICONS = {2589: "inv_fabric_linen_01", 765: "inv_misc_herb_10", 2770: "inv_ore_copper_01"}

# The live guides (capital market-data guides), invented and small: one
# profession, one dungeon, one farming band, on two of the houses.
GUIDE_HOUSES = ["eu-normal-alliance", "us-pvp-horde"]
LEVELING = {
    "version": 1, "updated": "2026-12-14T08:05:00Z", "credit": "Data by Umbral Market",
    "world_credit": "World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
    "houses": GUIDE_HOUSES,
    "professions": {"first-aid": {"name": "First Aid", "houses": {h: {
        "to": 300, "total": 41000 + n * 900, "materials": 52000 + n * 900, "recipes": 0, "recovered": 11000, "ranks": 0,
        "keep_aside": 60000 + n * 900, "crafts": 320, "stop": "",
        "steps": [
            {"k": "rank", "from": 1, "to": 75, "title": "Apprentice", "rank": "apprentice", "level": 1, "how": "trainer",
             "lines": ["Apprentice (up to 75).", "From a trainer of the profession."]},
            {"k": "craft", "from": 1, "to": 40, "title": "Linen Bandage", "spell": 3275, "crafts": 45, "crafts_95": 52, "cost": 1800, "net": 1800,
             "learn": "known", "mats": [[2589, 45, 1800, "auction", ""]]},
            {"k": "craft", "from": 40, "to": 300, "title": "Heavy Runecloth Bandage", "spell": 18630, "product": 14530, "crafts": 275, "crafts_95": 290,
             "cost": 50200 + n * 900, "recovered": 11000, "net": 39200 + n * 900, "learn": "trainer_estimated", "mats": [[14047, 550, 50200 + n * 900, "auction", ""]]},
        ],
        "shopping": [[2589, 45, 1800, 0, 0], [14047, 550, 50200 + n * 900, 0, 0]],
        "notes": ["The crafts are expected, not sure."]} for n, h in enumerate(GUIDE_HOUSES)}}},
}
DUNGEONS = {
    "version": 1, "updated": "2026-12-14T08:05:00Z", "credit": "World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
    "houses": GUIDE_HOUSES, "min_windows": 5,
    "dungeons": [
        {"map": 289, "name": "Scholomance", "raid": False, "levels": [58, 61], "bosses": [[10508, "Ras Frostwhisper", 12]], "too_few": [[10505, "Instructor Malicia", 2]],
         "houses": {h: {"value": 52000 + n * 4000, "coins": 900, "unpriced": 3, "rough": 0, "top": [[12808, 1.5, 8500 + n * 300, 1], [14047, 4.2, 1500, 1]]} for n, h in enumerate(GUIDE_HOUSES)},
         "art": "https://render.worldofwarcraft.com/eu/zones/scholomance-small.jpg"},
        {"map": 329, "name": "Stratholme", "raid": False, "levels": [58, 60], "bosses": [[10440, "Baron Rivendare", 20]], "too_few": [],
         "houses": {h: {"value": 41000 + n * 3000, "coins": 1200, "unpriced": 1, "rough": 0, "top": [[12808, 1.1, 8500 + n * 300, 1]]} for n, h in enumerate(GUIDE_HOUSES)},
         "art": "https://render.worldofwarcraft.com/eu/zones/stratholme-small.jpg"},
        {"map": 36, "name": "The Deadmines", "raid": False, "levels": [19, 21], "bosses": [], "too_few": [[639, "Edwin VanCleef", 3]], "houses": {},
         "art": "https://evil.test/deadmines.jpg"},
    ],
}
FARMING = {
    "version": 1, "updated": "2026-12-14T08:05:00Z", "credit": "World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
    "houses": GUIDE_HOUSES, "min_windows": 10, "level_bands": [[1, 20], [21, 30]], "skill_bands": [[1, 75]],
    "houses_bands": {h: {
        "combat-1-20": [{"name": "Forest Spider", "zone": "Elwynn Forest", "levels": [5, 6], "skill": None, "value": 420 + n * 20, "coins": 60, "cap": 140,
                         "after_cap": 70, "rough": False, "windows": 340, "unpriced": 0, "top": [[2589, 0.6, 600]]}],
        "herbalism-1-75": [{"name": "Peacebloom", "zone": "Elwynn Forest", "levels": None, "skill": 1, "value": 160, "coins": 0, "cap": None,
                            "after_cap": None, "rough": False, "windows": 220, "unpriced": 0, "top": [[2447, 2.2, 70]]}],
    } for n, h in enumerate(GUIDE_HOUSES)},
}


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
            str(i): dict({"name": n, "name_it": it}, **other_names(i), **{"quality": q, "class": c, "subclass": s, "vendor": v, "stack": st},
                         **({"icon": ICONS[i]} if i in ICONS else {}))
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
                row = [market, low, qty, auctions, sales]
                # The European houses' files have the last seven days' sales a
                # day (median, low, high, auctions sold, days); the American
                # ones are as files written before it (five elements).
                if key.startswith("eu-"):
                    sold = round(sales * 7 * 0.6) if sales is not None else 0
                    row.append([round((sales or 0) * 0.9, 1), round((sales or 0) * 0.6, 1), round((sales or 0) * 1.5, 1), sold, 7])
                current["houses"][key][str(i)] = row
    os.makedirs(OUT, exist_ok=True)
    for name, data in (("index.json.gz", index), ("current.json.gz", current), ("history.json.gz", history), ("relations.json.gz", RELATIONS),
                       ("leveling.json.gz", LEVELING), ("dungeons.json.gz", DUNGEONS), ("farming.json.gz", FARMING)):
        raw = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        with open(os.path.join(OUT, name), "wb") as f:
            f.write(gzip.compress(raw, compresslevel=9, mtime=0))
    print("market fixture written in", OUT)


if __name__ == "__main__":
    main()
