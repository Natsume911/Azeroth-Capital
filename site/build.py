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
        "win": (DOWNLOAD + "/download/AzerothCapital-Windows-Setup.exe", 0),
        "addon": (DOWNLOAD + "/download/AzerothCapital-addon.zip", 0),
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
            "AzerothCapital-addon.zip": "addon",
        }.get(name)
        if kind:
            found[kind] = (url, round(float(a.get("size") or 0) / 1_048_576))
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
        "nav_download": "Scarica",
        "hero_kicker": "Gratuito · World of Warcraft: Forever · in gioco, su Mac e su Windows",
        "hero_title": "Sai cosa conviene<br>prima di cliccare.",
        "hero_text": "Azeroth Capital mette la risposta dentro le finestre del gioco: cosa fare con un oggetto, quanto rende ogni ricetta, il prezzo giusto quando vendi. L'app gratuita per computer trasforma il tuo mercato in un piano per il tuo personaggio.",
        "cta": "Scarica gratis",
        "cta2": "Come funziona",
        "proof": ["Senza account, senza pubblicità", "Ogni azione è un tuo clic", "I tuoi dati restano sul tuo computer", "In italiano e in inglese"],
        "how_title": "Compra, crea, vendi: un passo chiaro alla volta",
        "how_sub": "L'addon consiglia nel momento in cui agisci, nelle finestre che usi già.",
        "how": [
            ("Compra", "La lista della spesa sta sopra la ricerca della casa d'aste: un clic cerca e scrive la quantità. Mai mezza ricetta, mai oltre il tuo oro."),
            ("Crea", "La finestra di professione mostra il profitto di ogni ricetta e scrive la quantità del piano nella casella del gioco. Il pulsante Crea lo premi tu."),
            ("Vendi", "Metti un oggetto nella finestra di vendita: il prezzo giusto è già scritto, esca saltata, con il netto dopo il taglio. Pubblica lo premi tu."),
        ],
        "new_title": "Novità: i servizi di incantamento",
        "new_sub": "Per chi incanta, e per chi cerca un incantamento. Nell'addon da solo; l'app aggiunge le statistiche.",
        "showcase_title": "L'app per computer: il tuo mercato, pianificato",
        "showcase_sub": "Le stesse pagine su Mac e Windows, in tema chiaro e scuro. Qui sul mercato demo, con oggetti e prezzi inventati.",
        "showcase": [
            ("services", "Novità · Servizi", "Vendi i tuoi incantamenti senza fissare la chat", "Quando qualcuno chiede in Trade, in un sussurro, in /say o /yell un incantamento che sai fare, compare un avviso al centro dello schermo con un suono. La richiesta dice se hai i materiali e il prezzo; «Rispondi» scrive il sussurro e tu premi Invio. Ogni servizio viene registrato, e l'app ti dice quali formule ti chiedono e non sai ancora fare.", ("Avviso a schermo: «Crociato: Nome lo cerca · hai i materiali»", "Nello scambio: cosa ha chiesto, i materiali, e se ti offre meno di quanto valgono i tuoi", "Cerchi un incantamento? Chi lo ha offerto in chat nell'ultima mezz'ora")),
            ("production", "Il piano di oggi", "Cosa fare oggi, entro il tuo oro e il tuo tempo", "Il piano sceglie i craft, le occasioni e le vendite che rendono di più oggi, nella misura che la tua casa d'aste compra davvero e con l'oro che puoi spendere, tenendo da parte una riserva.", ("Ogni riga con il capitale, i giorni per incassare e quanto spesso perde", "Prima la mossa successiva, e dove farla nel gioco", "Inviato all'addon: la stessa lista nelle finestre del gioco")),
            ("market", "Mercato e previsioni", "Prezzi, vendite reali e previsioni verificabili", "Ogni oggetto con il valore di mercato, le vendite al giorno misurate sulla tua casa e una previsione con bande all'80% e al 95%, il modello scelto con un backtest sul tuo storico.", ("Alleanza, Orda e Blackwater a confronto", "Vendite misurate ogni ora, senza chiavi", "L'ultima apertura dei raid disegnata sul grafico")),
            ("path", "Professioni", "Ogni professione fino a 300, ai prezzi della tua asta", "La strada più economica dalla tua abilità a 300: quale ricetta da quale abilità, quanti craft circa, quali ricette e ranghi imparare e dove, e quanto costa una volta rivenduto ciò che hai creato.", ("Craft che bastano 19 volte su 20, non una speranza", "I prezzi dell'istruttore, appena l'addon li ha visti", "Anche in gioco, senza l'app")),
            ("farm", "Il mondo", "Dove farmare, al tuo ritmo", "Le creature, le erbe e le vene del tuo livello, in ordine di quanto vale un'uccisione o un nodo ai prezzi della tua casa d'aste. Mentre farmi, l'addon misura da solo il tuo ritmo: l'oro all'ora viene dalle tue sessioni.", ("Mercanti, bottino e probabilità da un catalogo del mondo", "Le coordinate per TomTom con un clic", "Il tuo bottino confrontato con quello atteso")),
            ("cross", "Tra le case d'aste", "Compra in una casa, vendi in un'altra", "Alleanza, Orda e Blackwater confrontate oggetto per oggetto: lo scambio migliore per l'oro del tuo personaggio, dopo il taglio di ogni casa, con la liquidità e il tempo per vendere.", ("Solo ciò che il tuo personaggio raggiunge", "Profitto dopo tagli e depositi", "Gli stessi scambi nella lista Compra dell'addon")),
        ],
        "features_title": "Tutto il resto, in gioco e nell'app",
        "features": [
            ("stock", "Cosa fare, nel tooltip", "Una riga su ogni oggetto: crealo, vendilo, tienilo o dallo al mercante, e perché. Maiusc per i dettagli."),
            ("shield", "Guardia del venditore", "Esche e prezzi sotto il tuo costo segnalati prima di pubblicare, nella finestra di vendita del gioco o in quella di Auctionator."),
            ("craft", "Il profitto di ogni ricetta", "Il profitto di un craft ai prezzi di oggi, sulla sua riga nella finestra di professione del gioco."),
            ("auction", "Mai mezza ricetta", "I reagenti di un craft arrivano insieme, e solo quando l'oro che hai adesso li paga tutti."),
            ("merchant", "Dal mercante all'asta", "La merce che un mercante vende a meno di quanto rende all'asta, segnata sui pulsanti del mercante."),
            ("spark", "Equipaggiamento da disincantare", "Per chi incanta: l'equipaggiamento in vendita sotto quanto rende in media disincantato; ciò che compri per questo non ti viene mai proposto in vendita."),
            ("bell", "Aste superate e avvisi", "Le aste superate segnate in rosso, ognuna col motivo per ripubblicare o lasciarla; avvisi nell'app, in gioco, su Discord o sul telefono."),
            ("demand", "Domanda per livello", "Dove sono i giocatori, dalle vendite reali: quali materiali serviranno tra due settimane."),
            ("compass", "Luoghi e TomTom", "Istruttori, mercanti, banche e cassette della posta segnati mentre li usi; un clic per la freccia."),
            ("map", "Atlante e mappe", "Ogni zona con le mappe dipinte del gioco, lette dalla tua cartella del gioco, e i tuoi giri di raccolta."),
            ("goal", "Obiettivi", "Una somma d'oro entro una data, o una professione a 300: finanziati a tappe, ogni passo uno che puoi pagare adesso."),
            ("ledger", "Contabilità", "Ogni vendita e acquisto registrato, i tagli pagati, il profitto realizzato e com'è andato ogni consiglio passato."),
        ],
        "alone": [
            ("Con il solo addon", ("Cosa fare con un oggetto, nel suo tooltip", "Il profitto di ogni ricetta nella finestra di professione", "Il prezzo giusto scritto quando vendi, esca saltata", "Il percorso di ogni professione fino a 300, ai prezzi della tua asta", "Le occasioni, e cosa vendere dalle borse", "Dove trovare un oggetto, quanto vale un'uccisione, i posti migliori vicino a te", "Il tuo ritmo di farming, misurato da solo", "Posta d'asta ritirata, aste superate segnate")),
            ("Con l'app gratuita", ("Un piano per il tuo personaggio, entro il tuo oro e il tuo tempo", "Le vendite al giorno misurate sulla tua casa d'aste", "Previsioni con bande oneste, eventi e reset settimanale", "La spesa per set completi con prezzi massimi, inviata al gioco", "Gli scambi tra le tre case d'aste", "Le ricette che conviene comprare e i punti dell'equipaggiamento", "Dove farmare in ogni zona, col tuo oro all'ora", "Contabilità, obiettivi e avvisi «probabilmente venduta»")),
        ],
        "trust": [
            ("Nessun server", "Tutto vive in un database sul tuo computer. Nessun account, nessuna telemetria."),
            ("Segreti nella cassaforte del sistema", "Credenziali Battle.net e indirizzi delle notifiche solo nel Portachiavi di macOS o in Gestione credenziali di Windows."),
            ("Nessun bot", "Ogni acquisto, vendita, annullamento e creazione è un tuo clic sul pulsante del gioco. Senza un tuo clic l'addon si limita a leggere i prezzi, scrivere nelle caselle del gioco, ritirare la posta delle aste e prendere i reagenti dalla banca."),
            ("Gratuito", "Nessuna funzione a pagamento, nessun abbonamento, nessuna pubblicità."),
        ],
        "steps": [
            ("Installa l'app", "Mac o Windows. Scegli regione, ruleset e casa d'aste: i prezzi arrivano subito, senza chiavi."),
            ("Aggiungi l'addon", "Un clic dall'app, o da CurseForge. Se vuoi collega anche Battle.net: arrivano tutti i tuoi personaggi."),
            ("Apri la casa d'aste", "L'addon legge tutti i prezzi in pochi secondi. Poi passa sopra un oggetto, apri la professione e segui il piano."),
        ],
        "dl_items": [
            ("mac", "macOS", "App per Mac", "Apple silicon, macOS 14 o successivo", "Apri il .dmg e trascina l'app in Applicazioni. Al primo avvio macOS chiede conferma: Impostazioni di Sistema → Privacy e sicurezza → Apri comunque (l'app non è ancora autenticata da Apple). L'addon lo installa l'app."),
            ("win", "Windows", "App per Windows", "Windows 10 o 11", "Avvia il programma d'installazione (Windows può chiedere conferma: Ulteriori informazioni → Esegui comunque, il programma non è ancora firmato). Le stesse pagine dell'app per Mac; installa e aggiorna l'addon, resta nell'area di notifica e si aggiorna da sola."),
            ("addon", "Addon", "Solo l'addon", "Per chi non vuole installare altro", "È anche su CurseForge. A mano: copia le cartelle AzerothCapital e AzerothCapital_World in World of Warcraft/_forever_/Interface/AddOns. Funziona da solo: prezzi dalla scansione in gioco."),
        ],
        "addon_intro": "Azeroth Capital è un addon gratuito per World of Warcraft: Forever (client 1.60, interfaccia 16001) che lavora dentro le finestre che conosci già: il tooltip, la finestra di professione, la casa d'aste, il mercante e le borse. Nessuna interfaccia nuova da imparare: aggiunge cosa fare, e perché, dove guardi già, e ogni acquisto, vendita, annullamento e creazione resta un tuo clic sul pulsante del gioco. Funziona da solo; l'app gratuita per macOS e Windows aggiunge un piano fatto per il tuo personaggio e i dati sulle vendite.",
        "footer_world": "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco",
        "privacy_updated": "Ultimo aggiornamento: 13 dicembre 2026",
        "privacy": [
            ("In breve", "Azeroth Capital non ha server, non raccoglie dati personali e non usa telemetria. Tutto ciò che l'app sa resta sul tuo computer."),
            ("Cosa conserva l'app, sul tuo computer", "I prezzi del mercato e il loro storico (30 giorni per impostazione predefinita), i dati dei tuoi personaggi letti dall'addon (oro, borse, banca, posta, aste, professioni, cooldown, sessioni di farming) e dal profilo Battle.net se lo colleghi, e la tua contabilità d'asta. Su Mac il database si trova nel contenitore dell'app, protetto dalla sandbox di macOS; su Windows nella tua cartella utente (%APPDATA%\\AzerothCapital)."),
            ("Credenziali e segreti", "Le credenziali API di Battle.net e gli indirizzi delle notifiche (Discord, ntfy) sono salvati solo nel Portachiavi di macOS o in Gestione credenziali di Windows, mai nel database né nei log. La password Battle.net non viene mai chiesta: il login avviene sul sito di Blizzard."),
            ("Con chi parla l'app", "Solo con questi indirizzi, in HTTPS: oauth.battle.net e le API Blizzard della tua regione (prezzi e profili), umbralmarket.com (prezzi senza chiavi), auctionhouse.tk.gg (vendite e prezzi orari per casa: richieste anonime, con un User-Agent generico e solo la chiave della casa), raw.githubusercontent.com (file pubblici scaricati, senza inviare nulla di tuo: il calendario degli eventi del progetto e i dati del mondo di Efficient Games), github.com e i suoi indirizzi di download (gli aggiornamenti dell'app: l'ultima versione e i suoi file), e discord.com o ntfy.sh solo se configuri le notifiche. Ogni altro indirizzo è bloccato dall'app."),
            ("Dati Blizzard", "Come richiedono i termini dell'API Blizzard, i dati ottenuti dall'API vengono aggiornati o cancellati entro 30 giorni. Lo stesso vale per lo storico di mercato delle fonti della comunità, che deriva dall'API di Blizzard: 30 giorni per impostazione predefinita; i dati orari di auctionhouse.tk.gg sempre 30 giorni."),
            ("L'addon", "L'addon non comunica in rete. Scrive i dati nel file SavedVariables del gioco, sul tuo computer, che l'app legge."),
            ("Cancellare tutto", "Su Mac: rimuovi l'app, la sua cartella nel contenitore (~/Library/Containers/com.natsume911.AzerothCapital) e le voci \"Azeroth Capital\" nel Portachiavi. Su Windows: disinstalla l'app, cancella %APPDATA%\\AzerothCapital e le voci \"Azeroth Capital\" in Gestione credenziali. Poi le cartelle dell'addon."),
            ("Contatti", "Per domande apri una segnalazione sul repository del progetto."),
        ],
        "dl_title": "Scarica",
        "dl_text": "Gratis, senza account.",
        "dl_button": "Scarica",
        "dl_all": "Tutte le versioni, le impronte dei file e il codice sono su GitHub",
        "cf_button": "Su CurseForge",
        "trust_title": "I tuoi dati restano tuoi",
        "steps_title": "Come si inizia",
        "faq_title": "Domande frequenti",
        "alone_title": "L'addon da solo, e cosa aggiunge l'app",
        "faq": [
            ("Che cos'è Azeroth Capital?", "Uno strumento gratuito per la casa d'aste e per fare oro su World of Warcraft: Forever: un addon in gioco e un'app per computer, per macOS e Windows. L'addon lavora dentro le finestre del gioco e consiglia nel momento in cui agisci (comprare, creare, vendere, comprare una ricetta); l'app analizza il mercato e pianifica cosa creare."),
            ("L'addon funziona senza l'app?", "Sì. Da solo legge la casa d'aste quando la apri e tiene una settimana di prezzi per ogni casa: la riga su cosa fare nel tooltip, il profitto di ogni ricetta, il prezzo giusto già scritto quando vendi, le occasioni della tua casa d'aste e il percorso di ogni professione fino a 300 funzionano senza altro. L'app aggiunge ciò che richiede storia e vendite: un piano fatto per il tuo personaggio, le quantità che il mercato compra, le ricette che conviene comprare, le previsioni."),
            ("Dove sono le finestre dell'addon?", "L'addon lavora nelle finestre del gioco, perciò i suoi pannelli sono spenti di base: il terminale (Oggi, Mercato, Produzione, Vendi), il riquadro Prossimo passo, il Pannello asta e il Pannello professione. Clic sul pulsante della minimappa per Prossimo passo, clic destro per il terminale (o /ac); /ac panels, o «Pannelli di Azeroth Capital» nelle opzioni dell'addon, li fa di nuovo aprire da soli."),
            ("Funziona con Auctionator?", "Sì. Riempie le liste della spesa di Auctionator con i set completi del piano, con quantità e prezzi massimi, registra gli acquisti fatti nella sua finestra, mostra la guardia del venditore accanto alla sua scheda di vendita e usa i suoi prezzi quando non ne ha di più recenti. I pulsanti della lista della spesa restano anche sopra la finestra del gioco."),
            ("È un'alternativa a TradeSkillMaster (TSM) su WoW: Forever?", "Copre lo stesso terreno (prezzi, profitto dei craft, liste della spesa, aste) in un altro modo: niente gruppi né operazioni da configurare, nessun account, nessuna interfaccia nuova da imparare (aggiunge alle finestre del gioco), e l'analisi pesante sta nell'app invece che nel gioco."),
            ("Come mi protegge dalle esche alla casa d'aste?", "Quando metti un oggetto nella finestra di vendita del gioco, la guardia scrive lei il prezzo giusto: un rame sotto il primo prezzo a cui c'è in vendita una quantità vera, saltando l'esca. Se un prezzo copia un'esca, la riga sotto il pulsante per pubblicare lo dice con i numeri («Sembra un'esca: solo 1 a 50s, poi 4.200 a 1g») e un clic rimette il prezzo giusto. Avvisa anche quando il mercante paga di più e quando sei sotto il tuo costo."),
            ("Come capisco se una ricetta conviene prima di comprarla?", "Sul tooltip della ricetta: profitto di un craft ai prezzi di oggi, vendite al giorno del prodotto e in quanti craft e giorni si ripaga al suo prezzo. Dice chiaramente quando non rende, quando il prodotto si vende poco e quando la conosci già."),
            ("Quanto costa salire di professione?", "La finestra di professione segna la prossima ricetta del tuo percorso fino a 300 («per salire») e scrive nella casella della quantità i craft del suo tratto. Il Pannello professione, facoltativo (/ac craft), mostra tutto il percorso ed elenca le ricette che danno ancora punti in ordine di costo per punto di abilità ai prezzi di oggi, contando ciò che recuperi dal prodotto."),
            ("Mi aiuta a vendere incantamenti?", "Sì. Quando qualcuno chiede in chat (Trade, sussurri, /say, /yell, in inglese o italiano) un incantamento che sai fare, l'addon ti avvisa al centro dello schermo con un suono e prepara la risposta con il prezzo: la tua tariffa, o i materiali ai prezzi di oggi più la mancia. Tu premi Invio: non manda mai nulla da solo e non invita nessuno. Nello scambio ti ricorda cosa ha chiesto e ti avvisa se ti offre meno di quanto valgono i tuoi materiali. La scheda Servizi del terminale (/ac servizi) e la pagina Servizi dell'app contano le richieste e ti dicono quali formule ti chiedono e non sai fare. Legge solo la tua chat: il tuo layer, la tua città, mentre giochi; nessun nome di altri giocatori viene salvato."),
            ("Mi dice dove farmare?", "Sì. In gioco, tieni premuto Maiusc sul tooltip di un oggetto per sapere dove trovarlo (il mercante più economico della tua fazione, dove cade e quanto spesso); il tooltip di una creatura dice quanto vale un'uccisione ai prezzi della tua casa d'aste, e /ac farm elenca i posti migliori per il tuo livello lì vicino, con TomTom. Mentre farmi, l'addon misura il tuo ritmo: l'oro all'ora viene dalle tue sessioni, non da una stima. Nell'app, l'Atlante mette in ordine ogni luogo del tuo livello."),
            ("Automatizza la casa d'aste? È permesso?", "No. Ogni acquisto, vendita, annullamento e creazione è un tuo clic sul pulsante del gioco (con i pannelli facoltativi, un tuo clic o tasto sul loro), un'azione per volta, come chiedono le regole di Blizzard sugli addon. Senza un tuo clic l'addon fa soltanto ciò che il gioco non limita: cerca e scansiona, scrive una quantità o un prezzo nelle caselle del gioco, ritira la posta della casa d'aste e prende dalla banca i reagenti del piano. Non compra mai nulla da solo, né all'asta né dal mercante. Non c'è acquisto rapido né sniper. L'addon è gratuito e con codice visibile."),
            ("È davvero gratuito?", "Sì. Nessuna funzione a pagamento, nessun abbonamento, nessuna pubblicità."),
            ("Rispetta i termini di Blizzard?", "L'app usa l'API ufficiale con le tue credenziali personali e conserva i dati per al massimo 30 giorni. L'addon è gratuito, con codice visibile, e ogni acquisto, vendita, annullamento e creazione è un tuo clic."),
            ("Funziona su Windows?", "Sì. L'app per Windows ha le stesse pagine dell'app per Mac, dallo stesso motore: installa e aggiorna l'addon, resta nell'area di notifica, può partire con Windows e si aggiorna da sola. Windows 10 e 11."),
            ("E su iPhone?", "Per ora no: il lavoro va all'addon e alle app per Mac e Windows."),
            ("Da dove arrivano i prezzi?", "Dalla scansione in gioco della casa d'aste in cui sei, da Umbral Market (prezzi orari aggregati, volumi da TradeSkillMaster), dall'API di Blizzard con le tue credenziali, o dai prezzi che Auctionator ha già. Le vendite al giorno della tua casa sono misurate da auctionhouse.tk.gg, senza chiavi. Dove si trovano le cose (mercanti, bottino) viene dai dati del mondo di Efficient Games (CC BY 4.0)."),
            ("Dove si scarica?", "Da questo sito, alla sezione Scarica: l'app per macOS (.dmg), l'app per Windows (programma d'installazione) o il solo addon (.zip, anche su CurseForge). Le app installano l'addon da sole."),
        ],
        "addon_title": "L'addon Azeroth Capital per WoW: Forever",
        "addon_h1": "Addon per la casa d'aste di WoW: Forever",
        "addon_description": "Addon gratuito per WoW: Forever nelle finestre del gioco: cosa fare nel tooltip, il profitto di ogni ricetta, la lista della spesa e il prezzo giusto all'asta.",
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
            ("Richieste di incantamento", "Per chi incanta: quando qualcuno chiede in chat un incantamento che sai fare, compare un avviso al centro dello schermo con un suono, e il riquadro (o la scheda Servizi del terminale, /ac servizi) mostra chi lo chiede, se hai i materiali e il prezzo, con «Rispondi» che scrive il sussurro: lo mandi tu. Nello scambio una riga ti ricorda cosa ha chiesto e ti avvisa se ti offre meno di quanto valgono i tuoi materiali. Ogni servizio viene registrato senza nomi. Chi cerca un incantamento vede quanto costano i materiali e chi lo ha offerto in chat."),
            ("Dove trovarlo", "Tieni premuto Maiusc sul tooltip di un oggetto: il mercante più economico della tua fazione col prezzo (e se la merce è limitata), e dove cade, con la probabilità quando si sono viste abbastanza uccisioni, altrimenti quante volte è stato visto cadere."),
            ("Quanto vale un'uccisione, e dove farmare", "Nel mondo aperto il tooltip di una creatura dice quanto vale un'uccisione ai prezzi della tua casa d'aste. /ac farm elenca i posti migliori per il tuo livello nella tua zona e in quelle vicine, ognuno con Portami lì (TomTom o il segnalino della mappa del gioco)."),
            ("Il tuo ritmo di farming, misurato", "Niente da avviare o fermare: una sessione comincia con la prima uccisione, il primo bottino o la prima raccolta e finisce dopo 10 minuti senza. Si chiude con una riga in chat (tempo, uccisioni, bottino ai prezzi di oggi, oro all'ora), e /ac farm mostra il tuo ritmo accanto a ogni posto."),
            ("Dal mercante", "La merce che all'asta rende più di quanto costa ha un'etichetta sul suo pulsante (+42s all'asta) e una riga nel tooltip, dopo il taglio e i depositi. La compri tu, col tuo clic."),
            ("Equipaggiamento da disincantare", "Per chi incanta, l'equipaggiamento in vendita sotto quanto rende in media disincantato entra tra le occasioni; ciò che compri per questo non ti viene mai proposto in vendita."),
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
            ("/ac farm", "i posti migliori dove farmare per il tuo livello lì vicino, col tuo ritmo"),
            ("/ac guard", "guardia del venditore e prezzo scritto sì/no"),
            ("/ac hud", "riquadro Prossimo passo sì/no (anche: clic sul pulsante della minimappa)"),
            ("/ac options", "la pagina delle opzioni, con ogni interruttore e cosa fa"),
            ("/ac selftest", "controlla le funzioni del gioco che l'addon usa e quali agganci alle finestre del gioco sono attivi"),
            ("/ac help", "tutti i comandi"),
        ],
        "addon_install_title": "Installazione",
        "addon_install": "Da CurseForge: la pagina del progetto Azeroth Capital, con tutte le versioni. Dall'app: Impostazioni → World of Warcraft → Installa l'addon. A mano: scarica lo zip dell'addon dalla pagina delle versioni e copia le cartelle AzerothCapital e AzerothCapital_World in World of Warcraft/_forever_/Interface/AddOns. Dopo un aggiornamento che aggiunge file, chiudi e riapri il gioco.",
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
        "nav_download": "Download",
        "hero_kicker": "Free · World of Warcraft: Forever · in game, on Mac and on Windows",
        "hero_title": "Know what pays<br>before you click.",
        "hero_text": "Azeroth Capital puts the answer inside the game's own windows: what to do with an item, what each recipe earns, the right price when you sell. The free desktop app turns your market into a plan for your character.",
        "cta": "Download free",
        "cta2": "How it works",
        "proof": ["No account, no ads", "Every action is your click", "Your data stays on your computer", "In English and Italian"],
        "how_title": "Buy, craft, sell: one clear step at a time",
        "how_sub": "The addon advises at the moment you act, in the windows you already use.",
        "how": [
            ("Buy", "The shopping list sits over the auction house's search: one click searches and writes the quantity. Never half a recipe, never past your gold."),
            ("Craft", "The profession window shows each recipe's profit and writes the plan's quantity in the game's own box. You press Create."),
            ("Sell", "Put an item in the sell window: the right price is already written, bait skipped, with the net after the cut. You press Post."),
        ],
        "new_title": "New: enchanting services",
        "new_sub": "For enchanters, and for anyone looking for an enchant. In the addon on its own; the app adds the statistics.",
        "showcase_title": "The desktop app: your market, planned",
        "showcase_sub": "The same pages on Mac and Windows, in light and dark. Shown on the demo market, with made-up items and prices.",
        "showcase": [
            ("services", "New · Services", "Sell your enchants without staring at the chat", "When someone asks in Trade, a whisper, /say or /yell for an enchant you can make, an alert appears in the middle of your screen with a sound. The request tells you whether you hold the materials and the price; Reply writes the whisper and you press Enter. Every service is logged, and the app tells you which formulas people ask for that you can't make yet.", ("On-screen alert: \"Crusader: Name is looking for it · you have the mats\"", "At the trade: what they asked, the materials, and a warning when the gold is below your materials' value", "Looking for an enchant? The enchanters who offered it in chat in the last half hour")),
            ("production", "Today's plan", "What to do today, within your gold and time", "The plan picks the crafts, bargains and sales that earn the most today, sized to what your house really buys and to the gold you can spend, with a reserve kept aside.", ("Every line with its capital, days to cash and how often it loses", "The next move first, and where in the game to do it", "Sent to the addon: the same list in the game's own windows")),
            ("market", "Market and forecasts", "Prices, real sales and forecasts you can check", "Every item with its market value, the sales a day measured on your own house and a forecast with 80% and 95% bands, the model chosen by backtesting on your history.", ("Alliance, Horde and Blackwater side by side", "Sales measured every hour, no keys needed", "The last raid opening drawn on the chart")),
            ("path", "Professions", "Any profession to 300, at your house's prices", "The cheapest path from your skill to 300: which recipe from which skill, about how many crafts, which recipes and ranks to learn and where, and what it costs once you sell back what you made.", ("Enough crafts 19 times in 20, not a hopeful guess", "Trainers' own prices once the addon has seen them", "In game without the app, too")),
            ("farm", "World", "Where to farm, at your own pace", "The creatures, herbs and veins of your level, ranked by what a kill or a node is worth at your auction house's prices. While you farm, the addon measures your pace by itself: gold an hour comes from your own sessions.", ("Merchants, drops and chances from a world catalogue", "Coordinates for TomTom in one click", "Your loot compared with the expected")),
            ("cross", "Between houses", "Buy at one house, sell at another", "Alliance, Horde and Blackwater compared item by item: the best trade for your character's gold, after each house's cut, with the liquidity and the time it takes to sell.", ("Only what your character can reach", "Profit after cuts and deposits", "The same trades on the addon's Buy list")),
        ],
        "features_title": "Everything else, in the game and in the app",
        "features": [
            ("stock", "What to do, in the tooltip", "One line on every item: craft it, sell it, keep it or vendor it, and why. Hold Shift for the details."),
            ("shield", "Seller's guard", "Bait listings and prices under your cost caught before you post, in the game's sell window or Auctionator's."),
            ("craft", "Profit on every recipe", "Each recipe's profit per craft at today's prices, on its row in the game's profession window."),
            ("auction", "Never half a recipe", "A craft's reagents are offered together, and only when the gold you have now pays for all of them."),
            ("merchant", "Merchant to auction", "Goods a merchant sells for less than they net at auction, labelled on the merchant's own buttons."),
            ("spark", "Gear to disenchant", "For enchanters: gear on sale below what disenchanting it gives on average; what you bought for that is never offered for sale."),
            ("bell", "Undercuts and alerts", "Undercut auctions marked in red, each with why to repost or leave it; alerts in the app, in game, on Discord or on your phone."),
            ("demand", "Demand by level", "Where the players are, from real sales: which materials will be wanted in two weeks."),
            ("compass", "Places and TomTom", "Trainers, merchants, banks and mailboxes noted as you use them; one click for the arrow."),
            ("map", "Atlas and maps", "Every zone with the game's painted maps, read from your own game folder, and your gathering loops on them."),
            ("goal", "Goals", "A gold amount by a date, or a profession at 300: funded in stages, each step one you can pay for now."),
            ("ledger", "Accounting", "Every sale and purchase recorded, the cuts paid, the realised profit, and how past advice turned out."),
        ],
        "alone": [
            ("With the addon alone", ("What to do with an item, in its tooltip", "Each recipe's profit in the profession window", "The right price written when you sell, bait skipped", "Each profession's path to 300 at your house's prices", "Bargains, and what to sell from your bags", "Where to find an item, what a kill is worth, the best spots nearby", "Your farming pace, measured by itself", "Auction mail collected, undercut auctions marked")),
            ("With the free app", ("A plan for your character, within your gold and time", "Sales a day measured on your own auction house", "Forecasts with honest bands, events and the weekly reset", "Shopping in complete sets with price ceilings, sent to the game", "Trades between the three auction houses", "Recipes worth buying and gear upgrade points", "Where to farm in every zone, with your gold an hour", "Accounting, goals and \"probably sold\" alerts")),
        ],
        "trust": [
            ("No servers", "Everything lives in a database on your computer. No account, no telemetry."),
            ("Secrets in your system's vault", "Battle.net credentials and notification addresses only in the macOS Keychain or the Windows Credential Manager."),
            ("No bot", "Every purchase, post, cancel and craft is your click on the game's own button. Without a click of yours the addon only reads prices, writes in the game's boxes, collects the auction mail and takes reagents from the bank."),
            ("Free", "No paid features, no subscription, no ads."),
        ],
        "steps": [
            ("Install the app", "Mac or Windows. Pick your region, ruleset and auction house: prices arrive at once, with no keys."),
            ("Add the addon", "One click from the app, or from CurseForge. Link Battle.net too if you like: all your characters come in."),
            ("Open the auction house", "The addon reads every price in a few seconds. Then hover an item, open your profession and follow the plan."),
        ],
        "dl_items": [
            ("mac", "macOS", "Mac app", "Apple silicon, macOS 14 or later", "Open the .dmg and drag the app into Applications. On first launch macOS asks to confirm: System Settings → Privacy & Security → Open Anyway (the app is not notarized by Apple yet). The app installs the addon for you."),
            ("win", "Windows", "Windows app", "Windows 10 or 11", "Run the installer (Windows may ask to confirm: More info → Run anyway, it is not signed yet). The same pages as the Mac app; it installs and updates the addon, stays in the notification area and updates itself."),
            ("addon", "Addon", "Addon only", "If you want nothing else installed", "It is on CurseForge too. By hand: copy the AzerothCapital and AzerothCapital_World folders into World of Warcraft/_forever_/Interface/AddOns. It works on its own: prices from the in-game scan."),
        ],
        "addon_intro": "Azeroth Capital is a free addon for World of Warcraft: Forever (client 1.60, interface 16001) that works inside the windows you already know: the tooltip, the profession window, the auction house, the merchant and your bags. No new interface to learn: it adds what to do, and why, where you already look, and every purchase, post, cancel and craft stays your click on the game's own button. It works on its own; the free desktop app for macOS and Windows adds a plan made for your character and sales data.",
        "footer_world": "World data: Efficient Games (CC BY 4.0), selected and merged across game builds",
        "privacy_updated": "Last updated: 13 December 2026",
        "privacy": [
            ("In short", "Azeroth Capital has no servers, collects no personal data and uses no telemetry. Everything the app knows stays on your computer."),
            ("What the app keeps, on your computer", "Market prices and their history (30 days by default), your characters' data read by the addon (gold, bags, bank, mail, auctions, professions, cooldowns, farming sessions) and from the Battle.net profile if you link it, and your auction accounting. On a Mac the database lives in the app's container, protected by the macOS sandbox; on Windows in your user folder (%APPDATA%\\AzerothCapital)."),
            ("Credentials and secrets", "Battle.net API credentials and notification addresses (Discord, ntfy) are stored only in the macOS Keychain or the Windows Credential Manager, never in the database or in logs. Your Battle.net password is never asked: you log in on Blizzard's site."),
            ("Who the app talks to", "Only these addresses, over HTTPS: oauth.battle.net and your region's Blizzard APIs (prices and profiles), umbralmarket.com (prices without keys), auctionhouse.tk.gg (sales and hourly prices per house: anonymous requests, with a generic User-Agent and only the house's key), raw.githubusercontent.com (public files downloaded, sending nothing of yours: the project's event calendar and Efficient Games' world data), github.com and its download hosts (the app's own updates: the latest release and its files), and discord.com or ntfy.sh only if you set up notifications. Every other address is blocked by the app."),
            ("Blizzard data", "As the Blizzard API terms require, data obtained from the API is refreshed or deleted within 30 days. The same goes for the market history of the community sources, which derives from Blizzard's API: 30 days by default; auctionhouse.tk.gg's hourly data always 30 days."),
            ("The addon", "The addon never uses the network. It writes its data into the game's SavedVariables file on your computer, which the app reads."),
            ("Deleting everything", "On a Mac: remove the app, its container folder (~/Library/Containers/com.natsume911.AzerothCapital) and the \"Azeroth Capital\" Keychain items. On Windows: uninstall the app, delete %APPDATA%\\AzerothCapital and the \"Azeroth Capital\" entries in the Credential Manager. Then the addon's folders."),
            ("Contact", "For questions, open an issue on the project's repository."),
        ],
        "dl_title": "Download",
        "dl_text": "Free, no account.",
        "dl_button": "Download",
        "dl_all": "All versions, file checksums and the source are on GitHub",
        "cf_button": "On CurseForge",
        "trust_title": "Your data stays yours",
        "steps_title": "Getting started",
        "faq_title": "Frequently asked questions",
        "alone_title": "The addon on its own, and what the app adds",
        "faq": [
            ("What is Azeroth Capital?", "A free auction house and gold-making tool for World of Warcraft: Forever: an in-game addon and a desktop app for macOS and Windows. The addon works inside the game's own windows and advises at the moment you act (buying, crafting, selling, buying a recipe); the app analyses the market and plans what to craft."),
            ("Does the addon work without the desktop app?", "Yes. On its own it reads the auction house when you open it and keeps a week of prices per house: the tooltip's line on what to do, each recipe's profit, the right price written when you sell, the bargains of your house and each profession's path to 300 work with nothing else. The app adds what needs history and sales: a plan made for your character, the quantities the market buys, the recipes worth buying, the forecasts."),
            ("Where are the addon's windows?", "The addon works in the game's own windows, so its panels are off by default: the terminal (Today, Market, Production, Sell), the Next step card, the Auction panel and the Profession panel. Click the minimap button for the Next step card, right-click it for the terminal (or type /ac); /ac panels, or \"Azeroth Capital panels\" in the addon's options, makes them open by themselves again."),
            ("Does it work with Auctionator?", "Yes. It fills Auctionator's shopping lists with the plan's complete sets, with quantities and price ceilings, records the purchases made in its window, shows the seller's guard beside its selling tab and uses its prices when it has none fresher. The shopping list's buttons stay over the game's own window too."),
            ("Is it an alternative to TradeSkillMaster (TSM) on WoW: Forever?", "It covers the same ground (prices, crafting profit, shopping lists, auctions) in another way: no groups or operations to set up, no account, no new interface to learn (it adds to the game's own windows), and the heavy analysis lives in the app instead of the game."),
            ("How does it protect me from bait listings at the auction house?", "When you put an item in the game's sell window, the guard writes the right price itself: one copper under the first price at which a real quantity is on sale, skipping the bait. If a price copies bait, the line under the Post button says so with the numbers (\"This looks like bait: only 1 at 50s, then 4,200 at 1g\") and a click puts the right price back. It also warns when a merchant pays more and when you are under your cost."),
            ("How do I know if a recipe is worth buying before I buy it?", "On the recipe's tooltip: the profit of a craft at today's prices, the product's sales a day, and in how many crafts and days it pays for itself at its price. It says plainly when it does not pay, when the product hardly sells and when you already know it."),
            ("How much does it cost to level a profession?", "The profession window marks the next recipe of your path to 300 (\"to level\") and writes the crafts its stretch takes in the game's quantity box. The optional Profession panel (/ac craft) shows the whole path and lists the recipes that still give skill by the cost of one skill point at today's prices, counting what the product brings back."),
            ("Can it help me sell enchants?", "Yes. When someone asks in chat (Trade, whispers, /say, /yell, in English or Italian) for an enchant you can make, the addon alerts you in the middle of the screen with a sound and prepares the reply with the price: your own fee, or the materials at today's prices plus a tip. You press Enter: it never sends anything by itself and invites no one. At the trade window it reminds you what they asked and warns you when the gold is below what your materials are worth. The terminal's Services tab (/ac servizi) and the app's Services page count the requests and tell you which formulas people ask for that you can't make. It reads only your own chat: your layer, your city, while you play; no other player's name is ever saved."),
            ("Can it tell me where to farm?", "Yes. In game, hold Shift on an item's tooltip for where to find it (the cheapest merchant of your side, where it drops and how often); a creature's tooltip says what a kill is worth at your auction house's prices, and /ac farm lists the best spots for your level nearby, with TomTom. While you farm, the addon measures your own pace, so gold an hour comes from your sessions, not from a guess. In the app, the Atlas ranks every place of your level."),
            ("Does it automate the auction house? Is it allowed?", "No. Every purchase, post, cancel and craft is your click on the game's own button (with the optional panels, your click or key press on theirs), one action each, as Blizzard's add-on rules require. By itself the addon does only what the game does not restrict: it searches and scans, writes a quantity or a price in the game's boxes, collects the auction house's mail and takes the plan's reagents from the bank. It never buys anything by itself, at the auction house or from a merchant. There is no fast buying and no sniper. The addon is free and its source is visible."),
            ("Is it really free?", "Yes. No paid features, no subscription, no ads."),
            ("Does it respect Blizzard's terms?", "The app uses the official API with your personal credentials and keeps its data for at most 30 days. The addon is free, with its source visible, and every purchase, post, cancel and craft is your click."),
            ("Does it run on Windows?", "Yes. The Windows app has the same pages as the Mac app, from the same engine: it installs and updates the addon, stays in the notification area, can start with Windows and updates itself. Windows 10 and 11."),
            ("And on iPhone?", "Not for now: the work goes into the addon and the apps for Mac and Windows."),
            ("Where do prices come from?", "From the in-game scan of the auction house you stand at, from Umbral Market (hourly aggregated prices, volumes from TradeSkillMaster), from the Blizzard API with your own credentials, or from the prices Auctionator already has. Your house's sales a day are measured by auctionhouse.tk.gg, with no keys. Where things are (merchants, drops) comes from Efficient Games' world data (CC BY 4.0)."),
            ("Where do I download it?", "From this site, in the Download section: the macOS app (.dmg), the Windows app (installer) or the addon alone (.zip, also on CurseForge). The apps install the addon for you."),
        ],
        "addon_title": "The Azeroth Capital addon for WoW: Forever",
        "addon_h1": "Auction house addon for WoW: Forever",
        "addon_description": "Free WoW: Forever addon in the game's own windows: what to do in each tooltip, each recipe's profit, the shopping list and the right price at the auction house.",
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
            ("Enchanting requests", "For enchanters: when someone asks in chat for an enchant you can make, an alert appears in the middle of the screen with a sound, and the panel (or the terminal's Services tab, /ac servizi) shows who asks, whether you hold the materials and the price, with Reply writing the whisper: you send it. At the trade window one line reminds you what they asked and warns you when the gold is below your materials' value. Every service is logged without names. Looking for an enchant? See what the materials cost and who offered it in chat."),
            ("Where to find it", "Hold Shift on an item's tooltip: the cheapest merchant of your side with the price (and whether the supply is limited), and where it drops, with its chance when enough kills were seen, else how many times it was seen dropping."),
            ("What a kill is worth, and where to farm", "In the open world a creature's tooltip says what a kill is worth at your auction house's prices. /ac farm lists the best spots for your level in your zone and the nearby ones, each with Take me there (TomTom or the game's map pin)."),
            ("Your farming pace, measured", "Nothing to start or stop: a session begins with the first kill, loot or gathering and ends after 10 minutes without one. It closes with one chat line (time, kills, loot at today's prices, gold an hour), and /ac farm shows your own pace beside each spot."),
            ("At a merchant", "Goods that sell at the auction house for more than they cost get a label on their button (+42s at auction) and one line in their tooltip, after the cut and the deposits. You buy them with your own click."),
            ("Gear to disenchant", "For an enchanter, gear on sale below what disenchanting it gives on average joins the bargains; what you bought for that is never offered for sale."),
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
            ("/ac farm", "the best spots to farm for your level nearby, with your own pace"),
            ("/ac guard", "seller's guard and the written price on/off"),
            ("/ac hud", "Next step card on/off (also: a click on the minimap button)"),
            ("/ac options", "the options page, every switch with what it does"),
            ("/ac selftest", "checks the game functions the addon uses and which hooks into the game's windows attached"),
            ("/ac help", "every command"),
        ],
        "addon_install_title": "Installation",
        "addon_install": "From CurseForge: the Azeroth Capital project page, with every version. From the app: Settings → World of Warcraft → Install the addon. By hand: download the addon's zip from the releases page and copy the AzerothCapital and AzerothCapital_World folders into World of Warcraft/_forever_/Interface/AddOns. After an update that adds files, quit and restart the game.",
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
    "shield": '<path d="M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6l8-3z"/><path d="M9 12l2 2 4-4"/>',
    "spark": '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8L12 3z"/><path d="M19 16l.6 1.6 1.6.6-1.6.6L19 20.4l-.6-1.6-1.6-.6 1.6-.6L19 16z"/>',
    "goal": '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1.2"/>',
    "ledger": '<path d="M6 3h12v18H6z"/><path d="M9 7h6M9 11h6M9 15h4"/>',
    "check": '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
}


