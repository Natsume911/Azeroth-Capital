// Demand by player level, inferred from what the market buys. Ported from
// the Mac app's DemandView.swift.

import "./Demand.css";
import { ChartColumn, RotateCcwClock, Users } from "lucide-preact";
import { L, Lf, isOne } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { NoRows } from "../components/NoRows";
import { engine, type DemandInfo, type DemandItemInfo, type LevelForecastInfo, type LevelPoint, type QuestGoodInfo } from "../generated/engine";
import { Coins, EmptyState, ItemName, MetricTile, Panel, Table, TileGrid, byNum, byText, type Column } from "../components/ui";

const pct = (share: number) => Fmt.ratio(share);
/** Green up, red down, grey within `still` of zero. */
const moveColor = (v: number, still: number) => (Math.abs(v) < still ? "var(--secondary)" : v > 0 ? "var(--profit)" : "var(--loss)");

/** Whether a week of data says where the levels go: before it every change would read 0%, which nobody measured. */
const trendKnown = (f: LevelForecastInfo) => f.level_velocity !== null;

export function DemandPage() {
  const load = useLoad(() => engine.demand(market()), []);
  const d = load.data;
  const f = d?.levels;
  return (
    <div class={`page dm-page ${d && !f ? "fill" : ""}`}>
      {d && f ? (
        <>
          <Metrics d={d} f={f} />
          <ItemsPanel
            title={Lf("Materiali: domanda attesa tra {days} giorni", "Materials: expected demand in {days} days", { days: Math.trunc(f.horizon_days) })}
            note={L(
              "Quanto ogni materiale viene consumato dalle creazioni di ciascuna fascia di livello, pesato su come le fasce stanno cambiando.",
              "How much each material is consumed by the crafts of each level range, weighted by how the ranges are moving.",
            )}
            // What the crafts use, not what passes through the house: not «Sold/day» times the price.
            flow={L("Usati al giorno, in oro", "Used a day, in gold")}
            rows={d.materials}
            known={trendKnown(f)}
          />
          <QuestPanel rows={d.quest_goods} />
          <ItemsPanel
            title={L("Oggetti delle fasce in crescita", "Items of the growing level ranges")}
            note={L("Equipaggiamento e consumabili richiesti dalle fasce di livello che stanno guadagnando compratori.", "Gear and consumables wanted by the level ranges gaining buyers.")}
            flow={L("Oro al giorno", "Gold a day")}
            rows={d.rising_items}
            known={trendKnown(f)}
          />
          <div class="dm-split">
            <Brackets f={f} />
            <div class="dm-side">
              <MedianPanel series={d.median_series} />
              <ArmorPanel f={f} />
            </div>
          </div>
        </>
      ) : d ? (
        <EmptyState art="moon"
          icon={Users}
          title={L("Serve qualche aggiornamento del mercato", "A few market refreshes are needed")}
          message={L(
            "La previsione nasce dalle vendite reali: a ogni aggiornamento l'app registra quanto vendono gli oggetti di ciascun livello. Dopo un giorno compare la distribuzione, dopo una settimana la tendenza.",
            "The forecast comes from real sales: at each refresh the app records how much the items of each level sell. After a day the distribution appears, after a week the trend.",
          )}
        />
      ) : (
        <NoRows of={load} sheet failed={L("Questa pagina non si è caricata.", "This page did not load.")}>
          {null}
        </NoRows>
      )}
    </div>
  );
}

