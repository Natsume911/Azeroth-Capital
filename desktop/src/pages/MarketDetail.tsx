// The item's detail beside the market table, as the Mac app's ItemDetailView
// (MarketView.swift), in the order of the decision: the verdict first (what
// to do with the units held, else how it sells here), a market reset when the
// whole offer was bought out and listed again far above the usual price (and
// whether anyone buys at it), the price and its chart,
// the reference prices, liquidity, recipes, where to find it (merchants,
// drops, recipes of the world catalogue), holdings, watch and alerts, the
// forecast in one line, the other statistics folded away.

import type { ComponentChildren } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import { BadgeCheck, ExternalLink, Flag, Star, TrendingDown, TrendingUp, TriangleExclamationPoint, X } from "lucide-preact";
import { call } from "../bridge";
import { L, isOne, locale, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad } from "../store";
import { engine, type DisenchantInfo, type EventItemInfo, type GameEventInfo, type ItemDetail, type LastTimePathInfo, type LiquidityInfo, type MarketResetInfo, type MoveInfo, type PriceForecast, type PriceRefInfo } from "../generated/engine";
import { stockDetail, stockLine } from "./DashboardParts";
import { Chip, Coins, Disclosure, HelpTip, ItemIcon, ItemName, Money, MoneyField, NumberField, Panel, Segmented, Spinner } from "../components/ui";
import { TimeChart, type Band, type Rule, type Series } from "../components/charts";
import { WhereToFind } from "./World";
import { WantItem } from "./ZeroGoal";

type Horizon = "24h" | "7d" | "30d";

/** `9 Dec 2026`, as the Mac's `.formatted(date: .abbreviated, time: .omitted)`. */
function shortDate(unix: number): string {
  return new Date(unix * 1000).toLocaleDateString(locale(), { day: "numeric", month: "short", year: "numeric" });
}

/** Time to an event, as DashboardView.countdown. */
export const countdown = Fmt.countdown;

/** Copper on the chart's axis and crosshair, as the coins say it. */
function chartMoney(v: number): string {
  return Fmt.coins(Math.round(v));
}

/**
 * The price axis around the data, with a margin: a flat series still gets a
 * readable axis around its price. An isolated spike is left above the axis
 * instead of flattening every other day: `clipped` tells the caption.
 */
function yScale(values: number[]): { lo: number; hi: number; clipped: boolean } {
  const finite = values.filter((v) => Number.isFinite(v) && v > 0).sort((a, b) => a - b);
  if (!finite.length) return { lo: 0, hi: 1, clipped: false };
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
  return { lo: Math.max(0, lo - pad), hi: hi + pad, clipped };
}

/**
 * The history and the forecast's mean decide the axis; the band may widen it
 * by half at most, and is clipped beyond.
 */
function chartScale(history: number[], means: number[], band: number[]): { lo: number; hi: number; clipped: boolean } {
  const base = yScale([...history, ...means]);
  const span = Math.max(base.hi - base.lo, base.hi * 0.1);
  const finite = band.filter((v) => Number.isFinite(v) && v > 0);
  if (!finite.length) return base;
  const lo = Math.min(...finite);
  const hi = Math.max(...finite);
  const lower = Math.max(0, Math.min(base.lo, Math.max(lo, base.lo - span * 0.5)));
  const upper = Math.max(base.hi, Math.min(hi, base.hi + span * 0.5));
  return { lo: lower, hi: upper, clipped: base.clipped };
}

function modelName(label: string): string {
  switch (label) {
    case "Naive":
      return L("Prezzo fermo", "Naive");
    case "Recent trend (drift)":
      return L("Tendenza recente", "Recent trend (drift)");
    case "Seasonal naive":
      return L("Ritmo ripetuto", "Seasonal naive");
    case "Exponential smoothing":
      return L("Livellamento esponenziale", "Exponential smoothing");
    case "Damped trend (Holt)":
      return L("Tendenza smorzata (Holt)", "Damped trend (Holt)");
    case "Holt-Winters (seasonal)":
      return L("Holt-Winters (stagionale)", "Holt-Winters (seasonal)");
    case "Back toward the week's median":
      return L("Ritorno verso la settimana", "Back toward the week's median");
    default:
      return label;
  }
}

/** What the chosen model says, in plain words. */
function modelMeaning(f: PriceForecast, event: GameEventInfo | undefined): string {
  const last = f.points[f.points.length - 1];
  const end = last?.mean ?? 0;
  const lastSeen = (f.points[0]?.at ?? 0) - f.step_secs;
  let s: string;
  switch (f.model) {
    case "Naive":
    case "Exponential smoothing":
      s = Lf("Nessuna tendenza ha retto sui dati passati: la previsione migliore è che il prezzo resti intorno a {end}. La fascia dice quanto può muoversi.", "No trend held up on the past data: the best forecast is that the price stays around {end}. The band says how far it may move.", { end: Fmt.coins(end) });
      break;
    case "Recent trend (drift)":
      s = Lf("Segue la tendenza delle ultime due settimane, che sui dati passati ha previsto meglio di un prezzo fermo: {expected_change_pct} a fine periodo.", "It follows the trend of the last two weeks, which forecast better than a still price on the past data: {expected_change_pct} by the end of the period.", { expected_change_pct: Fmt.percent(f.expected_change_pct) });
      break;
    case "Damped trend (Holt)":
      s = Lf("Una tendenza che rallenta: {expected_change_pct} a fine periodo.", "A trend that slows down: {expected_change_pct} by the end of the period.", { expected_change_pct: Fmt.percent(f.expected_change_pct) });
      break;
    case "Back toward the week's median":
      s = Lf("Il prezzo tende a tornare verso quello della sua ultima settimana, che sui dati passati ha previsto meglio di un prezzo fermo: circa {end} a fine periodo. Un prezzo sceso sotto la settimana resta così il primo giorno.", "The price tends to go back toward its last week's, which forecast better than a still price on the past data: about {end} by the end of the period. A price that fell below its week stays there the first day.", { end: Fmt.coins(end) });
      break;
    default:
      s = L("Un ritmo che si ripete (ore della sera, giorni di reset): la linea lo segue.", "A rhythm that repeats (evening hours, reset days): the line follows it.");
  }
  if (event && last && event.starts_at > lastSeen && event.starts_at <= last.at) {
    s +=
      " " +
      Lf(
        "Il modello guarda solo i prezzi: non sa che {event} cade in questo periodo.",
        "The model only sees prices: it does not know that {event} falls in this period.",
        // Italian writes the event's name in lower case inside a sentence.
        { event: L(event.title.toLowerCase(), event.title) },
      );
  }
  return s;
}

