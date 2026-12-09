// The Overview: net worth, events, gold over time, alerts, stock, the
// market's trend, cooldowns, the best crafts and buys, the characters.
// Ported from the Mac app's DashboardView.swift.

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
import { L } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad, useStore } from "../store";
import { engine, type AlertItem, type CharacterSummary, type CooldownInfo, type Dashboard, type EventItemInfo, type GameEventInfo, type MarketTrendInfo, type MoneyPoint, type StockAdviceInfo, type TrendMoverInfo } from "../generated/engine";
import { Chip, Coins, EmptyState, MetricTile, Money, Panel, Segmented, Spinner, TileGrid } from "../components/ui";
import { TimeChart } from "../components/charts";
import { GoldLink, SetupStep, chooseGameFolder, countdown, dateOnly, dayStart, eventIcon, installAddon, measured, openCrafting, refreshNow, signedPct, stockDetail } from "./DashboardParts";

export function DashboardPage() {
  const dash = useLoad(() => engine.dashboard(market()), [], { quiet: true });
  const d = dash.data;
  if (!d && dash.loading) {
    return (
      <div class="page">
        <div class="empty">
          <Spinner />
        </div>
      </div>
    );
  }
  if (d && (d.quote_count > 0 || d.characters.length > 0)) return <Overview d={d} />;
  return (
    <div class="page fill">
      <EmptyState
        icon={ChartLine}
        title={L("Benvenuto in Azeroth Capital", "Welcome to Azeroth Capital")}
        message={L(
          "Scarica i prezzi del tuo mercato con Aggiorna, poi installa l'addon e importa i tuoi personaggi da Impostazioni. Puoi anche esplorare la demo.",
          "Download your market's prices with Refresh, then install the addon and import your characters from Settings. You can also explore the demo.",
        )}
        action={{ title: L("Aggiorna il mercato", "Refresh the market"), run: refreshNow }}
      />
    </div>
  );
}

