"""Texts of the pages that answer a search the other pages do not: the best
professions for gold (/professions/), the prices by category
(/prices/<category>/), and the site's one definition of the product, which
the structured data and llms.txt repeat. English and Italian; every number
in them comes from the market data at build time ({placeholders}), never
from here.
"""

# The product in one definition, the same everywhere it is described to a
# machine (the Organization's and the addon's structured data, llms.txt).
SITE_TEXT = {
    "product": {
        "en": "Azeroth Capital is a free addon for World of Warcraft: Forever that shows the move that makes your character the most gold right now. "
              "It reads your auction house, bags and professions and shows it in the game's own windows; every purchase, post and craft stays your click. "
              "An optional free app for Mac and Windows adds a daily plan.",
        "it": "Azeroth Capital è un addon gratuito per World of Warcraft: Forever che mostra la mossa che ora fa guadagnare più oro al tuo personaggio. "
              "Legge la tua casa d'aste, le borse e le professioni e te lo dice nelle finestre del gioco; ogni acquisto, asta e creazione resta un tuo clic. "
              "Un'app gratuita e facoltativa per Mac e Windows aggiunge il piano della giornata.",
    },
    "app_definition": {
        "en": "The optional free Azeroth Capital app for macOS and Windows reads your auction house's prices and what the addon records, and turns them "
              "into a plan for your character: what to craft, buy and sell today, within your gold and your time.",
        "it": "L'app gratuita e facoltativa di Azeroth Capital per macOS e Windows legge i prezzi della tua casa d'aste e ciò che registra l'addon, e ne fa "
              "un piano per il tuo personaggio: cosa creare, comprare e vendere oggi, con il tuo oro e il tuo tempo.",
    },
    "addon_alt": {"en": "Azeroth Capital addon for WoW Forever", "it": "Addon Azeroth Capital per WoW Forever"},
    "app_name": {"en": "Azeroth Capital desktop app", "it": "App desktop Azeroth Capital"},
    # What each one speaks: the addon five languages; the app English and
    # Italian, German, French and Spanish in beta; the site English and
    # Italian (the price pages English only).
    "addon_languages": ("en", "de", "fr", "es", "it"),
    "app_languages": ("en", "it", "de", "fr", "es"),
    "toc": {"en": "On this page", "it": "In questa pagina"},
    "categories_title": {"en": "Prices by category", "it": "Prezzi per categoria"},
    # The Italian data pages' credit line and their box about the addon
    # (the English ones are the price pages' own).
    "attribution_it": "Prezzi dall'API di World of Warcraft di Blizzard, raccolti ogni ora da Azeroth Capital. Non affiliato con Blizzard.",
    "cta_it": ("Questi prezzi, nel gioco",
               "L'addon gratuito Azeroth Capital mette nel tooltip di ogni oggetto il prezzo, le vendite al giorno e cosa farne, e scrive il prezzo giusto quando vendi.",
               "Installa l'addon da CurseForge", "App gratuita per Mac e Windows"),
}

# The professions' names in the Italian client (the addon's own table).
PROFESSION_IT = {
    "Alchemy": "Alchimia", "Blacksmithing": "Forgiatura", "Cooking": "Cucina", "Enchanting": "Incantamento", "Engineering": "Ingegneria",
    "First Aid": "Primo soccorso", "Leatherworking": "Conciatura", "Tailoring": "Sartoria", "Mining": "Estrazione", "Fishing": "Pesca",
    "Herbalism": "Erbalismo", "Skinning": "Scuoiatura",
}

