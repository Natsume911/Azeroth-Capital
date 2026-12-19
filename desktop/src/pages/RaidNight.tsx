// The raid night on the home page, under the stock for the reset: what a
// character's own raid nights use up (the addon counts, inside raid
// instances, the consumables that leave the bags; moves are not use), a
// typical night at today's prices, craft or buy for each consumable, the
// trend of two weeks of prices and the one line that says when to stock up.
// Before any night is recorded: one sentence, nothing else. The same card as
// the Mac app's RaidNightView.swift.

import { ShoppingCart } from "lucide-preact";
import { L, decimalSeparator, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { engine, type RaidNightInfo, type RaidNightLineInfo } from "../generated/engine";
import { EmptyLine, Panel, Sparkline, Table, byNum, byText, type Column } from "../components/ui";

/** Units a night as the language writes them: «3», «1,5» / «1.5». */
function units(u: number): string {
  if (Math.abs(u - Math.round(u)) < 1e-9) return String(Math.round(u));
  const s = u.toFixed(1);
  return s.replace(".", decimalSeparator());
}

/** The cheaper way and what it saves a unit: «creare −9s», «comprare». */
function cheaper(l: RaidNightLineInfo): string {
  switch (l.cheaper) {
    case "craft":
      return L("creare", "craft") + (l.saving_unit !== null ? ` −${Fmt.coins(l.saving_unit)}` : "");
    case "buy":
      return L("comprare", "buy") + (l.saving_unit !== null && l.saving_unit > 0 ? ` −${Fmt.coins(l.saving_unit)}` : "");
    default:
      return l.craft_unit === null ? L("comprare", "buy") : "—";
  }
}

/** One row a consumable: how many a night, buying and crafting a unit, the cheaper way, a night of it (in the language of the moment). */
const columns = (): Column<RaidNightLineInfo>[] => [
  { key: "name", title: L("Consumabile", "Consumable"), sort: byText((l) => l.name), render: (l) => <span title={l.text}>{l.name}</span> },
  { key: "per_night", title: L("A serata", "A night"), num: true, sort: byNum((l) => l.per_night), render: (l) => units(l.per_night) },
  { key: "buy", title: L("Comprare", "Buy"), num: true, sort: byNum((l) => l.buy_unit), render: (l) => Fmt.coins(l.buy_unit) },
  { key: "craft", title: L("Creare", "Craft"), num: true, sort: byNum((l) => l.craft_unit), render: (l) => Fmt.coins(l.craft_unit) },
  {
    key: "cheaper",
    title: L("Conviene", "Cheaper"),
    render: (l) => <span style={{ color: l.cheaper === "craft" ? "var(--profit)" : "var(--secondary)" }}>{cheaper(l)}</span>,
  },
  { key: "night", title: L("Una serata", "Its night"), num: true, sort: byNum((l) => l.night_best), render: (l) => Fmt.coins(l.night_best) },
];

export function RaidNightPanel(p: { character: string | null }) {
  const raid = useLoad(() => engine.raidNight(market(), p.character), [p.character], { quiet: true });
  const r = raid.data;
  if (!r) return null;
  const title = L("Serata di raid", "Raid night");
  return (
    <Panel class="dx-raid" title={r.character ? `${title} · ${r.character}` : title} help={r.nights > 0 ? r.note : undefined} helpLabel={L("Come si misura", "How it is measured")}>
      {r.nights === 0 ? <EmptyLine text={r.headline} /> : <RaidNightBody r={r} />}
    </Panel>
  );
}

function RaidNightBody(p: { r: RaidNightInfo }) {
  const r = p.r;
  const s = r.stock_up;
  return (
    <div class="dx-plan">
      <div class="dx-plan-head">
        <div class="dx-plan-number">
          <div class="caption dx-figure-label">{L("Una serata tipica, ai prezzi di oggi", "A typical night, at today's prices")}</div>
          <div class="dx-headline selectable">{r.headline}</div>
          <div class="caption">{r.detail}</div>
        </div>
        {r.trend.length >= 2 && (
          <span title={r.trend_text ?? undefined}>
            <Sparkline values={r.trend.map((t) => t.total)} width={96} height={28} />
          </span>
        )}
      </div>
      {s && (
        <button
          type="button"
          class="dx-line dx-plan-line"
          style={{ color: "var(--profit)", fontWeight: 500 }}
          title={Lf("Comprate ora costano {saving} meno che al prezzo solito.", "Bought now they cost {saving} less than at the usual price.", { saving: Fmt.coins(s.saving) })}
          onClick={() => store.openItem(s.item_id, s.name)}
        >
          <span class="dx-plan-icon" aria-hidden="true" style={{ color: "inherit" }}>
            <ShoppingCart size={14} />
          </span>
          <span>{s.text}</span>
        </button>
      )}
      <Table rows={r.lines} columns={columns()} rowKey={(l) => l.item_id} onRow={(l) => store.openItem(l.item_id, l.name)} />
      {r.trend_text && <div class="caption">{r.trend_text}</div>}
    </div>
  );
}