function Overview(p: { d: Dashboard }) {
  const d = p.d;
  const { app } = useStore();
  const [setupDismissed, setSetupDismissed] = useState(() => localStorage.getItem("setupDismissed") === "true");
  const [wealthDays, setWealthDays] = useState(30);
  const gold = useLoad(() => engine.goldToday(dayStart()), []);
  const trend = useLoad(() => engine.marketTrend(market()), []);
  const cooldowns = useLoad(() => engine.cooldowns(market()), []);
  const stock = useLoad(() => engine.stockAdvice(market()), []);
  const events = useLoad(() => engine.upcomingEvents(market()), []);
  const wealth = useLoad(() => engine.goldHistory(wealthDays), [wealthDays]);

  const setupDone = d.quote_count > 0 && !!app?.wow_folder && app?.addon_status === "current" && app?.last_game_sync != null;
  const eventList = events.data ?? [];
  const wealthPoints = wealth.data ?? [];

  return (
    <div class="page">
      {app && !setupDismissed && !app.demo && !setupDone && (
        <SetupPanel
          d={d}
          onHide={() => {
            localStorage.setItem("setupDismissed", "true");
            setSetupDismissed(true);
          }}
        />
      )}
      <div class="dx-kpis">
        <TileGrid>
          <MetricTile
            title={L("Patrimonio", "Net worth")}
            value={Fmt.gold(d.gold + d.goods_market_value)}
            detail={L("liquidabile ", "liquidation ") + Fmt.gold(d.gold + d.goods_liquidation_value)}
            tint="var(--gold)"
            icon={Banknote}
          />
          <MetricTile
            title={L("Oro", "Gold")}
            value={Fmt.gold(d.gold)}
            detail={d.characters.length === 1 ? L("1 personaggio", "1 character") : L(`${d.characters.length} personaggi`, `${d.characters.length} characters`)}
            icon={CircleDollarSign}
          />
          <MetricTile title={L("Merci", "Goods")} value={Fmt.gold(d.goods_market_value)} detail={L("a valore di mercato", "at market value")} icon={Package} />
          {gold.data && (
            <MetricTile
              title={L("Oro oggi", "Gold today")}
              value={(gold.data.change >= 0 ? "+" : "") + Fmt.gold(gold.data.change)}
              detail={L("vendite ", "sales ") + Fmt.gold(gold.data.sales) + " · " + L("acquisti ", "buys ") + Fmt.gold(gold.data.purchases)}
              tint={Fmt.signedColor(gold.data.change)}
              icon={Sun}
            />
          )}
          <MetricTile
            title={L("Flusso 7 giorni", "7-day flow")}
            value={Fmt.gold(d.net_flow_7d)}
            detail={L("30 giorni ", "30 days ") + Fmt.gold(d.net_flow_30d)}
            tint={Fmt.signedColor(d.net_flow_7d)}
            icon={ArrowUpDown}
          />
          <MetricTile title={L("Mercato", "Market")} value={String(d.quote_count)} detail={L("oggetti quotati · ", "items quoted · ") + Fmt.age(d.snapshot_at)} icon={Landmark} />
        </TileGrid>
      </div>

      {eventList.some((e) => e.kind !== "reset") && <EventsPanel events={eventList} />}
      {wealthPoints.length >= 2 && <WealthPanel points={wealthPoints} days={wealthDays} onDays={setWealthDays} />}

      <div class="dx-grid">
        <AlertsPanel alerts={d.alerts} />
        <StockPanel stock={stock.data ?? []} />
        <TrendPanel trend={trend.data ?? null} />
        <CooldownPanel cooldowns={cooldowns.data ?? []} />
        <TopCrafts d={d} />
        <TopFlips d={d} />
        <CharactersPanel d={d} />
      </div>

      <div class="dx-health">
        <span>
          <Book size={13} />
          {`${d.recipe_count} ` + L("ricette nel catalogo", "recipes in catalogue")}
        </span>
        <span>
          <RotateCcwClock size={13} />
          {L(`${d.history_days.toFixed(0)} giorni di storico`, `${d.history_days.toFixed(0)} days of history`)}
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
        {p.events.map((e) => {
          const Icon = eventIcon(e.kind);
          const onSale = e.items.filter((i) => i.item_id !== null);
          const missing = e.items.filter((i) => i.item_id === null).map((i) => i.name);
          const m = measured(e);
          return (
            <div key={e.id} class="dx-event">
              <div class="dx-event-head">
                <Icon size={15} />
                <span class="title dx-callout">{e.title}</span>
                <span class="dx-callout num" style={{ color: "var(--gold)" }}>
                  {countdown(e.starts_at)}
                </span>
                <span class="caption num">{Fmt.date(e.starts_at)}</span>
              </div>
              <div class="caption selectable">{e.detail}</div>
              {e.ends_at !== null && <div class="caption">{L("Fino al ", "Until ") + dateOnly(e.ends_at) + "."}</div>}
              {/* A date Blizzard did not announce is said to be one. */}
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
          );
        })}
      </div>
    </Panel>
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
    <button class="dx-event-item" disabled={i.item_id === null} onClick={() => i.item_id !== null && store.openItem(i.item_id)} title={i.name + " — " + i.why}>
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

// ------------------------------------------------------------ first steps

function SetupPanel(p: { d: Dashboard; onHide: () => void }) {
  const { app } = useStore();
  if (!app) return null;
  const folder = app.wow_folder !== null;
  return (
    <Panel title={L("Primi passi", "First steps")} trailing={<GoldLink onClick={p.onHide}>{L("Nascondi", "Hide")}</GoldLink>}>
      <div class="dx-setup">
        <SetupStep done={p.d.quote_count > 0} title={L("Prezzi del mercato scaricati", "Market prices downloaded")} detail={L("Premi Aggiorna (Ctrl+R).", "Press Refresh (Ctrl+R).")}>
          <button class="btn" onClick={refreshNow}>
            {L("Aggiorna", "Refresh")}
          </button>
        </SetupStep>
        <SetupStep done={folder} title={L("Cartella del gioco scelta", "Game folder chosen")} detail={L("La cartella _forever_ dentro World of Warcraft.", "The _forever_ folder inside World of Warcraft.")}>
          <button class="btn" onClick={chooseGameFolder}>
            {L("Scegli…", "Choose…")}
          </button>
        </SetupStep>
        <SetupStep done={app.addon_status === "current"} title={L("Addon installato", "Addon installed")} detail={L("Poi in gioco attivalo in AddOns, nella schermata dei personaggi.", "Then enable it in game under AddOns, on the character screen.")}>
          {folder && (
            <button class="btn" onClick={installAddon}>
              {L("Installa", "Install")}
            </button>
          )}
        </SetupStep>
        <SetupStep
          done={app.last_game_sync !== null}
          title={L("Primo salvataggio dal gioco", "First save from the game")}
          detail={L(
            "Entra con un personaggio, apri banca e posta, poi scrivi /reload: l'app importa tutto da sola.",
            "Log in with a character, open the bank and the mailbox, then type /reload: the app imports everything by itself.",
          )}
        />
        <SetupStep done={app.has_credentials} title={L("Account Battle.net (facoltativo)", "Battle.net account (optional)")} detail={L("Tutti i personaggi dell'account, con livelli e ricette.", "Every character of the account, with levels and recipes.")}>
          <button class="btn" onClick={() => store.go("settings")}>
            {L("Impostazioni", "Settings")}
          </button>
        </SetupStep>
      </div>
    </Panel>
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
            { value: 7, label: L("7g", "7d") },
            { value: 30, label: L("30g", "30d") },
            { value: 90, label: L("90g", "90d") },
          ]}
          onChange={p.onDays}
        />
      }
    >
      <div class="dx-wealth-head">
        <span class="big">{Fmt.gold(last)}</span>
        <span class="dx-callout num" style={{ color: Fmt.signedColor(delta) }}>
          {(last >= first ? "+" : "") + Fmt.gold(delta)}
        </span>
        {first > 0 && <span class="dx-callout num muted">{signedPct((delta / first) * 100, 1)}</span>}
      </div>
      <div aria-label={L("Grafico dell'oro nel tempo", "Chart of gold over time")}>
        <TimeChart
          height={170}
          legend={false}
          series={[{ name: L("Oro", "Gold"), points: p.points.map((q) => ({ x: q.at, y: q.copper / 10_000 })), color: "var(--gold)", area: true, width: 2 }]}
          yFormat={(v) => `${Math.trunc(v)}g`}
        />
      </div>
    </Panel>
  );
}