# /professions/: the best professions for gold, from the hour's prices.
PROF_HUB = {
    "en": {
        "title": "Best Professions for Gold in WoW Forever (Live Prices)",
        "h1": "Best professions for gold in WoW Forever",
        "kicker": "Live guide",
        "crumb": "Best professions",
        "description": "Which WoW Forever profession makes the most gold now: each one's best recipe, its profit after the cut and how many the auction house buys a day.",
        "answer": "At {time} UTC on {date}, the profession whose best recipe brings the most gold a day on {house} is {profession}: {recipe} makes about {profit} a craft after the cut, and the house buys about {sold} a day, so at most {gold} a day.",
        "answer_other": "On {house} it is {profession} ({recipe}, at most {gold} a day).",
        "answer_nosales": "At {time} UTC on {date}, the profession with the most profitable recipe on {house} is {profession}: {recipe} makes about {profit} a craft after the cut. How many the house buys a day is not measured yet.",
        "answer_none": "At {time} UTC on {date}, no recipe makes a profit on {house} at that hour's prices.",
        "lead": "Worked out from the auction house prices collected every hour from Blizzard's official API: each recipe's materials at the cheaper of their market value and a merchant's price, against what the product sells for after the house's cut, times how many the house buys a day.",
        "table_title": "On {house}",
        "col_prof": "Profession", "col_recipe": "Best recipe now", "col_profit": "Profit a craft", "col_sold": "Sold a day",
        "col_gold": "At most a day", "col_level": "1-300 today", "col_count": "Recipes that pay",
        "no_row": "No recipe of this profession makes a profit here now.",
        "note": "At most a day: the profit a craft times the crafts the house's buyers take in a day. You share those buyers with every other seller, so your own share is smaller. A dash: how many sell a day is not measured, or too few sold to give a number.",
        "md_row": "{profession}: {recipe}, +{profit} a craft",
        "md_sold": ", about {sold} sold a day, at most {gold} a day",
        "md_count": "; {n} recipes pay", "md_count_one": "; 1 recipe pays",
        "gather_title": "Gathering professions",
        "gather_text": "Herbalism, Mining and Skinning need no gold and pay from the first zone; two of them on one route make every trip pay twice. What a node is worth on {house}, from the loot players recorded:",
        "gather_row": "{profession}, skill {a}–{b}: {node} in {zone}, about {value} a node",
        "gather_skinning": "Skinning has no node data here: the prices of what it gathers are on the [leather prices]({href}) page.",
        "pairs_title": "Pairs that work",
        "pairs": (
            "**Herbalism and Alchemy**: the herbs you pick are the main reagents of the flasks, elixirs and potions raiders buy every week.",
            "**Mining and Blacksmithing or Engineering**: ore and bars feed both, and the bars you smelt sell on their own.",
            "**Skinning and Leatherworking**: the leather goes straight into armor kits and armor.",
            "**Tailoring and Enchanting**: cloth drops from humanoids while you level, and the gear you tailor can be disenchanted when it does not sell.",
        ),
        "risks_title": "What can change the ranking overnight",
        "risks_text": "Hotfixes move whole markets. The ones that moved prices since launch:",
        "risk_row": "{date}: {title} ([Blizzard's notes]({source}))",
        "risks_more": "A recipe many players make fills its market: watch how many sell a day, not only the margin, and check the profession's page before a big batch.",
        "how_title": "How it is worked out",
        "how": (
            "Prices: the market value (the average of the cheapest 15 to 30% of the units on sale) of every item at the house, from the hour's collection.",
            "A recipe's cost: each material at the cheaper of its market value and a merchant's price; materials with no price leave the recipe out.",
            "Its profit: what it makes (all of it, for recipes that make several) at the market value less the house's cut (5%, or 15% at Blackwater), minus the materials.",
            "Sold a day: the product's estimated sales a day at the house, from how listings disappear between the hourly snapshots; a listing cancelled or expired can look like a sale, so the real figure can be lower.",
            "The ranking: each profession by its best recipe's profit times the crafts the house buys a day. Deposits, the time a sale takes and other sellers are not counted.",
        ),
        "links_title": "Each profession",
        "link_recipes": "most profitable recipes",
        "link_leveling": "1-300 for the least gold",
        "more_title": "See also",
        "more_leveling": "Professions 1-300: the cheapest path at this hour's prices",
    },
    "it": {
        "title": "Le professioni che rendono più oro in WoW Forever",
        "h1": "Le professioni che rendono più oro in WoW Forever",
        "kicker": "Guida coi prezzi dell'ora",
        "crumb": "Professioni migliori",
        "description": "Quale professione di WoW Forever rende più oro adesso: la ricetta migliore di ognuna, il guadagno dopo la commissione e quante ne compra al giorno l'asta.",
        "answer": "Alle {time} UTC del {date}, la professione la cui ricetta migliore rende più oro al giorno su {house} è {profession}: {recipe} rende circa {profit} a creazione dopo la commissione, e la casa ne compra circa {sold} al giorno, quindi al massimo {gold} al giorno.",
        "answer_other": "Su {house} è {profession} ({recipe}, al massimo {gold} al giorno).",
        "answer_nosales": "Alle {time} UTC del {date}, la professione con la ricetta più redditizia su {house} è {profession}: {recipe} rende circa {profit} a creazione dopo la commissione. Quante ne compra la casa al giorno non è ancora misurato.",
        "answer_none": "Alle {time} UTC del {date}, nessuna ricetta è in guadagno su {house} ai prezzi di quell'ora.",
        "lead": "Calcolato sui prezzi d'asta raccolti ogni ora dall'API ufficiale di Blizzard: i materiali di ogni ricetta al minore tra il loro valore di mercato e il prezzo del mercante, contro quanto rende il prodotto dopo la commissione della casa, per quanti ne compra la casa al giorno.",
        "table_title": "Su {house}",
        "col_prof": "Professione", "col_recipe": "Ricetta migliore ora", "col_profit": "Guadagno a creazione", "col_sold": "Venduti al giorno",
        "col_gold": "Al massimo al giorno", "col_level": "1-300 oggi", "col_count": "Ricette in guadagno",
        "no_row": "Nessuna ricetta di questa professione è in guadagno qui adesso.",
        "note": "Al massimo al giorno: il guadagno a creazione per le creazioni che i compratori della casa assorbono in un giorno. Quei compratori li dividi con tutti gli altri venditori, quindi la tua parte è più piccola. Un trattino: quanti se ne vendono al giorno non è misurato, o se ne vendono troppo pochi per dare un numero.",
        "md_row": "{profession}: {recipe}, +{profit} a creazione",
        "md_sold": ", circa {sold} venduti al giorno, al massimo {gold} al giorno",
        "md_count": "; {n} ricette in guadagno", "md_count_one": "; 1 ricetta in guadagno",
        "gather_title": "Professioni di raccolta",
        "gather_text": "Erbalismo, Estrazione e Scuoiatura non chiedono oro e rendono dalla prima zona; due sullo stesso giro fanno rendere doppio ogni viaggio. Quanto vale un nodo su {house}, dal bottino registrato dai giocatori:",
        "gather_row": "{profession}, abilità {a}–{b}: {node} a {zone}, circa {value} a nodo",
        "gather_skinning": "Per Scuoiatura qui non ci sono dati sui nodi: i prezzi di ciò che raccoglie sono nella pagina dei [prezzi del cuoio]({href}).",
        "pairs_title": "Le coppie che funzionano",
        "pairs": (
            "**Erbalismo e Alchimia**: le erbe che raccogli sono i reagenti principali dei tonici, degli elisir e delle pozioni che i raider comprano ogni settimana.",
            "**Estrazione e Forgiatura o Ingegneria**: minerali e barre servono a entrambe, e le barre che fondi si vendono anche da sole.",
            "**Scuoiatura e Conciatura**: il cuoio va dritto in kit per armature e armature.",
            "**Sartoria e Incantamento**: la stoffa cade dagli umanoidi mentre livelli, e i pezzi che cuci si possono disincantare quando non si vendono.",
        ),
        "risks_title": "Cosa può cambiare la classifica da un giorno all'altro",
        "risks_text": "Gli hotfix spostano mercati interi. Quelli che hanno mosso i prezzi dal lancio (note in inglese):",
        "risk_row": "{date}: {title} ([note di Blizzard]({source}))",
        "risks_more": "Una ricetta che fanno in tanti riempie il suo mercato: guarda quanti ne vendono al giorno, non solo il margine, e controlla la pagina della professione prima di una produzione grossa.",
        "how_title": "Come è calcolato",
        "how": (
            "Prezzi: il valore di mercato (la media del 15-30% più economico delle unità in vendita) di ogni oggetto sulla casa, dalla raccolta dell'ora.",
            "Il costo di una ricetta: ogni materiale al minore tra il suo valore di mercato e il prezzo del mercante; un materiale senza prezzo lascia fuori la ricetta.",
            "Il guadagno: quello che crea (tutto, per le ricette che ne fanno più d'uno) al valore di mercato meno la commissione (5%, o 15% a Blackwater), tolti i materiali.",
            "Venduti al giorno: le vendite al giorno stimate del prodotto su quella casa, da come spariscono le aste tra una rilevazione oraria e l'altra; un'asta annullata o scaduta può sembrare una vendita, quindi il dato vero può essere più basso.",
            "La classifica: ogni professione per il guadagno della sua ricetta migliore per le creazioni che la casa compra al giorno. Depositi, tempi di vendita e altri venditori non sono contati.",
        ),
        "links_title": "Ogni professione",
        "link_recipes": "ricette più redditizie",
        "link_leveling": "1-300 spendendo meno",
        "more_title": "Vedi anche",
        "more_leveling": "Professioni 1-300: la strada più economica ai prezzi di quest'ora (in inglese)",
    },
}

