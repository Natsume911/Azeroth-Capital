"""Builds the Azeroth Capital website (static, no JavaScript framework, no
trackers) into site/dist: English at the root, Italian under it/.

    python3 site/build.py
"""
import html
import os
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.path.join(HERE, "dist")
REPO = "https://github.com/Natsume911/Azeroth-Capital"
DOWNLOAD = REPO + "/releases/latest"

# Output folder of each language, relative to site/dist. English is the
# default (the root, and the x-default alternate).
DIRS = {"en": "", "it": "it/"}
DEFAULT = "en"

T = {
    "it": {
        "lang": "it",
        "title": "Azeroth Capital — il terminale finanziario per WoW: Forever",
        "description": "App gratuita per macOS: prezzi della casa d'aste, previsioni, crafting, pianificazione e consigli per l'economia di World of Warcraft: Forever. Tutto sul tuo Mac.",
        "nav_features": "Funzioni",
        "nav_privacy": "Privacy",
        "nav_faq": "Domande",
        "other_lang": "English",
        "hero_kicker": "Gratuito · macOS e Windows · per WoW: Forever",
        "hero_title": "Il terminale finanziario<br>per l'economia di Azeroth.",
        "hero_text": "Prezzi reali della casa d'aste, previsioni con incertezza dichiarata, crafting che conviene davvero e consigli su cosa fare con ogni materiale che hai. Su ogni personaggio, in ogni casa d'aste.",
        "cta": "Scarica (macOS e Windows)",
        "cta2": "Scopri le funzioni",
        "cta_note": "App per macOS 14 o successivo · companion per Windows 10 e 11",
        "features_title": "Tutto quello che serve per fare oro, senza fogli di calcolo",
        "features": [
            ("chart", "Mercato in tempo reale", "Aste ufficiali dall'API Blizzard con le tue credenziali, o prezzi orari di Umbral Market senza chiavi. Valore di mercato robusto, liquidità, giorni di offerta."),
            ("forecast", "Previsioni oneste", "Modelli scelti con backtest sul tuo storico, bande all'80% e al 95%: sai quanto fidarti di ogni previsione."),
            ("craft", "Crafting e pianificatore", "Profitto reale di ogni ricetta, con taglio d'asta e depositi. Il pianificatore usa prima le tue scorte e compra solo ciò che manca."),
            ("stock", "Cosa fare con le tue scorte", "Per ogni materiale in borse, banche e posta di tutti i personaggi: craftalo, vendilo, dallo al mercante o tienilo, e perché."),
            ("auction", "In gioco, passo per passo", "Un riquadro dice cosa fare ora: comprare, ritirare la posta, creare, vendere. All'asta compri entro il prezzo massimo, pubblichi nella fascia giusta, annulli le aste superate. Ogni azione è un tuo clic."),
            ("bell", "Aste superate e notifiche", "Posizione in coda delle tue aste, probabilità di vendita, avvisi in app, in gioco, su Discord o sul telefono."),
            ("demand", "Domanda per livello", "Dove sono i giocatori, dedotto dalle vendite reali: quali fasce crescono e quali materiali serviranno tra due settimane."),
            ("merchant", "Mercanti e Merchant's Favor", "Aste sotto il prezzo del mercante e quanto oro vale un punto di Favor, dai dati che il gioco ti mostra."),
        ],
        "shots_title": "Pensato per il Mac",
        "shots_text": "Nativa, veloce, in tema chiaro e scuro. Mai un browser travestito da app.",
        "trust_title": "I tuoi dati restano tuoi",
        "trust": [
            ("Nessun server", "Tutto vive in un database sul tuo Mac. Nessun account, nessuna telemetria."),
            ("Portachiavi", "Credenziali Battle.net e indirizzi delle notifiche solo nel Portachiavi di macOS."),
            ("Nessuna automazione", "L'addon prepara, tu clicchi. Nessuna azione di gioco parte da sola."),
            ("Gratuito", "Nessuna funzione a pagamento, nessuna pubblicità."),
        ],
        "steps_title": "Come si inizia",
        "steps": [
            ("Installa l'app", "Scegli regione, ruleset e casa d'aste. I prezzi arrivano subito, anche senza chiavi."),
            ("Collega l'account Battle.net", "Facoltativo: tutti i tuoi personaggi con livelli, professioni e ricette conosciute."),
            ("Installa l'addon", "Un clic dall'app. Oro, borse, banca, aste e cooldown arrivano dopo un /reload."),
        ],
        "faq_title": "Domande frequenti",
        "faq": [
            ("È davvero gratuito?", "Sì. Nessuna funzione a pagamento, nessun abbonamento, nessuna pubblicità."),
            ("Rispetta i termini di Blizzard?", "L'app usa l'API ufficiale con le tue credenziali personali e conserva i dati per al massimo 30 giorni. L'addon è gratuito, con codice visibile, e ogni azione d'asta richiede un tuo clic."),
            ("Funziona su Windows?", "Sì: un piccolo companion tiene aggiornati in background prezzi, liste e punti dell'equipaggiamento dell'addon. Si installa con un doppio clic. L'app completa per Windows è in sviluppo sullo stesso motore."),
            ("E su iPhone?", "Per ora no: il lavoro va all'addon, all'app per Mac e al companion per Windows."),
            ("Da dove arrivano i prezzi?", "Dall'API di Blizzard con le tue credenziali, oppure da Umbral Market (prezzi orari aggregati, volumi da TradeSkillMaster)."),
        ],
        "footer_disclaimer": "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
        "footer_data": "Prezzi aggregati: Data by Umbral Market",
        "privacy_title": "Informativa privacy",
        "privacy_updated": "Ultimo aggiornamento: 7 dicembre 2026",
        "privacy": [
            ("In breve", "Azeroth Capital non ha server, non raccoglie dati personali e non usa telemetria. Tutto ciò che l'app sa resta sul tuo Mac."),
            ("Cosa conserva l'app, sul tuo Mac", "I prezzi del mercato e il loro storico (30 giorni per impostazione predefinita), i dati dei tuoi personaggi letti dall'addon (oro, borse, banca, posta, aste, professioni, cooldown) e dal profilo Battle.net se lo colleghi, e la tua contabilità d'asta. Il database si trova nel contenitore dell'app, protetto dalla sandbox di macOS."),
            ("Credenziali e segreti", "Le credenziali API di Battle.net e gli indirizzi delle notifiche (Discord, ntfy) sono salvati solo nel Portachiavi di macOS, non vengono mai scritti nel database né nei log. La password Battle.net non viene mai chiesta: il login avviene sul sito di Blizzard."),
            ("Con chi parla l'app", "Solo con questi indirizzi, in HTTPS: oauth.battle.net e le API Blizzard della tua regione (prezzi e profili), umbralmarket.com (prezzi senza chiavi), raw.githubusercontent.com (il calendario degli eventi del progetto: un file pubblico scaricato, senza inviare nulla di tuo), e discord.com o ntfy.sh solo se configuri le notifiche. Ogni altro indirizzo è bloccato dall'app."),
            ("Dati Blizzard", "Come richiedono i termini dell'API Blizzard, i dati ottenuti dall'API vengono aggiornati o cancellati entro 30 giorni."),
            ("L'addon", "L'addon non comunica in rete. Scrive i dati nel file SavedVariables del gioco, sul tuo computer, che l'app legge."),
            ("Cancellare tutto", "Rimuovi l'app e la sua cartella nel contenitore (~/Library/Containers/com.natsume911.AzerothCapital), le voci \"Azeroth Capital\" nel Portachiavi e la cartella dell'addon."),
            ("Contatti", "Per domande apri una segnalazione sul repository del progetto."),
        ],
    },
    "en": {
        "lang": "en",
        "title": "Azeroth Capital — the financial terminal for WoW: Forever",
        "description": "Free macOS app: auction house prices, forecasts, crafting, planning and advice for the World of Warcraft: Forever economy. Everything stays on your Mac.",
        "nav_features": "Features",
        "nav_privacy": "Privacy",
        "nav_faq": "FAQ",
        "other_lang": "Italiano",
        "hero_kicker": "Free · macOS and Windows · for WoW: Forever",
        "hero_title": "The financial terminal<br>for the economy of Azeroth.",
        "hero_text": "Real auction house prices, forecasts with honest uncertainty, crafting that actually pays and advice on what to do with every material you own. Across every character and every auction house.",
        "cta": "Download (macOS and Windows)",
        "cta2": "See the features",
        "cta_note": "App for macOS 14 or later · companion for Windows 10 and 11",
        "features_title": "Everything you need to make gold, without spreadsheets",
        "features": [
            ("chart", "Live market", "Official auctions from the Blizzard API with your own credentials, or hourly Umbral Market prices with no keys. Robust market value, liquidity, days of supply."),
            ("forecast", "Honest forecasts", "Models chosen by backtesting on your own history, 80% and 95% bands: you know how far to trust each forecast."),
            ("craft", "Crafting and planner", "The real profit of every recipe, with auction cut and deposits. The planner uses your stock first and buys only what is missing."),
            ("stock", "What to do with your stock", "For every material in the bags, banks and mail of all your characters: craft it, sell it, vendor it or keep it, and why."),
            ("auction", "In game, step by step", "A small panel says what to do now: buy, collect the mail, craft, sell. At the auction house you buy within the price ceiling, post in the right band, cancel undercut auctions. Every action is your click."),
            ("bell", "Undercuts and notifications", "Queue position of your auctions, chance of selling, alerts in the app, in game, on Discord or on your phone."),
            ("demand", "Demand by level", "Where the players are, inferred from real sales: which level ranges are growing and which materials will be wanted in two weeks."),
            ("merchant", "Merchants and Merchant's Favor", "Auctions below vendor price and how much gold a Favor point is worth, from what the game shows you."),
        ],
        "shots_title": "Made for the Mac",
        "shots_text": "Native, fast, in light and dark. Never a browser dressed up as an app.",
        "trust_title": "Your data stays yours",
        "trust": [
            ("No servers", "Everything lives in a database on your Mac. No account, no telemetry."),
            ("Keychain", "Battle.net credentials and notification addresses only in the macOS Keychain."),
            ("No automation", "The addon prepares, you click. No game action ever starts on its own."),
            ("Free", "No paid features, no ads."),
        ],
        "steps_title": "Getting started",
        "steps": [
            ("Install the app", "Pick region, ruleset and auction house. Prices arrive right away, even without keys."),
            ("Link your Battle.net account", "Optional: all your characters with levels, professions and known recipes."),
            ("Install the addon", "One click from the app. Gold, bags, bank, auctions and cooldowns arrive after a /reload."),
        ],
        "faq_title": "Frequently asked questions",
        "faq": [
            ("Is it really free?", "Yes. No paid features, no subscription, no ads."),
            ("Does it respect Blizzard's terms?", "The app uses the official API with your personal credentials and keeps its data for at most 30 days. The addon is free, with visible source, and every auction action needs your click."),
            ("Does it run on Windows?", "Yes: a small companion keeps the addon's prices, lists and gear points up to date in the background. It installs with a double-click. The full Windows app is being built on the same engine."),
            ("And on iPhone?", "Not for now: the work goes into the addon, the Mac app and the Windows companion."),
            ("Where do prices come from?", "From the Blizzard API with your credentials, or from Umbral Market (hourly aggregated prices, volumes from TradeSkillMaster)."),
        ],
        "footer_disclaimer": "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc.",
        "footer_data": "Aggregated prices: Data by Umbral Market",
        "privacy_title": "Privacy policy",
        "privacy_updated": "Last updated: 7 December 2026",
        "privacy": [
            ("In short", "Azeroth Capital has no servers, collects no personal data and uses no telemetry. Everything the app knows stays on your Mac."),
            ("What the app keeps, on your Mac", "Market prices and their history (30 days by default), your characters' data read by the addon (gold, bags, bank, mail, auctions, professions, cooldowns) and from the Battle.net profile if you link it, and your auction accounting. The database lives in the app's container, protected by the macOS sandbox."),
            ("Credentials and secrets", "Battle.net API credentials and notification addresses (Discord, ntfy) are stored only in the macOS Keychain, never in the database or in logs. Your Battle.net password is never asked: you log in on Blizzard's site."),
            ("Who the app talks to", "Only these addresses, over HTTPS: oauth.battle.net and your region's Blizzard APIs (prices and profiles), umbralmarket.com (prices without keys), raw.githubusercontent.com (the project's event calendar: a public file downloaded, sending nothing of yours), and discord.com or ntfy.sh only if you set up notifications. Every other address is blocked by the app."),
            ("Blizzard data", "As the Blizzard API terms require, data obtained from the API is refreshed or deleted within 30 days."),
            ("The addon", "The addon never uses the network. It writes its data into the game's SavedVariables file on your computer, which the app reads."),
            ("Deleting everything", "Remove the app and its container folder (~/Library/Containers/com.natsume911.AzerothCapital), the \"Azeroth Capital\" Keychain items and the addon folder."),
            ("Contact", "For questions, open an issue on the project's repository."),
        ],
    },
}