SHOTS = {
    "today": ("shot-today-dark.jpg", "shot-today-light.jpg", 2000, 1250),
    "services": ("shot-services-dark.jpg", "shot-services-light.jpg", 2000, 1250),
    "production": ("shot-production-dark.jpg", None, 2000, 1250),
    "market": ("shot-market-dark.jpg", "shot-market-light.jpg", 2000, 1250),
    "path": ("shot-path-dark.jpg", "shot-path-light.jpg", 2000, 1250),
    "farm": ("shot-farm-dark.jpg", None, 2000, 1118),
    "cross": ("shot-cross-dark.jpg", None, 2000, 1250),
}


def picture(prefix, key, alt, lang="en", eager=False):
    """A screenshot, with its light variant for a light system theme; the
    Italian pages show the app in Italian (`-it` beside the file name)."""
    dark, light, w, h = SHOTS[key]
    if lang == "it":
        dark, light = (f.replace(".jpg", "-it.jpg") if f else f for f in (dark, light))
    source = f'<source media="(prefers-color-scheme: light)" srcset="{prefix}assets/{light}">' if light else ""
    load = 'fetchpriority="high"' if eager else 'loading="lazy"'
    return f'<picture>{source}<img src="{prefix}assets/{dark}" alt="{html.escape(alt)}" width="{w}" height="{h}" {load} decoding="async"></picture>'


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
        "screenshot": [SITE + "assets/" + SHOTS[k][0] for k in ("today", "market", "path", "farm")],
        "inLanguage": ["en", "it"],
        "isAccessibleForFree": True,
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
        "author": {"@type": "Person", "name": "Natsume911", "url": "https://github.com/Natsume911"},
        "sameAs": [REPO, CURSEFORGE],
        "featureList": [x[2] for x in t["showcase"]] + [a for _, a, _ in t["features"]],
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
    <a class="btn small primary" href="{'' if page == '' else link(lang, lang)}#download">{t['nav_download']}</a>
  </nav>
