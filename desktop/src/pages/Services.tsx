// Enchanting services: the record of the services sold, and the requests
// for enchants the addon heard in chat while listening, with each formula's
// price and the verdict on buying it. Port of the Mac app's ServicesView.

import "./Services.css";
import { Clock, Coins as CoinsIcon, HandCoins, WandSparkles } from "lucide-preact";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, useKept, useLoad } from "../store";
import { NoRows } from "../components/NoRows";
import { engine, type FormulaSourceDto, type ServiceDemandDto, type ServiceLineDto, type ServicesDto } from "../generated/engine";
import { Chip, Coins, EmptyLine, EmptyState, MetricTile, Money, Panel, Select, Table, TileGrid, byNum, byText, type Column } from "../components/ui";

/** The verdict on a formula, in words. */
export function verdictLabel(v: string | null): string {
  switch (v) {
    case "asked_unknown":
      return L("Chiesto e non lo sai fare", "Asked for and you can't make it");
    case "rarely":
      return L("Chiesto poco", "Rarely asked for");
    case "not_enough":
      return L("Ascolto insufficiente", "Not enough listening");
    default:
      return "—";
  }
}

const VERDICT_COLOR: Record<string, string> = {
  asked_unknown: "var(--profit)",
  rarely: "var(--secondary)",
  not_enough: "var(--caution)",
};

/** Whose materials a service used, in words. */
export function matsLabel(m: string): string {
  switch (m) {
    case "client":
      return L("del cliente", "client's");
    case "own":
      return L("tuoi", "yours");
    case "mixed":
      return L("misti", "mixed");
    default:
      return "—";
  }
}

/** The rate a listening hour: «almeno 1,2 (0,8–1,6)», from 30 requests; else the count only. */
function rateText(r: ServiceDemandDto, min: number): string {
  if (r.per_hour === null) return Lf(`da {min} richieste`, `from {min} requests`, { min });
  return Lf(`almeno {per_hour} ({rate_low}–{rate_high})`, `at least {per_hour} ({rate_low}–{rate_high})`, { per_hour: Fmt.number(r.per_hour, 2), rate_low: Fmt.number(r.rate_low, 2), rate_high: Fmt.number(r.rate_high, 2) });
}

/** The formula's price and where: «4g 50s · Mercante (Stranglethorn Vale 27.0, 77.3)». */
function Formula(p: { r: ServiceDemandDto }) {
  const r = p.r;
  if (r.known_by.length > 0) return <span class="caption muted">{L("la sai già fare", "you can make it")}</span>;
  const f: FormulaSourceDto | null = r.formula;
  if (!f) return <span class="caption muted">—</span>;
  const tip = [f.item_name, ...f.sources].filter(Boolean).join("\n");
  return (
    <div class="col sv-formula" title={tip}>
      <span class="num">{f.price !== null ? <Coins copper={f.price} /> : f.source === "favor" ? L("a Favore", "for Favor") : "—"}</span>
      <span class="caption muted sv-cut">{f.place}</span>
    </div>
  );
}

/** The formula's price for sorting: a formula with no price below every price. */
const formulaPrice = (r: ServiceDemandDto) => (r.known_by.length > 0 ? null : (r.formula?.price ?? null));

export function ServicesPage() {
  const [characterId, setCharacterId] = useKept<string | null>("character", null);
  const load = useLoad<ServicesDto>(() => engine.servicesView(market(), characterId), [characterId]);
  const v = load.data;
  if (!v) {
    return (
      <div class="page fill">
        <NoRows of={load} sheet failed={L("Questa pagina non si è caricata.", "This page did not load.")}>
          {null}
        </NoRows>
      </div>
    );
  }
  if (!v.has_data && v.characters.length === 0) {
    return (
      <div class="page fill">
        <EmptyState art="ledger"
          icon={WandSparkles}
          title={L("Ancora nessun servizio né richiesta", "No service or request yet")}
          message={L(
            "L'addon conta le richieste di incantamento mentre sei in città, senza nomi, e registra da solo ogni servizio che fai allo scambio. Il registro si riempie man mano che vendi: poi sincronizza col gioco.",
            "The addon counts the requests for enchants while you are in a city, without names, and logs by itself every service you make at the trade window. The record fills as you sell: then sync with the game.",
          )}
        />
      </div>
    );
  }
  const options = [{ value: "", label: L("Tutti i personaggi", "Every character") }, ...v.characters.map((c) => ({ value: c.id, label: c.name }))];
  return (
    <div class="page sv-page">
      {v.characters.length > 1 && (
        <div class="row">
          <Select value={characterId ?? ""} options={options} onChange={(x) => setCharacterId(x === "" ? null : x)} width={220} title={L("Personaggio", "Character")} />
        </div>
      )}
      <Tiles v={v} />
      <Requests v={v} />
      <Record v={v} />
    </div>
  );
}

