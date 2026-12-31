// Vendor flipping: auction listings that cost less than what a merchant pays
// for the same units. The addon finds them during its full scan of the
// auction house; the engine works them out again from the addon's save and
// keeps the record (found, withdrawn, bought, sold to a merchant). Read
// only: every purchase and every sale is the player's click in game.

import "./VendorFlip.css";
import { BadgeCheck, CircleSlash, Info, ScanSearch, Store as StoreIcon, Timer, TrendingUp, TriangleExclamationPoint, Wallet } from "lucide-preact";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { engine, type FlipHeldDto, type FlipHistoryDto, type FlipLineDto, type VendorFlipDto } from "../generated/engine";
import { Chip, Coins, EmptyLine, EmptyState, MetricTile, Money, Panel, Spinner, Table, TileGrid, byNum, byText, type Column, link } from "../components/ui";
import { gameAction } from "./Connect";

/** A span of time: `45 s`, `12 min`, `3 h 20 min`, `2 gg 5 h` (it) / `2 d 5 h` (en). */
function elapsed(secs: number | null | undefined): string {
  if (secs === null || secs === undefined || !Number.isFinite(secs)) return "—";
  const s = Math.max(0, Math.round(secs));
  if (s < 60) return `${s} s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m} min`;
  const h = Math.floor(m / 60);
  if (h < 24) return m % 60 > 0 ? `${h} h ${m % 60} min` : `${h} h`;
  const d = Math.floor(h / 24);
  const rest = h % 24 > 0 ? ` ${h % 24} h` : "";
  return Lf("{d} gg{rest}", "{d} d{rest}", { d, rest });
}

/** Basis points (10000 = 100 %) as a percentage. */
const bps = (v: number, signed = false, digits = 0) => Fmt.percent(v / 100, signed, digits);

/** The house of the scan, as the toolbar writes it (`eu/normal/alliance` → `EU · Normale · Alleanza`). */
function houseName(m: string | null): string | null {
  if (!m) return null;
  const id = Fmt.marketFromPath(m);
  return id ? Fmt.market(id) : m;
}

/** How a merchant's price was read, in words. */
function stateLabel(s: string): string {
  switch (s) {
    case "live":
      return L("verificato", "verified");
    case "cache":
      return L("in memoria", "remembered");
    case "checked":
      return L("controllato ora", "checked now");
    default:
      return s;
  }
}

function stateTip(s: string): string | undefined {
  switch (s) {
    case "live":
      return L("Prezzo del mercante letto dal client in quella sessione.", "Merchant price read from the client in that session.");
    case "cache":
      return L(
        "Prezzo del mercante letto dal client con la stessa versione del gioco: si ricontrolla prima di comprare.",
        "Merchant price read from the client under the same game version: checked again before buying.",
      );
    case "checked":
      return L("Ricontrollato poco fa alla casa d'aste.", "Checked again just now at the auction house.");
    default:
      return undefined;
  }
}

const STATE_COLOR: Record<string, string> = {
  live: "var(--gold)",
  cache: "var(--secondary)",
  checked: "var(--profit)",
};

/** A line of the record, in words. */
function eventLabel(k: string): string {
  switch (k) {
    case "found":
      return L("Trovata", "Found");
    case "withdrawn":
      return L("Tolta dalla lista", "Taken off the list");
    case "bought":
      return L("Comprata", "Bought");
    case "sold":
      return L("Venduta al mercante", "Sold to a merchant");
    default:
      return k;
  }
}

function eventTip(k: string): string | undefined {
  switch (k) {
    case "found":
      return L("Un'opportunità nuova, trovata a una scansione.", "A new opportunity, found at a scan.");
    case "withdrawn":
      return L("Tolta dalla lista prima che la comprassi: il motivo è nella colonna Perché.", "Taken off the list before you bought it: the reason is in the Why column.");
    case "bought":
      return L("Comprata da te alla casa d'aste, per venderla a un mercante.", "Bought by you at the auction house, to sell to a merchant.");
    case "sold":
      return L("Venduta da te a un mercante: il profitto è realizzato.", "Sold by you to a merchant: the profit is realised.");
    default:
      return undefined;
  }
}