</header>
"""


def world_credit(t):
    """The world data's credit line, its source and licence linked."""
    text = html.escape(t["footer_world"])
    text = text.replace("Efficient Games", '<a href="https://efficient.games">Efficient Games</a>', 1)
    return text.replace("CC BY 4.0", '<a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>', 1)


def footer(t, prefix):
    lang = t["lang"]
    return f"""<footer>
  <div class="foot-grid">
    <div>
      <div class="foot-brand"><img src="{prefix}assets/mark.svg" alt="" width="22" height="25"> Azeroth Capital</div>
      <p>{html.escape(t['footer_disclaimer'])}</p>
    </div>
    <nav class="foot-links">
      <a href="{link(lang, lang)}#download">{t['nav_download']}</a>
      <a href="{link(lang, lang, 'addon.html')}">{t['nav_addon']}</a>
      <a href="{link(lang, lang, 'bait-listings.html')}">{t['nav_guide']}</a>
      <a href="{link(lang, lang, 'privacy.html')}">{t['nav_privacy']}</a>
      <a href="{CURSEFORGE}">CurseForge</a>
      <a href="{REPO}">GitHub</a>
      <a href="{REPO}/blob/main/CHANGELOG.md">Changelog</a>
    </nav>
  </div>
  <p class="credits"><a href="https://umbralmarket.com/forever">{html.escape(t['footer_data'])}</a> · <a href="https://auctionhouse.tk.gg">{html.escape(t['footer_tk'])}</a> · {world_credit(t)}</p>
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
        url, size = rel[kind]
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


def checklist(items):
    return "<ul class=\"checks\">" + "".join(f"<li>{icon('check')}<span>{html.escape(x)}</span></li>" for x in items) + "</ul>"


def compare(t):
    """The addon on its own and with the app, as two lists."""
    cols = "".join(f'<div class="col"><h3>{html.escape(a)}</h3>{checklist(items)}</div>' for a, items in t["alone"])
    return f'<div class="compare">{cols}</div>'


def index(t, prefix):
    lang = t["lang"]
    feats = "".join(
        f'<article class="feature"><div class="ficon">{icon(k)}</div><div><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></div></article>' for k, a, b in t["features"]
    )
    how = "".join(f'<li><span class="n">{i + 1}</span><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></li>' for i, (a, b) in enumerate(t["how"]))
    def row(i, key, k, title, text, points):
        return (f'<article class="row{" flip" if i % 2 else ""}"><div class="row-text"><p class="kicker">{html.escape(k)}</p><h3>{html.escape(title)}</h3><p>{html.escape(text)}</p>{checklist(points)}</div>'
                f'<div class="row-shot">{picture(prefix, key, title, lang)}</div></article>')
    news = [x for x in t["showcase"] if x[0] == "services"]
    news_html = "".join(row(0, *x) for x in news)
    rows = "".join(
        f'<article class="row{" flip" if i % 2 else ""}"><div class="row-text"><p class="kicker">{html.escape(k)}</p><h3>{html.escape(title)}</h3><p>{html.escape(text)}</p>{checklist(points)}</div>'
        f'<div class="row-shot">{picture(prefix, key, title, lang)}</div></article>'
        for i, (key, k, title, text, points) in enumerate(x for x in t["showcase"] if x[0] != "services")
    )
    proof = "".join(f"<li>{icon('check')}{html.escape(x)}</li>" for x in t["proof"])
    trust = "".join(f'<div class="trust-item"><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div>' for a, b in t["trust"])
    steps = "".join(f'<li><span class="n">{i + 1}</span><div><h4>{html.escape(a)}</h4><p>{html.escape(b)}</p></div></li>' for i, (a, b) in enumerate(t["steps"]))
    faq = "".join(f"<details><summary>{html.escape(q)}</summary><p>{html.escape(a)}</p></details>" for q, a in t["faq"])
    shot_alt = {"en": "Azeroth Capital for WoW: Forever, the Today page: what to buy, craft and sell", "it": "Azeroth Capital per WoW: Forever, la pagina Oggi: cosa comprare, creare e vendere"}[lang]
    return (
        head(t, t["title"], prefix, "", extra=app_ld(t) + faq_ld(t["faq"]))
        + f"""<main>
