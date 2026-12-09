// The item's detail beside the market table, as the Mac app's ItemDetailView
// (MarketView.swift): chart with the forecast, references, liquidity,
// statistics, watch and alerts, recipes, uses and holdings.

import { useRef, useState } from "preact/hooks";
import { BadgeCheck, ExternalLink, Flag, X } from "lucide-preact";
import { call } from "../bridge";
import { L, locale } from "../i18n";
import * as Fmt from "../format";
import { act, market, useLoad } from "../store";
import { engine, type EventItemInfo, type GameEventInfo, type ItemDetail, type LiquidityInfo, type PriceForecast, type PriceRefInfo } from "../generated/engine";
import { Chip, Coins, ItemIcon, ItemName, Money, MoneyField, Panel, Segmented, Spinner } from "../components/ui";
import { TimeChart, type Band, type Rule, type Series } from "../components/charts";

type Horizon = "24h" | "7d" | "30d";

/** `9 Dec 2026`, as the Mac's `.formatted(date: .abbreviated, time: .omitted)`. */
function shortDate(unix: number): string {
  return new Date(unix * 1000).toLocaleDateString(locale(), { day: "numeric", month: "short", year: "numeric" });
}

/** Time to an event, as DashboardView.countdown. */
export function countdown(at: number): string {
  const left = Math.trunc(at - Date.now() / 1000);
  if (left <= -86_400) return L(`iniziato da ${Math.trunc(-left / 86_400)} g`, `started ${Math.trunc(-left / 86_400)} d ago`);
  if (left <= 0) return L("in corso", "under way");
  const days = Math.trunc(left / 86_400);
  const hours = Math.trunc((left % 86_400) / 3_600);
  const minutes = Math.trunc((left % 3_600) / 60);
  if (days > 0) return L(`tra ${days} g ${hours} h`, `in ${days} d ${hours} h`);
  if (hours > 0) return L(`tra ${hours} h ${minutes} min`, `in ${hours} h ${minutes} min`);
  return L(`tra ${minutes} min`, `in ${minutes} min`);
}

/** Copper on the chart's axis and crosshair: gold from 1g, coins below. */
function chartMoney(v: number): string {
  return Math.abs(v) >= 10_000 ? Fmt.gold(v) : Fmt.money(Math.round(v));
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
      s = L(
        `Nessuna tendenza ha retto sui dati passati: la previsione migliore è che il prezzo resti intorno a ${Fmt.money(end)}. La fascia dice quanto può muoversi.`,
        `No trend held up on the past data: the best forecast is that the price stays around ${Fmt.money(end)}. The band says how far it may move.`,
      );
      break;
    case "Recent trend (drift)":
      s = L(
        `Segue la tendenza delle ultime due settimane, che sui dati passati ha previsto meglio di un prezzo fermo: ${Fmt.percent(f.expected_change_pct)} a fine periodo.`,
        `It follows the trend of the last two weeks, which forecast better than a still price on the past data: ${Fmt.percent(f.expected_change_pct)} by the end of the period.`,
      );
      break;
    case "Damped trend (Holt)":
      s = L(`Una tendenza che rallenta: ${Fmt.percent(f.expected_change_pct)} a fine periodo.`, `A trend that slows down: ${Fmt.percent(f.expected_change_pct)} by the end of the period.`);
      break;
    default:
      s = L("Un ritmo che si ripete (ore della sera, giorni di reset): la linea lo segue.", "A rhythm that repeats (evening hours, reset days): the line follows it.");
  }
  if (event && last && event.starts_at > lastSeen && event.starts_at <= last.at) {
    s +=
      " " +
      L(
        `Il modello guarda solo i prezzi: non sa che ${event.title.toLowerCase()} cade in questo periodo.`,
        `The model only sees prices: it does not know that ${event.title} falls in this period.`,
      );
  }
  return s;
}

function Stat(p: { label: string; value: string }) {
  return (
    <div class="mv-stat">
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
  const d = detail.data;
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
      <Header d={d} onClose={p.onClose} />
      {event && eventItem && <EventNote e={event} i={eventItem} />}
      <PriceChart d={d} horizon={horizon} setHorizon={setHorizon} event={event} />
      {forecast && <ForecastSummary f={forecast} event={event} />}
      {refRows.length > 0 && <References refs={refRows} />}
      {d.liquidity && <LiquidityPanel l={d.liquidity} />}
      <Stats d={d} />
      <Watch d={d} />
      {d.crafted_by.length > 0 && <Crafted d={d} />}
      {d.used_in.length > 0 && (
        <Panel title={L("Usato in", "Used in")}>
          <div class="mv-callout">{d.used_in.join(" · ")}</div>
        </Panel>
      )}
      {d.holdings.length > 0 && <Holdings d={d} />}
    </div>
  );
}