const EVENT_COLOR: Record<string, string> = {
  found: "var(--gold)",
  withdrawn: "var(--secondary)",
  bought: "var(--purpose-deal)",
  sold: "var(--profit)",
};

/** Why an opportunity was withdrawn, in words, with its longer reason. */
function whyLabel(w: string | null): { text: string; tip?: string } {
  switch (w) {
    case "gone":
      return {
        text: L("non più in vendita", "no longer on sale"),
        tip: L("Alla scansione dopo l'inserzione non c'era più: comprata da altri o tolta da chi vendeva.", "At the next scan the listing was gone: bought by someone else or cancelled by the seller."),
      };
    case "changed":
      return {
        text: L("non più sotto il prezzo", "no longer under the price"),
        tip: L("Ricontrollata alla casa d'aste, non costava più meno di quanto paga il mercante.", "Checked again at the auction house, it no longer cost less than the merchant pays."),
      };
    case "none":
      return { text: L("nessun mercante lo compra", "no merchant buys it"), tip: L("Il client dice che nessun mercante compra l'oggetto.", "The client says no merchant buys the item.") };
    default:
      return { text: "—" };
  }
}

/** How a line is bought: a commodity by the unit, an item auction by auction. */
function kindText(kind: string): string {
  return kind === "commodity" ? L("Si compra a unità, dalla più economica.", "Bought by the unit, the cheapest first.") : L("Ogni asta si compra intera.", "Each auction is bought whole.");
}

/** The price levels (or auctions) under the merchant's price: «12 × 4s 50c», the first 8. */
function levelsTip(o: FlipLineDto): string {
  const lines = o.levels.slice(0, 8).map((l) => `${Fmt.int(l.units)} × ${Fmt.coins(l.unit)}`);
  const more = o.levels.length - lines.length;
  if (more > 0) lines.push(o.kind === "commodity" ? Lf("…e altri {more} livelli", "…and {more} more levels", { more }) : Lf("…e altre {more} aste", "…and {more} more auctions", { more }));
  return [kindText(o.kind), ...lines].join("\n");
}

/** An item's name that opens its page on the market. */
function ItemLink(p: { id: number; name: string; tip?: string; variant?: boolean }) {
  return (
    <span class="vf-item">
      <a class="vf-cut" title={p.tip ?? p.name} {...link(() => store.openItem(p.id, p.name))}>
        {p.name}
      </a>
      {p.variant && <span class="caption muted vf-nowrap">{L("variante", "variant")}</span>}
    </span>
  );
}

export function VendorFlipPage() {
  const load = useLoad<VendorFlipDto>(() => engine.vendorFlipView(), []);
  const v = load.data;
  if (!v) {
    return <div class="page fill">{load.loading && <div class="empty"><Spinner /></div>}</div>;
  }
  if (!v.has_data) {
    return (
      <div class="page fill">
        <EmptyState art="scale"
          icon={StoreIcon}
          title={L("Ancora nessuna opportunità", "No opportunity yet")}
          message={L(
            "L'addon le trova alla casa d'aste durante la sua scansione completa: inserzioni che costano meno di quanto paga un mercante per le stesse unità. Apri la casa d'aste in gioco (la scansione parte da sola), poi sincronizza col gioco.",
            "The addon finds them at the auction house during its full scan: listings that cost less than what a merchant pays for the same units. Open the auction house in game (the scan starts by itself), then sync with the game.",
          )}
          action={gameAction()}
        />
      </div>
    );
  }
  return (
    <div class="page vf-page">
      <Elsewhere v={v} />
      {v.stale && <Stale v={v} />}
      <Tiles v={v} />
      <Opportunities v={v} />
      {v.held.length > 0 && <Held v={v} />}
      <Record v={v} />
      {v.scanned_at !== null && <Diagnostics v={v} />}
    </div>
  );
}

/** Older than 30 minutes: the listings may have gone since. */
function Stale(p: { v: VendorFlipDto }) {
  return (
    <div class="row caution small vf-warning" title={Fmt.date(p.v.scanned_at)}>
      <TriangleExclamationPoint size={14} style={{ flex: "none" }} />
      <span>
        {Lf("Ultima scansione {age}: dopo mezz'ora molte inserzioni possono essere già state comprate o ritirate. In gioco ogni riga si ricontrolla prima di comprarla; per una lista aggiornata apri la casa d'aste, poi sincronizza.", "Last scan {age}: after half an hour many listings may already be bought or cancelled. In game every row is checked again before you buy it; for a fresh list open the auction house, then sync.", { age: Fmt.age(p.v.scanned_at) })}
      </span>
    </div>
  );
}

