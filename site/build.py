"""Builds the Azeroth Capital website (static, no JavaScript framework, no
trackers) into site/dist: English at the root, Italian under it/.

    python3 site/build.py

Besides the pages it writes what search engines and language models read:
absolute canonical and alternate links, Open Graph tags, structured data
(the application and its questions and answers), sitemap.xml, robots.txt,
and llms.txt / llms-full.txt (a plain-text account of the project).
"""
import html
import json
import os
import re
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.path.join(HERE, "dist")
REPO = "https://github.com/Natsume911/Azeroth-Capital"
RAW = "https://raw.githubusercontent.com/Natsume911/Azeroth-Capital/main"
DOWNLOAD = REPO + "/releases/latest"
CURSEFORGE = "https://www.curseforge.com/wow/addons/azeroth-capital"
# Where the site is served (absolute links need it). SITE_URL overrides it,
# for a custom domain.
SITE = os.environ.get("SITE_URL", "https://natsume911.github.io/Azeroth-Capital/").rstrip("/") + "/"
# Ownership codes from Google Search Console and Bing Webmaster Tools, when
# set (repository variables of the same names): they go in every page.
VERIFY = [("google-site-verification", os.environ.get("GOOGLE_SITE_VERIFICATION", "")), ("msvalidate.01", os.environ.get("BING_SITE_VERIFICATION", ""))]