function Header(p: { d: ItemDetail; onClose: () => void }) {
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
          {`#${d.item.id}` + (d.item.class_name ? ` · ${d.item.class_name}` : "") + (d.item.item_level !== null ? ` · ilvl ${d.item.item_level}` : "")}
        </div>
      </div>
      {url && (
        <button class="btn icon" title={L("Scheda su Umbral Market", "Item page on Umbral Market")} onClick={() => void act(() => call("app.open_url", { url }))}>
          <ExternalLink size={16} />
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
      L(`Misurato qui dal ${since}: `, `Measured here since ${since}: `) +
      Fmt.percent(c) +
      (e.market_change !== null ? L(` (mercato ${Fmt.percent(e.market_change)})`, ` (market ${Fmt.percent(e.market_change)})`) : "") +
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

function PriceChart(p: { d: ItemDetail; horizon: Horizon; setHorizon: (h: Horizon) => void; event: GameEventInfo | undefined }) {
  const { d, horizon, event } = p;
  const days = horizon === "24h" ? 1 : horizon === "7d" ? 7 : 30;
  const now = Math.floor(Date.now() / 1000);
  const since = now - days * 86_400;
  const window = d.history.filter((h) => h.at >= since);
  // The forecast the period calls for: the next day on 24 hours, the next
  // week on 7 and 30 days.
  const forecast = horizon === "24h" ? d.forecast_24h : d.forecast_7d;
  const points = forecast?.points ?? [];
  const scale = chartScale(
    window.flatMap((h) => [h.market_value, h.min_buyout]),
    points.map((q) => q.mean),
    points.flatMap((q) => [q.lo80, q.hi80]),
  );
  // Values beyond the axis are drawn at its edge, as the Mac's clipped plot.
  const clamp = (v: number) => Math.min(scale.hi, Math.max(scale.lo, v));
  const end = Math.max(now, points[points.length - 1]?.at ?? now);
  const marketName = L("Mercato", "Market");
  const minName = L("Minimo", "Min");
  const forecastName = L("Previsione", "Forecast");
  const series: Series[] = [
    { name: marketName, points: window.map((h) => ({ x: h.at, y: clamp(h.market_value) })), color: "var(--gold)", width: 2 },
    { name: minName, points: window.map((h) => ({ x: h.at, y: clamp(h.min_buyout) })), color: "color-mix(in srgb, var(--emerald) 75%, transparent)", width: 1.2 },
  ];
  if (points.length) series.push({ name: forecastName, points: points.map((q) => ({ x: q.at, y: clamp(q.mean) })), color: "var(--gold-bright)", dashed: true, width: 2 });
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
    caption = L(
      `Storico disponibile dal ${first}: si allunga a ogni aggiornamento. A destra di "ora" la previsione, con la fascia all'80 %.`,
      `History available since ${first}: it grows with every refresh. Right of "now" is the forecast, with its 80 % band.`,
    );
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
            {s.name}
          </span>
        ))}
      </div>
      <TimeChart series={series} bands={bands} rules={rules} height={240} yFormat={chartMoney} legend={false} />
      {caption && <div class="caption">{caption}</div>}
    </div>
  );
}

function ForecastSummary(p: { f: PriceForecast; event: GameEventInfo | undefined }) {
  const f = p.f;
  const last = f.points[f.points.length - 1];
  const confidence = f.confidence === "high" ? L("alta", "high") : f.confidence === "medium" ? L("media", "medium") : L("bassa", "low");
  return (
    <Panel title={L("Previsione", "Forecast")}>
      <div class="row wrap top" style={{ gap: "18px" }}>
        <div class="col" style={{ gap: "1px" }}>
          <div class="mv-big num" style={{ color: Fmt.signedColor(f.expected_change_pct), textAlign: "left" }}>
            {Fmt.percent(f.expected_change_pct)}
          </div>
          <div class="caption">{f.direction === "up" ? L("in salita", "rising") : f.direction === "down" ? L("in discesa", "falling") : L("stabile", "flat")}</div>
        </div>
        {last && (
          <div class="col" style={{ gap: "1px" }}>
            <div style={{ fontSize: "15px", lineHeight: "26px" }}>
              <Coins copper={last.mean} />
            </div>
            <div class="caption num" style={{ textAlign: "left" }}>{`80%: ${Fmt.money(last.lo80)} – ${Fmt.money(last.hi80)}`}</div>
          </div>
        )}
        <div class="col" style={{ gap: "1px", alignItems: "flex-end", textAlign: "right", marginLeft: "auto" }}>
          <div class="small" style={{ fontWeight: 500 }}>{modelName(f.model)}</div>
          <div class="caption">{L("affidabilità ", "confidence ") + confidence + (f.mase !== null ? ` · MASE ${f.mase.toFixed(2)}` : "")}</div>
        </div>
      </div>
      <div class="small detail-text">{modelMeaning(f, p.event)}</div>
      <div class="caption">
        {L(
          "Modello scelto con backtest sullo storico locale (MASE < 1 batte la previsione ingenua). La fascia mostra l'incertezza: non è una garanzia.",
          "Model chosen by backtesting on local history (MASE < 1 beats the naive forecast). The band shows the uncertainty: not a guarantee.",
        )}
      </div>
    </Panel>
  );
}

