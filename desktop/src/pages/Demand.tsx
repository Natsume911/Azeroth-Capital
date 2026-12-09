// Demand by player level, inferred from what the market buys. Ported from
// the Mac app's DemandView.swift.

import "./Demand.css";
import { ArrowUpRight, ChartColumn, RotateCcwClock, Users } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { engine, type DemandInfo, type DemandItemInfo, type LevelForecastInfo, type LevelPoint } from "../generated/engine";
import { Coins, EmptyState, MetricTile, Panel, Spinner, Table, TileGrid, byNum, byText, type Column } from "../components/ui";

const signed = (v: number, digits: number) => `${v >= 0 ? "+" : ""}${v.toFixed(digits)}`;
const signedPct = (v: number, digits = 0) => `${signed(v, digits)}%`;
const pct = (share: number) => `${(share * 100).toFixed(0)}%`;
/** Green up, red down, grey within `still` of zero. */
const moveColor = (v: number, still: number) => (Math.abs(v) < still ? "var(--secondary)" : v > 0 ? "var(--profit)" : "var(--loss)");

export function DemandPage() {
  const load = useLoad(() => engine.demand(market()), []);
  const d = load.data;
  const f = d?.levels;
  return (
    <div class={`page dm-page ${d && !f ? "fill" : ""}`}>
      {d && f ? (
        <>
          <Metrics d={d} f={f} />
          <div class="dm-split">
            <Brackets f={f} />
            <div class="dm-side">
              <MedianPanel series={d.median_series} />
              <ArmorPanel f={f} />
            </div>
          </div>
          <ItemsPanel
            title={L(`Materiali: domanda attesa tra ${Math.trunc(f.horizon_days)} giorni`, `Materials: expected demand in ${Math.trunc(f.horizon_days)} days`)}
            note={L(
              "Quanto ogni materiale viene consumato dai craft di ciascuna fascia di livello, pesato su come le fasce stanno cambiando.",
              "How much each material is consumed by the crafts of each level range, weighted by how the ranges are moving.",
            )}
            rows={d.materials}
          />
          <ItemsPanel
            title={L("Oggetti delle fasce in crescita", "Items of the growing level ranges")}
            note={L("Equipaggiamento e consumabili richiesti dalle fasce di livello che stanno guadagnando compratori.", "Gear and consumables wanted by the level ranges gaining buyers.")}
            rows={d.rising_items}
          />
          <div class="caption dm-method">
            {L(
              "Come funziona: non esiste un censimento pubblico dei giocatori, ma la casa d'aste mostra dove sono. Ogni oggetto con un livello richiesto vende a personaggi di quel livello: pesando le vendite giornaliere si ottiene la distribuzione dei compratori attivi. Il confronto con una settimana fa dà la direzione, proiettata a due settimane con un limite al raddoppio. È una stima dal mercato reale, non un dato ufficiale; con più storico diventa più affidabile.",
              "How it works: there is no public census of players, but the auction house shows where they are. Every item with a required level sells to characters of that level: weighting daily sales gives the distribution of active buyers. Comparing with a week ago gives the direction, projected two weeks ahead and capped at doubling. It is an estimate from the real market, not official data; more history makes it more reliable.",
            )}
          </div>
        </>
      ) : d ? (
        <EmptyState
          icon={Users}
          title={L("Serve qualche aggiornamento del mercato", "A few market refreshes are needed")}
          message={L(
            "La previsione nasce dalle vendite reali: a ogni aggiornamento l'app registra quanto vendono gli oggetti di ciascun livello. Dopo un giorno compare la distribuzione, dopo una settimana la tendenza.",
            "The forecast comes from real sales: at each refresh the app records how much the items of each level sell. After a day the distribution appears, after a week the trend.",
          )}
        />
      ) : load.loading ? (
        <div class="empty">
          <Spinner />
        </div>
      ) : null}
    </div>
  );
}