function Stat(p: { label: string; value: ComponentChildren; help?: string }) {
  return (
    <div class="mv-stat" title={p.help}>
      <div class="mv-stat-label">{p.label}</div>
      <div class="mv-stat-value num">{p.value}</div>
    </div>
  );
}

export function MarketDetail(p: { itemId: number; onClose: () => void }) {
  const id = p.itemId;
  const [horizon, setHorizon] = useState<Horizon>("7d");
  const detail = useLoad(() => engine.itemDetail(market(), id), [id]);
  const refs = useLoad(() => engine.priceReferences(market(), id), [id], { quiet: true });
  const events = useLoad(() => engine.upcomingEvents(market()), [], { quiet: true });
  const lastTime = useLoad(() => engine.lastTimePath(market(), id), [id], { quiet: true });
  // What is typed in the alerts' fields and not saved yet (another item, or
  // alerts saved: the fields start again).
  const [typed, setTyped] = useState<AlertPrices | null>(null);
  const d = detail.data;
  useEffect(() => setTyped(null), [id, d?.alert_below, d?.alert_above]);
  if (!d) {
    return (
      <div class="mv-detail-loading">
        <button class="btn icon mv-close" onClick={p.onClose} title={L("Chiudi", "Close")}>
          <X size={16} />
        </button>
        {detail.loading ? <Spinner /> : null}
      </div>
    );
  }
  const event = (events.data ?? []).find((e) => e.items.some((i) => i.item_id === id));
  const eventItem = event?.items.find((i) => i.item_id === id);
  const forecast = horizon === "24h" ? d.forecast_24h : d.forecast_7d;
  const refRows = refs.data ?? [];
  return (
    <div class="mv-detail-body">
      <Header d={d} typed={typed ?? { below: d.alert_below, above: d.alert_above, bad: false }} onClose={p.onClose} />
      <Verdict d={d} />
      {d.quote && d.quote.min_buyout > 0 && d.holdings.length === 0 && <WantItem itemId={id} price={d.quote.min_buyout} />}
      {d.market_reset && <ResetNote r={d.market_reset} />}
      {d.moved && (d.moved.away || d.moved.facts.length > 0) && <MoveNote m={d.moved} />}
      {event && eventItem && <EventNote e={event} i={eventItem} />}
      <PriceChart d={d} horizon={horizon} setHorizon={setHorizon} event={event} lastTime={lastTime.data ?? null} />
      {refRows.length > 0 && <References refs={refRows} />}
      {(d.liquidity || regionSales(d)) && <LiquidityPanel key={id} d={d} />}
      {d.disenchant && <Disenchant d={d.disenchant} />}
      {d.crafted_by.length > 0 && <Crafted d={d} />}
      {d.used_in.length > 0 && (
        <Panel title={L("Usato in", "Used in")}>
          <div class="mv-callout">{d.used_in.join(" · ")}</div>
        </Panel>
      )}
      <WhereToFind key={`where-${id}`} itemId={id} />
      {d.holdings.length > 0 && <Holdings d={d} />}
      {/* (Alerts changed or removed: the fields start again from them.) */}
      <Watch key={`watch-${d.item.id}-${d.watched}`} d={d} onTyped={setTyped} />
      {(forecast || d.expected_price_1d !== null || d.expected_price_3d !== null || d.price_level !== null || d.quest !== null) && <ForecastSummary f={forecast} d={d} event={event} />}
      <Stats d={d} />
    </div>
  );
}

/**
 * The verdict, first: what to do with the units held (the stock advice, the
 * same sentence as Production › Your stock), else the best of disenchant,
 * merchant and auction, else how it sells here; how long what is on sale
 * takes to sell, in plain words.
 */
function Verdict(p: { d: ItemDetail }) {
  const d = p.d;
  const advice = useLoad(() => engine.stockAdvice(market()), [d.item.id], { quiet: true });
  const a = (advice.data ?? []).find((x) => x.item_id === d.item.id) ?? null;
  let head: string | null = null;
  let detail: string | null = null;
  if (a && a.action !== "keep") {
    head = stockLine(a);
    // The whole sentence under it, without saying the head twice.
    const full = stockDetail(a);
    const rest = full.startsWith(head) ? full.slice(head.length).trim() : full;
    detail = rest && rest !== head ? rest : null;
  } else if (d.disenchant && d.disenchant.best !== "unknown" && d.disenchant.best !== "tie") {
    head = disenchantVerdict(d.disenchant);
  } else if (a) {
    head = stockLine(a);
  } else if (d.liquidity) {
    const speed = Fmt.liquidity(d.liquidity.grade);
    const sold = soldWords(d);
    // (Held with no advice: up for sale already, bound, in today's plan.)
    const held = d.holdings.reduce((n, h) => n + h.quantity, 0);
    head = held
      ? Lf("Ne hai {n}. Liquidità {speed}, venduti: {sold}.", "You hold {n}. Liquidity {speed}, sold: {sold}.", { n: Fmt.int(held), speed, sold })
      : Lf("Non ne hai. Liquidità {speed}, venduti: {sold}.", "You hold none. Liquidity {speed}, sold: {sold}.", { speed, sold });
  }
  const supply = d.liquidity?.days_of_supply ?? null;
  if (!head && supply === null) return null;
  return (
    <div class="mv-verdict">
      {head && <div class="mv-verdict-head">{head}</div>}
      {detail && <div class="caption">{detail}</div>}
      {supply !== null && (
        <div class="caption" title={Fmt.GLOSSARY.liquidita()}>
          {Lf("Tempo per vendere tutto quello in vendita, al ritmo di oggi: {supply}", "Time to sell everything on sale, at today's pace: {supply}", { supply: Fmt.days(supply) })}
        </div>
      )}
    </div>
  );
}

/** The alert prices typed in the panel below, for its button and the header's star; `bad`: one cannot be read. */
interface AlertPrices {
  below: number | null;
  above: number | null;
  bad: boolean;
}

/** Watch the item with the alert prices typed, or stop. */
function toggleWatch(d: ItemDetail, typed: AlertPrices) {
  void act(async () => {
    if (d.watched) await engine.unwatch(market(), d.item.id);
    else await engine.watch(market(), d.item.id, typed.below, typed.above);
    await call("app.reload");
  });
}