ICONS = {
    # Simple line icons (24×24, stroke = currentColor).
    "chart": '<path d="M3 17l5-5 4 3 6-7 3 3"/><path d="M3 21h18"/>',
    "forecast": '<path d="M3 16c3-6 6-6 9-3s6 2 9-5"/><path d="M14 8l7 0 0 7" opacity=".5"/>',
    "craft": '<path d="M9 3h6"/><path d="M10 3v5l-5 9a2 2 0 002 3h10a2 2 0 002-3l-5-9V3"/>',
    "stock": '<path d="M3 7l9-4 9 4-9 4-9-4z"/><path d="M3 7v10l9 4 9-4V7"/><path d="M12 11v10"/>',
    "auction": '<path d="M14 4l6 6"/><path d="M11 7l6 6"/><path d="M12.5 5.5l-6 6"/><path d="M4 20l7-7"/>',
    "bell": '<path d="M6 16V11a6 6 0 0112 0v5l2 2H4l2-2z"/><path d="M10 20a2 2 0 004 0"/>',
    "demand": '<path d="M4 20V10"/><path d="M10 20V4"/><path d="M16 20v-7"/><path d="M22 20H2"/>',
    "merchant": '<path d="M12 3l3 6 6 1-4.5 4 1 6-5.5-3-5.5 3 1-6L3 10l6-1 3-6z"/>',
}