function Metrics(p: { d: DemandInfo; f: LevelForecastInfo }) {
  const { d, f } = p;
  const horizon = Math.trunc(f.horizon_days);
  const volume = (f.total_factor - 1) * 100;
  const level = (v: number | null) => (v !== null ? Fmt.number(v, 0) : "—");
  return (
    <div class="dm-kpis">
      <TileGrid>
        <MetricTile
          title={L("Livello mediano", "Median level")}
          value={f.projected_median !== null ? `${level(f.median_level)} → ${level(f.projected_median)}` : level(f.median_level)}
          detail={
            f.projected_median !== null && f.level_velocity !== null
              ? Lf("oggi → tra {horizon} giorni", "today → in {horizon} days", { horizon }) + Lf(" · {level_velocity} livelli al giorno", " · {level_velocity} levels a day", { level_velocity: Fmt.signed(f.level_velocity, 2) })
              : L("tendenza dopo una settimana", "trend after a week")
          }
          tint="var(--gold)"
          icon={Users}
          help={L(
            "Come funziona: non esiste un censimento pubblico dei giocatori, ma la casa d'aste mostra dove sono. Ogni oggetto con un livello richiesto vende a personaggi di quel livello: pesando le vendite giornaliere si ottiene la distribuzione dei compratori attivi. Il confronto con una settimana fa dà la direzione, proiettata a due settimane con un limite al raddoppio. È una stima dal mercato reale, non un dato ufficiale; con più storico diventa più affidabile.",
            "How it works: there is no public census of players, but the auction house shows where they are. Every item with a required level sells to characters of that level: weighting daily sales gives the distribution of active buyers. Comparing with a week ago gives the direction, projected two weeks ahead and capped at doubling. It is an estimate from the real market, not official data; more history makes it more reliable.",
          )}
        />
        {Math.round(volume) !== 0 && Number.isFinite(volume) && (
          <MetricTile
            title={L("Volume", "Volume")}
            value={Fmt.percent(volume, true, 0)}
            detail={L("vendite previste di oggetti con livello", "projected sales of leveled items")}
            tint={Fmt.signedColor(Math.trunc((f.total_factor - 1) * 1000))}
            icon={ChartColumn}
          />
        )}
        <MetricTile
          title={L("Dati", "Data")}
          value={Fmt.int(d.profiles)}
          detail={
            isOne(d.profiles)
              ? L("rilevazione delle vendite finora", "reading of the sales so far")
              : Lf("rilevazioni delle vendite in {days} giorni", "readings of the sales over {days} days", { days: Fmt.number(Math.max(1, d.history_days), 0) })
          }
          icon={RotateCcwClock}
        />
      </TileGrid>
    </div>
  );
}

function Brackets(p: { f: LevelForecastInfo }) {
  const f = p.f;
  const top = Math.max(Math.max(0, ...f.brackets.map((b) => Math.max(b.share, b.projected_share, b.share_before ?? 0))), 0.01);
  return (
    <Panel title={L("Dove sono i giocatori (per livello)", "Where the players are (by level)")}>
      <div class="dm-legend caption">
        {f.window_days >= 1 && <Legend text={Lf("{days} giorni fa", "{days} days ago", { days: Math.trunc(f.window_days) })} cls="before" />}
        <Legend text={L("oggi", "today")} cls="today" />
        <Legend text={Lf("tra {days} giorni", "in {days} days", { days: Math.trunc(f.horizon_days) })} cls="projected" />
      </div>
      <div class="dm-brackets">
        {f.brackets.map((b) => {
          const change = b.share > 0 ? ((b.projected_share / b.share) * f.total_factor - 1) * 100 : 0;
          return (
            <div key={b.label} class="dm-bracket">
              <span class="dm-label num">{b.label}</span>
              <div class="dm-bars">
                {b.share_before !== null && <BarLine fraction={b.share_before / top} cls="before" />}
                <BarLine fraction={b.share / top} cls="today" />
                <BarLine fraction={b.projected_share / top} cls="projected" />
              </div>
              <span class="dm-share num">{pct(b.share)}</span>
              <span class="dm-change num" style={{ color: moveColor(change, 3) }}>
                {trendKnown(f) ? Fmt.percent(change, true, 0) : "—"}
              </span>
            </div>
          );
        })}
      </div>
    </Panel>
  );
}

function BarLine(p: { fraction: number; cls: string }) {
  const w = Math.min(Math.max(p.fraction, 0), 1) * 100;
  return (
    <div class="dm-bar-track">
      <div class={`dm-bar ${p.cls}`} style={{ width: `max(2px, ${w}%)` }} />
    </div>
  );
}

function Legend(p: { text: string; cls: string }) {
  return (
    <span class="dm-legend-item">
      <span class={`dm-swatch ${p.cls}`} />
      {p.text}
    </span>
  );
}