function Header(p: { d: ItemDetail; typed: AlertPrices; onClose: () => void }) {
  const d = p.d;
  const url = d.source_url && /^https:\/\//.test(d.source_url) ? d.source_url : null;
  return (
    <div class="row top mv-head">
      <ItemIcon icon={d.item.icon} quality={d.item.quality} size={36} />
      <div class="grow col" style={{ gap: "3px" }}>
        <div class="mv-title">
          <ItemName name={d.item.name} quality={d.item.quality} />
        </div>
        <div class="caption">
          {`#${d.item.id}` + (d.item.class_name ? ` · ${Fmt.category(d.item.class_name)}` : "") + (d.item.item_level !== null ? ` · ilvl ${d.item.item_level}` : "")}
        </div>
      </div>
      <button
        class={`btn icon mv-star ${d.watched ? "on" : ""}`}
        title={d.watched ? L("Smetti di osservare", "Unwatch") : L("Osserva", "Watch")}
        aria-label={d.watched ? L("Smetti di osservare", "Unwatch") : L("Osserva", "Watch")}
        aria-pressed={d.watched}
        disabled={!d.watched && p.typed.bad}
        onClick={() => toggleWatch(d, p.typed)}
      >
        <Star size={16} fill={d.watched ? "currentColor" : "none"} />
      </button>
      {url && (
        // The item's page on Umbral Market, as Umbral's terms ask of the
        // data it gives (an item linked to its page).
        <button class="btn link" title={L("Scheda dell'oggetto su Umbral Market", "The item's page on Umbral Market")} onClick={() => void act(() => call("app.open_url", { url }))}>
          Umbral Market <ExternalLink size={12} />
        </button>
      )}
      <button class="btn icon" onClick={p.onClose} title={L("Chiudi", "Close")}>
        <X size={16} />
      </button>
    </div>
  );
}

function EventNote(p: { e: GameEventInfo; i: EventItemInfo }) {
  const { e, i } = p;
  const up = i.expect === "up";
  let measured: string | null = null;
  if (i.change_run_up !== null) {
    const c = i.change_run_up;
    const since = shortDate(e.run_up_from);
    // Against the whole market: an item falling less than everything else
    // is still lifted by the event.
    const relative = e.market_change !== null ? c - e.market_change : null;
    measured =
      Lf("Misurato qui dal {since}: ", "Measured here since {since}: ", { since }) +
      Fmt.percent(c) +
      (e.market_change !== null ? Lf(" (mercato {market_change})", " (market {market_change})", { market_change: Fmt.percent(e.market_change) }) : "") +
      (up === (relative ?? c) >= 0 ? "" : L(" · finora il contrario", " · the opposite so far"));
  }
  return (
    <div class="row top mv-event">
      <Flag size={16} color="var(--gold)" style={{ flex: "none", marginTop: "2px" }} />
      <div class="col grow" style={{ gap: "2px" }}>
        <div class="strong">{e.title + " · " + countdown(e.starts_at)}</div>
        <div class="small" style={{ color: up ? "var(--profit)" : "var(--loss)" }}>
          {(up ? L("Domanda in salita", "Demand rising") : L("Prezzo in calo", "Price falling")) + ": " + i.why}
        </div>
        {measured && <div class="small muted num" style={{ textAlign: "left", whiteSpace: "normal" }}>{measured}</div>}
      </div>
    </div>
  );
}

/**
 * A market reset: the whole offer bought out and listed again at three times
 * the usual price or more. Asked only until units are seen bought at the new
 * level (no margin is counted on it); then how many sell a day and the most
 * to post at once. The same note as the Mac's (MarketView.swift).
 */
function ResetNote(p: { r: MarketResetInfo }) {
  const r = p.r;
  const selling = r.state === "selling";
  const facts = [
    Lf("{units} in vendita al nuovo prezzo", "{units} on sale at the new price", { units: Fmt.int(r.units) }),
    Lf("visto dal {since}", "seen since {since}", { since: Fmt.date(r.since) }),
    ...(selling
      ? [Lf("circa {per_day} al giorno, al massimo {cap} alla volta", "about {per_day} a day, at most {cap} at a time", { per_day: Fmt.int(r.per_day), cap: Fmt.int(r.cap) })]
      : [L("nessun margine contato sul nuovo prezzo", "no margin counted on the new price")]),
  ];
  return (
    <div class="row top mv-event mv-reset">
      <TriangleExclamationPoint size={16} color="var(--caution)" style={{ flex: "none", marginTop: "2px" }} />
      <div class="col grow" style={{ gap: "2px" }}>
        <div class="row" style={{ gap: "8px" }}>
          <span class="strong">{L("Mercato ripreso", "Market reset")}</span>
          <Chip
            text={selling ? L("si vende", "selling") : L("solo chiesto", "asked only")}
            color={selling ? "var(--profit)" : "var(--caution)"}
            title={selling ? L("Unità viste comprate al nuovo prezzo", "Units seen bought at the new price") : L("Nessuno visto comprare al nuovo prezzo", "Nobody seen buying at the new price")}
          />
        </div>
        <div class="selectable">{r.text}</div>
        <div class="small muted">{facts.join(" · ")}</div>
        {r.own_sales && <div class="small muted">{r.own_sales}</div>}
      </div>
    </div>
  );
}

/**
 * Why the price stands where it stands: how far from the usual one, what is
 * on sale and what the rest of its kind did, then how often such a price
 * comes back and what follows.
 */
function MoveNote(p: { m: MoveInfo }) {
  const m = p.m;
  const Icon = m.change < 0 ? TrendingDown : TrendingUp;
  return (
    <div class="row top mv-event mv-move">
      <Icon size={16} color="var(--gold)" style={{ flex: "none", marginTop: "2px" }} />
      <div class="col grow selectable" style={{ gap: "2px" }}>
        <div class="strong">{m.headline}</div>
        {m.facts.length > 0 && <div>{m.facts.join(" ")}</div>}
        {m.outlook && <div class="small muted">{m.outlook}</div>}
        {m.so && <div>{m.so}</div>}
      </div>
    </div>
  );
}