def icon(name):
    return f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{ICONS[name]}</svg>'


def link(frm, to, page=""):
    """Relative URL from a page of language `frm` to `page` ("" = the home
    page) in language `to`."""
    if frm == to:
        return page or "./"
    return ("../" if DIRS[frm] else "") + DIRS[to] + page


def head(t, title, prefix, page):
    lang = t["lang"]
    alternates = "".join(
        f'<link rel="alternate" hreflang="{code}" href="{link(lang, code, page)}">\n' for code in DIRS
    ) + f'<link rel="alternate" hreflang="x-default" href="{link(lang, DEFAULT, page)}">\n'
    other = next(o for o in DIRS if o != lang)
    return f"""<!doctype html>
<html lang="{t['lang']}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(t['description'])}">
<meta name="color-scheme" content="dark light">
<meta name="theme-color" content="#0F0E0C">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:description" content="{html.escape(t['description'])}">
<meta property="og:image" content="{prefix}assets/og.png">
<link rel="icon" type="image/png" href="{prefix}assets/favicon.png">
<link rel="apple-touch-icon" href="{prefix}assets/apple-touch-icon.png">
<link rel="canonical" href="{link(lang, lang, page)}">
{alternates}<link rel="stylesheet" href="{prefix}assets/site.css">
</head>
<body>
<header class="top">
  <a class="brand" href="{link(lang, lang)}"><img src="{prefix}assets/mark.svg" alt="" width="30" height="34"><span>AZEROTH <em>CAPITAL</em></span></a>
  <nav>
    <a href="{'' if page == '' else link(lang, lang)}#features">{t['nav_features']}</a>
    <a href="{'' if page == '' else link(lang, lang)}#faq">{t['nav_faq']}</a>
    <a href="{link(lang, lang, 'privacy.html')}">{t['nav_privacy']}</a>
    <a class="lang" href="{link(lang, other, page)}" hreflang="{other}" lang="{other}">{t['other_lang']}</a>
  </nav>
</header>
"""


