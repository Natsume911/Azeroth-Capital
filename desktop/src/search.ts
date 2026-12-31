// What the search finds besides items and recipes: every section, every tab
// and the Production and Settings tabs, by their names in both languages
// and the words a player would use for them ("flip", "arbitraggio",
// "percorso 1-300", "incantamenti"); and the settings a player looks for.
// Each opens through the same places as the links (nav.ts). As the Mac
// app's SearchIndex in SearchPalette.swift: keep the two lists alike.

import { L, lang as currentLang } from "./i18n";
import { SECTIONS, placeTitle, sectionOf, tabTitle, type Page, type SectionId } from "./nav";
import { store } from "./store";

export type DestinationKind = "section" | "page" | "settings";

export interface Destination {
  key: string;
  kind: DestinationKind;
  /** Its name in Italian and in English: both are searched. */
  name: [string, string];
  /** Other words it is found by, both languages, as one string. */
  words: string;
  /** Where it opens ("Commercio › Occasioni"). */
  where: () => string;
  open: () => void;
}

/** Lower case, no accents, words split on anything else: "Percorso 1-300" → "percorso 1 300". */
export function fold(text: string): string {
  return text
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

const SECTION_NAMES: Record<SectionId, [string, string]> = {
  today: ["Oggi", "Today"],
  market: ["Mercato", "Market"],
  professions: ["Professioni", "Professions"],
  trade: ["Commercio", "Trade"],
  explore: ["Esplorazione", "Explore"],
  wealth: ["Patrimonio", "Wealth"],
};

const SECTION_WORDS: Record<SectionId, string> = {
  today: "cosa fare oggi what to do now prossima mossa next move piano di oggi today's plan giro cycle",
  market: "prezzi prices asta aste auction auctions casa d'aste auction house liquidita liquidity storico history opportunita opportunities",
  professions: "professione profession crafting craft creare creazioni crafts produzione production ricette recipes 1-300 percorso path livellare leveling",
  trade: "commercio trading compravendita flip flipping aste auctions arbitraggio arbitrage servizi services occasioni bargains",
  explore: "esplorare farming farmare farm raccolta gathering mercanti merchants vendors dungeon dungeons mappe maps zone zones",
  wealth: "patrimonio net worth ricchezza capitale capital oro gold inventario inventory profitti profits storico history",
};

const PAGE_NAMES: Record<Exclude<Page, "settings">, [string, string]> = {
  today: ["Oggi", "Today"],
  market: ["Prezzi", "Prices"],
  markets: ["Tra mercati", "Cross-market"],
  demand: ["Domanda", "Demand"],
  crafting: ["Produzione", "Production"],
  trading: ["Occasioni", "Bargains"],
  vendor: ["Sotto il prezzo del mercante", "Under merchant price"],
  services: ["Servizi", "Services"],
  atlas: ["Atlante", "Atlas"],
  maps: ["Mappe", "Maps"],
  dashboard: ["Panoramica", "Overview"],
  portfolio: ["Portafoglio", "Portfolio"],
  accounting: ["Contabilità", "Accounting"],
  character: ["Personaggio", "Character"],
};

const PAGE_WORDS: Record<Exclude<Page, "settings">, string> = {
  today: "piano plan prossima mossa next move",
  market: "mercato market oggetto item oggetti items scheda pagina dell'oggetto item page grafico chart storico history liquidita liquidity previsioni forecast osservati watchlist",
  markets: "arbitraggio arbitrage tra fazioni cross faction cross-faction case houses orda horde alleanza alliance blackwater neutrale neutral goblin confronto compare spostare move goods",
  demand: "domanda per livello demand by level livello level livellamento leveling richiesta",
  crafting: "piano di produzione production plan crafting craft ricette recipes",
  trading: "affari deals flip flipping sconto discount sotto il prezzo below price aste auctions all'asta at auction rivendita resale disincantare disenchant favore favor",
  vendor: "arbitraggio npc affari col mercante vendor flip flipping mercante merchant rivendere al mercante sell to vendor vendere al npc",
  services: "incantamenti incantamento enchanting enchant enchants incantatore enchanter richieste requests clienti customers formule formulas mance tips",
  atlas: "dove farmare where to farm farming farm farmare creature creatures mob mostri dungeon dungeons incursioni raids istanze instances zone zones continenti erbe herbs vene veins minerali mining pesca fishing addestratori trainers",
  maps: "mappa map raccolta gathering nodi nodes erbe herbs minerali ore giro loop percorso route tomtom way mercanti merchants punti points",
  dashboard: "panoramica cruscotto dashboard riepilogo summary eventi events avvisi alerts tempi di ricarica cooldowns andamento trend oro nel tempo gold over time",
  portfolio: "inventario inventory scorte holdings posizioni positions aste in corso auctions personaggi characters valore value liquidazione liquidation",
  accounting: "contabilita registro ledger record profitti profits guadagni earnings vendite sales acquisti purchases fifo csv fatture invoices posta mail risultati results",
  character: "equipaggiamento gear talenti talents statistiche stats migliorie upgrades pezzi pieces ruolo role",
};

/** Production's own tabs (Crafting.tsx), the ones a link opens with `openProduction`. */
const PRODUCTION_TABS: { tab: string; name: [string, string]; words: string }[] = [
  { tab: "path", name: ["Percorso a 300", "Path to 300"], words: "percorso 1-300 path 1-300 1 300 livellare level up leveling salire skill abilita addestratore trainer rango rank" },
  { tab: "planner", name: ["Piano", "Plan"], words: "piano di produzione production plan lista della spesa shopping list cosa creare what to craft" },
  { tab: "stock", name: ["Le tue scorte", "Your stock"], words: "scorte stock materiali materials borse bags banca bank cosa fare dei materiali" },
  { tab: "lab", name: ["Tutte le ricette", "All recipes"], words: "ricette recipes ricette note known recipes profitto profit margine margin" },
  { tab: "recipes", name: ["Ricette da comprare", "Recipes to buy"], words: "ricette da comprare recipes to buy formule formulas schemi patterns plans manuali comprare ricette" },
];

type SettingsTab = "generale" | "gioco" | "strategia" | "dati" | "battlenet" | "notifiche" | "info";

const SETTINGS_TABS: Record<SettingsTab, { name: [string, string]; words: string }> = {
  generale: { name: ["Generale", "General"], words: "" },
  gioco: { name: ["Gioco e addon", "Game & addon"], words: "" },
  strategia: { name: ["Strategia", "Strategy"], words: "" },
  dati: { name: ["Dati", "Data"], words: "" },
  battlenet: { name: ["Battle.net", "Battle.net"], words: "" },
  notifiche: { name: ["Notifiche", "Notifications"], words: "avvisi alerts discord ntfy telefono phone" },
  info: { name: ["Info", "About"], words: "" },
};

/** The settings a player looks for, by the tab that holds each (Settings.tsx); a tab that is one setting (Notifications) is found by the tab. */
const SETTINGS: { tab: SettingsTab; name: [string, string]; words: string }[] = [
  { tab: "generale", name: ["Lingua", "Language"], words: "italiano english inglese language lingua" },
  { tab: "generale", name: ["Aspetto", "Appearance"], words: "tema theme scuro dark chiaro light" },
  { tab: "generale", name: ["Dimensione del testo", "Text size"], words: "testo grande large font carattere accessibilità accessibility" },
  { tab: "generale", name: ["Regione e casa d'aste", "Region and auction house"], words: "regione region reame realm tipo di reame ruleset casa d'aste auction house fazione faction europa europe america" },
  { tab: "generale", name: ["Modalità demo", "Demo mode"], words: "demo prova fittizio fictional" },
  { tab: "gioco", name: ["Cartella del gioco", "Game folder"], words: "cartella folder gioco game wow world of warcraft forever percorso path installazione" },
  { tab: "gioco", name: ["Addon", "Addon"], words: "addon installa install aggiorna update diagnostica diagnostics" },
  { tab: "gioco", name: ["Sincronizzazione automatica", "Automatic sync"], words: "sincronizzazione sync importa dal gioco import from the game salvataggi saves" },
  { tab: "strategia", name: ["Profilo di rischio", "Risk profile"], words: "rischio risk prudente cautious audace bold profilo" },
  { tab: "strategia", name: ["Quanto tempo hai oggi?", "How much time do you have today?"], words: "tempo time minuti minutes poco tempo little time scelta del tempo time choice" },
  { tab: "strategia", name: ["Prezzo di vendita", "Sale price"], words: "vendita selling prezzo price sottoquotare undercut durata delle aste listing duration" },
  { tab: "strategia", name: ["Riserva di oro", "Gold reserve"], words: "riserva reserve oro gold budget creazioni per ricetta crafts per recipe" },
  { tab: "strategia", name: ["Sconto minimo delle occasioni", "Bargains' minimum discount"], words: "sconto discount occasioni bargains soglia threshold" },
  { tab: "strategia", name: ["Taglio e depositi della casa d'aste", "Auction fees"], words: "taglio cut deposito deposit commissioni fees punteggio score" },
  { tab: "dati", name: ["Fonte dei prezzi", "Price source"], words: "fonte source dati data umbral blizzard api tsm tradeskillmaster tk gg auctionhouse" },
  { tab: "dati", name: ["Aggiornamento automatico", "Automatic refresh"], words: "aggiornamento refresh aggiorna intervallo interval" },
  { tab: "dati", name: ["Condividi i miei risultati", "Share my results"], words: "risultati results condivisione condividere sharing share privacy telemetria telemetry cosa viene mandato what is sent cancella delete" },
  { tab: "dati", name: ["Dati locali", "Local data"], words: "database cartella dei dati data folder storico history manutenzione maintenance" },
  { tab: "battlenet", name: ["Chiavi Battle.net", "Battle.net keys"], words: "battlenet battle net blizzard chiavi keys api credenziali credentials account collega link profili profiles" },
  { tab: "info", name: ["Versione e feedback", "Version and feedback"], words: "versione version aggiornamenti updates feedback discord licenza license fonti sources" },
];

const pair = (n: [string, string]) => L(n[0], n[1]);

/** Every destination, built once per language. */
let built: { lang: string; list: Destination[] } | null = null;

export function destinations(): Destination[] {
  const lang = currentLang();
  if (built?.lang === lang) return built.list;
  const list: Destination[] = [];
  for (const s of SECTIONS) {
    list.push({
      key: `section:${s.id}`,
      kind: "section",
      name: SECTION_NAMES[s.id],
      words: SECTION_WORDS[s.id],
      where: () => L("Sezione", "Section"),
      open: () => store.go(store.sectionTab(s.id)),
    });
    // A section with one page is found by the section.
    if (s.tabs.length < 2) continue;
    for (const page of s.tabs) {
      if (page === "settings") continue;
      list.push({
        key: `page:${page}`,
        kind: "page",
        name: PAGE_NAMES[page],
        words: PAGE_WORDS[page],
        where: () => `${s.title()} › ${tabTitle(page)}`,
        open: () => store.go(page),
      });
    }
  }
  // The single pages' own words go with their section.
  for (const s of SECTIONS.filter((x) => x.tabs.length === 1)) {
    const page = s.tabs[0];
    const entry = list.find((d) => d.key === `section:${s.id}`);
    if (entry && page !== "settings") entry.words += " " + PAGE_NAMES[page].join(" ") + " " + PAGE_WORDS[page];
  }
  for (const t of PRODUCTION_TABS) {
    list.push({
      key: `production:${t.tab}`,
      kind: "page",
      name: t.name,
      words: t.words,
      where: () => `${placeTitle("crafting")} › ${pair(t.name)}`,
      open: () => store.openProduction(t.tab),
    });
  }
  list.push({
    key: "section:settings",
    kind: "section",
    name: ["Impostazioni", "Settings"],
    words: "preferenze preferences opzioni options configurazione setup",
    where: () => L("Sezione", "Section"),
    open: () => store.go("settings"),
  });
  for (const [tab, t] of Object.entries(SETTINGS_TABS) as [SettingsTab, { name: [string, string]; words: string }][]) {
    list.push({
      key: `settings-tab:${tab}`,
      kind: "settings",
      name: t.name,
      words: t.words,
      where: () => `${tabTitle("settings")} › ${pair(t.name)}`,
      open: () => store.openSettings(tab),
    });
  }
  for (const e of SETTINGS) {
    list.push({
      key: `setting:${fold(e.name[1])}`,
      kind: "settings",
      name: e.name,
      words: e.words,
      where: () => `${tabTitle("settings")} › ${pair(SETTINGS_TABS[e.tab].name)}`,
      open: () => store.openSettings(e.tab),
    });
  }
  built = { lang, list };
  return list;
}

/** The sections, for the search with nothing typed. */
export function startingPoints(): Destination[] {
  const all = destinations();
  return [...SECTIONS.map((s) => all.find((d) => d.key === `section:${s.id}`)!), all.find((d) => d.key === "section:settings")!];
}

/**
 * How well a destination answers the words typed: every word typed must
 * begin a word of its names or of its other words; a match on the name
 * shown counts most, the name starting with what was typed more still.
 * Zero: no match.
 */
export function score(d: Destination, query: string): number {
  const words = query.split(" ").filter(Boolean);
  if (words.length === 0) return 0;
  const shown = fold(pair(d.name));
  const shownWords = shown.split(" ");
  const names = fold(d.name.join(" ")).split(" ");
  const others = fold(d.words).split(" ");
  let total = 0;
  for (const w of words) {
    if (shownWords.some((x) => x.startsWith(w))) total += 3;
    else if (names.some((x) => x.startsWith(w))) total += 2;
    else if (others.some((x) => x.startsWith(w))) total += 1;
    else return 0;
  }
  if (shown.startsWith(query)) total += 4;
  // A tab before its section for the same words: it is the more precise answer.
  if (d.kind === "page") total += 0.5;
  return total;
}

export function findDestinations(query: string, kind: DestinationKind[], limit: number): Destination[] {
  const q = fold(query);
  if (!q) return [];
  return destinations()
    .filter((d) => kind.includes(d.kind))
    .map((d, i) => ({ d, i, s: score(d, q) }))
    .filter((x) => x.s > 0)
    .sort((a, b) => b.s - a.s || a.i - b.i)
    .slice(0, limit)
    .map((x) => x.d);
}

/** The section a destination belongs to, for its icon. */
export function destinationSection(d: Destination): SectionId | null {
  if (d.key.startsWith("section:")) {
    const id = d.key.slice(8);
    return id === "settings" ? null : (id as SectionId);
  }
  if (d.key.startsWith("page:")) return sectionOf(d.key.slice(5) as Page)?.id ?? null;
  if (d.key.startsWith("production:")) return "professions";
  return null;
}

