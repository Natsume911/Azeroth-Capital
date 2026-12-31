// The three auction houses of the character's region and ruleset side by
// side: the best trade it can make now, its gold over the trades that pay,
// every trade with its costs and what it rests on, where to sell what it
// holds, and one item across the houses. Port of the Mac app's MarketsView.

import type { ComponentChildren } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import { ArrowLeftRight, Columns2, Package, Search, TriangleExclamationPoint, X } from "lucide-preact";
import { L, locale, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store, useKept, useLoad, useStore } from "../store";
import { NoRows } from "../components/NoRows";
import { engine, type CrossCategory, type CrossHouse, type CrossHouseItem, type CrossItem, type CrossMarket, type CrossStock, type CrossTrade, type MarketRow } from "../generated/engine";
import { BandFigure, Chip, Coins, EmptyState, HelpTip, ItemIcon, Money, OutcomeFigure, OutcomeWords, Panel, Select, Spinner, Table, Tabs, Toggle, byNum, byText, rangeScale, type Column } from "../components/ui";
import { gameAction } from "./Connect";
import "./Markets.css";

type Tab = "plan" | "trades" | "stock" | "categories" | "compare";

const tradeId = (o: CrossTrade) => `${o.item_id}-${o.buy}-${o.sell}`;

function houseName(h: string): string {
  return h === "alliance" ? L("Alleanza", "Alliance") : h === "horde" ? L("Orda", "Horde") : h === "neutral" ? "Blackwater" : "—";
}

function salesName(s: string): string {
  switch (s) {
    case "measured":
      return L("vendite misurate", "sales measured");
    case "regional":
      return L("media regionale", "regional average");
    case "scaled":
      return L("stima", "estimate");
    default:
      return L("vendite non note", "sales not known");
  }
}

function route(o: CrossTrade): string {
  return o.buy === o.sell ? `${houseName(o.buy)} ↺` : `${houseName(o.buy)} → ${houseName(o.sell)}`;
}

function kindColor(kind: string): string {
  switch (kind) {
    case "immediate_flip":
    case "high_liquidity":
    case "cross_market_arbitrage":
    case "low_competition":
      return "var(--profit)";
    case "speculative":
    case "saturation_risk":
      return "var(--caution)";
    case "capital_trap":
      return "var(--loss)";
    default:
      return "var(--secondary)";
  }
}

function factorName(f: string): string {
  switch (f) {
    case "margin":
      return L("Margine", "Margin");
    case "daily_return":
      return L("Resa al giorno", "Return a day");
    case "liquidity":
      return L("Liquidità", "Liquidity");
    case "confidence":
      return L("Affidabilità dei dati", "Data confidence");
    case "time":
      return L("Tempo di vendita", "Time to sell");
    case "stability":
      return L("Stabilità del prezzo", "Price stability");
    case "room":
      return L("Spazio nel mercato", "Room in the market");
    default:
      return f;
  }
}

const pct100 = (v: number | null) => (v === null || v === undefined ? null : v * 100);

/** The score of a trade, 0 to 100, coloured by how good it is. */
function ScoreBadge(p: { score: number }) {
  const color = p.score >= 75 ? "var(--profit)" : p.score >= 50 ? "var(--gold)" : "var(--secondary)";
  return (
    <span class="num mk-score" style={{ color }}>
      {p.score}
    </span>
  );
}

// ------------------------------------------------------------------- page