/** A scan of another house than the one on screen: these auctions are bought there only. */
function Elsewhere(p: { v: VendorFlipDto }) {
  const at = p.v.market ? Fmt.marketFromPath(p.v.market) : null;
  const m = market();
  if (!at || (at.region === m.region && at.ruleset === m.ruleset && at.house === m.house)) return null;
  return (
    <div class="row small vf-warning">
      <Info size={14} style={{ flex: "none" }} />
      <span>{Lf("Scansione fatta su {market}, non sul mercato che stai guardando: queste aste si comprano solo lì.", "Scanned on {market}, not the market you are viewing: these auctions can only be bought there.", { market: Fmt.market(at) })}</span>
    </div>
  );
}

function Tiles(p: { v: VendorFlipDto }) {
  const v = p.v;
  const s = v.stats;
  const count = v.opportunities.length;
  const scanned = v.scanned_at !== null;
  const reserve = Fmt.percent(v.reserve_pct, false, 0);
  const planWord = v.plan_all ? L("le paga tutte", "pays for all") : v.plan_optimal ? L("il massimo", "the most") : L("il migliore trovato", "the best found");
  const planDetail =
    count === 0
      ? L("nessuna opportunità", "no opportunity")
      : v.plan_units === 0
        ? v.budget === 0
          ? L("nessun oro da spendere", "no gold to spend")
          : L("nessun acquisto", "no purchase")
        : [Lf("su {plan_cost}", "on {plan_cost}", { plan_cost: Fmt.coins(v.plan_cost) }), planWord, ...(v.reserve_pct > 0 ? [Lf("riserva {reserve}", "reserve {reserve}", { reserve })] : [])].join(" · ");
  return (
    <div class="vf-tiles">
      {/* Wide enough for the longest titles ("Profitto potenziale") to show whole. */}
      <TileGrid min={230}>
        <MetricTile
          title={L("Opportunità", "Opportunities")}
          value={scanned ? Fmt.int(count) : "—"}
          icon={StoreIcon}
          detail={!scanned ? L("nessuna scansione ancora", "no scan yet") : count > 0 ? Lf("{capital} per comprarle tutte", "{capital} buys them all", { capital: Fmt.coins(v.capital) }) : L("nessuna all'ultima scansione", "none at the last scan")}
          help={L(
            "Le inserzioni che all'ultima scansione completa costavano meno di quanto paga un mercante, una riga per oggetto: l'addon le trova in gioco, l'app le ricalcola con le stesse regole. Sotto, quanto costerebbe comprarle tutte.",
            "The listings that cost less than a merchant pays at the last full scan, one row per item: the addon finds them in game, the app works them out again with the same rules. Below, what buying them all would cost.",
          )}
        />
        <MetricTile
          title={L("Profitto potenziale", "Potential profit")}
          value={<Money copper={v.potential_profit} signed />}
          icon={TrendingUp}
          detail={v.best_name ? Lf("la migliore: {best_name} {best_profit}", "best: {best_name} {best_profit}", { best_name: v.best_name, best_profit: Fmt.signedCoins(v.best_profit) }) : L("teorico", "theoretical")}
          help={L(
            "Quanto pagherebbero i mercanti per tutte le opportunità, meno quanto costano: teorico finché non vendi al mercante, e intanto altri giocatori possono comprarle.",
            "What merchants would pay for every opportunity, less what they cost: theoretical until you sell to a merchant, and other players may buy them meanwhile.",
          )}
        />
        <MetricTile
          title={L("Col tuo oro", "With your gold")}
          value={<Money copper={v.plan_profit} signed />}
          icon={Wallet}
          detail={planDetail}
          help={Lf(
            "Gli acquisti che rendono di più con l'oro del personaggio alla scansione ({gold}) {reserve}: {budget} da spendere. «Le paga tutte»: l'oro basta per ogni opportunità; «il massimo»: nessun'altra scelta rende di più; «il migliore trovato»: la ricerca si è fermata al suo limite di passi. Se in gioco hai scelto «Borse: sì», il piano sta anche nelle borse libere. La colonna Piano dice quante unità compra di ogni opportunità.",
            'The purchases that earn the most with the character\'s gold at the scan ({gold}) {reserve}: {budget} to spend. "Pays for all": the gold covers every opportunity; "the most": no other choice earns more; "the best found": the search stopped at its step limit. If you chose "Bags: yes" in game, the plan also fits in the free bag slots. The Plan column says how many units of each opportunity it buys.',
            {
              gold: Fmt.coins(v.gold),
              reserve: v.reserve_pct > 0 ? Lf("meno la riserva ({pct}, {coins})", "less the reserve ({pct}, {coins})", { pct: reserve, coins: Fmt.coins(v.reserve) }) : L("senza riserva", "with no reserve"),
              budget: Fmt.coins(v.budget),
            },
          )}
        />
        <MetricTile
          title={L("Realizzato", "Realised")}
          value={<Money copper={s.realised_profit} signed />}
          icon={BadgeCheck}
          detail={
            s.units_sold > 0
              ? Lf("da {revenue} incassati · ROI {bps}", "from {revenue} received · ROI {bps}", { revenue: Fmt.coins(s.revenue), bps: bps(s.realised_roi_bps, true, 1) })
              : L("nessuna vendita al mercante ancora", "no sale to a merchant yet")
          }
          help={L(
            "Il solo profitto vero: quanto ti hanno pagato i mercanti per le unità comprate qui, meno quanto le avevi pagate (il ROI è sul loro costo). Ogni vendita è anche in Contabilità, come «Vendita mercante». Il registro copre gli ultimi 400 giorni.",
            'The only real profit: what merchants paid you for the units bought here, less what you paid for them (the ROI is on their cost). Each sale is also in Accounting, as "Vendor sale". The record covers the last 400 days.',
          )}
        />
        <MetricTile
          title={L("Non sfruttato", "Not exploited")}
          value={<Coins copper={s.missed_profit} />}
          icon={CircleSlash}
          detail={s.withdrawn === 0 ? L("nessuna tolta dalla lista", "none taken off the list") : s.withdrawn === 1 ? L("1 tolta dalla lista", "1 taken off the list") : Lf("{withdrawn} tolte dalla lista", "{withdrawn} taken off the list", { withdrawn: Fmt.int(s.withdrawn) })}
          help={L(
            "Il profitto teorico delle opportunità tolte dalla lista prima che le comprassi: alla scansione dopo non c'erano più (comprate da altri o ritirate da chi vendeva), ricontrollate non erano più sotto il prezzo del mercante, o nessun mercante compra l'oggetto.",
            "The theoretical profit of the opportunities taken off the list before you bought them: gone at the next scan (bought by others or cancelled), no longer under the merchant's price when checked again, or no merchant buys the item.",
          )}
        />
        <MetricTile
          title={L("Tempo per comprare", "Time to buy")}
          value={elapsed(s.median_secs_to_buy)}
          icon={Timer}
          detail={s.median_secs_to_buy !== null ? L("mediana, dalla scoperta all'acquisto", "median, from finding to buying") : L("dopo i primi acquisti", "after the first purchases")}
          help={L(
            "Il tempo mediano tra la scansione che trova un'opportunità e il tuo acquisto, sugli acquisti di cui si sa quando l'opportunità è stata trovata. Più è breve, meno opportunità ti sfuggono.",
            "The median time from the scan that finds an opportunity to your purchase, over the purchases that say when their opportunity was found. The shorter it is, the fewer opportunities slip away.",
          )}
        />
        <MetricTile
          title={L("Copertura", "Coverage")}
          value={scanned ? bps(v.coverage.coverage_bps, false, 1) : "—"}
          icon={ScanSearch}
          detail={
            !scanned
              ? L("nessuna scansione ancora", "no scan yet")
              : v.coverage.missing === 0
                ? L("ogni prezzo del mercante noto", "every merchant price known")
                : v.coverage.missing === 1
                  ? L("1 oggetto senza prezzo del mercante", "1 item without a merchant price")
                  : Lf("{missing} oggetti senza prezzo del mercante", "{missing} items without a merchant price", { missing: Fmt.int(v.coverage.missing) })
          }
          help={L(
            "Degli oggetti in vendita all'ultima scansione, quelli di cui il client conosce il prezzo del mercante (o sa che nessun mercante li compra). Un oggetto senza prezzo non è mai un'opportunità: il prezzo non si stima e non si prende altrove.",
            "Of the items on sale at the last scan, those whose merchant price the client knows (or knows no merchant buys them). An item with no price is never an opportunity: the price is never estimated or taken from elsewhere.",
          )}
        />
      </TileGrid>
    </div>
  );
}