# /prices/<category>/: one page a family of goods, by the item's class and
# subclass in the market data (Blizzard's names). (slug, class, subclasses,
# the guide it links to, {lang: (name, title, h1, noun)}).
CATEGORIES = (
    ("herbs", "Trade Goods", ("Herb",), "alchemy-gold-making", {
        "en": ("Herbs", "WoW Forever Herb Prices: Every Herb, Updated Hourly", "Herb prices in WoW Forever", "herbs"),
        "it": ("Erbe", "Prezzi delle erbe in WoW Forever, aggiornati ogni ora", "Prezzi delle erbe in WoW Forever", "erbe")}),
    ("cloth", "Trade Goods", ("Cloth",), "farming-gold", {
        "en": ("Cloth", "WoW Forever Cloth Prices: Every Cloth, Updated Hourly", "Cloth prices in WoW Forever", "kinds of cloth"),
        "it": ("Stoffa", "Prezzi della stoffa in WoW Forever, aggiornati ogni ora", "Prezzi della stoffa in WoW Forever", "tipi di stoffa")}),
    ("ore-and-bars", "Trade Goods", ("Metal & Stone",), "farming-gold", {
        "en": ("Ore, bars and stone", "WoW Forever Ore and Bar Prices, Updated Hourly", "Ore, bar and stone prices in WoW Forever", "ores, bars and stones"),
        "it": ("Minerali e barre", "Prezzi di minerali e barre in WoW Forever, ogni ora", "Prezzi di minerali, barre e pietre in WoW Forever", "minerali, barre e pietre")}),
    ("leather", "Trade Goods", ("Leather",), "farming-gold", {
        "en": ("Leather", "WoW Forever Leather Prices, Updated Hourly", "Leather prices in WoW Forever", "kinds of leather and hide"),
        "it": ("Cuoio", "Prezzi del cuoio in WoW Forever, aggiornati ogni ora", "Prezzi del cuoio in WoW Forever", "tipi di cuoio e pelli")}),
    ("enchanting-materials", "Trade Goods", ("Enchanting",), "enchanting-gold-making", {
        "en": ("Enchanting materials", "WoW Forever Enchanting Material Prices: Dust to Shards", "Enchanting material prices in WoW Forever", "enchanting materials"),
        "it": ("Materiali da incantamento", "Prezzi dei materiali da incantamento in WoW Forever", "Prezzi dei materiali da incantamento in WoW Forever", "materiali da incantamento")}),
    ("elemental", "Trade Goods", ("Elemental",), "how-to-make-gold-in-wow-forever", {
        "en": ("Elemental reagents", "WoW Forever Elemental Reagent Prices, Updated Hourly", "Elemental reagent prices in WoW Forever", "elemental reagents"),
        "it": ("Reagenti elementali", "Prezzi dei reagenti elementali in WoW Forever", "Prezzi dei reagenti elementali in WoW Forever", "reagenti elementali")}),
    ("potions-and-flasks", "Consumable", ("Potion", "Elixir", "Flask"), "alchemy-gold-making", {
        "en": ("Potions, elixirs and flasks", "WoW Forever Potion, Elixir and Flask Prices", "Potion, elixir and flask prices in WoW Forever", "potions, elixirs and flasks"),
        "it": ("Pozioni, elisir e tonici", "Prezzi di pozioni, elisir e tonici in WoW Forever", "Prezzi di pozioni, elisir e tonici in WoW Forever", "pozioni, elisir e tonici")}),
)
# A category gets its page from this many items on sale.
CATEGORY_MIN = 3