function Tiles(p: { v: ServicesDto }) {
  const v = p.v;
  return (
    <div class="sv-tiles">
      <TileGrid>
        <MetricTile
          title={L("Servizi fatti", "Services done")}
          value={Fmt.int(v.services)}
          icon={WandSparkles}
          detail={v.client_share !== null ? Lf(`{client_share} con i materiali del cliente`, `{client_share} with the client's materials`, { client_share: Fmt.ratio(v.client_share) }) : L("ultimi 400 giorni", "last 400 days")}
          help={L(
            "I servizi che l'addon ha registrato allo scambio negli ultimi 400 giorni: il tuo registro, mai il nome dell'altro giocatore.",
            "The services the addon logged at the trade window in the last 400 days: your own record, never the other player's name.",
          )}
        />
        <MetricTile title={L("Ricevuto", "Received")} value={<Coins copper={v.received} />} icon={CoinsIcon} detail={L("ultimi 400 giorni", "last 400 days")} />
        <MetricTile
          title={L("Mancia mediana", "Median tip")}
          value={v.median_tip !== null ? <Money copper={v.median_tip} /> : Lf(`da {min_tip_services} servizi`, `from {min_tip_services} services`, { min_tip_services: v.min_tip_services })}
          icon={HandCoins}
          detail={Lf(`su {tips_counted} servizi con la mancia`, `from {tips_counted} services with a tip`, { tips_counted: v.tips_counted })}
          help={Lf(
            `La mancia è quanto hai ricevuto, con il valore degli oggetti dati come mancia, meno quanto valevano i tuoi materiali. La mediana compare da {min_tip_services} servizi: con meno non dice ancora nulla.`,
            `The tip is what you received, with the value of the items given as a tip, less what your own materials were worth. The median shows from {min_tip_services} services: with fewer it says nothing yet.`,
            { min_tip_services: v.min_tip_services },
          )}
        />
        <MetricTile
          title={L("Ore di ascolto", "Listening hours")}
          value={Fmt.number(v.listen_hours, 1)}
          icon={Clock}
          detail={L("ultimi 30 giorni", "last 30 days")}
          help={L(
            "Il tempo in cui l'addon ha ascoltato la chat in città: il denominatore di ogni frequenza. Le richieste viste sono un minimo, alle ore in cui giochi, mai la domanda del reame.",
            "The time the addon listened to the chat in a city: the denominator of every rate. The requests seen are a floor, at the hours you play, never the realm's demand.",
          )}
        />
      </TileGrid>
    </div>
  );
}