/** Every reference price side by side, as traders compare them. */
function References(p: { refs: PriceRefInfo[] }) {
  const marketValue = p.refs.find((r) => r.kind === "market")?.value;
  return (
    <Panel title={L("Riferimenti di prezzo", "Price references")}>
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
                  {`${pct >= 0 ? "+" : ""}${pct.toFixed(0)}%`}
                </div>
              )}
            </div>
          );
        })}
      </div>
      <div class="caption">
        {L(
          "Le altre case d'aste sono quelle della stessa regione e ruleset, all'ultimo aggiornamento (massimo 2 giorni).",
          "Other houses are those of the same region and ruleset, at their last refresh (at most 2 days old).",
        )}
      </div>
    </Panel>
  );
}

function LiquidityPanel(p: { l: LiquidityInfo }) {
  const l = p.l;
  return (
    <Panel title={L("Liquidità", "Liquidity")} trailing={<Chip text={Fmt.liquidity(l.grade)} color={Fmt.liquidityColor(l.grade)} />}>
      <div class="mv-stats">
        <Stat label={L("Venduti al giorno", "Sold per day")} value={Fmt.number(l.sold_per_day)} />
        <Stat label={L("Giro d'affari al giorno", "Turnover per day")} value={Fmt.money(l.turnover_per_day)} />
        <Stat label={L("Giorni di offerta", "Days of supply")} value={Fmt.days(l.days_of_supply)} />
      </div>
    </Panel>
  );
}

function Stats(p: { d: ItemDetail }) {
  const q = p.d.quote;
  const s = p.d.stats_14d;
  const half = p.d.half_life_hours;
  return (
    <Panel title={L("Statistiche 14 giorni", "14-day statistics")}>
      <div class="mv-stats">
        {q && (
          <>
            <Stat label={L("Minimo", "Min")} value={Fmt.money(q.min_buyout)} />
            <Stat label={L("Mercato", "Market")} value={Fmt.money(q.market_value)} />
            <Stat label={L("Mediana", "Median")} value={Fmt.money(q.median)} />
            <Stat label={L("Quantità", "Quantity")} value={String(q.quantity)} />
            <Stat label={L("Aste", "Auctions")} value={String(q.auctions)} />
            <Stat label={L("Venduti/g", "Sold/day")} value={Fmt.number(q.sold_per_day)} />
          </>
        )}
        {s && (
          <>
            <Stat label={L("Mediana 14g", "14d median")} value={Fmt.money(s.median)} />
            <Stat label={L("Volatilità", "Volatility")} value={s.volatility !== null ? Fmt.percent(s.volatility * 100, false) : "—"} />
            <Stat label={L("Trend/giorno", "Trend/day")} value={Fmt.percent(s.trend_pct_per_day)} />
            <Stat label="Z-score" value={Fmt.number(s.z_score, 2)} />
            <Stat label="7d" value={Fmt.percent(s.change_7d)} />
            <Stat label={L("Ritorno alla media", "Mean reversion")} value={half !== null ? `${half.toFixed(0)} h` : "—"} />
          </>
        )}
      </div>
    </Panel>
  );
}

function Watch(p: { d: ItemDetail }) {
  const d = p.d;
  // The fields commit on Enter or when they lose focus (before a click on a
  // button lands): the latest values are kept here for the buttons.
  const below = useRef<number | null>(d.alert_below);
  const above = useRef<number | null>(d.alert_above);
  const fieldKey = `${d.item.id}-${d.alert_below}-${d.alert_above}`;
  return (
    <Panel title={L("Osservazione e avvisi", "Watch and alerts")}>
      <div class="row wrap">
        <MoneyField key={`b-${fieldKey}`} value={d.alert_below} placeholder={L("Avvisa sotto", "Alert below")} width={130} onChange={(v) => (below.current = v)} />
        <MoneyField key={`a-${fieldKey}`} value={d.alert_above} placeholder={L("Avvisa sopra", "Alert above")} width={130} onChange={(v) => (above.current = v)} />
        <div class="row" style={{ marginLeft: "auto" }}>
          {d.watched && (
            <button
              class="btn"
              onClick={() =>
                void act(async () => {
                  await engine.unwatch(market(), d.item.id);
                  await call("app.reload");
                })
              }
            >
              {L("Smetti di osservare", "Unwatch")}
            </button>
          )}
          <button
            class="btn primary"
            onClick={() =>
              void act(async () => {
                await engine.watch(market(), d.item.id, below.current, above.current);
                await call("app.reload");
              })
            }
          >
            {d.watched ? L("Aggiorna avvisi", "Update alerts") : L("Osserva", "Watch")}
          </button>
        </div>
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
              <span class="caption num">{L("costo ", "cost ") + Fmt.money(c.cost)}</span>
              <Money copper={c.profit} signed />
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
            <span class="num">{h.quantity}</span>
          </div>
        ))}
      </div>
    </Panel>
  );
}