<section class="hero">
  <p class="kicker">{html.escape(t['hero_kicker'])}</p>
  <h1>{t['hero_title']}</h1>
  <p class="lead">{html.escape(t['hero_text'])}</p>
  <div class="ctas center"><a class="btn primary big" href="#download">{html.escape(t['cta'])}</a><a class="btn big" href="#how">{html.escape(t['cta2'])}</a></div>
  <ul class="proof">{proof}</ul>
</section>
<section class="hero-shot"><div class="frame">{picture(prefix, "today", shot_alt, lang, eager=True)}</div></section>
{f'<section id="services" class="showcase news"><h2>{html.escape(t["new_title"])}</h2><p class="sub">{html.escape(t["new_sub"])}</p>{news_html}</section>' if news_html else ""}
<section id="how" class="how">
  <h2>{html.escape(t['how_title'])}</h2>
  <p class="sub">{html.escape(t['how_sub'])}</p>
  <ol class="how-grid">{how}</ol>
</section>
<section id="features" class="showcase">
  <h2>{html.escape(t['showcase_title'])}</h2>
  <p class="sub">{html.escape(t['showcase_sub'])}</p>
  {rows}
</section>
<section class="features">
  <h2>{html.escape(t['features_title'])}</h2>
  <div class="grid">{feats}</div>