// ---------------------------------------------------------------- panels

/** What to do with the materials the characters own. */
function StockPanel(p: { stock: StockAdviceInfo[] }) {
  return (
    <Panel title={L("Le tue scorte", "Your stock")} trailing={<GoldLink onClick={() => store.go("crafting")}>Crafting Lab</GoldLink>}>
      {p.stock.length === 0 ? (
        <div class="dx-callout muted">
          {L(
            "Importa i personaggi con l'addon: qui vedrai cosa conviene craftare, vendere o tenere tra borse, banche e posta.",
            "Import your characters with the addon: here you will see what to craft, sell or keep across bags, banks and mail.",
          )}
        </div>
      ) : (
        <div class="dx-list">
          {p.stock.slice(0, 4).map((a) => (
            <div key={a.item_id} class="dx-line dx-callout">
              <span class="dx-chip-col">
                <Chip text={Fmt.stockAction(a.action)} color={Fmt.stockColor(a.action)} />
              </span>
              <div class="lead">
                <span class="dx-1line">{`${a.name} ×${a.quantity}`}</span>
                <span class="caption dx-clamp2" title={stockDetail(a)}>
                  {stockDetail(a)}
                </span>
              </div>
              <div class="trail">
                <Coins copper={a.value} />
              </div>
            </div>
          ))}
        </div>
      )}
    </Panel>
  );
}

function TrendPanel(p: { trend: MarketTrendInfo | null }) {
  const t = p.trend;
  return (
    <Panel title={L("Tendenza del mercato (24 h)", "Market trend (24 h)")}>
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
                  {signedPct(t.index_change_24h, 1)}
                </div>
                <div class="dx-caption2">{L("indice ponderato", "weighted index")}</div>
              </div>
            )}
          </div>
          <div class="dx-movers">
            <Movers title={L("In salita", "Rising")} list={t.gainers} />
            <Movers title={L("In discesa", "Falling")} list={t.losers} />
          </div>
          <div class="dx-caption2">
            {L(
              "Solo oggetti liquidi (almeno 3 vendite al giorno e 10 unità in vendita). Mediana dell'ultimo giorno contro quella del giorno prima; stabili entro ±3%; esclusi i salti oltre +200% o −90%, dovuti a inserzioni isolate.",
              "Only liquid items (at least 3 sales a day and 10 units listed). The last day's median against the day before; stable within ±3%; jumps beyond +200% or −90%, caused by isolated listings, are left out.",
            )}
          </div>
        </>
      ) : (
        <div class="dx-callout muted">{L("Serve almeno un giorno di storico per la tendenza.", "The trend needs at least a day of history.")}</div>
      )}
    </Panel>
  );
}

