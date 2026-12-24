// The Overview: net worth, events, gold over time, alerts, stock, the
// market's trend, cooldowns, the best crafts and buys, the characters.
// Before the first character, "Connect the game" and what the prices alone
// say: no figure of zero for what is not known. Ported from the Mac app's
// DashboardView.swift.

import "./Dashboard.css";
import { useState } from "preact/hooks";
import {
  ArrowDownRight,
  ArrowRight,
  ArrowUpDown,
  ArrowUpRight,
  Banknote,
  BellDot,
  Book,
  ChartLine,
  ChevronRight,
  CircleCheck,
  CircleDollarSign,
  CircleQuestionMark,
  Hourglass,
  Info,
  Landmark,
  Package,
  RadioTower,
  RotateCcwClock,
  Sun,
  TriangleExclamationPoint,
} from "lucide-preact";
import { L, locale, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad, useStore, type Loaded } from "../store";
import { useDashboard, useStage } from "../dashboard";
import { engine, type AlertItem, type CharacterSummary, type CooldownInfo, type Dashboard, type EventItemInfo, type GameEventInfo, type MarketRow, type MarketTrendInfo, type MoneyPoint, type StockAdviceInfo } from "../generated/engine";
import { Chip, Coins, Disclosure, EmptyLine, EmptyState, MetricTile, Money, OutcomeFigure, Panel, Segmented, Spinner, TileGrid, rangeScale } from "../components/ui";
import { NoRows } from "../components/NoRows";
import { TimeChart } from "../components/charts";
import { bigMoves } from "../start";
import { ConnectCard, MOVES_AMONG, PricesAlone, gameAction, movesHelp } from "./Connect";
import { GoldLink, countdown, dateOnly, dayStart, eventIcon, measured, openCrafting, refreshNow, StockRow } from "./DashboardParts";

export function DashboardPage() {
  useStore();
  const dash = useDashboard();
  const { stage, data: d } = useStage();
  if (stage === "connect") return <Unconnected d={d} />;
  if (!d && dash.loading) {
    return (
      <div class="page">
        <div class="empty">
          <Spinner />
        </div>
      </div>
    );
  }
  if (d) return <Overview d={d} />;
  return (
    <div class="page fill">
      <EmptyState art="scale"
        icon={ChartLine}
        title={L("La panoramica non si è caricata", "The overview did not load")}
        message={L("Aggiorna il mercato per riprovare.", "Refresh the market to try again.")}
        action={{ title: L("Aggiorna il mercato", "Refresh the market"), run: refreshNow }}
      />
    </div>
  );
}

/** The Overview before the first character: what connects the game, and what the prices and the calendar say meanwhile. */
function Unconnected(p: { d: Dashboard | undefined }) {
  const events = useLoad(() => engine.upcomingEvents(market()), [], { quiet: true });
  const list = events.data ?? [];
  return (
    <div class="page">
      <ConnectCard data={p.d} />
      <PricesAlone data={p.d} />
      {list.some((e) => e.kind !== "reset") && <EventsPanel events={list} />}
      {p.d && p.d.top_crafts.length > 0 && <TopCrafts d={p.d} />}
    </div>
  );
}