function Requests(p: { v: ServicesDto }) {
  const v = p.v;
  const columns: Column<ServiceDemandDto>[] = [
    {
      key: "name",
      title: L("Incantamento", "Enchant"),
      sort: byText((r) => r.name),
      render: (r) => (
        <span class="sv-cut" title={r.resolved ? r.name : Lf(`{name}: nessun incantamento del catalogo corrisponde da solo`, `{name}: no single enchant of the catalogue matches`, { name: r.name })}>
          {r.name}
        </span>
      ),
    },
    {
      key: "requests",
      title: L("Richieste (30 gg)", "Requests (30 d)"),
      num: true,
      sort: byNum((r) => r.requests),
      render: (r) => <span title={Lf(`{requests_weeks} negli ultimi 400 giorni`, `{requests_weeks} in the last 400 days`, { requests_weeks: r.requests_weeks })}>{Fmt.int(r.requests)}</span>,
      help: L("Richieste viste negli ultimi 30 giorni (tra parentesi, al passaggio, quelle dei 400 giorni).", "Requests seen in the last 30 days (on hover, those of the last 400 days)."),
    },
    {
      key: "rate",
      title: L("Per ora di ascolto", "Per listening hour"),
      num: true,
      sort: byNum((r) => r.per_hour),
      render: (r) => <span class={r.per_hour === null ? "caption muted" : "num"}>{rateText(r, v.min_rate_requests)}</span>,
      help: Lf(
        `Un minimo, con l'intervallo al 95 %: da {min_rate_requests} richieste (con meno, l'incertezza supera il doppio).`,
        `A floor, with its 95% interval: from {min_rate_requests} requests (with fewer the uncertainty is over a factor of two).`,
        { min_rate_requests: v.min_rate_requests },
      ),
    },
    {
      key: "who",
      title: L("Chi lo sa fare", "Who can make it"),
      sort: byText((r) => r.known_by.join(", ")),
      render: (r) => <span class="caption sv-cut">{r.known_by.length ? r.known_by.join(", ") : "—"}</span>,
    },
    {
      key: "formula",
      title: L("Formula", "Formula"),
      num: true,
      sort: byNum(formulaPrice),
      render: (r) => <Formula r={r} />,
      help: L(
        "Il prezzo più basso in oro e dove: all'asta, da un mercante visto dall'addon o del catalogo, dall'istruttore. Al passaggio, ogni fonte.",
        "The lowest gold price and where: at auction, from a merchant the addon saw or the catalogue knows, from the trainer. On hover, every source.",
      ),
    },
    {
      key: "verdict",
      title: L("Verdetto", "Verdict"),
      sort: byText((r) => verdictLabel(r.verdict)),
      render: (r) => (r.verdict ? <span class="sv-verdict"><Chip text={verdictLabel(r.verdict)} color={VERDICT_COLOR[r.verdict]} /></span> : <span class="caption muted">—</span>),
    },
  ];
  return (
    <Panel
      title={L("Richieste viste", "Requests seen")}
      help={Lf(
        `Le richieste di incantamento lette in chat mentre l'addon ascoltava, senza nomi né testo. Verdetto sulla formula: «chiesto e non lo sai fare» da {asked_min} richieste in 30 giorni; «chiesto poco» con {rarely_max} richieste o meno in almeno {rarely_hours} ore di ascolto; altrimenti «ascolto insufficiente». Le richieste non si moltiplicano mai per una mancia: nessun incasso promesso.`,
        `The requests for enchants read in chat while the addon listened, with no names and no text. Verdict on the formula: "asked for and you can't make it" from {asked_min} requests in 30 days; "rarely asked for" with {rarely_max} requests or fewer in at least {rarely_hours} listening hours; otherwise "not enough listening". Requests are never multiplied by a tip: no income is promised.`,
        { asked_min: v.asked_min, rarely_max: v.rarely_max, rarely_hours: v.rarely_hours },
      )}
      trailing={
        <span class="caption muted" title={Lf(`Negli ultimi 400 giorni: {generic_weeks} generiche, {unread_weeks} non lette`, `In the last 400 days: {generic_weeks} generic, {unread_weeks} unread`, { generic_weeks: v.generic_weeks, unread_weeks: v.unread_weeks })}>
          {Lf(`Generiche: {generic} · non lette: {unread}`, `Generic: {generic} · unread: {unread}`, { generic: Fmt.int(v.generic), unread: Fmt.int(v.unread) })}
        </span>
      }
    >
      <Funnel v={v} />
      <div class="sv-table">
        <Table
          rows={v.requests}
          columns={columns}
          rowKey={(r) => r.key}
          empty={<EmptyLine text={L("Nessuna richiesta di un incantamento ancora: l'addon le conta mentre sei in città.", "No request for an enchant yet: the addon counts them while you are in a city.")} />}
        />
      </div>
    </Panel>
  );
}