function Movers(p: { title: string; list: TrendMoverInfo[] }) {
  return (
    <div style={{ minWidth: 0 }}>
      <h4>{p.title}</h4>
      {p.list.length === 0 && <div class="caption">—</div>}
      {p.list.map((m) => (
        <button key={m.item_id} class="dx-mover" onClick={() => store.openItem(m.item_id)}>
          <span class="grow dx-1line">{m.name}</span>
          <span class="num" style={{ color: m.change_24h >= 0 ? "var(--profit)" : "var(--loss)" }}>
            {signedPct(m.change_24h, 0)}
          </span>
        </button>
      ))}
    </div>
  );
}

function CooldownPanel(p: { cooldowns: CooldownInfo[] }) {
  return (
    <Panel title={L("Cooldown delle professioni", "Profession cooldowns")}>
      {p.cooldowns.length === 0 ? (
        <div class="dx-callout muted">
          {L(
            "Nessuna ricetta con cooldown conosciuta. Apri le professioni in gioco con l'addon, o collega l'account Battle.net.",
            "No known recipe with a cooldown. Open your professions in game with the addon, or link your Battle.net account.",
          )}
        </div>
      ) : (
        <div class="dx-list">
          {p.cooldowns.slice(0, 6).map((c, n) => {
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
                    <span class="caption" style={{ color: Fmt.signedColor(c.profit) }}>
                      <Coins copper={c.profit} />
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
  return (
    <Panel title={L("Migliori craft", "Best crafts")} trailing={<GoldLink onClick={() => store.go("crafting")}>Crafting Lab</GoldLink>}>
      {p.d.top_crafts.length === 0 ? (
        <div class="dx-callout muted">
          {L("Nessun craft redditizio con le ricette note. Importa i personaggi e apri le professioni in gioco.", "No profitable craft with known recipes. Import your characters and open your professions in game.")}
        </div>
      ) : (
        <div class="dx-list divided">
          {p.d.top_crafts.map((c) => (
            <div key={c.spell_id} class="dx-line">
              <div class="lead">
                <span class="dx-1line">{c.name}</span>
                <span class="caption">{Fmt.profession(c.profession)}</span>
              </div>
              <div class="trail">
                <Money copper={c.profit} signed />
                <span class="caption num">{L("al giorno ", "per day ") + Fmt.money(c.daily_potential)}</span>
              </div>
            </div>
          ))}
        </div>
      )}
    </Panel>
  );
}

function TopFlips(p: { d: Dashboard }) {
  return (
    <Panel title={L("Occasioni d'acquisto", "Buying opportunities")} trailing={<GoldLink onClick={() => store.go("trading")}>Trading Desk</GoldLink>}>
      {p.d.top_flips.length === 0 ? (
        <div class="dx-callout muted">{L("Nessuna occasione sopra le soglie impostate.", "No opportunity above your thresholds.")}</div>
      ) : (
        <div class="dx-list divided">
          {p.d.top_flips.map((f) => (
            <div key={f.item_id} class="dx-line">
              <div class="lead">
                <span class="dx-1line">{f.name}</span>
                <span class="caption">{L("sconto ", "discount ") + Fmt.ratio(f.discount) + ` · ${f.quantity}×`}</span>
              </div>
              <div class="trail">
                <Money copper={f.total_profit} signed />
              </div>
            </div>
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
        <div class="dx-callout muted">
          {L(
            "Nessun personaggio. Collega l'account Battle.net da Impostazioni, oppure installa l'addon, entra in gioco, fai /reload e importa.",
            "No characters. Link your Battle.net account in Settings, or install the addon, log in, /reload and import.",
          )}
        </div>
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
    <button class="dx-line" style={{ alignItems: "center" }} onClick={() => openCrafting(c)} title={L(`Apri il Crafting Lab di ${c.name}`, `Open ${c.name}'s Crafting Lab`)}>
      <div class="lead">
        <span class="row" style={{ gap: "6px" }}>
          <span class="dx-callout dx-medium dx-1line">{c.name}</span>
          {c.linked && <Chip text="Battle.net" color="var(--q3)" />}
        </span>
        <span class="caption dx-1line">{`${L("Livello", "Level")} ${c.level} · ${faction(c.faction)} · ${c.professions.join(", ")}`}</span>
      </div>
      <div class="trail">
        {c.profile_only ? <span class="caption">{L("oro con l'addon", "gold via addon")}</span> : <span class="num">{Fmt.gold(c.money)}</span>}
        <span class="dx-caption2">{Fmt.age(c.updated_at)}</span>
      </div>
      <span class="dx-faint" style={{ display: "inline-flex", flex: "none" }}>
        <ChevronRight size={14} />
      </span>
    </button>
  );
}