/** A line stretched to the panel's width, rising green and falling red. */
function WideSparkline(p: { values: number[]; height: number }) {
  const v = p.values;
  const lo = Math.min(...v);
  const hi = Math.max(...v);
  const span = Math.max(hi - lo, 1);
  const w = 100;
  const h = p.height;
  const step = w / (v.length - 1);
  const d = v.map((x, i) => `${i === 0 ? "M" : "L"}${(i * step).toFixed(2)},${(h - 1 - ((x - lo) / span) * (h - 2)).toFixed(2)}`).join(" ");
  const rising = v[v.length - 1] >= v[0];
  return (
    <svg class="dm-spark" viewBox={`0 0 ${w} ${h}`} preserveAspectRatio="none" height={h} aria-hidden="true">
      <path d={d} fill="none" stroke={rising ? "var(--profit)" : "var(--loss)"} stroke-width="1.6" stroke-linejoin="round" vector-effect="non-scaling-stroke" />
    </svg>
  );
}

function MedianPanel(p: { series: LevelPoint[] }) {
  const s = p.series;
  return (
    <Panel title={L("Livello mediano nel tempo", "Median level over time")}>
      {s.length >= 2 ? (
        <div class="col" style={{ gap: "4px" }}>
          <WideSparkline values={s.map((x) => Math.trunc(x.level * 100))} height={54} />
          <div class="row caption num" style={{ justifyContent: "space-between" }}>
            <span>{Fmt.number(s[0]?.level ?? 0, 1)}</span>
            <span>{Fmt.number(s[s.length - 1]?.level ?? 0, 1)}</span>
          </div>
        </div>
      ) : (
        <div class="muted" style={{ fontSize: "0.8125rem" }}>
          {L("Serve più storico.", "More history is needed.")}
        </div>
      )}
    </Panel>
  );
}

function ArmorPanel(p: { f: LevelForecastInfo }) {
  return (
    <Panel
      title={L("Tipo di armatura richiesto", "Armor type in demand")}
      help={L(
        "Indica le classi che comprano: stoffa per maghi, sacerdoti e stregoni; cuoio per druidi e ladri (e cacciatori e sciamani prima del 40); maglia per cacciatori e sciamani dal 40; piastre per guerrieri e paladini dal 40.",
        "Hints at the classes buying: cloth for mages, priests and warlocks; leather for druids and rogues (and hunters and shamans before 40); mail for hunters and shamans from 40; plate for warriors and paladins from 40.",
      )}
    >
      <div class="dm-armor">
        {p.f.armor.map((a) => {
          const delta = a.share_before !== null ? (a.share - a.share_before) * 100 : null;
          return (
            <div key={a.kind} class="dm-armor-row">
              <span class="grow">{Fmt.armor(a.kind)}</span>
              <span class="num">{pct(a.share)}</span>
              {delta !== null && (
                <span class="num dm-delta" style={{ color: moveColor(delta, 0.5) }}>
                  {Fmt.signed(delta, 1)}
                </span>
              )}
            </div>
          );
        })}
      </div>
    </Panel>
  );
}