/** «Richieste 85 → risposte inviate 30 (35 %) → scambi 12 → servizi 10»: the last 30 days; shares from 10 requests. */
function Funnel(p: { v: ServicesDto }) {
  const f = p.v.funnel;
  if (f.requests === 0 && f.prepared === 0 && f.sent === 0) return null;
  const share = (x: number | null) => (x !== null ? ` (${Fmt.ratio(x)})` : "");
  const text = Lf(
    `Richieste {requests} → risposte inviate {sent}{sent_share} → scambi {opened}{opened_share} → servizi {completed}{completed_share}`,
    `Requests {requests} → replies sent {sent}{sent_share} → trades {opened}{opened_share} → services {completed}{completed_share}`,
    { requests: Fmt.int(f.requests), sent: Fmt.int(f.sent), sent_share: share(f.sent_share), opened: Fmt.int(f.opened), opened_share: share(f.opened_share), completed: Fmt.int(f.completed), completed_share: share(f.completed_share) },
  );
  const tip = Lf(
    `Ultimi 30 giorni. Risposte preparate (scritte nella chat, non per forza inviate): {prepared}. Le quote sulle richieste compaiono da {min_funnel_requests} richieste.`,
    `Last 30 days. Replies prepared (written in the chat box, not necessarily sent): {prepared}. The shares of the requests show from {min_funnel_requests} requests.`,
    { prepared: Fmt.int(f.prepared), min_funnel_requests: p.v.min_funnel_requests },
  );
  return (
    <div class="caption sv-funnel" title={tip}>
      {text}
    </div>
  );
}

/** The money received, and «+ oggetti 1g 20s» when items were given as a tip. */
function Received(p: { s: ServiceLineDto }) {
  const s = p.s;
  if (s.items_value === null) return <Coins copper={s.money} />;
  return (
    <span class="sv-nowrap" title={L("Il denaro, più il valore degli oggetti dati come mancia.", "The money, plus the value of the items given as a tip.")}>
      <Coins copper={s.money} />
      <span class="caption muted">
        {" + "}
        {L("oggetti", "items")} <Coins copper={s.items_value} />
      </span>
    </span>
  );
}