</section>
<section class="alone">
  <h2>{html.escape(t['alone_title'])}</h2>
  {compare(t)}
  <div class="ctas center"><a class="btn" href="{link(lang, lang, 'addon.html')}">{html.escape(t['addon_h1'])}</a></div>
</section>
<section class="steps">
  <h2>{html.escape(t['steps_title'])}</h2>
  <ol>{steps}</ol>
</section>
{downloads(t)}<section class="trust">
  <h2>{html.escape(t['trust_title'])}</h2>
  <div class="trust-grid">{trust}</div>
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


def addon(t, prefix):
    """The addon's own page: what it does in game, how it plays, commands."""
    feats = "".join(f'<article class="feature"><div><h3>{html.escape(a)}</h3><p>{html.escape(b)}</p></div></article>' for a, b in t["addon_features"])
    rules = "".join(f"<li>{html.escape(r)}</li>" for r in t["addon_rules"])
    commands = "".join(f"<tr><td><code>{html.escape(c)}</code></td><td>{html.escape(d)}</td></tr>" for c, d in t["addon_commands"])
    faq = "".join(f"<details><summary>{html.escape(q)}</summary><p>{html.escape(a)}</p></details>" for q, a in t["faq"])
    return (
        head(t, t["addon_title"], prefix, "addon.html", description=t["addon_description"], extra=app_ld(t) + faq_ld(t["faq"]))
        + f"""<main>
<section class="doc wide">
  <h1>{html.escape(t['addon_h1'])}</h1>
  <p class="lead">{html.escape(t['addon_intro'])}</p>
  <div class="ctas"><a class="btn primary" href="#download">{html.escape(t['cta'])}</a><a class="btn" href="{link(t['lang'], t['lang'], 'bait-listings.html')}">{t['nav_guide']}</a></div>
</section>
<section class="features">
  <h2>{html.escape(t['addon_features_title'])}</h2>
  <div class="grid addon">{feats}</div>
</section>
{downloads(t)}<section class="alone">
  <h2>{html.escape(t['alone_title'])}</h2>
  {compare(t)}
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
        "> Azeroth Capital is a free auction house and gold-making tool for World of Warcraft: Forever (the classic-era World of Warcraft that launched in November 2026): an in-game addon and a desktop app for macOS and Windows. The addon works inside the game's own windows (item tooltips, the profession window, the auction house, the bags) and advises at the moment the player acts: what to do with an item, each recipe's profit, what to buy in complete sets, the right price when selling. The app analyses the market and plans what to craft. Free, no account, no ads; every purchase, post, cancel and craft is the player's own click on the game's button.",
        "",
        f"- Version: {version()}. Game: World of Warcraft: Forever, client 1.60, interface 16001. Languages: English and Italian.",
        "- Platforms: the addon runs in the game on any computer; the app on macOS 14 or later and on Windows 10 and 11.",
        "- Price: free. No paid features, no subscription, no account, no ads. The addon's source is visible (all rights reserved), as Blizzard's add-on policy requires.",
        "- It does not automate: every purchase, post, cancel and craft is the player's click on the game's own button (with the addon's optional panels, one click or key press each), as Blizzard's add-on policy requires. By itself it only does what the game does not restrict: searching and scanning, writing a quantity or a price in the game's boxes, collecting the auction house's mail and taking the plan's reagents from the bank. It never buys anything by itself and has no sniper or fast-buy feature.",
        "- The addon's own panels (a terminal, a Next step card, Auction and Profession panels) are optional and off by default: a click or right-click on the minimap button, or `/ac panels`.",
        "- Data stays on the player's computer. Prices come from the in-game scan, Umbral Market, the Blizzard API with the player's own credentials, or Auctionator's own prices; each house's sales a day are measured by auctionhouse.tk.gg.",
        "- The addon works on its own; the app adds the production plan, sales a day, forecasts and alerts.",
        f"- Download: {SITE}#download (direct links: macOS app {rel['mac'][0]} ; Windows app {rel['win'][0]} ; addon only {rel['addon'][0]})",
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
    out += [f"- **{x[2]}**: {x[3]}" for x in t["showcase"]]
    out += [f"- **{a}**: {b}" for _, a, b in t["features"] if a not in {x for x, _ in t["addon_features"]}]
    out += ["", "## The addon on its own, and with the app", ""]
    out += [f"- **{a}**: " + "; ".join(items) + "." for a, items in t["alone"]]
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
    out += ["## Data", "", t["footer_data"] + ".", t["footer_tk"] + ".", t["footer_world"] + ".", ""]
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