/** What quests ask players to bring: who buys it and from which level. The gold is always the market's own. */
function QuestPanel(p: { rows: QuestGoodInfo[] }) {
  if (p.rows.length === 0) return null;
  const columns: Column<QuestGoodInfo>[] = [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((r) => r.name),
      render: (r) => (
        <span class="dm-item" title={r.name}>
          <ItemName name={r.name} icon={null} size={20} />
        </span>
      ),
    },
    {
      key: "quest",
      title: L("Missione", "Quest"),
      sort: byText((r) => r.quest),
      render: (r) => (
        <span class="dm-item" title={r.quests > 1 ? Lf("La chiedono {n} missioni, questa per prima.", "{n} quests ask for it, this one first.", { n: r.quests }) : r.quest}>
          {r.units}× {r.quest}
        </span>
      ),
    },
    { key: "level", title: L("Dal livello", "From level"), num: true, width: 100, sort: byNum((r) => r.level), render: (r) => Fmt.int(r.level) },
    { key: "sold", title: L("Venduti/giorno", "Sold/day"), num: true, width: 110, sort: byNum((r) => r.sold_per_day), render: (r) => Fmt.sales(r.sold_per_day) },
    { key: "price", title: L("Prezzo", "Price"), num: true, width: 120, sort: byNum((r) => r.market_value), render: (r) => <Coins copper={r.market_value} /> },
    {
      key: "craft",
      title: L("Se la crei tu", "If you craft it"),
      num: true,
      width: 130,
      sort: byNum((r) => r.craft_profit),
      render: (r) =>
        r.craft_profit !== null ? (
          <span style={{ color: "var(--profit)" }}>
            +<Coins copper={r.craft_profit} />
          </span>
        ) : (
          <span class="muted">—</span>
        ),
    },
    {
      key: "outlook",
      title: L("Domanda attesa", "Expected demand"),
      num: true,
      width: 130,
      sort: byNum((r) => r.outlook),
      render: (r) =>
        r.outlook !== null ? (
          <span style={{ color: moveColor(r.outlook, 0.03) }}>{Fmt.percent(r.outlook * 100, true, 0)}</span>
        ) : (
          <span class="muted" title={L("tendenza dopo una settimana", "trend after a week")}>
            —
          </span>
        ),
    },
  ];
  return (
    <Panel title={L("Merce chiesta dalle missioni", "Goods quests ask for")} help={questHelp()}>
      <Table rows={p.rows} columns={columns} rowKey={(r) => r.item_id} maxHeight="372px" onRow={(r) => store.openItem(r.item_id, r.name)} />
    </Panel>
  );
}

const questHelp = () =>
  L(
    "Le missioni che chiedono merce venduta all'asta dicono chi la compra e da che livello, non quanti giocatori le fanno: il guadagno viene sempre dalle vendite della casa d'aste. Prima ciò che un tuo personaggio sa creare con guadagno, poi ciò che muove più oro.",
    "Quests that ask for auction goods say who buys them and from which level, not how many players do them: the gain always comes from what the auction house sells. First what a character of yours can craft at a profit, then what moves the most gold.",
  );

function ItemsPanel(p: { title: string; note: string; flow: string; rows: DemandItemInfo[]; known: boolean }) {
  const columns: Column<DemandItemInfo>[] = [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((r) => r.name),
      render: (r) => (
        <span class="dm-item" title={r.name}>
          <ItemName name={r.name} icon={null} size={20} />
        </span>
      ),
    },
    { key: "range", title: L("Fascia", "Range"), num: true, width: 80, sort: byText((r) => r.main_bracket), render: (r) => r.main_bracket },
    { key: "sold", title: L("Venduti/giorno", "Sold/day"), num: true, width: 110, sort: byNum((r) => r.sold_per_day), render: (r) => Fmt.sales(r.sold_per_day) },
    { key: "price", title: L("Prezzo", "Price"), num: true, width: 120, sort: byNum((r) => r.market_value), render: (r) => <Coins copper={r.market_value} /> },
    { key: "flow", title: p.flow, num: true, width: 150, sort: byNum((r) => r.daily_flow), render: (r) => <Coins copper={r.daily_flow} /> },
    {
      key: "outlook",
      title: L("Domanda attesa", "Expected demand"),
      num: true,
      width: 130,
      sort: byNum((r) => r.outlook),
      render: (r) =>
        p.known ? (
          <span style={{ color: moveColor(r.outlook, 0.03) }}>{Fmt.percent(r.outlook * 100, true, 0)}</span>
        ) : (
          <span class="muted" title={L("tendenza dopo una settimana", "trend after a week")}>
            —
          </span>
        ),
    },
  ];
  return (
    <Panel title={p.title} help={p.note}>
      {p.rows.length === 0 ? (
        <div class="muted" style={{ fontSize: "0.8125rem" }}>
          {L("Niente da mostrare con i dati attuali.", "Nothing to show with the current data.")}
        </div>
      ) : (
        <Table name={p.title} rows={p.rows} columns={columns} rowKey={(r) => r.item_id} maxHeight="372px" onRow={(r) => store.openItem(r.item_id, r.name)} />
      )}
    </Panel>
  );
}