function Opportunities(p: { v: VendorFlipDto }) {
  const v = p.v;
  const columns: Column<FlipLineDto>[] = [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((o) => o.name),
      render: (o) => <ItemLink id={o.item_id} name={o.name} tip={`${o.name}\n${kindText(o.kind)}`} variant={o.variant !== ""} />,
    },
    {
      key: "buy",
      title: L("Acquisto (l'uno)", "Buy (each)"),
      num: true,
      sort: byNum((o) => o.buy_unit),
      render: (o) => <Coins copper={o.buy_unit} />,
      help: L("Il prezzo più basso di un'unità tra le inserzioni sotto il prezzo del mercante.", "The lowest unit price among the listings under the merchant's price."),
    },
    {
      key: "vendor",
      title: L("Mercante (l'uno)", "Merchant (each)"),
      num: true,
      sort: byNum((o) => o.vendor_unit),
      render: (o) => <Coins copper={o.vendor_unit} />,
      help: L("Quanto paga un mercante per un'unità: il prezzo del client di gioco, mai stimato.", "What a merchant pays for one unit: the game client's price, never estimated."),
    },
    {
      key: "units",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      sort: byNum((o) => o.units),
      render: (o) => <span title={levelsTip(o)}>{Fmt.int(o.units)}</span>,
      help: L("Le unità sotto il prezzo del mercante; al passaggio, livello per livello (o asta per asta).", "The units under the merchant's price; on hover, level by level (or auction by auction)."),
    },
    {
      key: "cost",
      title: L("Investi", "Invest"),
      num: true,
      sort: byNum((o) => o.cost),
      render: (o) => <Coins copper={o.cost} />,
      help: L("Quanto costano tutte queste unità.", "What all these units cost."),
    },
    {
      key: "profit",
      title: L("Profitto", "Profit"),
      num: true,
      sort: byNum((o) => o.profit),
      render: (o) => <Money copper={o.profit} signed />,
      help: L("Quanto paga il mercante per queste unità meno quanto costano: teorico finché non le vendi.", "What the merchant pays for these units less what they cost: theoretical until you sell them."),
    },
    {
      key: "roi",
      title: "ROI",
      num: true,
      width: 74,
      sort: byNum((o) => o.roi_bps),
      render: (o) => bps(o.roi_bps),
      help: L("Il profitto sull'investimento.", "The profit over the investment."),
    },
    {
      key: "plan",
      title: L("Piano", "Plan"),
      num: true,
      width: 74,
      // (By what it shows: the units.)
      sort: byNum((o) => o.planned_units),
      render: (o) =>
        o.planned_units > 0 ? (
          <span
            title={Lf("Il piano col tuo oro ne compra {planned_units}: investi {planned_cost}, profitto {planned_profit}.", "The plan with your gold buys {planned_units}: invest {planned_cost}, profit {planned_profit}.", { planned_units: Fmt.int(o.planned_units), planned_cost: Fmt.coins(o.planned_cost), planned_profit: Fmt.signedCoins(o.planned_profit) })}
          >
            {Fmt.int(o.planned_units)}
          </span>
        ) : (
          <span class="caption muted" title={L("Il piano col tuo oro non ne compra.", "The plan with your gold buys none.")}>
            —
          </span>
        ),
      help: L("Quante unità ne compra il piano col tuo oro, tolta la riserva.", "How many units the plan buys with your gold, less the reserve."),
    },
    {
      key: "state",
      title: L("Prezzo NPC", "NPC price"),
      sort: byText((o) => stateLabel(o.price_state)),
      render: (o) => <Chip text={stateLabel(o.price_state)} color={STATE_COLOR[o.price_state]} title={stateTip(o.price_state)} />,
      help: L(
        "Come è stato letto il prezzo del mercante: «verificato» dal client in quella sessione, «in memoria» con la stessa versione del gioco, «controllato ora» ricontrollato alla casa d'aste.",
        'How the merchant\'s price was read: "verified" from the client in that session, "remembered" under the same game version, "checked now" checked again at the auction house.',
      ),
    },
  ];
  const house = houseName(v.market);
  return (
    <Panel
      title={L("Opportunità", "Opportunities")}
      help={L(
        "Le inserzioni sotto il prezzo del mercante all'ultima scansione, le più redditizie prima. Una commodity si compra a unità, dalla più economica; un oggetto asta per asta, ognuna intera. Si comprano solo in gioco, dalla vista «Sotto il prezzo del mercante» del terminale (/ac vendor), poi si vendono a un mercante qualsiasi.",
        "The listings under the merchant's price at the last scan, the most profitable first. A commodity is bought by the unit, the cheapest first; an item auction by auction, each one whole. They are bought only in game, from the terminal's Under merchant price view (/ac vendor), then sold to any merchant.",
      )}
      trailing={
        v.scanned_at !== null && (
          <span class="caption muted" title={Fmt.date(v.scanned_at)}>
            {[house, Fmt.age(v.scanned_at)].filter(Boolean).join(" · ")}
          </span>
        )
      }
    >
      <div class="caption muted vf-caption">
        {L(
          "Il profitto è teorico finché non vendi al mercante. Ogni acquisto è un tuo clic in gioco, e l'addon ricontrolla l'inserzione dal vivo alla casa d'aste prima di comprare.",
          "Profit is theoretical until you sell to a merchant. Every purchase is your click in game, and the addon checks the listing again live at the auction house before buying.",
        )}
      </div>
      <div class="vf-table">
        <Table
          rows={v.opportunities}
          columns={columns}
          rowKey={(o) => `${o.item_id}|${o.variant}`}
          empty={
            <EmptyLine
              text={
                v.scanned_at === null
                  ? L("Nessuna scansione ancora: apri la casa d'aste in gioco, poi sincronizza.", "No scan yet: open the auction house in game, then sync.")
                  : L("Nessuna inserzione sotto il prezzo del mercante all'ultima scansione.", "No listing under the merchant's price at the last scan.")
              }
            />
          }
        />
      </div>
    </Panel>
  );
}