function Overview(p: { d: Dashboard }) {
  const d = p.d;
  const [wealthDays, setWealthDays] = useState(30);
  const gold = useLoad(() => engine.goldToday(dayStart()), [], { keep: "gold_today", account: true });
  const trend = useLoad(() => engine.marketTrend(market()), [], { keep: "market_trend" });
  // The day's moves among what people really trade, as before the first character (PricesAlone).
  const movers = useLoad(async () => (await engine.marketTable(market(), "", "turnover", MOVES_AMONG, "", true)).rows, [], { quiet: true, keep: "traded" });
  const cooldowns = useLoad(() => engine.cooldowns(market()), [], { keep: "cooldowns" });
  const stock = useLoad(() => engine.stockAdvice(market()), [], { keep: "stock_advice" });
  const events = useLoad(() => engine.upcomingEvents(market()), [], { keep: "upcoming_events" });
  const wealth = useLoad(() => engine.goldHistory(wealthDays), [wealthDays], { account: true });

  const eventList = events.data ?? [];
  const wealthPoints = wealth.data ?? [];

  return (
    <div class="page">
      <div class="dx-kpis">
        <TileGrid>
          <MetricTile
            title={L("Patrimonio", "Net worth")}
            value={<Coins copper={d.gold + d.goods_market_value} />}
            detail={L("oro in tasca ", "gold on hand ") + Fmt.coins(d.gold) + " · " + L("se vendi tutto in 7 giorni ", "if you sell it all in 7 days ") + Fmt.coins(d.gold + d.goods_liquidation_value)}
            tint="var(--gold)"
            icon={Banknote}
          />
          <MetricTile
            title={L("Oro", "Gold")}
            value={<Coins copper={d.gold} />}
            detail={d.characters.length === 1 ? L("1 personaggio", "1 character") : Lf("{characters} personaggi", "{characters} characters", { characters: d.characters.length })}
            icon={CircleDollarSign}
          />
          <MetricTile title={L("Merci", "Goods")} value={<Coins copper={d.goods_market_value} />} detail={L("a valore di mercato", "at market value")} icon={Package} />
          {gold.data && (
            <MetricTile
              title={L("Oro oggi", "Gold today")}
              value={<Money copper={gold.data.change} signed />}
              detail={L("vendite ", "sales ") + Fmt.coins(gold.data.sales) + " · " + L("acquisti ", "buys ") + Fmt.coins(gold.data.purchases)}
              icon={Sun}
            />
          )}
          <MetricTile title={L("Flusso 7 giorni", "7-day flow")} value={<Money copper={d.net_flow_7d} signed />} detail={L("30 giorni ", "30 days ") + Fmt.signedCoins(d.net_flow_30d)} icon={ArrowUpDown} help={L("Le vendite meno gli acquisti e le spese scritti in Contabilità negli ultimi 7 giorni. L'oro dei bottini e delle missioni non c'è: per quello guarda «Oro nel tempo».", "Sales less the purchases and costs written in Accounting over the last 7 days. Gold from loot and quests is not in it: for that see “Gold over time”.")} />
          <MetricTile title={L("Mercato", "Market")} value={Fmt.int(d.quote_count)} detail={L("oggetti quotati · ", "items quoted · ") + Fmt.age(d.snapshot_at)} icon={Landmark} />
        </TileGrid>
      </div>

      {wealthPoints.length >= 2 && <WealthPanel points={wealthPoints} days={wealthDays} onDays={setWealthDays} />}
      {eventList.some((e) => e.kind !== "reset") && <EventsPanel events={eventList} />}

      {/* By what can be acted on. Two columns of their own, so that a short
          panel leaves no hole beside a tall one. */}
      <div class="dx-columns">
        <div class="dx-column">
          {d.alerts.length > 0 && <AlertsPanel alerts={d.alerts} />}
          <StockPanel stock={stock} />
          <TopCrafts d={d} />
          <CharactersPanel d={d} />
        </div>
        <div class="dx-column">
          <TopFlips d={d} />
          <CooldownPanel cooldowns={cooldowns} />
          <TrendPanel trend={trend} movers={movers.data ?? null} />
        </div>
      </div>

      <div class="dx-health">
        <span>
          <Book size={13} />
          {`${Fmt.int(d.recipe_count)} ` + L("ricette nel catalogo", "recipes in catalogue")}
        </span>
        <span>
          <RotateCcwClock size={13} />
          {Lf("{history_days} giorni di storico", "{history_days} days of history", { history_days: Fmt.number(d.history_days, 0) })}
        </span>
        <span>
          <RadioTower size={13} />
          {Fmt.source(d.source)}
        </span>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- events

/**
 * What the calendar brings (raid openings, the weekly reset) and the items
 * each event moves, with their prices now.
 */
function EventsPanel(p: { events: GameEventInfo[] }) {
  return (
    <Panel title={L("Eventi", "Events")}>
      <div class="dx-events">
        {p.events.map((e) => (
          <EventRow key={e.id} e={e} />
        ))}
      </div>
    </Panel>
  );
}

/** One line per event; what it moves and why, behind "Dettagli". */
function EventRow(p: { e: GameEventInfo }) {
  const e = p.e;
  const [open, setOpen] = useState(false);
  const Icon = eventIcon(e.kind);
  const onSale = e.items.filter((i) => i.item_id !== null);
  const missing = e.items.filter((i) => i.item_id === null).map((i) => i.name);
  const m = measured(e);
  const more = !!e.detail || e.ends_at !== null || !e.announced || !!m || e.study.length > 0 || e.items.length > 0;
  return (
    <div class="dx-event">
      <div class="dx-event-head">
        <Icon size={15} />
        <span class="title dx-callout dx-1line" title={e.title}>
          {e.title}
        </span>
        {/* A date Blizzard did not announce is said to be one. */}
        {!e.announced && <Chip text={L("non annunciato", "not announced")} color="var(--caution)" title={L("Non annunciato da Blizzard. La data viene da: ", "Not announced by Blizzard. The date comes from: ") + e.source + "."} />}
        <span class="dx-callout num" style={{ color: "var(--gold)" }}>
          {countdown(e.starts_at)}
        </span>
        <span class="caption num">{Fmt.date(e.starts_at)}</span>
        {more && <Disclosure inline title={L("Dettagli", "Details")} open={open} onToggle={setOpen} />}
      </div>
      {open && (
        <div class="dx-event-more">
          {e.detail && <div class="caption selectable">{e.detail}</div>}
          {e.ends_at !== null && <div class="caption">{L("Fino al ", "Until ") + dateOnly(e.ends_at) + "."}</div>}
          {!e.announced && (
            <div class="dx-caption2" style={{ color: "var(--caution)" }}>
              {L("Non annunciato da Blizzard. La data viene da: ", "Not announced by Blizzard. The date comes from: ") + e.source + "."}
            </div>
          )}
          {m && <div class="caption dx-medium" style={{ color: "var(--text)" }}>{m}</div>}
          {/* Day by day, by kind of item, and what the last one did. */}
          {e.study.map((line, i) => (
            <div key={i} class="small selectable">
              {line}
            </div>
          ))}
          {onSale.length > 0 && (
            <div class="dx-event-items">
              {onSale.map((i, n) => (
                <EventItem key={n} i={i} />
              ))}
            </div>
          )}
          {/* Items not on sale here: one line, not a wall of empty rows. */}
          {missing.length > 0 && <div class="dx-caption2 dx-faint">{L("Non in vendita su questa casa d'aste: ", "Not on sale on this auction house: ") + missing.join(", ") + "."}</div>}
        </div>
      )}
    </div>
  );
}

function EventItem(p: { i: EventItemInfo }) {
  const i = p.i;
  const up = i.expect === "up";
  let change = null;
  if (i.change_run_up !== null) {
    const help =
      L("dall'inizio della corsa (2 settimane prima dell'evento)", "since the run-up began (2 weeks before the event)") +
      (i.change_since_start !== null ? " · " + L("dall'inizio: ", "since it started: ") + Fmt.percent(i.change_since_start) : "");
    change = (
      <span class="dx-caption2 num" style={{ color: Fmt.signedColor(i.change_run_up) }} title={help}>
        {Fmt.percent(i.change_run_up)}
      </span>
    );
  } else if (i.change_7d !== null) {
    change = (
      <span class="dx-caption2 num" style={{ color: Fmt.signedColor(i.change_7d) }} title={L("ultimi 7 giorni", "last 7 days")}>
        {Fmt.percent(i.change_7d)}
      </span>
    );
  }
  return (
    <button class="dx-event-item" disabled={i.item_id === null} onClick={() => i.item_id !== null && store.openItem(i.item_id, i.name)} title={i.name + " — " + i.why}>
      <span style={{ color: up ? "var(--profit)" : "var(--loss)", display: "inline-flex", flex: "none" }}>{up ? <ArrowUpRight size={13} /> : <ArrowDownRight size={13} />}</span>
      <span class="grow" style={{ display: "flex", flexDirection: "column" }}>
        <span class="dx-1line">{i.name}</span>
        <span class="dx-caption2 dx-1line">{i.why}</span>
      </span>
      {i.market_value !== null && (
        <span class="caption" style={{ color: "var(--text)" }}>
          <Coins copper={i.market_value} />
        </span>
      )}
      {change}
    </button>
  );
}

// ---------------------------------------------------------------- wealth

/** Gold of all characters over time, as the addon logged it. */
function WealthPanel(p: { points: MoneyPoint[]; days: number; onDays: (d: number) => void }) {
  const first = p.points[0]?.copper ?? 0;
  const last = p.points[p.points.length - 1]?.copper ?? 0;
  const delta = last - first;
  return (
    <Panel
      title={L("Oro nel tempo", "Gold over time")}
      trailing={
        <Segmented
          value={p.days}
          options={[
            { value: 7, label: L("7 gg", "7 d") },
            { value: 30, label: L("30 gg", "30 d") },
            { value: 90, label: L("90 gg", "90 d") },
          ]}
          onChange={p.onDays}
        />
      }
    >
      <div class="dx-wealth-head">
        <span class="big">
          <Coins copper={last} />
        </span>
        <span class="dx-callout">
          <Money copper={delta} signed />
        </span>
        {first > 0 && <span class="dx-callout num muted">{Fmt.percent((delta / first) * 100, true, 1)}</span>}
      </div>
      <div aria-label={L("Grafico dell'oro nel tempo", "Chart of gold over time")}>
        <TimeChart
          height={170}
          legend={false}
          series={[{ name: L("Oro", "Gold"), points: p.points.map((q) => ({ x: q.at, y: q.copper / 10_000 })), color: "var(--gold)", area: true, width: 2 }]}
          yFormat={(v) => `${Math.trunc(v).toLocaleString(locale())}g`}
        />
      </div>
    </Panel>
  );
}

// ---------------------------------------------------------------- panels

/** What to do with the materials the characters own. */
function StockPanel(p: { stock: Loaded<StockAdviceInfo[]> }) {
  const stock = p.stock.data ?? [];
  const stockScale = rangeScale(stock.slice(0, 4).map((a) => a.outcome));
  return (
    <Panel title={L("Le tue scorte", "Your stock")} trailing={<GoldLink onClick={() => store.openProduction("stock")}>{L("Apri Professioni", "Open Professions")}</GoldLink>}>
      {stock.length === 0 ? (
        <NoRows of={p.stock} prices>
          <EmptyLine text={L("Nessuna scorta letta dall'addon.", "No stock read by the addon.")} action={gameAction()} />
        </NoRows>
      ) : (
        <div class="dx-list dx-rows">
          {stock.slice(0, 4).map((a) => (
            <StockRow key={a.item_id} a={a} scale={stockScale} />
          ))}
        </div>
      )}
    </Panel>
  );
}

function TrendPanel(p: { trend: Loaded<MarketTrendInfo>; movers: MarketRow[] | null }) {
  const t = p.trend.data ?? null;
  const moves = bigMoves(p.movers ?? [], 5);
  return (
    <Panel
      title={L("Tendenza del mercato (24 h)", "Market trend (24 h)")}
      help={[
        L(
          "Solo oggetti liquidi (almeno 3 vendite al giorno e 10 unità in vendita). Mediana dell'ultimo giorno contro quella del giorno prima; stabili entro ±3%; esclusi i salti oltre +200% o −90%, dovuti a inserzioni isolate.",
          "Only liquid items (at least 3 sales a day and 10 units listed). The last day's median against the day before; stable within ±3%; jumps beyond +200% or −90%, caused by isolated listings, are left out.",
        ),
        movesHelp(),
      ]}
    >
      {t && t.rising + t.falling + t.stable > 0 ? (
        <>
          <div class="dx-trend-counts dx-callout">
            <span class="count" style={{ color: "var(--profit)" }}>
              <ArrowUpRight size={14} />
              {t.rising}
            </span>
            <span class="count" style={{ color: "var(--loss)" }}>
              <ArrowDownRight size={14} />
              {t.falling}
            </span>
            <span class="count muted">
              <ArrowRight size={14} />
              {t.stable}
            </span>
            {t.index_change_24h !== null && (
              <div class="dx-trend-index">
                <div class="value" style={{ color: Fmt.signedColor(Math.trunc(t.index_change_24h * 100)) }}>
                  {Fmt.percent(t.index_change_24h, true, 1)}
                </div>
                <div class="dx-caption2">{L("indice ponderato", "weighted index")}</div>
              </div>
            )}
          </div>
          {moves.length > 0 && (
            <div class="dx-movers">
              <Movers title={L("In salita", "Rising")} list={moves.filter((m) => m.change_24h! > 0)} />
              <Movers title={L("In discesa", "Falling")} list={moves.filter((m) => m.change_24h! < 0)} />
            </div>
          )}
        </>
      ) : (
        <NoRows of={p.trend} prices failed={L("La tendenza non si è caricata.", "The trend did not load.")}>
          <div class="dx-callout muted">{L("Serve almeno un giorno di storico per la tendenza.", "The trend needs at least a day of history.")}</div>
        </NoRows>
      )}
    </Panel>
  );
}

function Movers(p: { title: string; list: MarketRow[] }) {
  return (
    <div style={{ minWidth: 0 }}>
      <h4>{p.title}</h4>
      {p.list.length === 0 && <div class="caption">—</div>}
      {p.list.map((m) => (
        <button key={m.item_id} class="dx-mover" title={m.name} onClick={() => store.openItem(m.item_id, m.name)}>
          <span class="grow dx-1line">{m.name}</span>
          <span class="num" style={{ color: Fmt.signedColor(m.change_24h) }}>
            {Fmt.percent(m.change_24h, true, 0)}
          </span>
        </button>
      ))}
    </div>
  );
}

function CooldownPanel(p: { cooldowns: Loaded<CooldownInfo[]> }) {
  const cooldowns = p.cooldowns.data ?? [];
  return (
    <Panel title={L("Tempi di ricarica delle professioni", "Profession cooldowns")}>
      {cooldowns.length === 0 ? (
        <NoRows of={p.cooldowns}>
          <div class="dx-callout muted dx-1line" title={L(
              "Nessuna ricetta con tempo di ricarica conosciuta. Apri le professioni in gioco con l'addon, o collega l'account Battle.net.",
              "No known recipe with a cooldown. Open your professions in game with the addon, or link your Battle.net account.",
            )}>
            {L("Nessuna ricetta con tempo di ricarica conosciuta.", "No known recipe with a cooldown.")}
          </div>
        </NoRows>
      ) : (
        <div class="dx-list">
          {cooldowns.slice(0, 6).map((c, n) => {
            // Never seen in the profession window: Battle.net knows the
            // recipe, not when it was last used.
            const unknown = c.ready && c.ready_at === null;
            return (
              <div key={n} class="dx-line dx-callout">
                <span class="dx-icon" style={{ color: unknown ? "var(--caution)" : c.ready ? "var(--profit)" : "var(--secondary)" }}>
                  {unknown ? <CircleQuestionMark size={15} /> : c.ready ? <CircleCheck size={15} /> : <Hourglass size={15} />}
                </span>
                <div class="lead">
                  <span class="dx-1line">{c.name}</span>
                  <span class="caption dx-1line">{unknown ? c.character + " · " + L("apri la professione in gioco", "open the profession in game") : c.character}</span>
                </div>
                <div class="trail">
                  {unknown ? (
                    <span style={{ color: "var(--caution)" }}>{L("da verificare", "to check")}</span>
                  ) : c.ready ? (
                    <span style={{ color: "var(--profit)" }}>{L("pronto", "ready")}</span>
                  ) : c.ready_at !== null ? (
                    <span class="num">{Fmt.until(c.ready_at)}</span>
                  ) : null}
                  {c.profit !== null && (
                    <span class="caption">
                      <Money copper={c.profit} signed />
                    </span>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </Panel>
  );
}

function TopCrafts(p: { d: Dashboard }) {
  const dash = useDashboard();
  return (
    <Panel title={L("Creazioni migliori", "Best crafts")} trailing={<GoldLink onClick={() => store.openProduction("lab")}>{L("Apri Professioni", "Open Professions")}</GoldLink>}>
      {p.d.top_crafts.length === 0 ? (
        <NoRows of={dash} prices>
          <div
            class="dx-callout muted dx-1line"
            title={L("Nessuna creazione redditizia con le ricette note. Importa i personaggi e apri le professioni in gioco.", "No profitable craft with known recipes. Import your characters and open your professions in game.")}
          >
            {L("Nessuna creazione redditizia con le ricette note.", "No profitable craft with known recipes.")}
          </div>
        </NoRows>
      ) : (
        <div class="dx-list divided">
          {p.d.top_crafts.map((c) => (
            <button key={c.spell_id} type="button" class="dx-line" title={c.name} onClick={() => store.openRecipe(c.spell_id)}>
              <span class="lead">
                <span class="dx-1line">{c.name}</span>
                <span class="caption">{Fmt.profession(c.profession)}</span>
              </span>
              <span class="trail">
                <Money copper={c.profit} signed />
                <span class="caption num">
                  {L("al giorno ", "per day ")}
                  <Coins copper={c.daily_potential} />
                </span>
              </span>
            </button>
          ))}
        </div>
      )}
    </Panel>
  );
}

function TopFlips(p: { d: Dashboard }) {
  const dash = useDashboard();
  const scale = rangeScale(p.d.top_flips.map((f) => f.outcome));
  return (
    <Panel title={L("Occasioni d'acquisto", "Buying opportunities")} trailing={<GoldLink onClick={() => store.go("trading")}>{L("Apri Occasioni", "Open Bargains")}</GoldLink>}>
      {p.d.top_flips.length === 0 ? (
        <NoRows of={dash} prices>
          <div class="dx-callout muted">{L("Nessuna occasione sopra le soglie impostate.", "No opportunity above your thresholds.")}</div>
        </NoRows>
      ) : (
        <div class="dx-list divided">
          {p.d.top_flips.map((f) => (
            <button key={f.item_id} type="button" class="dx-line dx-flip" onClick={() => store.openItem(f.item_id, f.name)}>
              <span class="dx-1line dx-flip-name" title={f.name}>{`${Fmt.int(f.quantity)}× ${f.name}`}</span>
              <span class="caption num dx-flip-off">{L("sconto ", "discount ") + Fmt.ratio(f.discount)}</span>
              <OutcomeFigure o={f.outcome} fallback={f.total_profit} loss scale={scale} bar={!store.simple()} />
            </button>
          ))}
        </div>
      )}
    </Panel>
  );
}

function alertIcon(a: AlertItem) {
  if (a.kind === "undercut") return <ArrowDownRight size={15} />;
  if (a.kind === "cooldown_ready") return <Hourglass size={15} />;
  if (a.severity >= 3) return <TriangleExclamationPoint size={15} />;
  if (a.severity === 2) return <BellDot size={15} />;
  return <Info size={15} />;
}

function AlertsPanel(p: { alerts: AlertItem[] }) {
  return (
    <Panel title={L("Avvisi", "Alerts")}>
      {p.alerts.length === 0 ? (
        <div class="dx-callout muted">{L("Tutto tranquillo.", "All quiet.")}</div>
      ) : (
        <div class="dx-list">
          {p.alerts.map((a, n) => (
            <div key={n} class="dx-line">
              <span class="dx-icon" style={{ color: a.severity >= 3 ? "var(--caution)" : a.severity === 2 ? "var(--gold)" : "var(--secondary)" }}>
                {alertIcon(a)}
              </span>
              <div class="lead">
                <span class="dx-callout dx-medium">{a.title}</span>
                <span class="caption selectable">{a.detail}</span>
              </div>
              {a.item_id !== null && (
                <div class="trail">
                  <GoldLink onClick={() => store.openItem(a.item_id!)}>{L("Apri", "Open")}</GoldLink>
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </Panel>
  );
}

function faction(f: string): string {
  const k = f.toLowerCase();
  if (k === "alliance" || k === "horde") return Fmt.house(k);
  return f ? f[0].toUpperCase() + f.slice(1).toLowerCase() : f;
}

function CharactersPanel(p: { d: Dashboard }) {
  return (
    <Panel title={L("Personaggi", "Characters")}>
      {p.d.characters.length === 0 ? (
        <EmptyLine
          text={L("Nessun personaggio.", "No characters.")}
          action={{ title: L("Collega Battle.net", "Link Battle.net"), run: () => store.openSettings("battlenet") }}
        />
      ) : (
        <div class="dx-list">
          {p.d.characters.map((c) => (
            <CharacterRow key={c.id} c={c} />
          ))}
        </div>
      )}
    </Panel>
  );
}

function CharacterRow(p: { c: CharacterSummary }) {
  const c = p.c;
  return (
    <button class="dx-line" style={{ alignItems: "center" }} onClick={() => openCrafting(c)} title={Lf("Apri Professioni per {name}", "Open Professions for {name}", { name: c.name })}>
      <div class="lead">
        <span class="row" style={{ gap: "6px" }}>
          <span class="dx-callout dx-medium dx-1line">{c.name}</span>
          {c.linked && <Chip text="Battle.net" color="var(--q3)" />}
        </span>
        <span class="caption dx-1line">{`${L("Livello", "Level")} ${c.level} · ${faction(c.faction)} · ${c.professions.join(", ")}`}</span>
      </div>
      <div class="trail">
        {c.profile_only ? <span class="caption">{L("oro con l'addon", "gold via addon")}</span> : <Coins copper={c.money} />}
        <span class="dx-caption2">{Fmt.age(c.updated_at)}</span>
      </div>
      <span class="dx-faint" style={{ display: "inline-flex", flex: "none" }}>
        <ChevronRight size={14} />
      </span>
    </button>
  );
}