CATEGORY_TEXT = {
    "en": {
        "kicker": "Prices by category",
        "description": "WoW Forever {noun} prices on the auction house: {n} items with their market value on {h1}{and_h2}, sales a day and 7-day change. Collected hourly from Blizzard's API.",
        "answer": "{n} {noun} are on sale on the WoW Forever auction house. On {house}, the most traded is {top} at {top_price} (about {top_sold} a day) and the dearest is {dear} at {dear_price}; prices collected at {time} UTC on {date}.",
        "answer_listed": "{n} {noun} are on sale on the WoW Forever auction house. On {house}, the most listed is {top} at {top_price} ({top_qty} units on sale) and the dearest is {dear} at {dear_price}; prices collected at {time} UTC on {date}.",
        "lead": "Each item's market value, the average of the cheapest units on sale rather than one bait listing, at the two main houses, with how many sell a day and the change over a week. Click an item for every house, its chart and what it is made into.",
        "col_item": "Item", "col_sold": "Sold a day", "col_change": "7 days",
        "table_note": "Market values per unit at {time} UTC on {date}; sold a day and 7 days on {house}. A dash: no auctions there now, or not measured yet.",
        "guide": "Guide: {title}",
        "others": "Other categories",
        "all": "Every item, A to Z",
        "crumb": "Prices",
    },
    "it": {
        "kicker": "Prezzi per categoria",
        "description": "Prezzi d'asta di {noun} in WoW Forever: {n} oggetti con il valore di mercato su {h1}{and_h2}, vendite al giorno e variazione in 7 giorni. Raccolti ogni ora dall'API di Blizzard.",
        "answer": "In WoW Forever all'asta ci sono {n} {noun} in vendita. Su {house} il più scambiato è {top} a {top_price} (circa {top_sold} al giorno) e il più caro è {dear} a {dear_price}; prezzi raccolti alle {time} UTC del {date}.",
        "answer_listed": "In WoW Forever all'asta ci sono {n} {noun} in vendita. Su {house} il più presente è {top} a {top_price} ({top_qty} unità in vendita) e il più caro è {dear} a {dear_price}; prezzi raccolti alle {time} UTC del {date}.",
        "lead": "Il valore di mercato di ogni oggetto, la media delle unità più economiche in vendita e non un'asta esca, sulle due case principali, con quanti se ne vendono al giorno e la variazione in una settimana. Le pagine degli oggetti (in inglese) hanno ogni casa, il grafico e cosa ci si crea.",
        "col_item": "Oggetto", "col_sold": "Venduti al giorno", "col_change": "7 giorni",
        "table_note": "Valori di mercato a unità alle {time} UTC del {date}; venduti al giorno e 7 giorni su {house}. Un trattino: nessuna asta lì adesso, o dato non ancora misurato.",
        "guide": "Guida: {title}",
        "others": "Altre categorie",
        "all": "Tutti gli oggetti, dalla A alla Z (in inglese)",
        "crumb": "Prezzi",
    },
}