/** Units bought for a merchant and not sold yet. */
function Held(p: { v: VendorFlipDto }) {
  const v = p.v;
  const columns: Column<FlipHeldDto>[] = [
    { key: "name", title: L("Oggetto", "Item"), sort: byText((h) => h.name), render: (h) => <ItemLink id={h.item_id} name={h.name} /> },
    { key: "units", title: L("Quantità", "Qty"), num: true, width: 90, sort: byNum((h) => h.units), render: (h) => Fmt.int(h.units) },
    {
      key: "cost",
      title: L("Pagato", "Paid"),
      num: true,
      sort: byNum((h) => h.cost),
      render: (h) => <Coins copper={h.cost} />,
      help: L("Quanto hai pagato all'asta le unità non ancora vendute.", "What you paid at auction for the units not sold yet."),
    },
    { key: "each", title: L("L'uno", "Each"), num: true, sort: byNum((h) => (h.units > 0 ? h.cost / h.units : null)), render: (h) => <Coins copper={h.units > 0 ? Math.round(h.cost / h.units) : null} /> },
  ];
  const cost = v.held.reduce((sum, h) => sum + h.cost, 0);
  return (
    <Panel
      title={L("Da vendere al mercante", "To sell to a merchant")}
      help={L(
        "Le unità comprate per un mercante e non ancora vendute, con quanto le hai pagate. Vendile a un mercante qualsiasi: l'addon registra la vendita da solo e il profitto diventa realizzato.",
        "The units bought for a merchant and not sold yet, with what you paid for them. Sell them to any merchant: the addon logs the sale by itself and the profit becomes realised.",
      )}
      trailing={
        <span class="caption muted">
          {Lf("{units_held} unità · pagate {cost}", "{units_held} units · paid {cost}", { units_held: Fmt.int(v.stats.units_held), cost: Fmt.coins(cost) })}
        </span>
      }
    >
      <div class="vf-table">
        <Table rows={v.held} columns={columns} rowKey={(h) => h.item_id} />
      </div>
    </Panel>
  );
}