function PriceChart(p: { d: ItemDetail; horizon: Horizon; setHorizon: (h: Horizon) => void; event: GameEventInfo | undefined; lastTime: LastTimePathInfo | null }) {
  const { d, horizon, event } = p;
  const days = horizon === "24h" ? 1 : horizon === "7d" ? 7 : 30;
  const now = Math.floor(Date.now() / 1000);
  const since = now - days * 86_400;
  const window = d.history.filter((h) => h.at >= since);
  // The forecast the period calls for: the next day on 24 hours, the next
  // week on 7 and 30 days.
  const forecast = horizon === "24h" ? d.forecast_24h : d.forecast_7d;
  const points = forecast?.points ?? [];
  // "Like last time": the previous event's moves applied to today's value,
  // day by day from now on (not a forecast). Not on 24 hours: two weeks
  // ahead would squeeze the day and its band into a sliver.
  const forecastEnd = Math.max(now, points[points.length - 1]?.at ?? now);
  const pathPoints = horizon === "24h" ? [] : (p.lastTime?.points ?? []);
  const path = p.lastTime && pathPoints.length > 1 ? p.lastTime : null;
  // The path, as the band, may widen the axis by half at most: it never squeezes the forecast.
  const scale = chartScale(
    window.flatMap((h) => [h.market_value, h.min_buyout]),
    points.map((q) => q.mean),
    [...points.flatMap((q) => [q.lo80, q.hi80]), ...(path ? pathPoints.map((q) => q.value) : [])],
  );
  // Values beyond the axis are drawn at its edge, as the Mac's clipped plot.
  const clamp = (v: number) => Math.min(scale.hi, Math.max(scale.lo, v));
  // The time axis runs to the forecast's end, or to the path's when it goes further.
  const end = Math.max(forecastEnd, path ? pathPoints[pathPoints.length - 1].at : now);
  const marketName = L("Mercato", "Market");
  const minName = L("Minimo", "Min");
  const forecastName = L("Previsione", "Forecast");
  const series: Series[] = [
    { name: marketName, points: window.map((h) => ({ x: h.at, y: clamp(h.market_value) })), color: "var(--gold)", width: 2 },
    { name: minName, points: window.map((h) => ({ x: h.at, y: clamp(h.min_buyout) })), color: "color-mix(in srgb, var(--emerald) 75%, transparent)", width: 1.2 },
  ];
  if (points.length) series.push({ name: forecastName, points: points.map((q) => ({ x: q.at, y: clamp(q.mean) })), color: "var(--gold-bright)", dashed: true, width: 2 });
  if (path) {
    series.push({
      name: path.label,
      points: pathPoints.map((q) => ({ x: q.at, y: clamp(q.value) })),
      color: "var(--secondary)",
      dashed: true,
      width: 1.5,
      bounded: true,
      tip: (i) => {
        const q = pathPoints[i];
        return q ? Lf("{at}: circa {value}", "{at}: about {value}", { at: Fmt.day(q.at), value: Fmt.compactCoins(q.value) }) : "";
      },
    });
  }
  const bands: Band[] = [
    // The period itself and the axis's range: the time axis starts where the
    // period starts, even with little history.
    {
      name: "domain",
      points: [
        { x: since, lo: scale.lo, hi: scale.hi },
        { x: end, lo: scale.lo, hi: scale.hi },
      ],
      color: "transparent",
      opacity: 0,
    },
  ];
  // One band (80 %).
  if (points.length > 1) bands.push({ name: "80%", points: points.map((q) => ({ x: q.at, lo: clamp(q.lo80), hi: clamp(q.hi80) })), color: "var(--gold)", opacity: 0.16 });
  const rules: Rule[] = [{ x: now, label: L("ora", "now"), color: "var(--secondary)" }];
  // The event this item moves, where it falls on the axis.
  if (event && event.starts_at >= since && event.starts_at <= end) rules.push({ x: event.starts_at, label: "⚑", color: "color-mix(in srgb, var(--gold) 70%, transparent)" });
  const firstSeen = window[0]?.at;
  let caption: string | null = null;
  if (window.length < 2) {
    caption = L("Pochi punti in questo periodo: l'app ne registra uno a ogni aggiornamento del mercato.", "Few points in this period: the app records one at every market refresh.");
  } else if (firstSeen !== undefined && firstSeen - since > 86_400) {
    const first = shortDate(firstSeen);
    caption = Lf(`Storico disponibile dal {first}: si allunga a ogni aggiornamento. A destra di "ora" la previsione, con la fascia all'80 %.`, `History available since {first}: it grows with every refresh. Right of "now" is the forecast, with its 80 % band.`, { first });
  } else if (scale.clipped) {
    caption = L("Picchi isolati fuori scala: un singolo giorno anomalo non schiaccia il grafico.", "Isolated spikes off the scale: one odd day does not flatten the chart.");
  }
  return (
    <div class="col" style={{ gap: "8px" }}>
      <div class="row">
        <div class="grow strong">{L("Prezzo (oro)", "Price (gold)")}</div>
        <Segmented<Horizon>
          value={horizon}
          onChange={p.setHorizon}
          options={[
            { value: "24h", label: L("24 ore", "24 hours") },
            { value: "7d", label: L("7 giorni", "7 days") },
            { value: "30d", label: L("30 giorni", "30 days") },
          ]}
        />
      </div>
      <div class="row wrap caption" style={{ gap: "14px" }}>
        {series.map((s) => (
          <span key={s.name} class="row" style={{ gap: "5px" }}>
            <span style={{ width: "14px", height: "0", borderTop: `2px ${s.dashed ? "dashed" : "solid"} ${s.color}` }} />
            {path && s.name === path.label ? (
              <span class="mv-legend-path">
                {s.name}{" "}
                <HelpTip label={path.label}>{path.note}</HelpTip>
              </span>
            ) : (
              s.name
            )}
          </span>
        ))}
      </div>
      <TimeChart series={series} bands={bands} rules={rules} height={240} yFormat={chartMoney} legend={false} />
      {caption && <div class="caption">{caption}</div>}
    </div>
  );
}

/** The market value expected in a day and in three, in one line (none when the engine has neither). */
function expectedLine(d: ItemDetail): ComponentChildren {
  const one = d.expected_price_1d;
  const three = d.expected_price_3d;
  if (one === null && three === null) return null;
  return (
    <div class="mv-expected">
      {one !== null && three !== null ? (
        <>
          {L("Atteso tra un giorno ", "Expected in a day ")}
          <Coins copper={one} />
          {L(", tra tre ", ", in three ")}
          <Coins copper={three} />
        </>
      ) : one !== null ? (
        <>
          {L("Atteso tra un giorno ", "Expected in a day ")}
          <Coins copper={one} />
        </>
      ) : (
        <>
          {L("Atteso tra tre giorni ", "Expected in three days ")}
          <Coins copper={three} />
        </>
      )}
    </div>
  );
}