function Record(p: { v: ServicesDto }) {
  const v = p.v;
  const columns: Column<ServiceLineDto>[] = [
    { key: "at", title: L("Data", "Date"), sort: byNum((s) => s.at), render: (s) => <span class="sv-nowrap">{Fmt.date(s.at)}</span> },
    {
      key: "enchant",
      title: L("Incantamento", "Enchant"),
      sort: byText((s) => s.enchant),
      render: (s) => (
        <span class="sv-cut" title={v.characters.length > 1 ? `${s.enchant} · ${s.character}` : s.enchant}>
          {s.enchant}
        </span>
      ),
    },
    {
      key: "money",
      title: L("Ricevuto", "Received"),
      num: true,
      sort: byNum((s) => s.money),
      render: (s) => <Received s={s} />,
      help: L(
        "Il denaro ricevuto dal cliente negli scambi del servizio: prima (i materiali, a volte il pagamento) e dopo (il pagamento). Con «+ oggetti», il valore degli oggetti dati come mancia.",
        "The money the client gave in the service's trades: before (the materials, sometimes the payment) and after (the payment). With \"+ items\", the value of the items given as a tip.",
      ),
    },
    {
      key: "value",
      title: L("Valore tuoi materiali", "Value of your materials"),
      num: true,
      sort: byNum((s) => s.own_value),
      render: (s) => <Coins copper={s.own_value} />,
      help: L("Quanto valevano sul mercato, in quel momento, i materiali tuoi usati (0 con quelli del cliente).", "What your own materials used were worth on the market at the time (0 with the client's)."),
    },
    {
      key: "cost",
      title: L("Costo tuoi materiali", "Cost of your materials"),
      num: true,
      sort: byNum((s) => s.own_cost),
      render: (s) => <Coins copper={s.own_cost} />,
      help: L("Quanto li avevi pagati, dagli acquisti registrati dall'addon, quando si sa.", "What you paid for them, from the purchases the addon recorded, when known."),
    },
    {
      key: "tip",
      title: L("Mancia", "Tip"),
      num: true,
      sort: byNum((s) => s.tip),
      render: (s) => (s.tip !== null ? <Money copper={s.tip} signed={s.tip < 0} /> : "—"),
      help: L(
        "Ricevuto, con il valore degli oggetti dati come mancia, meno il valore dei tuoi materiali in quel momento: l'utile al valore di mercato.",
        "Received, with the value of the items given as a tip, less what your own materials were worth at the time: the profit at market value.",
      ),
    },
    {
      key: "profit",
      title: L("Utile al costo", "Profit at cost"),
      num: true,
      sort: byNum((s) => s.profit_at_cost),
      render: (s) => (s.profit_at_cost !== null ? <Money copper={s.profit_at_cost} signed /> : "—"),
      help: L(
        "Ricevuto, con il valore degli oggetti dati come mancia, meno quanto avevi pagato i tuoi materiali, quando si sa.",
        "Received, with the value of the items given as a tip, less what you paid for your own materials, when known.",
      ),
    },
    {
      key: "mats",
      title: L("Materiali", "Materials"),
      sort: byText((s) => matsLabel(s.mats)),
      render: (s) => (s.fixed ? <span title={L("Corretto da te in gioco: i materiali erano del cliente.", "Corrected by you in game: the materials were the client's.")}>{matsLabel(s.mats)} *</span> : matsLabel(s.mats)),
    },
  ];
  const summary = [
    Lf(`Ricevuto {received}`, `Received {received}`, { received: Fmt.coins(v.received) }),
    ...(v.items_services > 0
      ? [
          v.items_services === 1
            ? Lf(`mancia in oggetti {items_value} (1 servizio)`, `tip in items {items_value} (1 service)`, { items_value: Fmt.coins(v.items_value) })
            : Lf(`mancia in oggetti {items_value} ({items_services} servizi)`, `tip in items {items_value} ({items_services} services)`, { items_value: Fmt.coins(v.items_value), items_services: v.items_services }),
        ]
      : []),
    v.profit_at_value !== null
      ? Lf(
          `valore dei tuoi materiali {own_value}, utile {profit_at_value} (su {own_value_services} servizi)`,
          `value of your materials {own_value}, profit {profit_at_value} (over {own_value_services} services)`,
          { own_value: Fmt.coins(v.own_value), profit_at_value: Fmt.signedCoins(v.profit_at_value), own_value_services: v.own_value_services },
        )
      : L("valore dei tuoi materiali non noto", "value of your materials not known"),
    v.profit_at_cost !== null
      ? Lf(
          `costo dei tuoi materiali {own_cost}, utile {profit_at_cost} (su {own_cost_services} servizi)`,
          `cost of your materials {own_cost}, profit {profit_at_cost} (over {own_cost_services} services)`,
          { own_cost: Fmt.coins(v.own_cost), profit_at_cost: Fmt.signedCoins(v.profit_at_cost), own_cost_services: v.own_cost_services },
        )
      : L("costo dei tuoi materiali non noto", "cost of your materials not known"),
  ].join(" · ");
  return (
    <Panel
      title={L("I tuoi servizi", "Your services")}
      help={L(
        "Gli ultimi 20 servizi registrati allo scambio, i più recenti prima. Un servizio riunisce gli scambi con lo stesso giocatore: i materiali nei 20 minuti prima, il pagamento (denaro o un oggetto) nei 10 dopo. Ognuno è anche in Contabilità, come «Servizio», con il denaro ricevuto. Un servizio corretto o tolto in gioco (clic destro nella scheda Servizi del terminale) lo è anche qui alla sincronizzazione. Il riepilogo copre i 400 giorni: l'utile al valore e quello al costo contano solo i servizi dove quel valore o quel costo si sa.",
        "The last 20 services logged at the trade window, newest first. A service gathers the trades with the same player: the materials in the 20 minutes before, the payment (money or an item) in the 10 after. Each is also in Accounting, as \"Service\", with the money received. A service corrected or removed in game (right click in the terminal's Services tab) is so here too at the next sync. The summary covers 400 days: the profit at value and the profit at cost count only the services where that value or cost is known.",
      )}
    >
      {v.services > 0 && <div class="caption muted sv-summary">{summary}</div>}
      <div class="sv-table">
        <Table
          rows={v.recent}
          columns={columns}
          rowKey={(s) => `${s.character}|${s.service_id}`}
          empty={<EmptyLine text={L("Nessun servizio ancora: il registro si riempie man mano che vendi.", "No service yet: the record fills as you sell.")} />}
        />
      </div>
    </Panel>
  );
}