/** A line's profit: realised for a sale, theoretical for the rest. */
function HistoryProfit(p: { h: FlipHistoryDto }) {
  const h = p.h;
  if (h.kind === "sold") {
    const tip =
      h.revenue !== null
        ? Lf("Il mercante ha pagato {revenue} per {units} unità, costate {cost}.", "The merchant paid {revenue} for {units} units that cost {cost}.", { revenue: Fmt.coins(h.revenue), units: Fmt.int(h.units), cost: Fmt.coins(h.cost) })
        : undefined;
    return (
      <span class="vf-nowrap" title={tip}>
        <Money copper={h.profit} signed /> <span class="caption">{L("realizzato", "realised")}</span>
      </span>
    );
  }
  return (
    <span class="vf-nowrap muted" title={L("Quanto avrebbe pagato il mercante meno il costo: teorico.", "What the merchant would pay less the cost: theoretical.")}>
      {Fmt.signedCoins(h.profit)} <span class="caption">{L("teorico", "theoretical")}</span>
    </span>
  );
}

function Record(p: { v: VendorFlipDto }) {
  const v = p.v;
  const s = v.stats;
  const columns: Column<FlipHistoryDto>[] = [
    { key: "at", title: L("Quando", "When"), sort: byNum((h) => h.at), render: (h) => <span class="vf-nowrap">{Fmt.date(h.at)}</span> },
    {
      key: "kind",
      title: L("Evento", "Event"),
      sort: byText((h) => eventLabel(h.kind)),
      render: (h) => <Chip text={eventLabel(h.kind)} color={EVENT_COLOR[h.kind]} title={eventTip(h.kind)} />,
    },
    { key: "name", title: L("Oggetto", "Item"), sort: byText((h) => h.name), render: (h) => <ItemLink id={h.item_id} name={h.name} /> },
    { key: "units", title: L("Quantità", "Qty"), num: true, width: 80, sort: byNum((h) => h.units), render: (h) => Fmt.int(h.units) },
    { key: "cost", title: L("Costo", "Cost"), num: true, sort: byNum((h) => h.cost), render: (h) => <Coins copper={h.cost} /> },
    {
      key: "profit",
      title: L("Profitto", "Profit"),
      num: true,
      sort: byNum((h) => h.profit),
      render: (h) => <HistoryProfit h={h} />,
      help: L("Realizzato nelle vendite a un mercante (quanto ha pagato meno il costo); teorico nelle altre righe.", "Realised in the sales to a merchant (what it paid less the cost); theoretical in the other lines."),
    },
    {
      key: "why",
      title: L("Perché", "Why"),
      sort: byText((h) => (h.kind === "withdrawn" ? whyLabel(h.why).text : "")),
      render: (h) => {
        if (h.kind !== "withdrawn") return <span class="caption muted">—</span>;
        const w = whyLabel(h.why);
        return (
          <span class="caption vf-nowrap" title={w.tip}>
            {w.text}
          </span>
        );
      },
      help: L("Perché un'opportunità è stata tolta dalla lista.", "Why an opportunity was taken off the list."),
    },
    {
      key: "secs",
      title: L("Tempo per comprare", "Time to buy"),
      num: true,
      sort: byNum((h) => h.secs_to_buy),
      render: (h) => (h.secs_to_buy !== null ? elapsed(h.secs_to_buy) : <span class="caption muted">—</span>),
      help: L("Per un acquisto, quanto è passato da quando l'opportunità è stata trovata.", "For a purchase, how long after the opportunity was found."),
    },
  ];
  const summary = [
    Lf("Trovate {found}", "Found {found}", { found: Fmt.int(s.found) }),
    Lf("tolte dalla lista {withdrawn}", "taken off the list {withdrawn}", { withdrawn: Fmt.int(s.withdrawn) }),
    Lf("acquisti {bought}: {units_bought} unità per {invested} (teorico {expected_profit})", "purchases {bought}: {units_bought} units for {invested} (theoretical {expected_profit})", { bought: Fmt.int(s.bought), units_bought: Fmt.int(s.units_bought), invested: Fmt.coins(s.invested), expected_profit: Fmt.signedCoins(s.expected_profit) }),
    Lf("vendute al mercante {units_sold} unità per {revenue}, costate {sold_cost} (realizzato {realised_profit})", "sold to a merchant {units_sold} units for {revenue}, that cost {sold_cost} (realised {realised_profit})", { units_sold: Fmt.int(s.units_sold), revenue: Fmt.coins(s.revenue), sold_cost: Fmt.coins(s.sold_cost), realised_profit: Fmt.signedCoins(s.realised_profit) }),
    Lf("da vendere {units_held} unità", "to sell {units_held} units", { units_held: Fmt.int(s.units_held) }),
  ].join(" · ");
  return (
    <Panel
      title={L("Registro", "Record")}
      help={L(
        "Le ultime 200 righe del registro, le più recenti prima: le opportunità trovate a una scansione, quelle tolte dalla lista, i tuoi acquisti e le vendite a un mercante. Il profitto è teorico finché un mercante non paga: realizzato solo nelle vendite. Il riepilogo copre gli ultimi 400 giorni.",
        "The last 200 lines of the record, newest first: the opportunities found at a scan, those taken off the list, your purchases and the sales to a merchant. Profit is theoretical until a merchant pays: realised only in the sales. The summary covers the last 400 days.",
      )}
    >
      {v.history.length > 0 && <div class="caption muted vf-caption">{summary}</div>}
      <div class="vf-table">
        <Table
          rows={v.history}
          columns={columns}
          rowKey={(h) => v.history.indexOf(h)}
          empty={<EmptyLine text={L("Il registro è vuoto: si riempie a ogni scansione, acquisto e vendita al mercante.", "The record is empty: it fills with every scan, purchase and sale to a merchant.")} />}
        />
      </div>
    </Panel>
  );
}