/** The forecast in one line, and the market value expected in a day and in three; the model, its confidence and what it means behind "?". A hotfix that moved the price level lately is said under them (the figures count only the days since). */
function ForecastSummary(p: { f: PriceForecast | null; d: ItemDetail; event: GameEventInfo | undefined }) {
  const f = p.f;
  const expected = expectedLine(p.d);
  const level =
    p.d.price_level !== null || p.d.quest !== null ? (
      <>
        {p.d.price_level !== null && <div class="mv-expected mv-level">{p.d.price_level}</div>}
        {p.d.quest !== null && <div class="mv-expected mv-level">{p.d.quest}</div>}
      </>
    ) : null;
  if (!f) {
    return (
      <Panel title={L("Previsione", "Forecast")}>
        {expected}
        {level}
      </Panel>
    );
  }
  const last = f.points[f.points.length - 1];
  const confidence = f.confidence === "high" ? L("alta", "high") : f.confidence === "medium" ? L("media", "medium") : L("bassa", "low");
  const direction = f.direction === "up" ? L("in salita", "rising") : f.direction === "down" ? L("in discesa", "falling") : L("stabile", "flat");
  return (
    <Panel
      title={L("Previsione", "Forecast")}
      help={[
        `${modelName(f.model)} · ${L("affidabilità ", "confidence ")}${confidence}${f.mase !== null ? ` · MASE ${Fmt.number(f.mase, 2)}` : ""}`,
        modelMeaning(f, p.event),
        L(
          "Modello scelto con backtest sullo storico locale (MASE < 1 batte la previsione ingenua). La fascia mostra l'incertezza: non è una garanzia.",
          "Model chosen by backtesting on local history (MASE < 1 beats the naive forecast). The band shows the uncertainty: not a guarantee.",
        ),
      ]}
    >
      <div class="row wrap mv-forecast">
        <span class="num strong" style={{ color: Fmt.signedColor(f.expected_change_pct) }}>
          {Fmt.percent(f.expected_change_pct)}
        </span>
        <span class="muted">· {direction}</span>
        {last && (
          <>
            <span class="muted">·</span>
            <Coins copper={last.mean} />
            <span class="caption num" title={L("Fascia all'80 %", "80% band")}>
              (<Coins copper={last.lo80} /> – <Coins copper={last.hi80} />)
            </span>
          </>
        )}
      </div>
      {expected}
      {level}
    </Panel>
  );
}