# The live block a guide can hold (<!-- live:farming-levels -->): the best
# creature to farm in each level band up to 40, at the farming guide's
# main house.
FARMING_BLOCK = {
    "en": {"col_levels": "Levels", "col_where": "Creature", "col_zone": "Zone", "col_kill": "A kill",
           "caption": "On {house}, worked out at {time} UTC on {date} from that hour's prices: what an average kill of the best ordinary creature of each band drops, after the cut. [Every band, gathering included]({href})."},
    "it": {"col_levels": "Livelli", "col_where": "Creatura", "col_zone": "Zona", "col_kill": "A uccisione",
           "caption": "Su {house}, calcolato alle {time} UTC del {date} con i prezzi di quell'ora: quanto lascia in media un'uccisione della creatura comune migliore di ogni fascia, dopo la commissione. [Tutte le fasce, raccolta compresa]({href}) (in inglese)."},
}

# The live block <!-- live:leveling-links -->: each profession's cheapest
# path 1-300 at the hour's prices (the live pages are in English).
LEVELING_BLOCK = {
    "en": {"text": "The cheapest path from 1 to 300 at this hour's prices, step by step with the shopping list:", "all": "every profession's total on one page"},
    "it": {"text": "La strada più economica da 1 a 300 ai prezzi di quest'ora, passo per passo con la lista della spesa (in inglese):", "all": "il totale di ogni professione in una pagina"},
}