/** The last scan's numbers, as `/ac vendor diag` prints them in game. */
function Diagnostics(p: { v: VendorFlipDto }) {
  const v = p.v;
  const c = v.coverage;
  const house = houseName(v.market);
  const where = house ? ` (${house})` : "";
  const build = v.build !== null ? Lf(" Versione del gioco {build}.", " Game build {build}.", { build: v.build }) : "";
  const text = Lf("Ultima scansione {scanned_at}{where}: {listings} inserzioni lette, {items} oggetti in {elapsed}. Prezzi del mercante {priced} (+{unsellable} invendibili), mancanti {missing}, richieste in corso {pending}, errori {errors}, cambiati da Blizzard {changed}. Opportunità {found}, tolte dalla lista {withdrawn}.{build}", "Last scan {scanned_at}{where}: {listings} listings read, {items} items in {elapsed}. Merchant prices {priced} (+{unsellable} unsellable), missing {missing}, requests pending {pending}, errors {errors}, changed by Blizzard {changed}. Opportunities {found}, taken off the list {withdrawn}.{build}", { scanned_at: Fmt.date(v.scanned_at), where, listings: Fmt.int(c.listings), items: Fmt.int(c.items), elapsed: elapsed(c.seconds), priced: Fmt.int(c.priced), unsellable: Fmt.int(c.unsellable), missing: Fmt.int(c.missing), pending: Fmt.int(c.pending), errors: Fmt.int(c.errors), changed: Fmt.int(c.changed), found: Fmt.int(c.found), withdrawn: Fmt.int(c.withdrawn), build });
  return (
    <div
      class="row top caption muted vf-foot"
      title={L(
        "I numeri dell'ultima scansione, come li dà /ac vendor diag in gioco. Mancanti: oggetti di cui il client non ha dato il prezzo del mercante; cambiati da Blizzard: prezzi diversi da quelli letti prima (una patch o un hotfix).",
        "The last scan's numbers, as /ac vendor diag gives them in game. Missing: items whose merchant price the client did not give; changed by Blizzard: prices other than those read before (a patch or a hotfix).",
      )}
    >
      <ScanSearch size={13} style={{ flex: "none" }} />
      <span>{text}</span>
    </div>
  );
}