function Metrics(p: { d: DemandInfo; f: LevelForecastInfo }) {
  const { d, f } = p;
  const horizon = Math.trunc(f.horizon_days);
  const volume = (f.total_factor - 1) * 100;
  return (
    <div class="dm-kpis">
      <TileGrid>
        <MetricTile
          title={L("Livello mediano", "Median level")}
          value={f.median_level !== null ? f.median_level.toFixed(1) : "—"}
          detail={f.level_velocity !== null ? L(`${signed(f.level_velocity, 2)} livelli al giorno`, `${signed(f.level_velocity, 2)} levels a day`) : L("tendenza dopo una settimana", "trend after a week")}
          tint="var(--gold)"
          icon={Users}
        />
        <MetricTile
          title={L(`Tra ${horizon} giorni`, `In ${horizon} days`)}
          value={f.projected_median !== null ? f.projected_median.toFixed(1) : "—"}
          detail={L("livello mediano previsto", "projected median level")}
          icon={ArrowUpRight}
        />
        <MetricTile
          title={L("Volume", "Volume")}
          value={signedPct(volume, 0)}
          detail={L("vendite previste di oggetti con livello", "projected sales of leveled items")}
          tint={Fmt.signedColor(Math.trunc((f.total_factor - 1) * 1000))}
          icon={ChartColumn}
        />
        <MetricTile
          title={L("Dati", "Data")}
          value={String(d.profiles)}
          detail={L(`profili su ${d.history_days.toFixed(0)} giorni`, `profiles over ${d.history_days.toFixed(0)} days`)}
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
        <Legend text={L(`${Math.trunc(f.window_days)} giorni fa`, `${Math.trunc(f.window_days)} days ago`)} cls="before" />
        <Legend text={L("oggi", "today")} cls="today" />
        <Legend text={L(`tra ${Math.trunc(f.horizon_days)} giorni`, `in ${Math.trunc(f.horizon_days)} days`)} cls="projected" />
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
                {signedPct(change, 0)}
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
            <span>{(s[0]?.level ?? 0).toFixed(1)}</span>
            <span>{(s[s.length - 1]?.level ?? 0).toFixed(1)}</span>
          </div>
        </div>
      ) : (
        <div class="muted" style={{ fontSize: "13px" }}>
          {L("Serve più storico.", "More history is needed.")}
        </div>
      )}
    </Panel>
  );
}

function ArmorPanel(p: { f: LevelForecastInfo }) {
  return (
    <Panel title={L("Tipo di armatura richiesto", "Armor type in demand")}>
      <div class="dm-armor">
        {p.f.armor.map((a) => {
          const delta = a.share_before !== null ? (a.share - a.share_before) * 100 : null;
          return (
            <div key={a.kind} class="dm-armor-row">
              <span class="grow">{Fmt.armor(a.kind)}</span>
              <span class="num">{pct(a.share)}</span>
              {delta !== null && (
                <span class="num dm-delta" style={{ color: moveColor(delta, 0.5) }}>
                  {signed(delta, 1)}
                </span>
              )}
            </div>
          );
        })}
      </div>
      <div class="dm-caption2">
        {L(
          "Indica le classi che comprano: stoffa per maghi, sacerdoti e stregoni; cuoio per druidi e ladri (e cacciatori e sciamani prima del 40); maglia per cacciatori e sciamani dal 40; piastre per guerrieri e paladini dal 40.",
          "Hints at the classes buying: cloth for mages, priests and warlocks; leather for druids and rogues (and hunters and shamans before 40); mail for hunters and shamans from 40; plate for warriors and paladins from 40.",
        )}
      </div>
    </Panel>
  );
}

function ItemsPanel(p: { title: string; note: string; rows: DemandItemInfo[] }) {
  const columns: Column<DemandItemInfo>[] = [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((r) => r.name),
      render: (r) => (
        <a class="dm-item" onClick={() => store.openItem(r.item_id)} title={r.name}>
          {r.name}
        </a>
      ),
    },
    { key: "range", title: L("Fascia", "Range"), num: true, width: 80, sort: byText((r) => r.main_bracket), render: (r) => r.main_bracket },
    { key: "sold", title: L("Venduti/giorno", "Sold/day"), num: true, width: 110, sort: byNum((r) => r.sold_per_day), render: (r) => Fmt.number(r.sold_per_day) },
    { key: "price", title: L("Prezzo", "Price"), num: true, width: 120, sort: byNum((r) => r.market_value), render: (r) => <Coins copper={r.market_value} /> },
    { key: "flow", title: L("Oro al giorno", "Gold a day"), num: true, width: 130, sort: byNum((r) => r.daily_flow), render: (r) => Fmt.gold(r.daily_flow) },
    {
      key: "outlook",
      title: L("Domanda attesa", "Expected demand"),
      num: true,
      width: 130,
      sort: byNum((r) => r.outlook),
      render: (r) => <span style={{ color: moveColor(r.outlook, 0.03) }}>{signedPct(r.outlook * 100, 0)}</span>,
    },
  ];
  return (
    <Panel title={p.title}>
      {p.rows.length === 0 ? (
        <div class="muted" style={{ fontSize: "13px" }}>
          {L("Niente da mostrare con i dati attuali.", "Nothing to show with the current data.")}
        </div>
      ) : (
        <Table rows={p.rows} columns={columns} rowKey={(r) => r.item_id} maxHeight="372px" />
      )}
      <div class="caption">{p.note}</div>
    </Panel>
  );
}