def footer(t, prefix):
    return f"""<footer>
  <div class="foot-brand"><img src="{prefix}assets/mark.svg" alt="" width="22" height="25"> Azeroth Capital</div>
  <p>{html.escape(t['footer_disclaimer'])}</p>
  <p><a href="https://umbralmarket.com/forever">{html.escape(t['footer_data'])}</a> · <a href="{REPO}">GitHub</a> · <a href="{link(t['lang'], t['lang'], 'privacy.html')}">{t['nav_privacy']}</a></p>
</footer>
</body>
</html>
"""


def index(t, prefix):
    feats = "".join(
        f'<article class="feature"><div class="ficon">{icon(k)}</div><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></article>' for k, a, b in t["features"]
    )
    trust = "".join(f'<div class="trust-item"><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div>' for a, b in t["trust"])
    steps = "".join(f'<li><span class="n">{i + 1}</span><div><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div></li>' for i, (a, b) in enumerate(t["steps"]))
    faq = "".join(f"<details><summary>{html.escape(q)}</summary><p>{html.escape(a)}</p></details>" for q, a in t["faq"])
    return (
        head(t, t["title"], prefix, "")
        + f"""<main>
<section class="hero">
  <div class="hero-text">
    <p class="kicker">{html.escape(t['hero_kicker'])}</p>
    <h1>{t['hero_title']}</h1>
    <p class="lead">{html.escape(t['hero_text'])}</p>
    <div class="ctas"><a class="btn primary" href="{DOWNLOAD}">{t['cta']}</a><a class="btn" href="#features">{t['cta2']}</a></div>
    <p class="note">{html.escape(t['cta_note'])}</p>
  </div>
  <div class="hero-mark"><img src="{prefix}assets/icon-1024.png" alt="Azeroth Capital" width="420" height="420"></div>
</section>
<section class="shot">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="{prefix}assets/shot-today-light.jpg">
    <img src="{prefix}assets/shot-today-dark.jpg" alt="Today" loading="lazy">
  </picture>
</section>
<section id="features" class="features">
  <h2>{html.escape(t['features_title'])}</h2>
  <div class="grid">{feats}</div>
</section>
<section class="gallery">
  <h2>{html.escape(t['shots_title'])}</h2>
  <p class="sub">{html.escape(t['shots_text'])}</p>
  <div class="pair"><img src="{prefix}assets/shot-demand-dark.jpg" alt="" loading="lazy"><img src="{prefix}assets/shot-market-dark.jpg" alt="" loading="lazy"></div>
</section>
<section class="trust">
  <h2>{html.escape(t['trust_title'])}</h2>
  <div class="trust-grid">{trust}</div>
</section>
<section class="steps">
  <h2>{html.escape(t['steps_title'])}</h2>
  <ol>{steps}</ol>
  <div class="ctas center"><a class="btn primary" href="{DOWNLOAD}">{t['cta']}</a></div>
</section>
<section id="faq" class="faq">
  <h2>{html.escape(t['faq_title'])}</h2>
  {faq}
</section>
</main>
"""
        + footer(t, prefix)
    )


def privacy(t, prefix):
    body = "".join(f"<h2>{html.escape(a)}</h2><p>{html.escape(b)}</p>" for a, b in t["privacy"])
    return (
        head(t, t["privacy_title"] + " — Azeroth Capital", prefix, "privacy.html")
        + f'<main class="doc"><h1>{t["privacy_title"]}</h1><p class="note">{t["privacy_updated"]}</p>{body}</main>'
        + footer(t, prefix)
    )


def main():
    if os.path.isdir(DIST):
        shutil.rmtree(DIST)
    shutil.copytree(os.path.join(HERE, "assets"), os.path.join(DIST, "assets"))
    for lang, t in T.items():
        out = os.path.join(DIST, DIRS[lang])
        prefix = "../" if DIRS[lang] else ""
        os.makedirs(out, exist_ok=True)
        with open(os.path.join(out, "index.html"), "w") as f:
            f.write(index(t, prefix))
        with open(os.path.join(out, "privacy.html"), "w") as f:
            f.write(privacy(t, prefix))
    print("site built in", DIST)


if __name__ == "__main__":
    main()