/** Every reference price side by side, as traders compare them. */
function References(p: { refs: PriceRefInfo[] }) {
  const marketValue = p.refs.find((r) => r.kind === "market")?.value;
  return (
    <Panel
      title={L("Riferimenti di prezzo", "Price references")}
      help={L(
        "Le altre case d'aste sono quelle della stessa regione e dello stesso tipo di reame, all'ultimo aggiornamento (massimo 2 giorni).",
        "Other houses are those of the same region and ruleset, at their last refresh (at most 2 days old).",
      )}
    >
      <div class="mv-refs">
        {p.refs.map((r) => {
          let pct: number | null = null;
          if (marketValue !== undefined && marketValue > 0 && r.kind !== "market") pct = (r.value / marketValue - 1) * 100;
          return (
            <div key={r.kind} class="mv-stat">
              <div class="mv-stat-label">{Fmt.priceRef(r.kind)}</div>
              <div class="mv-stat-value">
                <Coins copper={r.value} />
              </div>
              {pct !== null && (
                <div class="small num" style={{ textAlign: "left", color: Math.abs(pct) < 3 ? "var(--secondary)" : pct > 0 ? "var(--profit)" : "var(--loss)" }}>
                  {Fmt.percent(pct, true, 0)}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </Panel>
  );
}

/** The region's share of listings that sell and the price paid lately, when the feed says them. */
function regionSales(d: ItemDetail): boolean {
  return !!d.quote && (d.quote.sale_rate !== null || d.quote.avg_sale !== null);
}

/** Every so often, in words: `ogni 2 ore`, `ogni 40 minuti`, `ogni 3 giorni`. */
function every(hours: number): string {
  if (hours < 1) {
    const m = Math.max(5, Math.round((hours * 60) / 5) * 5);
    return m >= 60 ? L("ogni ora", "every hour") : Lf("ogni {minutes} minuti", "every {minutes} minutes", { minutes: m });
  }
  if (hours < 1.5) return L("ogni ora", "every hour");
  if (hours < 48) return Lf("ogni {hours} ore", "every {hours} hours", { hours: Math.round(hours) });
  return Lf("ogni {hours} giorni", "every {hours} days", { hours: Math.round(hours / 24) });
}

/** A share of the time, in words: `metà del tempo`, `tre quarti del tempo`. */
function shareOfTime(share: number): string {
  if (share < 0.15) return L("di rado", "rarely");
  if (share < 0.3) return L("un quarto del tempo", "a quarter of the time");
  if (share < 0.42) return L("un terzo del tempo", "a third of the time");
  if (share < 0.58) return L("metà del tempo", "half the time");
  if (share < 0.7) return L("due terzi del tempo", "two thirds of the time");
  if (share < 0.85) return L("tre quarti del tempo", "three quarters of the time");
  return L("quasi sempre", "almost all the time");
}

/** How many sell, in one clause: an hour from one an hour, a day below. */
function salesRate(perHour: number | null): string {
  if (perHour === null) return L("Vendite non note.", "Sales not known.");
  if (perHour >= 1) return Lf("Se ne vendono circa {per_hour} l'ora.", "About {per_hour} sell an hour.", { per_hour: Fmt.int(perHour) });
  const day = perHour * 24;
  if (day >= 1.5) return Lf("Se ne vendono circa {day} al giorno.", "About {day} sell a day.", { day: Fmt.int(day) });
  if (day >= 0.5) return L("Se ne vende circa una al giorno.", "About one sells a day.");
  return L("Se ne vende meno di una al giorno.", "Fewer than one sells a day.");
}

/** The card's sentence: sales an hour, undercuts and time at the front, the lot's hours, the length to post it for. */
function liquiditySentence(l: LiquidityInfo): string {
  const parts = [salesRate(l.per_hour)];
  const undercut =
    l.undercut_every_hours !== null
      ? Lf("Qualcuno va sotto il minimo {every}", "Someone undercuts the lowest price {every}", { every: every(l.undercut_every_hours) })
      : L("Quanto spesso qualcuno va sotto il minimo: non misurato", "How often someone undercuts: not measured");
  const front = l.front_share !== null ? Lf("un'asta resta in testa {share_of_time}", "a listing stays at the front {share_of_time}", { share_of_time: shareOfTime(l.front_share) }) : null;
  parts.push(front ? `${undercut}; ${front}.` : `${undercut}.`);
  if (l.lot !== null && l.lot_hours !== null) {
    const lot = { n: Fmt.int(l.lot), hours: Fmt.aboutHours(l.lot_hours) };
    parts.push(isOne(l.lot) ? Lf("{n} unità: {hours}.", "{n} unit: {hours}.", lot) : Lf("{n} unità: {hours}.", "{n} units: {hours}.", lot));
  }
  const a = l.sell;
  if (a) {
    parts.push(
      a.reason === "not_worth"
        ? L("Non conviene venderla all'asta.", "Not worth selling at auction.")
        : Lf("Durata consigliata: {duration_hours} h, vende prima che scada {p_first_tenths} volte su 10.", "Suggested length: {duration_hours} h, sells before it expires {p_first_tenths} times in 10.", { duration_hours: a.duration_hours, p_first_tenths: a.p_first_tenths }),
    );
  }
  return parts.join(" ");
}

/** What is behind the card's figures: the net of each length, a tie, the sessions a day, where the undercuts come from. */
function liquidityHelp(l: LiquidityInfo): string[] {
  const out = [
    L(
      "Le cifre sono per la quantità scelta, al prezzo che l'app consiglia di chiedere: quante se ne vendono, quanto spesso qualcuno va sotto il prezzo più basso, quanto un'asta resta la più economica.",
      "The figures are for the quantity chosen, at the price the app advises asking: how many sell, how often someone goes under the lowest price, how long a listing stays the cheapest.",
    ),
  ];
  const a = l.sell;
  if (a) {
    if (a.net_per_unit.length === 3) {
      const [n2, n8, n24] = a.net_per_unit.map((v) => Fmt.coins(v));
      out.push(Lf("Netto per unità, depositi persi contati: 2 h {n2} · 8 h {n8} · 24 h {n24}.", "Net per unit, deposits lost counted: 2 h {n2} · 8 h {n8} · 24 h {n24}.", { n2, n8, n24 }));
    }
    if (a.reason === "tie_longer") {
      out.push(L("Le durate rendono quasi lo stesso (entro il 2%): l'app sceglie la più lunga.", "The lengths net almost the same (within 2%): the app picks the longer one."));
    }
    const times = a.sessions === 1 ? L("una volta al giorno", "once a day") : Lf("{sessions} volte al giorno", "{sessions} times a day", { sessions: a.sessions });
    const from =
      a.sessions_source === "measured"
        ? L("misurato dall'addon", "measured by the addon")
        : a.sessions_source === "setting"
          ? L("scelto in Impostazioni", "chosen in Settings")
          : L("predefinito, finché l'addon non ha misurato una settimana di gioco", "the default, until the addon has measured a week of play");
    out.push(Lf("La durata conta che tu apra la casa d'aste {times} ({from}).", "The length counts on you opening the auction house {times} ({from}).", { times, from }));
  }
  if (l.undercut_source === "hours") out.push(L("Chi va sotto il minimo: dai prezzi orari salvati dall'app.", "Undercuts: from the hourly prices the app saved."));
  else if (l.undercut_source === "scans") out.push(L("Chi va sotto il minimo: dalle scansioni dell'addon.", "Undercuts: from the addon's scans."));
  return out;
}

/**
 * The item's sales a day in words: the median day of the last week with the
 * range of the usual days when the house's sales are measured, else the
 * figure the plan counts on.
 */
function soldWords(d: ItemDetail): string {
  const w = d.sales_week;
  return w ? Fmt.salesLine(w.median, w.low, w.high) : Fmt.salesLine(d.liquidity?.sold_per_day);
}

/**
 * Liquidity at the player's price: the sentence (sales an hour, undercuts,
 * time at the front, the lot's hours, the length to post), the quantity
 * that asks again, where the figures come from, the turnover, the region's
 * sales.
 */
function LiquidityPanel(p: { d: ItemDetail }) {
  const d = p.d;
  const base = d.liquidity;
  const [qty, setQty] = useState<number | null>(null);
  const [mine, setMine] = useState<LiquidityInfo | null>(null);
  const [asking, setAsking] = useState(false);
  const [failed, setFailed] = useState<string | null>(null);
  // A quantity chosen is asked again when the item's data reload.
  useEffect(() => {
    if (qty === null) return;
    let live = true;
    setAsking(true);
    engine
      .itemLiquidity(market(), d.item.id, qty)
      .then((l) => {
        if (!live) return;
        setMine(l);
        setFailed(null);
      })
      .catch((e: Error) => live && setFailed(e.message))
      .finally(() => live && setAsking(false));
    return () => {
      live = false;
    };
  }, [qty, d]);
  const l = mine ?? base;
  const atPrice = !!l && (l.per_hour !== null || l.lot !== null || l.sell !== null);
  const q = d.quote;
  const a = l?.sell ?? null;
  const sources: string[] = [];
  if (l && atPrice) {
    sources.push(l.sales_text || (l.sales_source === "house" ? L("vendite: viste in questa casa", "sales: seen at this house") : L("vendite: stima regionale adattata alla casa", "sales: regional estimate sized to the house")));
    sources.push(l.front_hours > 0 ? Lf("in testa: dalle ultime {front_hours} ore", "at the front: from the last {front_hours} hours", { front_hours: Fmt.int(l.front_hours) }) : L("in testa: stima iniziale", "at the front: first estimate"));
  }
  return (
    <Panel
      class="mv-liq"
      title={L("Liquidità", "Liquidity")}
      help={l && atPrice ? liquidityHelp(l) : undefined}
      trailing={base ? <Chip text={Fmt.liquidity(base.grade)} color={Fmt.liquidityColor(base.grade)} /> : undefined}
    >
      {l && atPrice && (
        <>
          <div class="mv-liq-main" style={asking ? { opacity: 0.55 } : undefined}>
            {liquiditySentence(l)}
          </div>
          <div class="row wrap mv-liq-controls">
            <label class="row mv-liq-qty">
              <span class="muted">{L("Quantità", "Quantity")}</span>
              <NumberField label={L("Quantità", "Quantity")} value={qty ?? base?.lot ?? 1} min={1} max={100_000} step={1} unit={L("unità", "units")} onCommit={setQty} />
            </label>
            {asking && <Spinner />}
            {a && a.reason !== "not_worth" && (
              <span class="mv-liq-speed">
                <Chip text={Fmt.sellSpeed(a.speed)} color={Fmt.sellSpeedColor(a.speed)} title={L("Quanto presto vende", "How soon it sells")} />
              </span>
            )}
          </div>
          {failed && <div class="caption caution">{failed}</div>}
          <div class="caption mv-liq-source">
            {[...sources, ...(a && a.tuned_on > 0 ? [Lf("tarato su {tuned_on} tue aste", "tuned on {tuned_on} of your auctions", { tuned_on: Fmt.int(a.tuned_on) })] : []), ...(a && a.odds_text ? [a.odds_text] : [])].join(" · ")}
          </div>
        </>
      )}
      {base && (
        <div class="mv-stats">
          <Stat label={L("Venduti al giorno", "Sold per day")} value={soldWords(d)} />
          <Stat label={L("Oro scambiato al giorno", "Turnover per day")} value={<Coins copper={base.turnover_per_day} />} />
          <Stat
            label={L("Tempo per vendere tutto", "Time to sell it all")}
            value={Fmt.days(base.days_of_supply)}
            help={L("Quanto durerebbe tutto quello in vendita al ritmo di vendita di oggi.", "How long everything on sale would last at today's pace of sales.")}
          />
        </div>
      )}
      {q && (q.sale_rate !== null || q.avg_sale !== null) && (
        <div class="mv-region">
          {q.sale_rate !== null && Lf("Nella regione si vende circa {tenths} inserzioni su 10", "In the region about {tenths} listings in 10 sell", { tenths: Math.round(q.sale_rate * 10) })}
          {q.sale_rate !== null && q.avg_sale !== null && "; "}
          {q.avg_sale !== null && (
            <>
              {q.sale_rate !== null ? L("pagato in media ", "paid on average ") : L("Nella regione pagato in media ", "In the region paid on average ")}
              <Coins copper={q.avg_sale} />
            </>
          )}
        </div>
      )}
    </Panel>
  );
}

/** What is not already above (the reference prices), folded away. */
function Stats(p: { d: ItemDetail }) {
  const [open, setOpen] = useState(false);
  const q = p.d.quote;
  const s = p.d.stats_14d;
  const half = p.d.half_life_hours;
  if (!q && !s) return null;
  return (
    <section class="card mv-more">
      <Disclosure title={L("Altre statistiche", "More statistics")} summary={L("14 giorni", "14 days")} open={open} onToggle={setOpen}>
        <div class="mv-stats mv-more-body">
          {q && (
            <>
              <Stat label={L("Quantità", "Quantity")} value={Fmt.int(q.quantity)} />
              <Stat label={L("Aste", "Auctions")} value={Fmt.int(q.auctions)} />
              <Stat label={L("Venduti al giorno", "Sold per day")} value={Fmt.salesLine(q.sold_per_day)} />
            </>
          )}
          {s && (
            <>
              <Stat label={L("Mediana 14 gg", "14 d median")} value={<Coins copper={s.median} />} />
              <Stat
                label={L("Volatilità", "Volatility")}
                value={s.volatility !== null ? Fmt.percent(s.volatility * 100, false) : "—"}
                help={L("Quanto il prezzo oscilla di giorno in giorno (deviazione standard delle variazioni).", "How much the price swings from day to day (standard deviation of the changes).")}
              />
              <Stat label={L("Tendenza al giorno", "Trend a day")} value={Fmt.percent(s.trend_pct_per_day)} />
              <Stat
                label="Z-score"
                value={Fmt.number(s.z_score, 2)}
                help={L("Quanto il prezzo di oggi è lontano dalla media di 14 giorni, in deviazioni standard: sotto −2 è insolitamente basso.", "How far today's price is from the 14-day mean, in standard deviations: below −2 is unusually low.")}
              />
              <Stat label={L("7 gg", "7 d")} value={Fmt.percent(s.change_7d)} />
              <Stat
                label={L("Ritorno alla media", "Mean reversion")}
                value={half !== null ? `${Fmt.number(half, 0)} h` : "—"}
                help={L("In quante ore uno scarto dalla media si dimezza, di solito.", "In how many hours a gap from the mean usually halves.")}
              />
            </>
          )}
        </div>
      </Disclosure>
    </section>
  );
}

/**
 * The alerts. On a watched item a price is saved by itself, on Enter or on
 * leaving its field; on another one Enter (or the button) starts watching.
 */
function Watch(p: { d: ItemDetail; onTyped: (v: AlertPrices) => void }) {
  const d = p.d;
  // The latest values, kept here for the buttons; those saved.
  const prices = useRef({ below: d.alert_below, above: d.alert_above });
  const saved = useRef({ below: d.alert_below, above: d.alert_above });
  // One write after the other: "Unwatch" pressed from a field comes after
  // the price that leaving the field saves.
  const last = useRef<Promise<unknown>>(Promise.resolve());
  const write = (fn: () => Promise<unknown>, done?: string) => {
    last.current = last.current.then(() =>
      act(async () => {
        await fn();
        await call("app.reload");
        if (done) store.notice(done);
      }),
    );
  };
  // A price that cannot be read: nothing is saved, rather than no alert.
  const [refused, setRefused] = useState({ below: false, above: false });
  const set = (which: "below" | "above", v: number | null, bad: boolean) => {
    prices.current[which] = v;
    const now = { ...refused, [which]: bad };
    setRefused(now);
    p.onTyped({ ...prices.current, bad: now.below || now.above });
  };
  const watch = () => {
    const { below, above } = prices.current;
    saved.current = { below, above };
    // (The house of now: another may be chosen while an earlier write runs.)
    const m = market();
    write(() => engine.watch(m, d.item.id, below, above), d.watched ? L("Avvisi salvati.", "Alerts saved.") : undefined);
  };
  const changed = () => prices.current.below !== saved.current.below || prices.current.above !== saved.current.above;
  /** One field is done; the other may hold a text that cannot be read. */
  const save = (other: boolean) => {
    if (d.watched && !other && changed()) watch();
  };
  const enter = (other: boolean) => {
    if (d.watched) save(other);
    else if (!other && (prices.current.below !== null || prices.current.above !== null)) watch();
  };
  return (
    <Panel title={L("Osservazione e avvisi", "Watch and alerts")}>
      <div class="row wrap">
        <MoneyField value={d.alert_below} placeholder={L("Avvisa sotto", "Alert below")} width={130} live onChange={(v, bad) => set("below", v, bad)} onEnter={() => enter(refused.above)} onLeave={() => save(refused.above)} />
        <MoneyField value={d.alert_above} placeholder={L("Avvisa sopra", "Alert above")} width={130} live onChange={(v, bad) => set("above", v, bad)} onEnter={() => enter(refused.below)} onLeave={() => save(refused.below)} />
        <div class="row" style={{ marginLeft: "auto" }}>
          {d.watched ? (
            <button
              class="btn"
              onClick={() => {
                const m = market();
                write(() => engine.unwatch(m, d.item.id));
              }}
            >
              {L("Smetti di osservare", "Unwatch")}
            </button>
          ) : (
            <button class="btn primary" disabled={refused.below || refused.above} onClick={watch}>
              {L("Osserva", "Watch")}
            </button>
          )}
        </div>
      </div>
    </Panel>
  );
}

/** The best of an item's options, in words (DisenchantInfo.best). */
function disenchantVerdict(d: DisenchantInfo): string {
  switch (d.best) {
    case "disenchant":
      return d.skill > 1
        ? Lf("Disincantalo (serve Incantamento {skill}).", "Disenchant it (it needs Enchanting {skill}).", { skill: d.skill })
        : L("Disincantalo.", "Disenchant it.");
    case "merchant":
      return L("Vendilo al mercante.", "Sell it to a merchant.");
    case "auction":
      return L("Mettilo all'asta.", "Put it up for auction.");
    case "tie":
      return L("Due strade rendono uguale: nessuna scelta.", "Two ways pay the same: no pick.");
    default:
      return L("Manca un prezzo: nessuna scelta.", "A price is missing: no pick.");
  }
}

/** The player's own disenchants of the item's band, as the addon's tooltip
 * says them: "Your disenchants of this band: 34, on average 76s (the rules
 * count as 60)". */
function observedLine(d: DisenchantInfo): string {
  const n = d.observed_count ?? 0;
  const avg = d.observed_value !== null ? Lf(", in media {observed_value}", ", on average {observed_value}", { observed_value: Fmt.coins(d.observed_value) }) : L(", a un risultato manca un prezzo", ", a result has no price");
  let counts = "";
  if (d.rules_dropped) {
    if (d.counted === null) counts = L(" (non tornano con le regole)", " (they do not fit the rules)");
    else if (n >= 20) counts = L(" (non tornano con le regole: contano solo loro)", " (they do not fit the rules: only they count)");
    else counts = L(" (non tornano con le regole: conta il valore più basso)", " (they do not fit the rules: the lower value counts)");
  } else if (d.observed_value !== null && d.expected !== null) {
    counts = L(" (le regole contano come 60)", " (the rules count as 60)");
  }
  return Lf("I tuoi disincanti di questa fascia: {n}", "Your disenchants of this band: {n}", { n }) + avg + counts;
}

/**
 * Disenchant it, sell it to a merchant or at auction, as the addon's line in
 * the item's tooltip: the three options, the better first, the best marked,
 * and each result with its chance.
 */
function Disenchant(p: { d: DisenchantInfo }) {
  const d = p.d;
  const options = [
    { key: "disenchant", label: L("Disincanto (stima)", "Disenchant (estimate)"), value: d.counted, none: L("manca un prezzo", "a price is missing") },
    { key: "merchant", label: L("Mercante", "Merchant"), value: d.merchant, none: L("non lo compra", "does not buy it") },
    { key: "auction", label: L("Asta, netto", "Auction, net"), value: d.auction, none: L("nessun prezzo", "no price") },
  ].sort((a, b) => (b.value ?? -Infinity) - (a.value ?? -Infinity));
  // A chance as the game's tables write it: 75 %, 0.5 %.
  const chance = (c: number) => Fmt.ratio(c, Math.abs(c * 100 - Math.round(c * 100)) < 1e-9 ? 0 : 1);
  const results = d.results.map((r) => `${chance(r.chance)} ${r.min === r.max ? r.min : `${r.min}-${r.max}`}× ${r.name}`).join(" · ");
  return (
    <Panel
      title={L("Disincanto", "Disenchant")}
      help={L(
        "Stima dalle regole del gioco classico: ogni risultato con la sua probabilità, al prezzo di questa casa meno il taglio della casa d'aste (o a quello del mercante, se paga di più). L'addon registra i tuoi disincanti: la stima conta come 60 e i tuoi della stessa fascia si aggiungono dal primo, qui e nel gioco.",
        "An estimate from the classic game's rules: each result with its chance, at this house's price less the cut (or a merchant's, when it pays more). The addon records your own disenchants: the estimate counts as 60, and yours of the same band are added from the first, here and in game.",
      )}
    >
      <div class="col" style={{ gap: "4px" }}>
        {options.map((o) => (
          <div key={o.key} class="row" style={{ gap: "6px" }}>
            <span style={{ fontWeight: o.key === d.best ? 600 : 400 }}>{o.label}</span>
            {o.key === d.best && <Chip text={L("meglio", "best")} color="var(--profit)" />}
            <div class="grow" />
            {o.value === null ? <span class="muted">{o.none}</span> : <Coins copper={o.value} />}
          </div>
        ))}
        <div class="caption">{disenchantVerdict(d)}</div>
        {results && <div class="caption">{results}</div>}
        {d.observed_count !== null && <div class="caption">{observedLine(d)}</div>}
      </div>
    </Panel>
  );
}

function Crafted(p: { d: ItemDetail }) {
  return (
    <Panel title={L("Si produce con", "Crafted with")}>
      <div class="col" style={{ gap: "10px" }}>
        {p.d.crafted_by.map((c) => (
          <div key={c.spell_id} class="col" style={{ gap: "3px" }}>
            <div class="row" style={{ gap: "6px" }}>
              <span style={{ fontWeight: 500 }}>{c.name}</span>
              {c.known && (
                <span title={L("Ricetta nota", "Known recipe")} style={{ display: "inline-flex" }}>
                  <BadgeCheck size={15} color="var(--profit)" />
                </span>
              )}
              <div class="grow" />
              {/* (A material with no price: neither its cost nor its profit is known.) */}
              {c.complete ? (
                <>
                  <span class="caption num">
                    {L("costo ", "cost ")}
                    <Coins copper={c.cost} />
                  </span>
                  <Money copper={c.profit} signed />
                </>
              ) : (
                <span class="caption">{L("manca il prezzo di un reagente", "a reagent has no price")}</span>
              )}
            </div>
            <div class="caption">{c.reagents.map((r) => `${r.quantity}× ${r.name}`).join(", ")}</div>
          </div>
        ))}
      </div>
    </Panel>
  );
}

function Holdings(p: { d: ItemDetail }) {
  return (
    <Panel title={L("Nelle tue scorte", "In your holdings")}>
      <div class="col" style={{ gap: "4px" }}>
        {p.d.holdings.map((h, i) => (
          <div key={i} class="row">
            <span>{h.character}</span>
            <span class="muted">{Fmt.location(h.location)}</span>
            <div class="grow" />
            <span class="num">{Fmt.int(h.quantity)}</span>
          </div>
        ))}
      </div>
    </Panel>
  );
}