export function MarketsPage() {
  const { nav } = useStore();
  const character = nav.craftingCharacter;
  const [tab, setTab] = useKept<Tab>("tab", "plan");
  const [selected, setSelected] = useKept<string | null>("selected", null);
  const [kind, setKind] = useKept("kind", "all");
  const [onlyMine, setOnlyMine] = useKept("mine", true);
  const [itemId, setItemId] = useKept<number | null>("item", null);
  const [query, setQuery] = useKept("query", "");

  const cross = useLoad(() => engine.crossMarket(market(), character), [character], { quiet: true });
  const item = useLoad(() => (itemId === null ? Promise.resolve(null) : engine.crossItem(market(), itemId, character)), [itemId, character], { quiet: true });

  const compare = (id: number) => {
    if (id === itemId) item.reload();
    else setItemId(id);
  };

  // (A comparison on screen stays there when its next reading fails.)
  const d = cross.data;
  if (!d) {
    if (cross.loading && !cross.error) {
      return (
        <div class="page fill">
          <div class="empty">
            <Spinner />
          </div>
        </div>
      );
    }
    if (cross.error !== null)
      return (
        <div class="page fill">
          <NoRows of={cross} sheet>
            {null}
          </NoRows>
        </div>
      );
    return (
      <div class="page fill">
        <EmptyState art="scale"
          icon={ArrowLeftRight}
          title={L("Nessun confronto disponibile", "No comparison available")}
          message={L(
            "Aggiorna i prezzi: il confronto usa le tre case d'aste della stessa regione e dello stesso tipo di reame.",
            "Refresh the prices: the comparison uses the three auction houses of the same region and ruleset.",
          )}
        />
      </div>
    );
  }

  const openCompare = (o: { item_id: number; name: string }) => {
    setQuery(o.name);
    setTab("compare");
    compare(o.item_id);
  };

  let content;
  switch (tab) {
    case "trades":
      content = (
        <Trades
          rows={d.opportunities.filter((o) => (!onlyMine || o.access === "direct") && (kind === "all" || o.kind === kind))}
          selected={selected}
          onSelect={setSelected}
          onCompare={openCompare}
          emptyTitle={L("Nessuna operazione con questi filtri", "No trade with these filters")}
          emptyMessage={L("Togli un filtro, o aggiorna i prezzi delle tre case.", "Remove a filter, or refresh the prices of the three houses.")}
        />
      );
      break;
    case "stock":
      content = <Stock d={d} />;
      break;
    case "categories":
      content = <Categories d={d} />;
      break;
    case "compare":
      content = <Comparison item={itemId === null || item.error ? null : (item.data ?? null)} loading={itemId !== null && item.loading && item.data === undefined} />;
      break;
    default:
      content = (
        <Trades
          rows={d.plan}
          selected={selected}
          onSelect={setSelected}
          onCompare={openCompare}
          emptyTitle={L("Niente da fare ora con il tuo oro", "Nothing to do with your gold now")}
          emptyMessage={L("Il perché è scritto in alto. Guarda Tutte le operazioni per vedere quelli scartati.", "The reason is written above. Look at Every trade to see the ones left out.")}
        />
      );
  }

  let help: ComponentChildren = null;
  if (tab === "stock") {
    help = L(
      "Netto dopo il taglio della casa d'aste e il deposito che ci si aspetta di perdere. Un'altra casa è consigliata solo se rende almeno il 10% in più.",
      "Net after the house's cut and the deposit expected to be lost. Another house is advised only when it brings at least 10% more.",
    );
  } else if (tab === "categories") {
    help = L(
      "Dove costa meno ogni categoria: 1,00× è la casa più economica, 1,20× costa il 20% in più (mediana degli oggetti che si vendono). Sotto: liquidità mediana da 0 a 100 e numero di oggetti.",
      "Where each category costs least: 1.00× is the cheapest house, 1.20× costs 20% more (median of the items that sell). Below: median liquidity from 0 to 100 and number of items.",
    );
  }

  return (
    <div class="page mk-page">
      <BestPanel d={d} onCompare={openCompare} />
      <div class="mk-houses">
        {d.houses.map((h) => (
          <HouseTile key={h.house} h={h} />
        ))}
      </div>
      <div class="mk-bar">
        <Tabs<Tab>
          value={tab}
          onChange={setTab}
          tabs={[
            { value: "plan", label: L("Il tuo oro", "Your gold") },
            { value: "trades", label: L("Tutte le operazioni", "Every trade") },
            { value: "stock", label: L("Vendi ciò che hai", "Sell what you hold") },
            { value: "categories", label: L("Categorie", "Categories") },
            { value: "compare", label: L("Un oggetto", "One item") },
          ]}
          help={help}
          trailing={
            <>
              {tab === "trades" && (
                <div class="mk-filters">
                  <Toggle checked={onlyMine} onChange={setOnlyMine} label={L("Solo quelle che posso fare", "Only those I can make")} />
                  <Select
                    value={kind}
                    onChange={setKind}
                    options={[
                      { value: "all", label: L("Ogni tipo", "Every kind") },
                      { value: "immediate_flip", label: L("Flip immediato", "Immediate flip") },
                      { value: "high_liquidity", label: L("Alta liquidità", "High liquidity") },
                      { value: "cross_market_arbitrage", label: L("Arbitraggio", "Arbitrage") },
                      { value: "low_competition", label: L("Poca concorrenza", "Low competition") },
                      { value: "speculative", label: L("Speculativa", "Speculative") },
                      { value: "saturation_risk", label: L("Mercato saturo", "Saturation risk") },
                      { value: "capital_trap", label: L("Capitale fermo", "Capital trap") },
                      { value: "inaccessible", label: L("Non raggiungibile", "Out of reach") },
                    ]}
                  />
                </div>
              )}
              {tab === "compare" && <ItemSearch query={query} setQuery={setQuery} onPick={openCompare} />}
            </>
          }
        />
      </div>
      <div class={`mk-body ${tab === "compare" || tab === "categories" ? "mk-doc" : ""}`}>{content}</div>
    </div>
  );
}