def release():
    """The latest release's files, by kind: {"tag", "mac", "win", "addon"},
    each file a (url, megabytes) pair.

    The site workflow writes site/release.json from GitHub's API before the
    build, so every button points at a file that exists. Without it (a local
    build) the two fixed names are linked through /releases/latest/download
    and the macOS button, whose file name carries the version, goes to the
    releases page."""
    out = {
        "tag": "",
        "mac": (DOWNLOAD, 0),
        "win": (DOWNLOAD + "/download/AzerothCapital-Windows.zip", 0),
        "addon": (DOWNLOAD + "/download/AzerothCapital-addon.zip", 0),
        # Whether the latest release has the Windows app (its installer).
        "win_app": False,
    }
    try:
        with open(os.path.join(HERE, "release.json"), encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return out
    if not isinstance(data, dict):
        return out
    found = {}
    for a in data.get("assets") or []:
        name, url = str(a.get("name", "")), str(a.get("url", ""))
        if not url.startswith(REPO + "/releases/download/"):
            continue
        kind = "mac" if name.endswith(".dmg") else {
            "AzerothCapital-Windows-Setup.exe": "win",
            "AzerothCapital-Windows.zip": "win_zip",
            "AzerothCapital-addon.zip": "addon",
        }.get(name)
        if kind:
            found[kind] = (url, round(float(a.get("size") or 0) / 1_048_576))
    # Releases before 0.6.0 have the Windows companion only: its zip then
    # stands for Windows, and the card says so (see `win_app`).
    out["win_app"] = "win" in found
    if "win" not in found and "win_zip" in found:
        found["win"] = found["win_zip"]
    found.pop("win_zip", None)
    # A release still being built has some files and not others: until it
    # has them all, every button goes to the releases page, where what
    # exists is listed.
    if len(found) == 3:
        out.update(found)
        out["tag"] = str(data.get("tag") or "")
    elif found:
        out.update({k: (DOWNLOAD, 0) for k in ("mac", "win", "addon")})
    return out


def version():
    """The version in Cargo.toml (the app's and the addon's)."""
    with open(os.path.join(HERE, "..", "Cargo.toml"), encoding="utf-8") as f:
        m = re.search(r'^version = "([^"]+)"', f.read(), re.M)
    return m.group(1) if m else ""

# Output folder of each language, relative to site/dist. English is the
# default (the root, and the x-default alternate).
DIRS = {"en": "", "it": "it/"}
DEFAULT = "en"

T = {
    "it": {
        "lang": "it",
        "title": "Azeroth Capital: addon per la casa d'aste di WoW Forever",
        "description": "Addon e app gratuiti per WoW: Forever, nelle finestre del gioco: cosa fare con un oggetto nel tooltip, il profitto di ogni ricetta, il prezzo giusto quando vendi.",
        "nav_features": "Funzioni",
        "nav_addon": "Addon",
        "nav_guide": "Guida: le esche",
        "nav_privacy": "Privacy",
        "nav_faq": "Domande",
        "other_lang": "English",
        "hero_kicker": "Gratuito · WoW: Forever · addon in gioco, app per macOS, companion per Windows",
        "hero_kicker_app": "Gratuito · WoW: Forever · addon in gioco, app per macOS e per Windows",
        "hero_title": "L'addon per la casa d'aste<br>che ti dice se conviene.",
        "hero_text": "Lavora dentro le finestre del gioco. Il tooltip dice cosa fare con ogni oggetto; la finestra di professione mostra il profitto di ogni ricetta e scrive la quantità del piano; alla casa d'aste la lista della spesa sta sopra la ricerca e, quando vendi, il prezzo giusto è già scritto, con un avviso se un prezzo copia un'esca o è sotto il tuo costo. I pulsanti del gioco li premi tu. L'app aggiunge il piano: cosa creare, quante, e cosa comprare, entro quello che il mercato compra davvero.",
        "cta": "Scarica (macOS e Windows)",
        "dl_title": "Scarica",
        "dl_text": "Gratis, senza account.",
        "dl_items": [
            ("mac", "macOS", "App per Mac", "Apple silicon, macOS 14 o successivo", "Apri il .dmg e trascina l'app in Applicazioni. Al primo avvio macOS chiede conferma: Impostazioni di Sistema → Privacy e sicurezza → Apri comunque (l'app non è ancora autenticata da Apple). L'addon lo installa l'app."),
            ("win", "Windows", "Companion per Windows", "Windows 10 o successivo", "Estrai lo zip e avvia install.cmd: installa l'addon e ne tiene aggiornati prezzi e liste in background."),
            ("win_app", "Windows", "App per Windows", "Windows 10 o 11", "Avvia il programma d'installazione (Windows può chiedere conferma: Ulteriori informazioni → Esegui comunque, il programma non è ancora firmato). Le stesse pagine dell'app per Mac; installa e aggiorna l'addon, resta nell'area di notifica e si aggiorna da sola."),
            ("addon", "Addon", "Solo l'addon", "Per chi non vuole installare altro", "È anche su CurseForge. A mano: copia la cartella AzerothCapital in World of Warcraft/_forever_/Interface/AddOns. Funziona da solo: prezzi dalla scansione in gioco."),
        ],
        "dl_button": "Scarica",
        "dl_all": "Tutte le versioni, le impronte dei file e il codice sono su GitHub",
        "cta2": "Scopri le funzioni",
        "cta_note": "App per macOS 14 o successivo · companion per Windows 10 e 11",
        "cta_note_app": "App per macOS 14 o successivo e per Windows 10 e 11",
        "features_title": "Tutto quello che serve per fare oro, senza fogli di calcolo",
        "features": [
            ("stock", "Cosa fare, nel tooltip", "Il tooltip di ogni oggetto comincia con una riga su cosa farne: creane 5 per +60s, vendi a 54c, comprane 60 per gli elisir del piano, tienilo o dallo al mercante. Su una ricetta in vendita, in quanti craft si ripaga. Tieni premuto Maiusc per i dettagli."),
            ("craft", "Il profitto nella finestra di professione", "Ogni ricetta nell'elenco del gioco mostra il profitto per craft ai prezzi di oggi; le ricette del piano sono segnate e, quando ne scegli una, la quantità del piano è già scritta nella casella del gioco. Il pulsante per creare lo premi tu."),
            ("auction", "La lista della spesa alla casa d'aste", "Piccoli pulsanti sopra la ricerca del gioco: un clic cerca e scrive la quantità. Mai mezza ricetta: i reagenti di un craft arrivano insieme, solo se l'oro che hai adesso li paga tutti; altrimenti dice perché."),
            ("bell", "Guardia del venditore", "La finestra di vendita del gioco propone il prezzo più basso in vendita, esche comprese. La guardia scrive invece il prezzo giusto, saltando l'esca, con la durata consigliata e una riga sul perché; avvisa se sei sotto il tuo costo o se il mercante paga di più. Pubblicare resta un tuo clic."),
            ("chart", "Mercato in tempo reale", "Aste ufficiali dall'API Blizzard con le tue credenziali, o prezzi orari di Umbral Market senza chiavi. Valore di mercato robusto, liquidità, giorni di offerta."),
            ("forecast", "Previsioni oneste", "Modelli scelti con backtest sul tuo storico, bande all'80% e al 95%: sai quanto fidarti di ogni previsione."),
            ("craft", "Crafting e pianificatore", "Profitto reale di ogni ricetta, con taglio d'asta e depositi. Il pianificatore usa prima le tue scorte e compra solo ciò che manca."),
            ("stock", "Cosa fare con le tue scorte", "Per ogni materiale in borse, banche e posta di tutti i personaggi: craftalo, vendilo, dallo al mercante o tienilo, e perché."),
            ("map", "Atlante e mappe vere", "Azeroth, i continenti e ogni zona con i dipinti delle mappe del gioco, letti dal gioco installato sul tuo Mac. Livelli, punti di volo, dungeon con le tavole e le descrizioni ufficiali della Guida dell'avventuriero, e i tuoi giri di raccolta sulla mappa vera."),
            ("compass", "Luoghi e TomTom", "Istruttori, mercanti, case d'aste, banche e cassette della posta si segnano da soli quando li usi; gli istruttori di rango del percorso fino a 300 hanno già la loro posizione. Un clic e TomTom ti porta lì."),
            ("auction", "Il piano del giorno, in gioco", "All'accesso una riga in chat dice il piano del giorno: cosa comprare, creare e vendere, e quanto rende all'incirca. Poi lo portano le finestre del gioco: la lista alla casa d'aste, le quantità nella finestra di professione, un angolo dorato su ciò che va venduto. Ogni acquisto, vendita e creazione è un tuo clic."),
            ("bell", "Aste superate e notifiche", "Posizione in coda delle tue aste, probabilità di vendita, aste superate segnate in rosso nella scheda Aste del gioco, avvisi in app, in gioco, su Discord o sul telefono."),
            ("demand", "Domanda per livello", "Dove sono i giocatori, dedotto dalle vendite reali: quali fasce crescono e quali materiali serviranno tra due settimane."),
            ("merchant", "Mercanti e Merchant's Favor", "Aste sotto il prezzo del mercante e quanto oro vale un punto di Favor, dai dati che il gioco ti mostra."),
        ],
        "shots_title": "Pensato per il Mac",
        "shots_text": "Nativa, veloce, in tema chiaro e scuro. Mai un browser travestito da app.",
        "atlas_alt": "Azeroth Capital: l'Atlante con le tavole ufficiali di spedizioni e incursioni",
        "atlas_caption": "L'Atlante: ogni spedizione e incursione con la tavola e la descrizione ufficiali della Guida alle avventure di Blizzard, e ogni zona con la mappa dipinta del tuo gioco. Immagini e descrizioni © Blizzard Entertainment, caricate dal suo servizio.",
        "cf_button": "Su CurseForge",
        "trust_title": "I tuoi dati restano tuoi",
        "trust": [
            ("Nessun server", "Tutto vive in un database sul tuo Mac. Nessun account, nessuna telemetria."),
            ("Portachiavi", "Credenziali Battle.net e indirizzi delle notifiche solo nel Portachiavi di macOS."),
            ("Nessun bot", "Ogni acquisto, vendita, annullamento e creazione è un tuo clic sul pulsante del gioco. Senza un tuo clic l'addon si limita a leggere i prezzi, scrivere nelle caselle del gioco, ritirare la posta delle aste e prendere i reagenti dalla banca."),
            ("Gratuito", "Nessuna funzione a pagamento, nessuna pubblicità."),
        ],
        "steps_title": "Come si inizia",
        "steps": [
            ("Installa l'app", "Scegli regione, ruleset e casa d'aste. I prezzi arrivano subito, anche senza chiavi."),
            ("Collega l'account Battle.net", "Facoltativo: tutti i tuoi personaggi con livelli, professioni e ricette conosciute."),
            ("Installa l'addon", "Un clic dall'app. Oro, borse, banca, aste e cooldown arrivano dopo un /reload."),
        ],
        "faq_title": "Domande frequenti",
        "alone_title": "L'addon da solo, e cosa aggiunge l'app",
        "alone": [
            ("Con il solo addon", "Cosa fare con un oggetto nel tooltip, il profitto di ogni ricetta nella finestra di professione e il prezzo giusto già scritto quando vendi, dalla tua scansione della casa d'aste (o dai prezzi di Auctionator). Il percorso di ogni professione fino a 300 ai prezzi della tua asta, con le ricette da imparare e la lista della spesa. Le occasioni della tua casa d'aste, e cosa vendere dalle borse, all'asta o al mercante. Posta d'asta ritirata quando apri la cassetta, aste superate segnate in rosso."),
            ("Con l'app (gratuita)", "Un piano fatto per il tuo personaggio: i craft, le occasioni e le vendite del giorno entro il tuo oro e il tuo tempo, con quanto dovrebbe rendere ognuno; la lista della spesa per set completi con i prezzi massimi, nelle finestre del gioco e in una riga in chat all'accesso. Quante se ne vendono al giorno nella tua casa d'aste. Le scorte da preparare per il reset settimanale. Le ricette che conviene comprare. Previsioni, eventi, punti dell'equipaggiamento. Gli avvisi «probabilmente venduta» a gioco chiuso."),
        ],
        "faq": [
            ("Che cos'è Azeroth Capital?", "Uno strumento gratuito per la casa d'aste e per fare oro su World of Warcraft: Forever: un addon in gioco, un'app per macOS e un piccolo companion per Windows. L'addon lavora dentro le finestre del gioco e consiglia nel momento in cui agisci (comprare, creare, vendere, comprare una ricetta); l'app analizza il mercato e pianifica cosa creare."),
            ("L'addon funziona senza l'app?", "Sì. Da solo legge la casa d'aste quando la apri e tiene una settimana di prezzi per ogni casa: la riga su cosa fare nel tooltip, il profitto di ogni ricetta, il prezzo giusto già scritto quando vendi, le occasioni della tua casa d'aste e il percorso di ogni professione fino a 300 funzionano senza altro. L'app aggiunge ciò che richiede storia e vendite: un piano fatto per il tuo personaggio, le quantità che il mercato compra, le ricette che conviene comprare, le previsioni."),
            ("Dove sono le finestre dell'addon?", "L'addon lavora nelle finestre del gioco, perciò i suoi pannelli sono spenti di base: il terminale (Oggi, Mercato, Produzione, Vendi), il riquadro Prossimo passo, il Pannello asta e il Pannello professione. Clic sul pulsante della minimappa per Prossimo passo, clic destro per il terminale (o /ac); /ac panels, o «Pannelli di Azeroth Capital» nelle opzioni dell'addon, li fa di nuovo aprire da soli."),
            ("Funziona con Auctionator?", "Sì. Riempie le liste della spesa di Auctionator con i set completi del piano, con quantità e prezzi massimi, registra gli acquisti fatti nella sua finestra, mostra la guardia del venditore accanto alla sua scheda di vendita e usa i suoi prezzi quando non ne ha di più recenti. I pulsanti della lista della spesa restano anche sopra la finestra del gioco."),
            ("È un'alternativa a TradeSkillMaster (TSM) su WoW: Forever?", "Copre lo stesso terreno (prezzi, profitto dei craft, liste della spesa, aste) in un altro modo: niente gruppi né operazioni da configurare, nessun account, nessuna interfaccia nuova da imparare (aggiunge alle finestre del gioco), e l'analisi pesante sta nell'app invece che nel gioco."),
            ("Come mi protegge dalle esche alla casa d'aste?", "Quando metti un oggetto nella finestra di vendita del gioco, la guardia scrive lei il prezzo giusto: un rame sotto il primo prezzo a cui c'è in vendita una quantità vera, saltando l'esca. Se un prezzo copia un'esca, la riga sotto il pulsante per pubblicare lo dice con i numeri («Sembra un'esca: solo 1 a 50s, poi 4.200 a 1g») e un clic rimette il prezzo giusto. Avvisa anche quando il mercante paga di più e quando sei sotto il tuo costo."),
            ("Come capisco se una ricetta conviene prima di comprarla?", "Sul tooltip della ricetta: profitto di un craft ai prezzi di oggi, vendite al giorno del prodotto e in quanti craft e giorni si ripaga al suo prezzo. Dice chiaramente quando non rende, quando il prodotto si vende poco e quando la conosci già."),
            ("Quanto costa salire di professione?", "La finestra di professione segna la prossima ricetta del tuo percorso fino a 300 («per salire») e scrive nella casella della quantità i craft del suo tratto. Il Pannello professione, facoltativo (/ac craft), mostra tutto il percorso ed elenca le ricette che danno ancora punti in ordine di costo per punto di abilità ai prezzi di oggi, contando ciò che recuperi dal prodotto."),
            ("Automatizza la casa d'aste? È permesso?", "No. Ogni acquisto, vendita, annullamento e creazione è un tuo clic sul pulsante del gioco (con i pannelli facoltativi, un tuo clic o tasto sul loro), un'azione per volta, come chiedono le regole di Blizzard sugli addon. Senza un tuo clic l'addon fa soltanto ciò che il gioco non limita: cerca e scansiona, scrive una quantità o un prezzo nelle caselle del gioco, ritira la posta della casa d'aste e prende dalla banca i reagenti del piano. Non compra mai nulla da solo, né all'asta né dal mercante. Non c'è acquisto rapido né sniper. L'addon è gratuito e con codice visibile."),
            ("È davvero gratuito?", "Sì. Nessuna funzione a pagamento, nessun abbonamento, nessuna pubblicità."),
            ("Rispetta i termini di Blizzard?", "L'app usa l'API ufficiale con le tue credenziali personali e conserva i dati per al massimo 30 giorni. L'addon è gratuito, con codice visibile, e ogni acquisto, vendita, annullamento e creazione è un tuo clic."),
            ("Funziona su Windows?", "Sì: un piccolo companion tiene aggiornati in background prezzi, liste e punti dell'equipaggiamento dell'addon. Si installa con un doppio clic. L'app completa per Windows è in sviluppo sullo stesso motore."),
            ("E su iPhone?", "Per ora no: il lavoro va all'addon, all'app per Mac e al companion per Windows."),
            ("Da dove arrivano i prezzi?", "Dalla scansione in gioco della casa d'aste in cui sei, da Umbral Market (prezzi orari aggregati, volumi da TradeSkillMaster), dall'API di Blizzard con le tue credenziali, o dai prezzi che Auctionator ha già. Le vendite al giorno della tua casa sono misurate da auctionhouse.tk.gg, senza chiavi."),
            ("Dove si scarica?", "Da questo sito, alla sezione Scarica: l'app per macOS (.dmg), il companion per Windows (.zip) o il solo addon (.zip). L'app e il companion installano l'addon da soli."),
        ],
        "addon_title": "L'addon Azeroth Capital per WoW: Forever",
        "addon_h1": "Addon per la casa d'aste di WoW: Forever",
        "addon_description": "Addon gratuito per WoW: Forever nelle finestre del gioco: cosa fare nel tooltip, il profitto di ogni ricetta, la lista della spesa e il prezzo giusto all'asta.",
        "addon_intro": "Azeroth Capital è un addon gratuito per World of Warcraft: Forever (client 1.60, interfaccia 16001) che lavora dentro le finestre che conosci già: il tooltip, la finestra di professione, la casa d'aste e le borse. Nessuna interfaccia nuova da imparare: aggiunge cosa fare, e perché, dove guardi già, e ogni acquisto, vendita, annullamento e creazione resta un tuo clic sul pulsante del gioco. Funziona da solo; l'app gratuita per macOS (o il companion per Windows) aggiunge un piano fatto per il tuo personaggio e i dati sulle vendite.",
        "addon_features_title": "Cosa fa in gioco",
        "addon_features": [
            ("Cosa fare, nel tooltip", "Il tooltip di ogni oggetto comincia con una riga su cosa farne: «Crea 5 · +60s», «Vendi a 54c (si vende in giornata)», «Compra 60 · per 20 Elisir di …» col resto del suo set, «Tienilo», «Al mercante: 3s». Un reagente che hai dice a cosa serve e cosa manca ancora. Per ciò che hai comprato, una seconda riga: quanto l'hai pagato accanto a quanto ne ricavi oggi. Poi il prezzo e le vendite al giorno; tieni premuto Maiusc per i dettagli."),
            ("Il profitto nella finestra di professione", "Ogni riga dell'elenco delle ricette del gioco mostra il profitto di un craft (verde quando conviene), un segno dorato sulle ricette del piano e «per salire» sulla prossima ricetta del tuo percorso. Quando scegli una ricetta del piano, la quantità del piano è scritta nella casella del gioco, quante le borse ne permettono: il pulsante per creare lo premi tu."),
            ("La lista della spesa alla casa d'aste", "Piccoli pulsanti sopra la ricerca del gioco, uno per ogni riga ancora da comprare. Un clic avvia la ricerca del gioco; la pagina d'acquisto riceve la quantità che manca e, sotto il prezzo del gioco, il tuo prezzo massimo e il craft a cui serve. Compri tu col pulsante Compra; una riga comprata tutta esce dalla lista."),
            ("Mai mezza ricetta", "I reagenti di un craft ti sono proposti solo insieme, solo se l'oro che hai adesso li paga tutti (tenendo da parte la riserva del piano) e se sono tutti in vendita entro il loro prezzo massimo. Altrimenti nessuno, e una riga dice perché: un reagente che manca sotto il suo prezzo massimo, o oro insufficiente per un set completo."),
            ("Guardia del venditore: il prezzo già scritto", "Metti un oggetto nella finestra di vendita del gioco: il prezzo giusto è scritto per te (un rame sotto il primo prezzo vero in vendita, saltando l'esca) con la durata consigliata, e una riga sotto il pulsante per pubblicare dice perché: «Prezzo giusto · rende 3g 20s», «Attento: sotto il tuo costo», o «Sembra un'esca: solo 1 a 50s, poi 4.200 a 1g». Accanto alla scheda di vendita di Auctionator, un piccolo riquadro dice lo stesso e propone il prezzo giusto. Pubblicare resta un tuo clic."),
            ("Le tue borse e le tue aste", "Con la casa d'aste aperta, un angolo dorato segna le caselle delle borse con ciò che il piano dice di vendere oggi; un clic destro lo mette nella finestra di vendita del gioco, col prezzo. Le tue aste superate hanno un'etichetta rossa nella scheda Aste del gioco, col prezzo sotto il tuo; le annulli tu col pulsante del gioco."),
            ("Posta e banca, da sole", "Alla cassetta della posta, la posta della casa d'aste si ritira quando la apri; le lettere dei giocatori restano dove sono. In banca, i reagenti che servono ancora al piano, e ciò che dice di vendere ora, passano nelle borse. Nessuna delle due compra nulla: dal mercante, i reagenti del piano si comprano solo con un tuo clic."),
            ("La giornata in una riga", "All'accesso una riga in chat dice il piano di oggi: cosa comprare, creare e vendere, e quanto rende all'incirca, con le aste che l'app ha trovato superate. Il tooltip del pulsante sulla minimappa elenca gli stessi passi e dove si fa ognuno."),
            ("Questa ricetta conviene?", "Sul tooltip di una ricetta all'asta, dal mercante o nelle borse: cosa insegna, quanto rende un craft, quante se ne vendono al giorno, in quanti craft si ripaga, chi dei tuoi personaggi la conosce già e l'abilità richiesta. /ac recipes elenca quelle in vendita che si ripagano prima."),
            ("Scansione completa della casa d'aste", "Parte da sola quando apri la casa d'aste (circa ogni mezz'ora): prezzi della casa in cui sei, Blackwater inclusa, subito nei tooltip."),
            ("Il percorso fino a 300", "Per ogni professione, la strada più economica dalla tua abilità a 300: la sua prossima ricetta è segnata «per salire» nell'elenco del gioco, con i craft del suo tratto scritti nella casella della quantità. Il Pannello professione, facoltativo, mostra tutto il percorso, i ranghi da imparare e dove, quanto costa un punto di abilità, e mette la sua spesa nella lista della casa d'aste con un clic. Funziona anche senza l'app."),
            ("I pannelli, quando li vuoi", "Il terminale (Oggi, Mercato, Produzione, Vendi), il riquadro Prossimo passo, il Pannello asta e il Pannello professione ci sono ancora, spenti di base. Clic sul pulsante della minimappa per il riquadro, clic destro per il terminale, oppure /ac panels per farli aprire da soli. Il Pannello asta ricalcola anche il margine di ogni craft subito prima che compri."),
            ("Un tasto per il passo successivo", "Assegna il tasto del Prossimo passo e ogni pressione fa la prossima cosa dove ti trovi: alla casa d'aste cerca la riga successiva e scrive la quantità, o mette nella finestra di vendita la prossima cosa da vendere, col prezzo; alla finestra di professione sceglie la prossima ricetta del piano, quantità scritta; dal mercante compra un lotto dei reagenti del piano. Comprare, pubblicare e creare restano i pulsanti del gioco."),
            ("Luoghi e TomTom", "Istruttori, mercanti, case d'aste, banche e cassette della posta si segnano da soli quando ne apri la finestra. Un clic su un rango del percorso, su un punto della mappa del mondo, o /ac go banca: TomTom ti dà la freccia, o il segnalino della mappa del gioco."),
            ("Liste per Auctionator", "I set completi del piano diventano liste della spesa di Auctionator con quantità e prezzo massimo; gli acquisti fatti con qualunque finestra escono dalla lista."),
        ],
        "addon_rules_title": "Come gioca",
        "addon_rules": [
            "Il clic è tuo: ogni acquisto, vendita, annullamento e creazione è un tuo clic sul pulsante del gioco. Con i pannelli facoltativi, un tuo clic o tasto per ogni azione.",
            "Consiglia, decidi tu: dice cosa vede e perché, e scrive quantità e prezzi nelle caselle del gioco; i pulsanti del gioco restano tuoi.",
            "Senza un tuo clic fa soltanto ciò che il gioco non limita: cercare e scansionare, ritirare la posta della casa d'aste, prendere dalla banca i reagenti del piano. Non compra mai nulla da solo, né all'asta né dal mercante.",
            "Nessun acquisto rapido: non c'è uno sniper.",
            "Gratuito, con il codice visibile; senza account, senza pubblicità.",
            "I tuoi dati restano sul tuo computer: l'addon non usa la rete e non condivide nulla.",
        ],
        "addon_commands_title": "Comandi",
        "addon_commands": [
            ("/ac", "apre o chiude il terminale"),
            ("/ac panels", "i pannelli dell'addon si aprono da soli sì/no (spenti di base)"),
            ("/ac shop", "la spesa del piano per set completi, e i craft fermi e perché"),
            ("/ac scan", "scansione completa della casa d'aste"),
            ("/ac recipes", "ricette in vendita che conviene comprare per le tue professioni"),
            ("/ac go banca", "ti porta al luogo con TomTom: banca, posta, asta, mercante, istruttore o un nome"),
            ("/ac guard", "guardia del venditore e prezzo scritto sì/no"),
            ("/ac hud", "riquadro Prossimo passo sì/no (anche: clic sul pulsante della minimappa)"),
            ("/ac options", "la pagina delle opzioni, con ogni interruttore e cosa fa"),
            ("/ac selftest", "controlla le funzioni del gioco che l'addon usa e quali agganci alle finestre del gioco sono attivi"),
            ("/ac help", "tutti i comandi"),
        ],
        "addon_install_title": "Installazione",
        "addon_install": "Da CurseForge: la pagina del progetto Azeroth Capital, con tutte le versioni. Dall'app: Impostazioni → World of Warcraft → Installa l'addon. A mano: scarica lo zip dell'addon dalla pagina delle versioni e copia la cartella AzerothCapital in World of Warcraft/_forever_/Interface/AddOns. Dopo un aggiornamento che aggiunge file, chiudi e riapri il gioco.",
        "guide_title": "Esche alla casa d'aste di WoW Forever: come evitarle",
        "guide_h1": "Esche alla casa d'aste di WoW: Forever: come funzionano e come evitarle",
        "guide_description": "Un pezzo a metà prezzo e pubblichi tutto a quel prezzo. Come funziona l'esca alla casa d'aste di WoW: Forever e come controllare prima di pubblicare.",
        "guide": [
            ("Che cosa succede", "Metti in vendita 200 erbe. La finestra di vendita ti propone un prezzo, tu confermi, e pochi secondi dopo sono tutte vendute. Poi guardi il mercato: valevano il doppio. Chi le ha comprate aveva messo in vendita una sola unità a metà prezzo, e la finestra ti ha proposto quel prezzo."),
            ("Perché la finestra del gioco aiuta chi mette l'esca", "Quando metti un oggetto nella casella di vendita, l'interfaccia cerca le aste di quell'oggetto e compila il campo del prezzo con il più basso in vendita. Non guarda quante unità ci sono a quel prezzo: una sola basta. Lo si vede nel codice dell'interfaccia del gioco, non è un difetto di un addon."),
            ("Come controllare a mano", "Prima di pubblicare guarda l'elenco a destra della finestra di vendita. Conta le unità del primo prezzo: se sono una o due e il prezzo successivo è molto più alto e ha centinaia di unità, il primo è un'esca. Pubblica appena sotto il primo prezzo con una quantità vera, non sotto l'esca. Controlla anche il prezzo del mercante: se, tolto il 5% della casa d'aste (15% a Blackwater), incassi meno di quanto paga il mercante, vendi al mercante."),
            ("Che cosa fa Azeroth Capital", "La guardia del venditore fa quel controllo al posto tuo, ogni volta. Considera vero il prezzo a cui è in vendita almeno il 2% delle unità (o due ore di vendite, quando l'app le conosce); se poche unità stanno più del 10% sotto, lo dice con i numeri, propone il prezzo appena sotto il primo livello vero e ti mostra il netto dopo il taglio. Avvisa anche quando il mercante paga di più e quando sei sotto il tuo costo. È solo un avviso: pubblicare resta un tuo clic sul pulsante del gioco."),
            ("Se hai già pubblicato a un prezzo esca", "Se le aste sono ancora lì, annullale subito: perdi il deposito ma non la merce. Se sono già vendute, non c'è rimedio. Per questo il controllo va fatto prima."),
        ],
        "footer_disclaimer": "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
        "footer_data": "Prezzi aggregati: Data by Umbral Market",
        "footer_tk": "Vendite e prezzi orari per casa: auctionhouse.tk.gg (dati derivati dall'API di Blizzard)",
        "privacy_title": "Informativa privacy",
        "privacy_updated": "Ultimo aggiornamento: 10 dicembre 2026",
        "privacy": [
            ("In breve", "Azeroth Capital non ha server, non raccoglie dati personali e non usa telemetria. Tutto ciò che l'app sa resta sul tuo Mac."),
            ("Cosa conserva l'app, sul tuo Mac", "I prezzi del mercato e il loro storico (30 giorni per impostazione predefinita), i dati dei tuoi personaggi letti dall'addon (oro, borse, banca, posta, aste, professioni, cooldown) e dal profilo Battle.net se lo colleghi, e la tua contabilità d'asta. Il database si trova nel contenitore dell'app, protetto dalla sandbox di macOS."),
            ("Credenziali e segreti", "Le credenziali API di Battle.net e gli indirizzi delle notifiche (Discord, ntfy) sono salvati solo nel Portachiavi di macOS, non vengono mai scritti nel database né nei log. La password Battle.net non viene mai chiesta: il login avviene sul sito di Blizzard."),
            ("Con chi parla l'app", "Solo con questi indirizzi, in HTTPS: oauth.battle.net e le API Blizzard della tua regione (prezzi e profili), umbralmarket.com (prezzi senza chiavi), auctionhouse.tk.gg (vendite e prezzi orari per casa: richieste anonime, con un User-Agent generico e solo la chiave della casa), raw.githubusercontent.com (il calendario degli eventi del progetto: un file pubblico scaricato, senza inviare nulla di tuo), e discord.com o ntfy.sh solo se configuri le notifiche. Ogni altro indirizzo è bloccato dall'app."),
            ("Dati Blizzard", "Come richiedono i termini dell'API Blizzard, i dati ottenuti dall'API vengono aggiornati o cancellati entro 30 giorni. Lo stesso vale per lo storico di mercato delle fonti della comunità, che deriva dall'API di Blizzard: 30 giorni per impostazione predefinita; i dati orari di auctionhouse.tk.gg sempre 30 giorni."),
            ("L'addon", "L'addon non comunica in rete. Scrive i dati nel file SavedVariables del gioco, sul tuo computer, che l'app legge."),
            ("Cancellare tutto", "Rimuovi l'app e la sua cartella nel contenitore (~/Library/Containers/com.natsume911.AzerothCapital), le voci \"Azeroth Capital\" nel Portachiavi e la cartella dell'addon."),
            ("Contatti", "Per domande apri una segnalazione sul repository del progetto."),
        ],
    },
    "en": {
        "lang": "en",
        "title": "Azeroth Capital: auction house addon for WoW Forever",
        "description": "Free addon and app for WoW: Forever, in the game's own windows: what to do with an item in its tooltip, each recipe's profit, the right price when you sell.",
        "nav_features": "Features",
        "nav_addon": "Addon",
        "nav_guide": "Guide: bait listings",
        "nav_privacy": "Privacy",
        "nav_faq": "FAQ",
        "other_lang": "Italiano",
        "hero_kicker": "Free · WoW: Forever · in-game addon, macOS app, Windows companion",
        "hero_kicker_app": "Free · WoW: Forever · in-game addon, apps for macOS and Windows",
        "hero_title": "The auction house addon<br>that tells you if it pays.",
        "hero_text": "It works inside the game's own windows. The tooltip says what to do with each item; the profession window shows each recipe's profit and writes the plan's quantity; at the auction house the shopping list sits over the search and, when you sell, the right price is already written, with a warning when a price copies bait or is under your cost. You press the game's own buttons. The desktop app adds the plan: what to craft, how many, and what to buy, within what the market really buys.",
        "cta": "Download (macOS and Windows)",
        "dl_title": "Download",
        "dl_text": "Free, no account.",
        "dl_items": [
            ("mac", "macOS", "Mac app", "Apple silicon, macOS 14 or later", "Open the .dmg and drag the app into Applications. On first launch macOS asks to confirm: System Settings → Privacy & Security → Open Anyway (the app is not notarized by Apple yet). The app installs the addon for you."),
            ("win", "Windows", "Windows companion", "Windows 10 or later", "Extract the zip and run install.cmd: it installs the addon and keeps its prices and lists up to date in the background."),
            ("win_app", "Windows", "Windows app", "Windows 10 or 11", "Run the installer (Windows may ask to confirm: More info → Run anyway, it is not signed yet). The same pages as the Mac app; it installs and updates the addon, stays in the notification area and updates itself."),
            ("addon", "Addon", "Addon only", "If you want nothing else installed", "It is on CurseForge too. By hand: copy the AzerothCapital folder into World of Warcraft/_forever_/Interface/AddOns. It works on its own: prices from the in-game scan."),
        ],
        "dl_button": "Download",
        "dl_all": "All versions, file checksums and the source are on GitHub",
        "cta2": "See the features",
        "cta_note": "App for macOS 14 or later · companion for Windows 10 and 11",
        "cta_note_app": "Apps for macOS 14 or later and for Windows 10 and 11",
        "features_title": "Everything you need to make gold, without spreadsheets",
        "features": [
            ("stock", "What to do, in the tooltip", "Every item's tooltip starts with one line on what to do with it: craft 5 for +60s, sell at 54c, buy 60 for the plan's elixirs, keep it, or take it to a merchant. On a recipe for sale, in how many crafts it pays for itself. Hold Shift for the details."),
            ("craft", "Profit in the profession window", "Each recipe in the game's own list shows its profit per craft at today's prices; the plan's recipes are marked and, when you pick one, the plan's quantity is already written in the game's box. You press Create."),
            ("auction", "The shopping list at the auction house", "Small buttons over the game's search: one click searches and writes the quantity. Never half a recipe: a craft's reagents come together, only when the gold you have now pays for all of them; otherwise it says why."),
            ("bell", "Seller's guard", "The game's sell window fills in the lowest price on sale, bait included. The guard writes the right price instead, skipping the bait, with the advised length and one line on why; it warns when you are under your cost or a merchant pays more. You press Post."),
            ("chart", "Live market", "Official auctions from the Blizzard API with your own credentials, or hourly Umbral Market prices with no keys. Robust market value, liquidity, days of supply."),
            ("forecast", "Honest forecasts", "Models chosen by backtesting on your own history, 80% and 95% bands: you know how far to trust each forecast."),
            ("craft", "Crafting and planner", "The real profit of every recipe, with auction cut and deposits. The planner uses your stock first and buys only what is missing."),
            ("stock", "What to do with your stock", "For every material in the bags, banks and mail of all your characters: craft it, sell it, vendor it or keep it, and why."),
            ("map", "Atlas and real maps", "Azeroth, its continents and every zone with the game's painted maps, read from the game installed on your Mac. Levels, flight points, dungeons with the Adventure Guide's official pictures and descriptions, and your gathering loops on the real map."),
            ("compass", "Places and TomTom", "Trainers, merchants, auction houses, banks and mailboxes are noted by themselves when you use them; the rank trainers of the path to 300 come with their position. One click and TomTom takes you there."),
            ("auction", "The day's plan, in game", "At login one chat line says the day's plan: what to buy, craft and sell, and about how much it earns. Then the game's windows carry it: the list at the auction house, the quantities in the profession window, a gold corner on what to sell. Every purchase, post and craft is your click."),
            ("bell", "Undercuts and notifications", "Queue position of your auctions, chance of selling, undercut auctions marked in red on the game's Auctions tab, alerts in the app, in game, on Discord or on your phone."),
            ("demand", "Demand by level", "Where the players are, inferred from real sales: which level ranges are growing and which materials will be wanted in two weeks."),
            ("merchant", "Merchants and Merchant's Favor", "Auctions below vendor price and how much gold a Favor point is worth, from what the game shows you."),
        ],
        "shots_title": "Made for the Mac",
        "shots_text": "Native, fast, in light and dark. Never a browser dressed up as an app.",
        "atlas_alt": "Azeroth Capital: the Atlas with the official dungeon and raid art",
        "atlas_caption": "The Atlas: every dungeon and raid with the official art and description of Blizzard's Adventure Guide, and every zone with the painted map of your own game. Pictures and descriptions © Blizzard Entertainment, loaded from its service.",
        "cf_button": "On CurseForge",
        "trust_title": "Your data stays yours",
        "trust": [
            ("No servers", "Everything lives in a database on your Mac. No account, no telemetry."),
            ("Keychain", "Battle.net credentials and notification addresses only in the macOS Keychain."),
            ("No bot", "Every purchase, post, cancel and craft is your click on the game's own button. Without a click of yours the addon only reads prices, writes in the game's boxes, collects the auction mail and takes reagents from the bank."),
            ("Free", "No paid features, no ads."),
        ],
        "steps_title": "Getting started",
        "steps": [
            ("Install the app", "Pick region, ruleset and auction house. Prices arrive right away, even without keys."),
            ("Link your Battle.net account", "Optional: all your characters with levels, professions and known recipes."),
            ("Install the addon", "One click from the app. Gold, bags, bank, auctions and cooldowns arrive after a /reload."),
        ],
        "faq_title": "Frequently asked questions",
        "alone_title": "The addon on its own, and what the app adds",
        "alone": [
            ("With the addon alone", "What to do with an item in its tooltip, each recipe's profit in the profession window and the right price written when you sell, from your own scan of the auction house (or Auctionator's prices). Each profession's path to 300 at your auction house's prices, with the recipes to learn and the shopping list. The bargains of your house, and what to sell from your bags, at auction or to a merchant. Auction mail collected as the mailbox opens, undercut auctions marked in red."),
            ("With the app (free)", "A plan made for your character: the crafts, bargains and sales of the day within your gold and time, with what each should bring; the shopping list by complete sets with its price ceilings, in the game's windows and in one chat line at login. How many sell a day on your own auction house. The stock to prepare for the weekly reset. The recipes worth buying. Forecasts, events, gear upgrade points. \"Probably sold\" alerts while the game is closed."),
        ],
        "faq": [
            ("What is Azeroth Capital?", "A free auction house and gold-making tool for World of Warcraft: Forever: an in-game addon, a macOS app and a small Windows companion. The addon works inside the game's own windows and advises at the moment you act (buying, crafting, selling, buying a recipe); the app analyses the market and plans what to craft."),
            ("Does the addon work without the desktop app?", "Yes. On its own it reads the auction house when you open it and keeps a week of prices per house: the tooltip's line on what to do, each recipe's profit, the right price written when you sell, the bargains of your house and each profession's path to 300 work with nothing else. The app adds what needs history and sales: a plan made for your character, the quantities the market buys, the recipes worth buying, the forecasts."),
            ("Where are the addon's windows?", "The addon works in the game's own windows, so its panels are off by default: the terminal (Today, Market, Production, Sell), the Next step card, the Auction panel and the Profession panel. Click the minimap button for the Next step card, right-click it for the terminal (or type /ac); /ac panels, or \"Azeroth Capital panels\" in the addon's options, makes them open by themselves again."),
            ("Does it work with Auctionator?", "Yes. It fills Auctionator's shopping lists with the plan's complete sets, with quantities and price ceilings, records the purchases made in its window, shows the seller's guard beside its selling tab and uses its prices when it has none fresher. The shopping list's buttons stay over the game's own window too."),
            ("Is it an alternative to TradeSkillMaster (TSM) on WoW: Forever?", "It covers the same ground (prices, crafting profit, shopping lists, auctions) in another way: no groups or operations to set up, no account, no new interface to learn (it adds to the game's own windows), and the heavy analysis lives in the app instead of the game."),
            ("How does it protect me from bait listings at the auction house?", "When you put an item in the game's sell window, the guard writes the right price itself: one copper under the first price at which a real quantity is on sale, skipping the bait. If a price copies bait, the line under the Post button says so with the numbers (\"This looks like bait: only 1 at 50s, then 4,200 at 1g\") and a click puts the right price back. It also warns when a merchant pays more and when you are under your cost."),
            ("How do I know if a recipe is worth buying before I buy it?", "On the recipe's tooltip: the profit of a craft at today's prices, the product's sales a day, and in how many crafts and days it pays for itself at its price. It says plainly when it does not pay, when the product hardly sells and when you already know it."),
            ("How much does it cost to level a profession?", "The profession window marks the next recipe of your path to 300 (\"to level\") and writes the crafts its stretch takes in the game's quantity box. The optional Profession panel (/ac craft) shows the whole path and lists the recipes that still give skill by the cost of one skill point at today's prices, counting what the product brings back."),
            ("Does it automate the auction house? Is it allowed?", "No. Every purchase, post, cancel and craft is your click on the game's own button (with the optional panels, your click or key press on theirs), one action each, as Blizzard's add-on rules require. By itself the addon does only what the game does not restrict: it searches and scans, writes a quantity or a price in the game's boxes, collects the auction house's mail and takes the plan's reagents from the bank. It never buys anything by itself, at the auction house or from a merchant. There is no fast buying and no sniper. The addon is free and its source is visible."),
            ("Is it really free?", "Yes. No paid features, no subscription, no ads."),
            ("Does it respect Blizzard's terms?", "The app uses the official API with your personal credentials and keeps its data for at most 30 days. The addon is free, with its source visible, and every purchase, post, cancel and craft is your click."),
            ("Does it run on Windows?", "Yes: a small companion keeps the addon's prices, lists and gear points up to date in the background. It installs with a double-click. The full Windows app is being built on the same engine."),
            ("And on iPhone?", "Not for now: the work goes into the addon, the Mac app and the Windows companion."),
            ("Where do prices come from?", "From the in-game scan of the auction house you stand at, from Umbral Market (hourly aggregated prices, volumes from TradeSkillMaster), from the Blizzard API with your own credentials, or from the prices Auctionator already has. Your house's sales a day are measured by auctionhouse.tk.gg, with no keys."),
            ("Where do I download it?", "From this site, in the Download section: the macOS app (.dmg), the Windows companion (.zip) or the addon alone (.zip). The app and the companion install the addon for you."),
        ],
        "addon_title": "The Azeroth Capital addon for WoW: Forever",
        "addon_h1": "Auction house addon for WoW: Forever",
        "addon_description": "Free WoW: Forever addon in the game's own windows: what to do in each tooltip, each recipe's profit, the shopping list and the right price at the auction house.",
        "addon_intro": "Azeroth Capital is a free addon for World of Warcraft: Forever (client 1.60, interface 16001) that works inside the windows you already know: the tooltip, the profession window, the auction house and your bags. No new interface to learn: it adds what to do, and why, where you already look, and every purchase, post, cancel and craft stays your click on the game's own button. It works on its own; the free macOS app (or the Windows companion) adds a plan made for your character and sales data.",
        "addon_features_title": "What it does in game",
        "addon_features": [
            ("What to do, in the tooltip", "Every item's tooltip starts with one line on what to do with it: \"Craft 5 · +60s\", \"Sell at 54c (sells within the day)\", \"Buy 60 · for 20 Elixir of …\" with the rest of its set, \"Keep it\", \"To a merchant: 3s\". A reagent you hold says what it is for and what is still missing. For what you bought, a second line: what you paid beside what one nets today. Then the price and the sales a day; hold Shift for the details."),
            ("Profit in the profession window", "Each row of the game's recipe list shows the profit of one craft (green when it pays), a gold mark on the plan's recipes and \"to level\" on your path's next recipe. When you pick a planned recipe, the plan's quantity is written in the game's own box, as many as your bags allow: you press Create."),
            ("The shopping list at the auction house", "Small buttons over the game's search, one per line still to buy. One click runs the game's own search; the buy page gets the quantity left and, under the game's price, your price ceiling and the craft it is for. You press Buy; a line bought in full leaves the list."),
            ("Never half a recipe", "A craft's reagents are offered only together, only when the gold you have now pays for all of them (keeping the plan's reserve) and all are on sale within their price ceiling. Otherwise none is, and one line says why: a reagent missing under its ceiling, or not enough gold for a complete set."),
            ("Seller's guard: the price, already written", "Put an item in the game's sell window: the right price is written for you (one copper under the first real price on sale, bait skipped) with the advised length, and one line under the Post button says why: \"Right price · earns 3g 20s\", \"Careful: under your cost\", or \"This looks like bait: only 1 at 50s, then 4,200 at 1g\". Beside Auctionator's selling tab a small box says the same and offers the right price. Posting stays your click."),
            ("Your bags and your auctions", "While the auction house is open, a gold corner marks the bag slots holding what the plan says to sell today; a right-click puts it in the game's sell window, priced. Your undercut auctions get a red label on the game's Auctions tab with the price under yours; you cancel with the game's button."),
            ("Mail and bank, by themselves", "At the mailbox the auction house's mail is collected as it opens; players' letters are left alone. At the bank the reagents the plan still needs, and what it says to sell now, come out to your bags. Neither buys anything: at a merchant the plan's reagents are bought only with your click."),
            ("The day in one line", "At login one chat line says today's plan: what to buy, craft and sell, and about how much it earns, with the auctions the app found undercut. The minimap button's tooltip lists the same steps and where each is done."),
            ("Is this recipe worth buying?", "On the tooltip of a recipe at the auction house, at a merchant or in your bags: what it teaches, what a craft earns, how many sell a day, in how many crafts it pays for itself, which of your characters already know it and the skill it needs. /ac recipes lists the ones on sale that pay for themselves soonest."),
            ("Full auction house scan", "It starts by itself when you open the auction house (about every half hour): prices of the house you stand at, Blackwater included, in tooltips at once."),
            ("The path to 300", "For every profession, the cheapest way from your skill to 300: its next recipe is marked \"to level\" in the game's list, with the crafts its stretch takes written in the quantity box. The optional Profession panel shows the whole path, the ranks to learn and where, what a skill point costs, and puts its shopping on the auction house's list in one click. Works without the app too."),
            ("The panels, when you want them", "The terminal (Today, Market, Production, Sell), the Next step card and the Auction and Profession panels are still there, off by default. Click the minimap button for the card, right-click it for the terminal, or type /ac panels to have them open by themselves. The Auction panel also checks each craft's margin again just before you buy."),
            ("One key for the next step", "Bind the Next step key and each press does the next thing where you are: at the auction house it searches the next line and writes the quantity, or puts the next thing to sell in the sell window, priced; at the profession window it picks the next planned recipe, count written; at a merchant it buys one batch of the plan's reagents. Buying, posting and crafting stay the game's buttons."),
            ("Places and TomTom", "Trainers, merchants, auction houses, banks and mailboxes are noted by themselves when you open their window. One click on a rank of the path, on a pin of the world map, or /ac go bank: TomTom gives you the arrow, or the game's own map pin."),
            ("Auctionator shopping lists", "The plan's complete sets become Auctionator shopping lists with quantities and price ceilings; purchases made with any window leave the list."),
        ],
        "addon_rules_title": "How it plays",
        "addon_rules": [
            "Your click: every purchase, post, cancel and craft is your click on the game's own button. With the optional panels, one click or key press of yours per action.",
            "It advises, you decide: it says what it sees and why, and writes quantities and prices in the game's boxes; the game's buttons stay yours.",
            "By itself it does only what the game does not restrict: searching and scanning, collecting the auction house's mail, taking the plan's reagents from the bank. It never buys anything by itself, at the auction house or from a merchant.",
            "No fast buying: there is no sniper.",
            "Free, with its source visible; no account, no ads.",
            "Your data stays on your computer: the addon uses no network and shares nothing.",
        ],
        "addon_commands_title": "Commands",
        "addon_commands": [
            ("/ac", "opens or closes the terminal"),
            ("/ac panels", "the addon's panels open by themselves on/off (off by default)"),
            ("/ac shop", "the plan's shopping by complete sets, and the crafts held back and why"),
            ("/ac scan", "full scan of the auction house"),
            ("/ac recipes", "recipes on sale worth buying for your professions"),
            ("/ac go bank", "takes you there with TomTom: bank, mail, auction, merchant, trainer or a name"),
            ("/ac guard", "seller's guard and the written price on/off"),
            ("/ac hud", "Next step card on/off (also: a click on the minimap button)"),
            ("/ac options", "the options page, every switch with what it does"),
            ("/ac selftest", "checks the game functions the addon uses and which hooks into the game's windows attached"),
            ("/ac help", "every command"),
        ],
        "addon_install_title": "Installation",
        "addon_install": "From CurseForge: the Azeroth Capital project page, with every version. From the app: Settings → World of Warcraft → Install the addon. By hand: download the addon's zip from the releases page and copy the AzerothCapital folder into World of Warcraft/_forever_/Interface/AddOns. After an update that adds files, quit and restart the game.",
        "guide_title": "Auction house bait in WoW Forever: how to avoid it",
        "guide_h1": "Bait listings at the WoW: Forever auction house: how they work and how to avoid them",
        "guide_description": "One unit at half price and you post your whole stack at that price. How auction house bait works in WoW: Forever and how to check before you post.",
        "guide": [
            ("What happens", "You put 200 herbs up for sale. The sell window offers a price, you confirm, and seconds later they are all sold. Then you look at the market: they were worth twice that. Whoever bought them had listed a single unit at half price, and the window offered you that price."),
            ("Why the game's window helps the baiter", "When you place an item in the sell slot, the interface searches that item's auctions and fills the price field with the lowest one on sale. It does not look at how many units are at that price: one is enough. This is in the game's own interface code; it is not an addon's fault."),
            ("How to check by hand", "Before you post, look at the list on the right of the sell window. Count the units at the first price: if there are one or two and the next price is much higher with hundreds of units, the first one is bait. Post just under the first price that has a real quantity, not under the bait. Check the merchant's price too: if, after the auction house's 5% cut (15% at Blackwater), you get less than a merchant pays, sell to the merchant."),
            ("What Azeroth Capital does", "The seller's guard makes that check for you, every time. It takes as real the price at which at least 2% of the units are on sale (or two hours of sales, when the app knows them); when a few units sit more than 10% below it, it says so with the numbers, offers the price just under the first real level and shows the net after the cut. It also warns when a merchant pays more and when you are under your cost. It is only a warning: posting stays your click on the game's button."),
            ("If you already posted at a bait price", "If the auctions are still there, cancel them at once: you lose the deposit but not the goods. If they have sold, nothing can be done. That is why the check belongs before the post."),
        ],
        "footer_disclaimer": "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc.",
        "footer_data": "Aggregated prices: Data by Umbral Market",
        "footer_tk": "Sales and hourly prices per house: auctionhouse.tk.gg (data derived from Blizzard's API)",
        "privacy_title": "Privacy policy",
        "privacy_updated": "Last updated: 10 December 2026",
        "privacy": [
            ("In short", "Azeroth Capital has no servers, collects no personal data and uses no telemetry. Everything the app knows stays on your Mac."),
            ("What the app keeps, on your Mac", "Market prices and their history (30 days by default), your characters' data read by the addon (gold, bags, bank, mail, auctions, professions, cooldowns) and from the Battle.net profile if you link it, and your auction accounting. The database lives in the app's container, protected by the macOS sandbox."),
            ("Credentials and secrets", "Battle.net API credentials and notification addresses (Discord, ntfy) are stored only in the macOS Keychain, never in the database or in logs. Your Battle.net password is never asked: you log in on Blizzard's site."),
            ("Who the app talks to", "Only these addresses, over HTTPS: oauth.battle.net and your region's Blizzard APIs (prices and profiles), umbralmarket.com (prices without keys), auctionhouse.tk.gg (sales and hourly prices per house: anonymous requests, with a generic User-Agent and only the house's key), raw.githubusercontent.com (the project's event calendar: a public file downloaded, sending nothing of yours), and discord.com or ntfy.sh only if you set up notifications. Every other address is blocked by the app."),
            ("Blizzard data", "As the Blizzard API terms require, data obtained from the API is refreshed or deleted within 30 days. The same goes for the market history of the community sources, which derives from Blizzard's API: 30 days by default; auctionhouse.tk.gg's hourly data always 30 days."),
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
    "map": '<path d="M3 6l6-2 6 2 6-2v14l-6 2-6-2-6 2V6z"/><path d="M9 4v14"/><path d="M15 6v14"/>',
    "compass": '<circle cx="12" cy="12" r="9"/><path d="M15.5 8.5l-2 5-5 2 2-5 5-2z"/>',
}


def icon(name):
    return f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{ICONS[name]}</svg>'


def url(lang, page=""):
    """Absolute URL of `page` ("" = the home page) in `lang`."""
    return SITE + DIRS[lang] + page


def json_ld(data):
    return '<script type="application/ld+json">' + json.dumps(data, ensure_ascii=False).replace("</", "<\\/") + "</script>\n"


def app_ld(t):
    """The application, as schema.org describes software."""
    return json_ld({
        "@context": "https://schema.org",
        "@type": "SoftwareApplication",
        "name": "Azeroth Capital",
        "alternateName": "AzerothCapital",
        "description": t["description"],
        "applicationCategory": "GameApplication",
        "applicationSubCategory": "World of Warcraft addon",
        "operatingSystem": "macOS 14, Windows 10, Windows 11",
        "softwareVersion": version(),
        "url": url(t["lang"]),
        "downloadUrl": DOWNLOAD,
        "image": SITE + "assets/og.png",
        "screenshot": SITE + "assets/shot-today-dark.jpg",
        "inLanguage": ["en", "it"],
        "isAccessibleForFree": True,
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
        "author": {"@type": "Person", "name": "Natsume911", "url": "https://github.com/Natsume911"},
        "sameAs": [REPO, CURSEFORGE],
        "featureList": [a for _, a, _ in t["features"]],
    })


def faq_ld(pairs):
    return json_ld({
        "@context": "https://schema.org",
        "@type": "FAQPage",
        "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in pairs],
    })


def link(frm, to, page=""):
    """Relative URL from a page of language `frm` to `page` ("" = the home
    page) in language `to`."""
    if frm == to:
        return page or "./"
    return ("../" if DIRS[frm] else "") + DIRS[to] + page


def head(t, title, prefix, page, description=None, extra=""):
    """The top of a page. `description`: the page's own, else the site's.
    `extra`: more for <head> (structured data)."""
    lang = t["lang"]
    description = description or t["description"]
    # Absolute links: what search engines ask of canonical and alternates.
    alternates = "".join(
        f'<link rel="alternate" hreflang="{code}" href="{url(code, page)}">\n' for code in DIRS
    ) + f'<link rel="alternate" hreflang="x-default" href="{url(DEFAULT, page)}">\n'
    other = next(o for o in DIRS if o != lang)
    locale = {"en": "en_US", "it": "it_IT"}[lang]
    extra = "".join(f'<meta name="{name}" content="{html.escape(code)}">\n' for name, code in VERIFY if re.fullmatch(r"[A-Za-z0-9_-]{8,128}", code or "")) + extra
    return f"""<!doctype html>
<html lang="{t['lang']}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(description)}">
<meta name="robots" content="index, follow, max-image-preview:large">
<meta name="color-scheme" content="dark light">
<meta name="theme-color" content="#0F0E0C">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Azeroth Capital">
<meta property="og:locale" content="{locale}">
<meta property="og:url" content="{url(lang, page)}">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:description" content="{html.escape(description)}">
<meta property="og:image" content="{SITE}assets/og.png">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{html.escape(title)}">
<meta name="twitter:description" content="{html.escape(description)}">
<meta name="twitter:image" content="{SITE}assets/og.png">
<link rel="icon" type="image/png" href="{prefix}assets/favicon.png">
<link rel="apple-touch-icon" href="{prefix}assets/apple-touch-icon.png">
<link rel="canonical" href="{url(lang, page)}">
{alternates}<link rel="stylesheet" href="{prefix}assets/site.css">
{extra}</head>
<body>
<header class="top">
  <a class="brand" href="{link(lang, lang)}"><img src="{prefix}assets/mark.svg" alt="" width="30" height="34"><span>AZEROTH <em>CAPITAL</em></span></a>
  <nav>
    <a href="{'' if page == '' else link(lang, lang)}#features">{t['nav_features']}</a>
    <a href="{link(lang, lang, 'addon.html')}">{t['nav_addon']}</a>
    <a href="{link(lang, lang, 'bait-listings.html')}">{t['nav_guide']}</a>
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
  <p><a href="https://umbralmarket.com/forever">{html.escape(t['footer_data'])}</a> · <a href="https://auctionhouse.tk.gg">{html.escape(t['footer_tk'])}</a> · <a href="{REPO}">GitHub</a> · <a href="{link(t['lang'], t['lang'], 'privacy.html')}">{t['nav_privacy']}</a></p>
</footer>
</body>
</html>
"""


def downloads(t):
    """The download section: one direct link per system."""
    rel = release()
    tag = rel["tag"].lstrip("v")
    cards = ""
    for kind, system, name, needs, how in t["dl_items"]:
        # One Windows card: the app once a release has it, else the companion.
        if kind == "win" and rel["win_app"] or kind == "win_app" and not rel["win_app"]:
            continue
        url, size = rel["win" if kind == "win_app" else kind]
        file = url.rsplit("/", 1)[-1] if "/download/" in url else ""
        meta = " · ".join(x for x in (file, f"{size} MB" if size else "") if x)
        cards += (
            f'<article class="dl"><p class="kicker">{html.escape(system)}</p><h3>{html.escape(name)}</h3><p class="needs">{html.escape(needs)}</p>'
            f'<div class="btns"><a class="btn primary" href="{html.escape(url)}">{html.escape(t["dl_button"])}</a>'
            + (f'<a class="btn" href="{CURSEFORGE}">CurseForge</a>' if kind == "addon" else "")
            + "</div>"
            + (f'<p class="file">{html.escape(meta)}</p>' if meta else "")
            + f"<p>{html.escape(how)}</p></article>"
        )
    sub = t["dl_text"] + (f" {'Versione' if t['lang'] == 'it' else 'Version'} {tag}." if tag else "")
    return f"""<section id="download" class="download">
  <h2>{html.escape(t['dl_title'])}</h2>
  <p class="sub">{html.escape(sub)}</p>
  <div class="dl-grid">{cards}</div>
  <p class="sub after"><a href="{DOWNLOAD}">{html.escape(t['dl_all'])}</a></p>
</section>
"""


def index(t, prefix):
    feats = "".join(
        f'<article class="feature"><div class="ficon">{icon(k)}</div><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></article>' for k, a, b in t["features"]
    )
    trust = "".join(f'<div class="trust-item"><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div>' for a, b in t["trust"])
    steps = "".join(f'<li><span class="n">{i + 1}</span><div><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div></li>' for i, (a, b) in enumerate(t["steps"]))
    faq = "".join(f"<details><summary>{html.escape(q)}</summary><p>{html.escape(a)}</p></details>" for q, a in t["faq"])
    alone = "".join(f'<div class="trust-item"><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div>' for a, b in t["alone"])
    shot_alt = {"en": "Azeroth Capital for WoW: Forever, the Today page: what to buy, craft and sell", "it": "Azeroth Capital per WoW: Forever, la pagina Oggi: cosa comprare, creare e vendere"}[t["lang"]]
    return (
        head(t, t["title"], prefix, "", extra=app_ld(t) + faq_ld(t["faq"]))
        + f"""<main>
<section class="hero">
  <div class="hero-text">
    <p class="kicker">{html.escape(t['hero_kicker_app'] if release()["win_app"] else t['hero_kicker'])}</p>
    <h1>{t['hero_title']}</h1>
    <p class="lead">{html.escape(t['hero_text'])}</p>
    <div class="ctas"><a class="btn primary" href="#download">{t['cta']}</a><a class="btn" href="#features">{t['cta2']}</a></div>
    <p class="note">{html.escape(t['cta_note_app'] if release()["win_app"] else t['cta_note'])}</p>
  </div>
  <div class="hero-mark"><img src="{prefix}assets/icon-1024.png" alt="Azeroth Capital" width="420" height="420"></div>
</section>
<section class="shot">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="{prefix}assets/shot-today-light.jpg">
    <img src="{prefix}assets/shot-today-dark.jpg" alt="{html.escape(shot_alt)}" loading="lazy">
  </picture>
</section>
<section id="features" class="features">
  <h2>{html.escape(t['features_title'])}</h2>
  <div class="grid">{feats}</div>
</section>
<section class="trust">
  <h2>{html.escape(t['alone_title'])}</h2>
  <div class="trust-grid two">{alone}</div>
  <div class="ctas center"><a class="btn" href="{link(t['lang'], t['lang'], 'addon.html')}">{html.escape(t['addon_h1'])}</a></div>
</section>
<section class="gallery">
  <h2>{html.escape(t['shots_title'])}</h2>
  <p class="sub">{html.escape(t['shots_text'])}</p>
  <div class="pair"><img src="{prefix}assets/shot-demand-dark.jpg" alt="Azeroth Capital: demand by level" loading="lazy"><img src="{prefix}assets/shot-market-dark.jpg" alt="Azeroth Capital: market prices and forecast" loading="lazy"></div>
  <figure class="wide-shot"><img src="{prefix}assets/shot-atlas-dark.jpg" alt="{html.escape(t['atlas_alt'])}" width="1280" height="392" loading="lazy"><figcaption>{html.escape(t['atlas_caption'])}</figcaption></figure>
</section>
<section class="trust">
  <h2>{html.escape(t['trust_title'])}</h2>
  <div class="trust-grid">{trust}</div>
</section>
<section class="steps">
  <h2>{html.escape(t['steps_title'])}</h2>
  <ol>{steps}</ol>
</section>
{downloads(t)}<section id="faq" class="faq">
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


def addon(t, prefix):
    """The addon's own page: what it does in game, how it plays, commands."""
    feats = "".join(f'<article class="feature"><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></article>' for a, b in t["addon_features"])
    alone = "".join(f'<div class="trust-item"><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div>' for a, b in t["alone"])
    rules = "".join(f"<li>{html.escape(r)}</li>" for r in t["addon_rules"])
    commands = "".join(f"<tr><td><code>{html.escape(c)}</code></td><td>{html.escape(d)}</td></tr>" for c, d in t["addon_commands"])
    faq = "".join(f"<details><summary>{html.escape(q)}</summary><p>{html.escape(a)}</p></details>" for q, a in t["faq"])
    return (
        head(t, t["addon_title"], prefix, "addon.html", description=t["addon_description"], extra=app_ld(t) + faq_ld(t["faq"]))
        + f"""<main>
<section class="doc wide">
  <h1>{html.escape(t['addon_h1'])}</h1>
  <p class="lead">{html.escape(t['addon_intro'])}</p>
  <div class="ctas"><a class="btn primary" href="#download">{t['cta']}</a><a class="btn" href="{link(t['lang'], t['lang'], 'bait-listings.html')}">{t['nav_guide']}</a></div>
</section>
<section class="features">
  <h2>{html.escape(t['addon_features_title'])}</h2>
  <div class="grid">{feats}</div>
</section>
{downloads(t)}<section class="trust">
  <h2>{html.escape(t['alone_title'])}</h2>
  <div class="trust-grid two">{alone}</div>
</section>
<section class="doc">
  <h2>{html.escape(t['addon_rules_title'])}</h2>
  <ul>{rules}</ul>
  <h2>{html.escape(t['addon_commands_title'])}</h2>
  <table>{commands}</table>
  <h2>{html.escape(t['addon_install_title'])}</h2>
  <p>{html.escape(t['addon_install'])}</p>
  <div class="ctas"><a class="btn" href="{CURSEFORGE}">{html.escape(t['cf_button'])}</a><a class="btn" href="{DOWNLOAD}">GitHub</a></div>
</section>
<section id="faq" class="faq">
  <h2>{html.escape(t['faq_title'])}</h2>
  {faq}
</section>
</main>
"""
        + footer(t, prefix)
    )


def guide(t, prefix):
    """The guide on bait listings: an article, with its structured data."""
    body = "".join(f"<h2>{html.escape(a)}</h2><p>{html.escape(b)}</p>" for a, b in t["guide"])
    article = json_ld({
        "@context": "https://schema.org",
        "@type": "Article",
        "headline": t["guide_h1"],
        "description": t["guide_description"],
        "inLanguage": t["lang"],
        "mainEntityOfPage": url(t["lang"], "bait-listings.html"),
        "image": SITE + "assets/og.png",
        "author": {"@type": "Person", "name": "Natsume911", "url": "https://github.com/Natsume911"},
        "publisher": {"@type": "Organization", "name": "Azeroth Capital", "url": SITE},
        "about": "World of Warcraft: Forever auction house",
    })
    return (
        head(t, t["guide_title"], prefix, "bait-listings.html", description=t["guide_description"], extra=article)
        + f"""<main class="doc"><h1>{html.escape(t['guide_h1'])}</h1><p class="note">{html.escape(t['guide_description'])}</p>{body}
<div class="ctas"><a class="btn primary" href="{link(t['lang'], t['lang'], 'addon.html')}">{html.escape(t['addon_h1'])}</a></div></main>
"""
        + footer(t, prefix)
    )


PAGES = ["", "addon.html", "bait-listings.html", "privacy.html"]


def sitemap():
    """Every page in every language, each with its alternates."""
    out = ['<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for page in PAGES:
        for lang in DIRS:
            out.append("  <url>")
            out.append(f"    <loc>{url(lang, page)}</loc>")
            for code in DIRS:
                out.append(f'    <xhtml:link rel="alternate" hreflang="{code}" href="{url(code, page)}"/>')
            out.append(f'    <xhtml:link rel="alternate" hreflang="x-default" href="{url(DEFAULT, page)}"/>')
            out.append("  </url>")
    out.append("</urlset>")
    return "\n".join(out) + "\n"


def robots():
    return f"User-agent: *\nAllow: /\n\nSitemap: {SITE}sitemap.xml\n"


def llms(full):
    """llms.txt: a short account of the project for language models, with
    links to its documents in Markdown. `full`: everything on one page."""
    t = T["en"]
    rel = release()
    out = [
        "# Azeroth Capital",
        "",
        "> Azeroth Capital is a free auction house and gold-making tool for World of Warcraft: Forever (the classic-era World of Warcraft that launched in November 2026): an in-game addon, a native macOS app and a small Windows companion. The addon works inside the game's own windows (item tooltips, the profession window, the auction house, the bags) and advises at the moment the player acts: what to do with an item, each recipe's profit, what to buy in complete sets, the right price when selling. The app analyses the market and plans what to craft. Free, no account, no ads; every purchase, post, cancel and craft is the player's own click on the game's button.",
        "",
        f"- Version: {version()}. Game: World of Warcraft: Forever, client 1.60, interface 16001. Languages: English and Italian.",
        "- Platforms: the addon runs in the game on any computer; the app on macOS 14 or later; the companion on Windows 10 and 11.",
        "- Price: free. No paid features, no subscription, no account, no ads. The addon's source is visible (all rights reserved), as Blizzard's add-on policy requires.",
        "- It does not automate: every purchase, post, cancel and craft is the player's click on the game's own button (with the addon's optional panels, one click or key press each), as Blizzard's add-on policy requires. By itself it only does what the game does not restrict: searching and scanning, writing a quantity or a price in the game's boxes, collecting the auction house's mail and taking the plan's reagents from the bank. It never buys anything by itself and has no sniper or fast-buy feature.",
        "- The addon's own panels (a terminal, a Next step card, Auction and Profession panels) are optional and off by default: a click or right-click on the minimap button, or `/ac panels`.",
        "- Data stays on the player's computer. Prices come from the in-game scan, Umbral Market, the Blizzard API with the player's own credentials, or Auctionator's own prices; each house's sales a day are measured by auctionhouse.tk.gg.",
        "- The addon works on its own; the app adds the production plan, sales a day, forecasts and alerts.",
        f"- Download: {SITE}#download (direct links: macOS app {rel['mac'][0]} ; Windows companion {rel['win'][0]} ; addon only {rel['addon'][0]})",
        f"- All versions: {DOWNLOAD}",
        f"- The addon on CurseForge: {CURSEFORGE}",
        f"- Source: {REPO}",
        "",
    ]
    if not full:
        out += [
            "## Site",
            "",
            f"- [Home]({SITE}): what it is, features, questions and answers",
            f"- [The addon]({SITE}addon.html): what it does in game, commands, installation",
            f"- [Guide: bait listings at the auction house]({SITE}bait-listings.html): how they work and how to avoid them",
            f"- [Everything on one page]({SITE}llms-full.txt)",
            "",
            "## Documents",
            "",
            f"- [README]({RAW}/README.md): overview, features, quick start",
            f"- [Addon guide]({RAW}/docs/ADDON.md): every in-game feature, commands, data format",
            f"- [Getting started]({RAW}/docs/GETTING-STARTED.md): first launch, step by step",
            f"- [Changelog]({RAW}/CHANGELOG.md): what changed in each version",
            "",
            "## Optional",
            "",
            f"- [Roadmap]({RAW}/docs/ROADMAP.md)",
            f"- [Security notes]({RAW}/docs/SECURITY.md)",
            f"- [Privacy]({SITE}privacy.html)",
            "",
        ]
        return "\n".join(out)
    out += ["## What the addon does in game", ""]
    out += [f"- **{a}**: {b}" for a, b in t["addon_features"]]
    out += ["", "## What the desktop app adds", ""]
    # The home page's features after its first four (the addon's), less
    # those the addon's own list already has.
    out += [f"- **{a}**: {b}" for _, a, b in t["features"][4:] if a not in {x for x, _ in t["addon_features"]}]
    out += ["", "## The addon on its own, and with the app", ""]
    out += [f"- **{a}**: {b}" for a, b in t["alone"]]
    out += ["", "## How it plays", ""]
    out += [f"- {r}" for r in t["addon_rules"]]
    out += ["", "## Commands", ""]
    out += [f"- `{c}`: {d}" for c, d in t["addon_commands"]]
    out += ["", "## Installation", "", t["addon_install"], "", f"- CurseForge: {CURSEFORGE}", f"- GitHub releases: {DOWNLOAD}", ""]
    out += ["## Questions and answers", ""]
    for q, a in t["faq"]:
        out += [f"### {q}", "", a, ""]
    out += [f"## {t['guide_h1']}", ""]
    for a, b in t["guide"]:
        out += [f"### {a}", "", b, ""]
    out += ["## Not affiliated", "", t["footer_disclaimer"], ""]
    return "\n".join(out)


def main():
    if os.path.isdir(DIST):
        shutil.rmtree(DIST)
    shutil.copytree(os.path.join(HERE, "assets"), os.path.join(DIST, "assets"))
    for lang, t in T.items():
        out = os.path.join(DIST, DIRS[lang])
        prefix = "../" if DIRS[lang] else ""
        os.makedirs(out, exist_ok=True)
        with open(os.path.join(out, "index.html"), "w", encoding="utf-8") as f:
            f.write(index(t, prefix))
        with open(os.path.join(out, "privacy.html"), "w") as f:
            f.write(privacy(t, prefix))
        with open(os.path.join(out, "addon.html"), "w") as f:
            f.write(addon(t, prefix))
        with open(os.path.join(out, "bait-listings.html"), "w") as f:
            f.write(guide(t, prefix))
    for name, text in (("sitemap.xml", sitemap()), ("robots.txt", robots()), ("llms.txt", llms(False)), ("llms-full.txt", llms(True))):
        with open(os.path.join(DIST, name), "w", encoding="utf-8") as f:
            f.write(text)
    # GitHub Pages serves the folder as it is (no Jekyll).
    open(os.path.join(DIST, ".nojekyll"), "w").close()
    print("site built in", DIST)


if __name__ == "__main__":
    main()