/** An item by name or number: the market's own search, its matches to pick. */
function ItemSearch(p: { query: string; setQuery: (q: string) => void; onPick: (o: { item_id: number; name: string }) => void }) {
  const [focused, setFocused] = useState(false);
  const [searched, setSearched] = useState("");
  const [matches, setMatches] = useState<MarketRow[]>([]);
  // Typing waits for a pause before searching.
  useEffect(() => {
    const q = p.query.trim();
    if (!q) {
      setSearched("");
      return;
    }
    const t = setTimeout(() => setSearched(q), 250);
    return () => clearTimeout(t);
  }, [p.query]);
  useEffect(() => {
    if (!searched) {
      setMatches([]);
      return;
    }
    let live = true;
    void engine
      .marketTable(market(), searched, "turnover", 8, "", false)
      .then((t) => live && setMatches(t.rows))
      .catch(() => live && setMatches([]));
    return () => {
      live = false;
    };
  }, [searched]);
  const pick = (r: MarketRow) => {
    setFocused(false);
    p.onPick({ item_id: r.item_id, name: r.name });
  };
  return (
    <div class="mk-search">
      <Search size={14} />
      <input
        type="text"
        class="mk-query"
        placeholder={L("Nome o numero dell'oggetto", "Item name or number")}
        value={p.query}
        onFocus={() => setFocused(true)}
        onBlur={() => setTimeout(() => setFocused(false), 150)}
        onInput={(e) => p.setQuery((e.target as HTMLInputElement).value)}
        onKeyDown={(e) => {
          if (e.key !== "Enter") return;
          const t = p.query.trim();
          if (/^\d+$/.test(t) && Number(t) <= 0xffff_ffff) {
            setFocused(false);
            p.onPick({ item_id: Number(t), name: t });
          } else if (matches.length > 0) pick(matches[0]);
        }}
      />
      {focused && matches.length > 0 && (
        <div class="card mk-matches" role="listbox">
          {matches.map((r) => (
            <button key={r.item_id} role="option" onMouseDown={(e) => e.preventDefault()} onClick={() => pick(r)}>
              <ItemIcon icon={r.icon} quality={r.quality} size={20} />
              <span class="grow mk-cell-name" style={{ color: Fmt.qualityColor(r.quality) }}>
                {r.name}
              </span>
              <span class="caption num">#{r.item_id}</span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

// ------------------------------------------------------------- the answer

function who(d: CrossMarket): string {
  if (!d.character) {
    return L("Nessun personaggio importato: ogni casa è guardata come raggiungibile.", "No character imported: every house is looked at as reachable.");
  }
  const alt = d.other_faction_character ? L(" · hai un personaggio dell'altra fazione", " · you have a character of the other faction") : "";
  return `${d.character} · ${houseName(d.home)} · ${Fmt.coins(d.capital)}${alt}`;
}

function HeroFigure(p: { label: string; children: ComponentChildren }) {
  return (
    <div class="mk-hero-fig">
      <div class="mk-fact-label">{p.label}</div>
      <div class="mk-hero-value">{p.children}</div>
    </div>
  );
}

/** The best trade for the character's gold: the item, the way, four figures; the sentence in full as its tooltip. */
function BestPanel(p: { d: CrossMarket; onCompare: (o: CrossTrade) => void }) {
  const d = p.d;
  const o = d.plan[0];
  const missing = d.missing.join(", ");
  return (
    <section class="mk-best" title={d.best}>
      <div class="mk-best-head">
        <div class="mk-best-title">{L("La migliore operazione ora", "The best trade now")}</div>
        <div class="mk-who caption" title={who(d)}>
          {who(d)}
        </div>
      </div>
      {o ? (
        <>
          <div class="mk-hero">
            <div class="mk-hero-name" title={o.name}>
              {o.name}
            </div>
            <Chip text={route(o)} color={kindColor(o.kind)} />
            <div class="grow" />
            <button class="btn" onClick={() => p.onCompare(o)}>
              {L("Confronta le case", "Compare the houses")}
            </button>
          </div>
          <div class="mk-hero-figs">
            <HeroFigure label={L("Quantità", "Quantity")}>{Fmt.int(o.quantity)}</HeroFigure>
            <HeroFigure label={L("Spendi", "You spend")}>
              <Coins copper={o.buy_total} />
            </HeroFigure>
            <HeroFigure label={L("Prezzo l'uno", "Price each")}>
              <Coins copper={o.buy_unit} />
            </HeroFigure>
            <HeroFigure label={L("Profitto", "Profit")}>
              <BandFigure o={o.outcome} fallback={o.net_profit} after={<span class="muted mk-hero-roi">({Fmt.ratio(o.roi)})</span>} />
            </HeroFigure>
            <HeroFigure label={L("Tempo", "Time")}>~{Fmt.days(o.days_to_sell)}</HeroFigure>
          </div>
          <div class="caption mk-hero-route">{o.route}</div>
        </>
      ) : (
        <div class="mk-best-text selectable">{d.best}</div>
      )}
      {d.missing.length > 0 && (
        <div class="mk-missing caution">
          <TriangleExclamationPoint size={13} />
          <span>{Lf("Mancano prezzi recenti per: {missing}. Aggiorna il mercato.", "No recent prices for: {missing}. Refresh the market.", { missing })}</span>
        </div>
      )}
    </section>
  );
}

// ----------------------------------------------------------------- houses

function accessChip(access: string) {
  switch (access) {
    case "direct":
      return <Chip text={L("ci arrivi", "in reach")} color="var(--profit)" />;
    case "with_alt":
      return <Chip text={L("con un alt", "with an alt")} color="var(--caution)" />;
    default:
      return <Chip text={L("fuori portata", "out of reach")} color="var(--secondary)" />;
  }
}

function Fact(p: { label: string; value: ComponentChildren; note?: string }) {
  return (
    <div class="mk-fact">
      <div class="mk-fact-label">{p.label}</div>
      <div class="mk-fact-value num" title={typeof p.value === "string" ? p.value : undefined}>
        {p.value}
      </div>
      {p.note && (
        <div class="mk-fact-note" title={p.note}>
          {p.note}
        </div>
      )}
    </div>
  );
}

/**
 * The factor the region's sales a day are sized by at a faction house, and
 * its size in a word: `vendite regionali × 1,8 (casa grande)`.
 */
function houseSize(factor: number): string {
  const f = Fmt.number(factor, 1);
  if (factor >= 1.2) return Lf("vendite regionali × {n} (casa grande)", "region's sales × {n} (a large house)", { n: f });
  if (factor <= 0.8) return Lf("vendite regionali × {n} (casa piccola)", "region's sales × {n} (a small house)", { n: f });
  return Lf("vendite regionali × {n}", "region's sales × {n}", { n: f });
}

function HouseTile(p: { h: CrossHouse }) {
  const h = p.h;
  const at = Math.floor(Date.now() / 1000) - h.age_secs;
  const moves = h.change_24h !== null || h.change_7d !== null ? `${L("24 h · 7 gg", "24 h · 7 d")}: ${Fmt.percent(pct100(h.change_24h))} · ${Fmt.percent(pct100(h.change_7d))}` : null;
  return (
    <div class="card mk-house">
      <div class="mk-house-head">
        <div class="mk-house-name">{h.name}</div>
        <HelpTip label={L("Altri dati della casa", "More about the house")}>
          {[
            `${L("Offerta", "Supply")}: ${Fmt.days(h.days_of_supply)}`,
            ...(moves ? [moves] : []),
            Lf("Aste: {auctions} su {items} oggetti", "Auctions: {auctions} over {items} items", { auctions: Fmt.int(h.auctions), items: Fmt.int(h.items) }),
            Lf("Dati {confidence}/100 · prezzi di {age}", "Data {confidence}/100 · prices from {age}", { confidence: h.confidence, age: Fmt.age(at) }),
            L("Affidabilità dei dati: freschezza, origine delle vendite, storico, numero di aste.", "Data confidence: freshness, where the sales come from, history, number of auctions."),
          ]}
        </HelpTip>
        <div class="grow" />
        {accessChip(h.access)}
      </div>
      <div class="mk-facts">
        <Fact label={L("In vendita", "Listed")} value={<Coins copper={h.listed_value} />} />
        <Fact label={L("Scambi/giorno", "Sold a day")} value={h.turnover_per_day !== null ? <Coins copper={h.turnover_per_day} /> : "—"} note={salesName(h.sales)} />
        <Fact label={L("Taglio", "Cut")} value={Fmt.percent(h.cut_percent, false, 0)} />
      </div>
      {h.house_factor !== null && (
        <div class="mk-house-size" title={houseSize(h.house_factor)}>
          {houseSize(h.house_factor)}
        </div>
      )}
    </div>
  );
}

// ----------------------------------------------------------------- trades

function Trades(p: { rows: CrossTrade[]; selected: string | null; onSelect: (id: string | null) => void; onCompare: (o: CrossTrade) => void; emptyTitle: string; emptyMessage: string }) {
  if (p.rows.length === 0) {
    return (
      <div class="card mk-fill">
        <EmptyState art="scale" icon={ArrowLeftRight} title={p.emptyTitle} message={p.emptyMessage} />
      </div>
    );
  }
  // The profit's bars on one scale: the trades listed.
  const scale = rangeScale(p.rows.map((o) => o.outcome));
  const columns: Column<CrossTrade>[] = [
    {
      key: "score",
      title: L("Punti", "Score"),
      num: true,
      width: 46,
      sort: byNum((o) => o.score),
      help: L("Punteggio da 0 a 100: margine, resa, liquidità, dati, tempo, stabilità e spazio, pesati come in Impostazioni.", "Score from 0 to 100: margin, return, liquidity, data, time, stability and room, weighted as in Settings."),
      render: (o) => <ScoreBadge score={o.score} />,
    },
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((o) => o.name),
      render: (o) => (
        <span class="mk-cell-name" title={o.name}>
          {o.name}
        </span>
      ),
    },
    { key: "route", title: L("Percorso", "Route"), sort: byText(route), render: (o) => <span class="mk-nowrap">{route(o)}</span> },
    { key: "qty", title: L("Q.tà", "Qty"), num: true, sort: byNum((o) => o.quantity), render: (o) => Fmt.int(o.quantity) },
    { key: "net", title: L("Profitto netto", "Net profit"), num: true, sort: byNum((o) => Fmt.median(o.outcome, o.net_profit)), render: (o) => <OutcomeFigure o={o.outcome} fallback={o.net_profit} loss scale={scale} /> },
    { key: "capital", title: L("Capitale", "Capital"), num: true, sort: byNum((o) => o.capital), render: (o) => <Coins copper={o.capital} /> },
    { key: "roi", title: L("Resa", "Return"), num: true, sort: byNum((o) => o.roi), help: L("Profitto netto sul capitale impegnato.", "Net profit over the capital tied up."), render: (o) => Fmt.ratio(o.roi) },
    { key: "time", title: L("Tempo", "Time"), num: true, sort: byNum((o) => o.days_to_sell), help: L("Giorni stimati per vendere tutto al ritmo del mercato.", "Estimated days to sell it all at the market's pace."), render: (o) => Fmt.days(o.days_to_sell) },
    { key: "kind", title: L("Tipo", "Kind"), sort: byText((o) => o.kind_name), render: (o) => <Chip text={o.kind_name} color={kindColor(o.kind)} /> },
    {
      key: "data",
      title: L("Dati", "Data"),
      num: true,
      sort: byNum((o) => o.confidence),
      help: L("Affidabilità dei dati da 0 a 100: freschezza, origine delle vendite, storico.", "Data confidence from 0 to 100: freshness, where the sales come from, history."),
      render: (o) => o.confidence,
    },
  ];
  const chosen = p.rows.find((o) => tradeId(o) === p.selected);
  return (
    <div class="card mk-fill mk-trades">
      <Table rows={p.rows} columns={columns} rowKey={tradeId} selected={chosen ? p.selected : null} onRow={(o) => p.onSelect(tradeId(o) === p.selected ? null : tradeId(o))} />
      {chosen && <TradeDetail o={chosen} onClose={() => p.onSelect(null)} onCompare={() => p.onCompare(chosen)} />}
    </div>
  );
}

function TradeDetail(p: { o: CrossTrade; onClose: () => void; onCompare: () => void }) {
  const o = p.o;
  return (
    <aside class="mk-detail">
      <div class="mk-detail-head">
        <div class="mk-detail-name">{o.name}</div>
        <button class="btn icon" onClick={p.onClose} title={L("Chiudi", "Close")}>
          <X size={15} />
        </button>
      </div>
      <div class="row" style={{ gap: "6px" }}>
        <Chip text={o.kind_name} color={kindColor(o.kind)} />
        <span class="caption">{route(o)}</span>
      </div>
      <div class="selectable">{o.route}</div>
      <div class="mk-detail-profit">
        <span class="muted">{L("Profitto netto", "Net profit")}</span>
        <OutcomeWords o={o.outcome} fallback={o.net_profit} loss />
      </div>
      {o.lines.map((line, i) => (
        <div key={i} class="muted selectable">
          {line}
        </div>
      ))}
      <div class="mk-divider" />
      <div class="strong">{Lf("Punteggio {score} su 100", "Score {score} of 100", { score: o.score })}</div>
      <div class="mk-reasons">
        {o.reasons.map((r) => (
          <div key={r.factor} class="mk-reason">
            <span class="caption mk-reason-name">{factorName(r.factor)}</span>
            <div class="bar-track mk-reason-bar">
              <div class="bar-fill" style={{ width: `${Math.min(Math.max(r.value, 0), 1) * 100}%` }} />
            </div>
            <span class="num caption mk-reason-points">+{r.points.toFixed(0)}</span>
          </div>
        ))}
      </div>
      {o.access === "with_alt" && (
        <div class="caption">
          {L(
            "Con un secondo personaggio il punteggio è dimezzato: il passaggio a Blackwater può essere comprato da chiunque.",
            "With a second character the score is halved: anyone can buy the hand-off at Blackwater.",
          )}
        </div>
      )}
      <div class="row wrap" style={{ gap: "8px", paddingTop: "4px" }}>
        <button class="btn" onClick={p.onCompare}>
          {L("Confronta le case", "Compare the houses")}
        </button>
        <button class="btn" onClick={() => store.openItem(o.item_id, o.name)}>
          {L("Apri nel mercato", "Open in Market")}
        </button>
      </div>
    </aside>
  );
}

// ------------------------------------------------------------------ stock

function sellAt(l: CrossStock): string {
  if (l.vendor_better) return L("Mercante", "Merchant");
  return l.best_name ? l.best_name : "—";
}

function bestNet(l: CrossStock): number {
  return l.vendor_better ? (l.vendor ?? l.best_net) : l.best_net;
}

function Stock(p: { d: CrossMarket }) {
  const rows = p.d.stock;
  const columns: Column<CrossStock>[] = [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((l) => l.name),
      render: (l) => (
        <span class="mk-cell-name" title={l.name}>
          {l.name}
        </span>
      ),
    },
    { key: "qty", title: L("Q.tà", "Qty"), num: true, sort: byNum((l) => l.quantity), render: (l) => Fmt.int(l.quantity) },
    { key: "at", title: L("Vendi a", "Sell at"), sort: byText(sellAt), render: (l) => <span class="mk-nowrap">{sellAt(l)}</span> },
    { key: "net", title: L("Netto", "Net"), num: true, sort: byNum(bestNet), render: (l) => <Coins copper={bestNet(l)} /> },
    { key: "home", title: L("A casa tua", "At home"), num: true, sort: byNum((l) => l.home_net), render: (l) => <Coins copper={l.home_net} /> },
    { key: "gain", title: L("In più", "Gain"), num: true, sort: byNum((l) => l.gain), render: (l) => <Money copper={l.gain} signed /> },
    {
      key: "line",
      title: L("Consiglio", "Advice"),
      render: (l) => (
        <span class="muted mk-advice" title={l.line}>
          {l.line}
        </span>
      ),
    },
  ];
  return (
    <div class="card mk-fill mk-stock">
      {rows.length === 0 ? (
        <EmptyState art="satchel"
          icon={Package}
          title={L("Niente da vendere in borse, banca e posta", "Nothing to sell in bags, bank and mail")}
          message={L(
            "Qui compare dove conviene vendere ciò che hai: la tua casa, Blackwater o un mercante. Serve l'addon, che legge borse, banca e posta.",
            "Where to sell what you hold appears here: your own house, Blackwater or a merchant. It takes the addon, which reads bags, bank and mail.",
          )}
          action={gameAction()}
          prominent={false}
        />
      ) : (
        <Table rows={rows} columns={columns} rowKey={(l) => l.item_id} />
      )}
    </div>
  );
}

// ------------------------------------------------------------- categories

function categoryNames(d: CrossMarket): string[] {
  const seen = new Map<string, number>();
  for (const h of d.houses) {
    for (const c of h.categories) seen.set(c.category, Math.max(seen.get(c.category) ?? 0, c.items));
  }
  return [...seen.entries()]
    .filter(([, n]) => n >= 3)
    .map(([k]) => k)
    .sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
}

function HeatCell(p: { c: CrossCategory | undefined }) {
  const index = p.c?.price_index ?? null;
  let tint = "var(--well)";
  if (index !== null) {
    tint =
      index <= 1.02
        ? "color-mix(in srgb, var(--profit) 30%, transparent)"
        : index <= 1.1
          ? "color-mix(in srgb, var(--profit) 14%, transparent)"
          : index <= 1.25
            ? "color-mix(in srgb, var(--caution) 20%, transparent)"
            : "color-mix(in srgb, var(--loss) 24%, transparent)";
  }
  const c = p.c;
  return (
    <div class="mk-heat-cell" style={{ background: tint }}>
      <div class="num mk-heat-index">{index !== null ? `${Fmt.number(index, 2)}×` : "—"}</div>
      <div class="mk-heat-note">
        {c ? Lf("liquidità {liquidity} · {items} oggetti", "liquidity {liquidity} · {items} items", { liquidity: c.liquidity, items: c.items }) : L("non in vendita", "not listed")}
      </div>
    </div>
  );
}

function Categories(p: { d: CrossMarket }) {
  const d = p.d;
  const names = categoryNames(d);
  return (
    <div class="card mk-fill mk-scroll mk-categories">
      <table class="mk-heat">
        <thead>
          <tr>
            <th>{L("Categoria", "Category")}</th>
            {d.houses.map((h) => (
              <th key={h.house}>{h.name}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {names.map((name) => (
            <tr key={name}>
              <td class="mk-heat-name">{Fmt.category(name)}</td>
              {d.houses.map((h) => (
                <td key={h.house}>
                  <HeatCell c={h.categories.find((c) => c.category === name)} />
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

// --------------------------------------------------------------- one item

function cost(h: CrossHouseItem, units: number): ComponentChildren {
  const c = h.buy_costs.find((x) => x.units === units);
  if (!c) return L("non così tanti a un prezzo noto", "not that many at a known price");
  return (
    <>
      <Coins copper={c.total} />
      {h.exact_depth ? "" : " ~"}
    </>
  );
}

function metrics(): { id: string; value: (h: CrossHouseItem) => ComponentChildren }[] {
  return [
    { id: L("Prezzo minimo", "Lowest price"), value: (h) => <Coins copper={h.min} /> },
    {
      id: L("Valore di mercato", "Market value"),
      value: (h) => (
        <>
          <Coins copper={h.market} />
          {h.outlier ? " ⚠︎" : ""}
          {/* Far above what buyers paid in the region lately: one seller's ask, not the market. */}
          {h.against_sales !== null && h.against_sales > 3 && (
            <div class="mk-side-note" title={Lf("{times} volte il prezzo pagato di recente nella regione", "{times} times the price paid lately in the region", { times: Fmt.number(h.against_sales, 1) })}>
              {L("è ciò che chiedono, non ciò che pagano", "what they ask, not what they pay")}
            </div>
          )}
        </>
      ),
    },
    { id: L("Mediana del mese", "Month's median"), value: (h) => (h.history_median !== null ? <Coins copper={h.history_median} /> : "—") },
    { id: L("In vendita", "Listed"), value: (h) => Lf("{quantity} in {auctions} aste", "{quantity} in {auctions} auctions", { quantity: Fmt.int(h.quantity), auctions: Fmt.int(h.auctions) }) },
    { id: L("Venduti al giorno", "Sold a day"), value: (h) => `${Fmt.sales(h.sold_per_day)} (${salesName(h.sales)})` },
    { id: L("Quota che si vende", "Sell-through"), value: (h) => (h.sell_through !== null ? Fmt.ratio(h.sell_through) : "—") },
    { id: L("Tempo per vendere tutto", "Time to sell it all"), value: (h) => Fmt.days(h.days_of_supply) },
    { id: L("Netto per unità venduta", "Net per unit sold"), value: (h) => <Coins copper={h.net_unit} /> },
    { id: L("Comprarne 10", "Buying 10"), value: (h) => cost(h, 10) },
    { id: L("Comprarne 50", "Buying 50"), value: (h) => cost(h, 50) },
    { id: L("Variazione 7 giorni", "7-day change"), value: (h) => Fmt.percent(pct100(h.change_7d)) },
    { id: L("Liquidità", "Liquidity"), value: (h) => `${h.liquidity}/100` },
    { id: L("Affidabilità dei dati", "Data confidence"), value: (h) => `${h.confidence}/100` },
  ];
}

function Comparison(p: { item: CrossItem | null; loading: boolean }) {
  const c = p.item;
  if (!c) {
    if (p.loading) {
      return (
        <div class="card mk-fill">
          <div class="empty">
            <Spinner />
          </div>
        </div>
      );
    }
    return (
      <div class="card mk-fill">
        <EmptyState art="lens"
          icon={Columns2}
          title={L("Un oggetto nelle tre case", "One item in the three houses")}
          message={L(
            "Scegli un'operazione e premi «Confronta le case», oppure cerca l'oggetto qui sopra per nome o numero.",
            "Pick a trade and press “Compare the houses”, or search the item above by name or number.",
          )}
        />
      </div>
    );
  }
  const tradeScale = rangeScale(c.opportunities.map((o) => o.outcome));
  return (
    <div class="mk-fill mk-scroll mk-compare">
      <div class="mk-compare-head">
        <div class="mk-compare-name">{c.name}</div>
        <span class="caption">#{c.item_id}</span>
        <div class="grow" />
        <button class="btn" onClick={() => store.openItem(c.item_id, c.name)}>
          {L("Apri nel mercato", "Open in Market")}
        </button>
      </div>
      {c.lines.map((line, i) => (
        <div key={i} class="selectable">
          {line}
        </div>
      ))}
      <Panel title={L("Le case a confronto", "The houses side by side")}>
        <div class="mk-side-wrap">
          <table class="mk-side">
            <thead>
              <tr>
                <th />
                {c.houses.map((h) => (
                  <th key={h.house}>
                    <span class="row" style={{ gap: "6px" }}>
                      <span>{h.name}</span>
                      {h.house === c.buy_at && <Chip text={L("compra", "buy")} color="var(--profit)" />}
                      {h.house === c.sell_at && <Chip text={L("vendi", "sell")} color="var(--gold)" />}
                    </span>
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {metrics().map((m) => (
                <tr key={m.id}>
                  <td class="muted">{m.id}</td>
                  {c.houses.map((h) => (
                    <td key={h.house} class="mk-side-value">
                      {m.value(h)}
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Panel>
      <Panel title={L("Valore di mercato per casa, ultimi 30 giorni (oro)", "Market value by house, last 30 days (gold)")}>
        <SpreadChart key={c.item_id} item={c} />
      </Panel>
      {c.opportunities.length > 0 && (
        <Panel title={L("Gli scambi di questo oggetto", "The trades of this item")}>
          <div class="col" style={{ gap: "8px" }}>
            {c.opportunities.map((o) => (
              <div key={tradeId(o)} class="mk-item-trade">
                <ScoreBadge score={o.score} />
                <span class="mk-item-route">{route(o)}</span>
                <Chip text={o.kind_name} color={kindColor(o.kind)} />
                <div class="grow" />
                <span class="num muted">{Fmt.int(o.quantity)} ×</span>
                <OutcomeFigure o={o.outcome} fallback={o.net_profit} loss scale={tradeScale} />
                <span class="num muted mk-item-days">{Fmt.days(o.days_to_sell)}</span>
              </div>
            ))}
          </div>
        </Panel>
      )}
    </div>
  );
}

// ------------------------------------------------------------------ chart

/** The price axis as the Mac's: a spike above twice the 90th percentile is clipped. */
/** The value axis; third: isolated spikes were left off it. */
function yScale(values: number[]): [number, number, boolean] {
  const finite = values.filter((v) => Number.isFinite(v) && v > 0).sort((a, b) => a - b);
  if (!finite.length) return [0, 1, false];
  const lo = finite[0];
  let hi = finite[finite.length - 1];
  let clipped = false;
  if (finite.length >= 8) {
    const p90 = finite[Math.floor((finite.length - 1) * 0.9)];
    if (hi > p90 * 2) {
      hi = p90 * 1.3;
      clipped = true;
    }
  }
  const pad = Math.max((hi - lo) * 0.08, hi * 0.05, 0.0001);
  return [Math.max(0, lo - pad), hi + pad, clipped];
}

function niceTicks(lo: number, hi: number, count: number): number[] {
  if (!(hi > lo)) return [lo];
  const raw = (hi - lo) / count;
  const mag = Math.pow(10, Math.floor(Math.log10(raw)));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => s >= raw) ?? raw;
  const out: number[] = [];
  for (let v = Math.ceil(lo / step) * step; v <= hi + step * 1e-9; v += step) out.push(v);
  return out;
}

/** A monotone cubic through the points (Swift Charts' `.monotone`). */
function monotonePath(pts: { x: number; y: number }[]): string {
  const n = pts.length;
  if (n === 0) return "";
  const f = (v: number) => v.toFixed(1);
  if (n === 1) return `M${f(pts[0].x)},${f(pts[0].y)}`;
  if (n === 2) return `M${f(pts[0].x)},${f(pts[0].y)}L${f(pts[1].x)},${f(pts[1].y)}`;
  const dx: number[] = [];
  const m: number[] = [];
  for (let i = 0; i < n - 1; i++) {
    dx.push(pts[i + 1].x - pts[i].x);
    m.push((pts[i + 1].y - pts[i].y) / Math.max(1e-9, pts[i + 1].x - pts[i].x));
  }
  const t: number[] = [m[0]];
  for (let i = 1; i < n - 1; i++) {
    if (m[i - 1] * m[i] <= 0) t.push(0);
    else t.push((3 * (dx[i - 1] + dx[i])) / ((2 * dx[i] + dx[i - 1]) / m[i - 1] + (dx[i] + 2 * dx[i - 1]) / m[i]));
  }
  t.push(m[n - 2]);
  let d = `M${f(pts[0].x)},${f(pts[0].y)}`;
  for (let i = 0; i < n - 1; i++) {
    const h = dx[i] / 3;
    d += `C${f(pts[i].x + h)},${f(pts[i].y + t[i] * h)} ${f(pts[i + 1].x - h)},${f(pts[i + 1].y - t[i + 1] * h)} ${f(pts[i + 1].x)},${f(pts[i + 1].y)}`;
  }
  return d;
}

function houseColor(house: string, i: number): string {
  if (house === "alliance") return "var(--mk-alliance)";
  if (house === "horde") return "var(--mk-horde)";
  if (house === "neutral") return "var(--mk-neutral)";
  return ["var(--gold)", "var(--secondary)", "var(--profit)"][i % 3];
}

/** A tick's value with as many decimals as the step between ticks needs. */
function axisNumber(v: number, step: number): string {
  let digits = 0;
  while (digits < 4 && Math.abs(Math.round(step * 10 ** digits) - step * 10 ** digits) > 1e-6 * 10 ** digits) digits++;
  return v.toLocaleString(locale(), { minimumFractionDigits: digits, maximumFractionDigits: digits });
}

function SpreadChart(p: { item: CrossItem }) {
  const ref = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(600);
  const [hover, setHover] = useState<number | null>(null);
  const hasChart = p.item.houses.reduce((n, h) => n + h.history.filter((v) => v > 0).length, 0) >= 2;
  useEffect(() => {
    if (!ref.current) return;
    const ro = new ResizeObserver((e) => setWidth(Math.max(160, Math.floor(e[0].contentRect.width))));
    ro.observe(ref.current);
    return () => ro.disconnect();
  }, [hasChart]);

  const series = p.item.houses.map((h, i) => {
    const n = h.history.length;
    const points: { day: number; value: number }[] = [];
    h.history.forEach((v, j) => {
      if (v > 0) points.push({ day: j - (n - 1), value: v / 10_000 });
    });
    return { house: h.house, name: h.name, color: houseColor(h.house, i), points };
  });
  const all = series.flatMap((s) => s.points);
  if (all.length < 2) {
    return (
      <div ref={ref} class="mk-chart muted">
        {L("Lo storico arriva con i prossimi aggiornamenti.", "The history comes with the next refreshes.")}
      </div>
    );
  }

  const height = 220;
  const pad = { l: 56, r: 14, t: 10, b: 40 };
  const W = Math.max(40, width - pad.l - pad.r);
  const H = height - pad.t - pad.b;
  const [y0, y1, clipped] = yScale(all.map((q) => q.value));
  let x0 = Math.min(...all.map((q) => q.day));
  const x1 = Math.max(0, ...all.map((q) => q.day));
  if (x0 === x1) x0 = x1 - 1;
  const sx = (x: number) => pad.l + ((x - x0) / (x1 - x0)) * W;
  const sy = (y: number) => pad.t + H - ((y - y0) / (y1 - y0)) * H;
  const yTicks = niceTicks(y0, y1, 4).filter((v) => v >= y0 && v <= y1);
  const yStep = yTicks.length > 1 ? yTicks[1] - yTicks[0] : y1 - y0;
  const xTicks = niceTicks(x0, x1, Math.max(2, Math.min(8, Math.floor(W / 70)))).filter((v) => Number.isInteger(v));
  const clip = `mk-clip-${p.item.item_id}`;

  const onMove = (e: MouseEvent) => {
    const rect = (e.currentTarget as SVGElement).getBoundingClientRect();
    const px = e.clientX - rect.left;
    if (px < pad.l - 4 || px > pad.l + W + 4) return setHover(null);
    setHover(Math.round(x0 + ((px - pad.l) / W) * (x1 - x0)));
  };
  const hx = hover === null ? null : Math.min(x1, Math.max(x0, hover));

  return (
    <div ref={ref} class="mk-chart">
      <svg width={width} height={height} onMouseMove={onMove} onMouseLeave={() => setHover(null)} role="img">
        <defs>
          <clipPath id={clip}>
            <rect x={pad.l} y={pad.t - 2} width={W} height={H + 4} />
          </clipPath>
        </defs>
        {yTicks.map((t) => (
          <g key={t}>
            <line x1={pad.l} x2={pad.l + W} y1={sy(t)} y2={sy(t)} stroke="var(--hairline)" />
            <text x={pad.l - 8} y={sy(t) + 4} text-anchor="end" font-size="10.5" fill="var(--secondary)">
              {axisNumber(t, yStep)}
            </text>
          </g>
        ))}
        {xTicks.map((t) => (
          <g key={t}>
            <line x1={sx(t)} x2={sx(t)} y1={pad.t + H} y2={pad.t + H + 4} stroke="var(--hairline)" />
            <text x={sx(t)} y={pad.t + H + 16} text-anchor="middle" font-size="10.5" fill="var(--secondary)">
              {Math.abs(t)}
            </text>
          </g>
        ))}
        <text x={pad.l + W / 2} y={height - 4} text-anchor="middle" font-size="10.5" fill="var(--secondary)">
          {L("giorni fa", "days ago")}
        </text>
        <g clip-path={`url(#${clip})`}>
          {series.map((s) => (
            <path key={s.house} d={monotonePath(s.points.map((q) => ({ x: sx(q.day), y: sy(q.value) })))} fill="none" stroke={s.color} stroke-width={2} stroke-linejoin="round" stroke-linecap="round" />
          ))}
        </g>
        {hx !== null && (
          <g>
            <line x1={sx(hx)} x2={sx(hx)} y1={pad.t} y2={pad.t + H} stroke="var(--tertiary)" />
            {series.map((s) => {
              const q = s.points.find((x) => x.day === hx);
              if (!q || q.value < y0 || q.value > y1) return null;
              return <circle key={s.house} cx={sx(q.day)} cy={sy(q.value)} r={3.2} fill={s.color} />;
            })}
          </g>
        )}
      </svg>
      {hx !== null && (
        <div class="card mk-tip" style={{ left: `${Math.min(width - 190, Math.max(pad.l, sx(hx) + 10))}px` }}>
          <div class="muted">
            {-hx} {L("giorni fa", "days ago")}
          </div>
          {series.map((s) => {
            const q = s.points.find((x) => x.day === hx);
            return (
              <div key={s.house} class="row" style={{ gap: "6px" }}>
                <span class="mk-swatch" style={{ background: s.color }} />
                <span class="grow">{s.name}</span>
                <span class="num">{q ? Fmt.coins(Math.round(q.value * 10_000)) : "—"}</span>
              </div>
            );
          })}
        </div>
      )}
      <div class="row wrap caption" style={{ gap: "14px", marginTop: "2px" }}>
        {series.map((s) => (
          <span key={s.house} class="row" style={{ gap: "5px" }}>
            <span class="mk-legend-line" style={{ borderTopColor: s.color }} />
            {s.name}
          </span>
        ))}
      </div>
      {clipped && (
        <div class="caption muted">
          {L("Picchi isolati fuori scala: un singolo giorno anomalo non schiaccia il grafico.", "Isolated spikes off the scale: one odd day does not flatten the chart.")}
        </div>
      )}
    </div>
  );
}
