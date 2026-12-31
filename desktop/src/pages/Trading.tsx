// Bargains: auctions to resell to a vendor or at auction, goods a merchant
// sells for less than they net at auction, gear to buy and disenchant, and
// what a Merchant's Favor point is worth; trades between houses have their
// own page (Cross-market), linked from the tabs row. As the Mac app's
// TradingView.swift.

import type { ComponentChildren } from "preact";
import { Badge, BadgeCheck, Clock, History, ShoppingCart, Sparkles, Store as StoreIcon, Tag, TriangleExclamationPoint } from "lucide-preact";
import { call } from "../bridge";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useKept, useLoad } from "../store";
import { engine, type DisenchantDealInfo, type FavorValueInfo, type Flip, type MerchantResaleInfo, type SpotInfo, type TradingView, type VendorFlipInfo } from "../generated/engine";
import { BudgetField, byNum, byText, Chip, Coins, EmptyState, Money, OutcomeFigure, Spinner, Table, Tabs, rangeScale, type Column, type RangeScale, link } from "../components/ui";
import { NoRows } from "../components/NoRows";
import "./Trading.css";

/** The page that says how each bargain is followed and scored. */
const SCORECARD = "https://azerothcapital.com/markets/bargain-scorecard/";

type Tab = "vendor" | "flips" | "spots" | "resale" | "disenchant" | "favor";

/** What each tab is for, in one sentence. */
function explain(tab: Tab): string {
  switch (tab) {
    case "vendor":
      return L(
        "Aste più economiche di quanto paga un mercante: comprale e vendile a un mercante qualsiasi. Guadagno sicuro, senza il taglio della casa d'aste.",
        "Auctions cheaper than what a vendor pays: buy them and sell them to any vendor. A sure profit, with no cut.",
      );
    case "flips":
      return L(
        "Oggetti che si vendono spesso, oggi molto sotto il loro prezzo normale: comprali e rimettili all'asta al prezzo indicato (taglio della casa d'aste e deposito già contati).",
        "Items that sell often, today well below their usual price: buy them and post them again at the price shown (cut and deposit already counted).",
      );
    case "spots":
      return L(
        "Oggetti su cui in questa casa d'aste gli affari tornano più spesso: in quanti degli ultimi sette giorni sono scesi sotto il prezzo massimo, e quel prezzo ai valori di adesso.",
        "Items bargains come back on most at this auction house: on how many of the last seven days they fell under the price ceiling, and that ceiling at today's values.",
      );
    case "resale":
      return L(
        "Merci che un mercante vende a meno di quanto rendono all'asta: comprale dal mercante e mettile all'asta al prezzo indicato (taglio della casa d'aste e depositi già contati).",
        "Goods a merchant sells for less than they net at auction: buy them from the merchant and post them at the price shown (cut and deposits already counted).",
      );
    case "disenchant":
      return L(
        "Pezzi all'asta che costano meno di quanto dà disincantarli, in media: comprali entro il prezzo massimo, disincantali e vendi polveri, essenze e frammenti.",
        "Gear on sale for less than disenchanting it gives, on average: buy it within the price ceiling, disenchant it and sell the dust, essences and shards.",
      );
    default:
      return L("Quanto oro vale un punto di Merchant's Favor per ogni ricompensa che puoi rivendere.", "How much gold a Merchant's Favor point is worth through each reward you can sell.");
  }
}

/** What to know in game for each tab: its "?" beside the tabs. */
function note(tab: Tab): string[] {
  switch (tab) {
    case "flips":
      return [
        L(
          "In gioco ogni acquisto è un tuo clic, entro il prezzo massimo: alla casa d'aste le occasioni sono nella riga «Da comprare» sopra la ricerca del gioco; un clic le cerca e la quantità è già scritta. Con Auctionator sono anche nella lista Azeroth Capital · Occasioni.",
          "In game every purchase is your click, within the price ceiling: at the auction house bargains are in the «To buy» row over the game's search; a click searches one and the quantity is already written. With Auctionator they are also in the Azeroth Capital · Bargains list.",
        ),
      ];
    case "vendor":
      return [
        L(
          "Sono anche in gioco, con il prezzo massimo già impostato: alla casa d'aste nella riga «Da comprare» sopra la ricerca del gioco (un clic le cerca, la quantità è già scritta), e con Auctionator nella lista Azeroth Capital · Occasioni. Poi le vendi a un mercante qualsiasi.",
          "They are in the game too, with the price ceiling already set: at the auction house in the «To buy» row over the game's search (a click searches one, the quantity is already written), and with Auctionator in the Azeroth Capital · Bargains list. Then you sell them to any merchant.",
        ),
        L(
          "Qui compaiono gli oggetti all'asta a meno di quanto li paga un mercante: comprali e vendili subito, senza il taglio della casa d'aste. I prezzi del mercante arrivano dall'addon (oggetti visti nelle borse) e dall'API Blizzard.",
          "Items listed for less than a vendor pays appear here: buy them and sell them straight away, with no auction cut. Vendor prices come from the addon (items seen in your bags) and the Blizzard API.",
        ),
      ];
    case "spots":
      return [
        L(
          "Un affare dura poco: dopo un'ora uno su tre non c'è più, dopo cinque la metà. In gioco, alla casa d'aste, il pulsante «Cerca gli affari» sopra la ricerca chiede con un clic il prezzo di tutti questi oggetti e ti lascia davanti solo quelli convenienti in quel momento.",
          "A bargain does not last: one in three is gone after an hour, half after five. In game, at the auction house, the «Find bargains» button over the search asks the price of all these items with one click and leaves you only the ones that are bargains at that moment.",
        ),
      ];
    case "resale":
      return [
        L(
          "Non sono nella riga «Da comprare» della casa d'aste: si comprano dal mercante, poi le metti all'asta come il resto. La quantità è la tua quota delle vendite di un giorno, mai più di quante ne aveva il mercante quando l'hai visto.",
          "They are not in the auction house's «To buy» row: you buy them from the merchant, then post them like the rest. The quantity is your share of a day's sales, never more than the merchant had when you saw it.",
        ),
        L(
          "I mercanti e i loro prezzi arrivano dall'addon: ogni mercante che apri in gioco viene letto, e si vede solo quello della tua fazione.",
          "Merchants and their prices come from the addon: every merchant you open in game is read, and only your faction's is shown.",
        ),
      ];
    case "disenchant":
      return [
        L(
          "Il valore è una media: ogni disincanto dà una quantità a caso secondo le regole del gioco. Polveri, essenze e frammenti ai prezzi di oggi al netto del taglio (o a quanto li paga un mercante, se di più).",
          "The value is an average: each disenchant gives a random amount by the game's rules. Dust, essences and shards at today's prices after the cut (or what a merchant pays for them, if more).",
        ),
        L(
          "La quantità è quella che le vendite al giorno di polveri, essenze e frammenti assorbono per te. In gioco sono nella riga «Da comprare» della casa d'aste solo per un personaggio con abbastanza Incantamento.",
          "The quantity is what the daily sales of the dust, essences and shards take from you. In game they are in the auction house's «To buy» row only for a character with enough Enchanting.",
        ),
      ];
    default:
      return [
        L(
          "Solo ricompense vendibili all'asta; il valore è al netto del taglio. Le ricompense vincolate (ricette, certificazioni) valgono per il loro uso, non in oro.",
          "Only rewards that can be sold at auction; values are net of the cut. Bound rewards (recipes, certifications) are worth their use, not gold.",
        ),
        L(
          "Apri in gioco il quartiermastro dell'Azeroth Commerce Authority o della Durotar Supply and Logistics con l'addon attivo: l'app legge le ricompense e calcola quanto oro vale ogni punto di Merchant's Favor.",
          "Open the Azeroth Commerce Authority or Durotar Supply and Logistics quartermaster in game with the addon enabled: the app reads the rewards and works out how much gold each Merchant's Favor point is worth.",
        ),
      ];
  }
}

const name = (text: string) => (
  <span class="tr-name" title={text}>
    {text}
  </span>
);

/** An item's name that opens its page. */
const itemLink = (id: number, text: string) => (
  <a class="tr-name" title={text} {...link(() => store.openItem(id, text))}>
    {text}
  </a>
);

/** Goods from a merchant to sell at auction. */
function resaleColumns(): Column<MerchantResaleInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), sort: byText((r) => r.name), render: (r) => itemLink(r.item_id, r.name) },
    {
      key: "merchant",
      title: L("Mercante", "Merchant"),
      sort: byText((r) => r.merchant),
      render: (r) => (
        <span class="muted tr-name" title={r.place || undefined}>
          {r.merchant}
          {r.origin === "catalogue" ? ` · ${L("dal catalogo", "from the catalogue")}${r.place ? ` (${r.place})` : ""}` : ` · ${L("visto da te", "seen by you")}`}
        </span>
      ),
      help: L(
        "«Visto da te»: un mercante aperto dai tuoi personaggi, al prezzo che hai visto. «Dal catalogo»: un mercante del catalogo del mondo (Efficient Games, CC BY 4.0), con dove si trova; il tuo prezzo vale sul suo appena lo apri.",
        "«Seen by you»: a merchant your characters opened, at the price you saw. «From the catalogue»: a merchant of the world catalogue (Efficient Games, CC BY 4.0), with where it stands; your price wins over its own once you open it.",
      ),
    },
    {
      key: "buy",
      title: L("Compri a (l'uno)", "Buy at (each)"),
      num: true,
      sort: byNum((r) => r.buy_unit),
      render: (r) => <Coins copper={r.buy_unit} />,
      help: L("Il prezzo del mercante per un'unità (una confezione divisa per le unità che dà, arrotondato in su).", "The merchant's price for one unit (a purchase over the units it gives, rounded up)."),
    },
    { key: "sell", title: L("Rivendi a (l'uno)", "Resell at (each)"), num: true, sort: byNum((r) => r.sell_unit), render: (r) => <Coins copper={r.sell_unit} /> },
    {
      key: "net",
      title: L("Netto l'uno", "Net each"),
      num: true,
      sort: byNum((r) => r.net_unit),
      render: (r) => <Coins copper={r.net_unit} />,
      help: L("Quanto ti resta all'asta per un'unità, tolti il taglio della casa d'aste e i depositi che probabilmente perderai.", "What a unit leaves you at auction after the cut and the deposits you will probably lose."),
    },
    {
      key: "lim",
      title: L("Disponibili", "In stock"),
      num: true,
      width: 90,
      // A merchant with no limit has the most.
      sort: byNum((r) => r.available ?? Number.MAX_VALUE),
      render: (r) =>
        r.available === null ? (
          <span class="muted" title={L("Il mercante non ha un limite.", "The merchant has no limit.")}>
            —
          </span>
        ) : (
          <span title={L("Quante ne aveva il mercante quando l'hai visto: ne rimette altre col tempo.", "How many the merchant had when you saw it: it restocks over time.")}>{Fmt.int(r.available)}</span>
        ),
    },
    {
      key: "qty",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      sort: byNum((r) => r.quantity),
      render: (r) => <span title={r.evidence}>{Fmt.int(r.quantity)}</span>,
      help: L("La tua quota delle vendite di un giorno, mai più di quante ne ha il mercante.", "Your share of a day's sales, never more than the merchant has."),
    },
    { key: "profit", title: L("Profitto", "Profit"), num: true, sort: byNum((r) => r.profit), render: (r) => <Money copper={r.profit} signed /> },
  ];
}

/** "Small Glowing Shard ×3.0, Soul Dust ×7.9": what the deal's items give on average. */
function resultsText(d: DisenchantDealInfo): string {
  return d.results.map((r) => `${r.name} ×${Fmt.number(r.units)}`).join(", ");
}

/** Gear to buy and disenchant; `skill`: the highest Enchanting of the characters here. */
function disenchantColumns(skill: number | null): Column<DisenchantDealInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), sort: byText((d) => d.name), render: (d) => itemLink(d.item_id, d.name) },
    { key: "max", title: L("Prezzo massimo", "Price ceiling"), num: true, sort: byNum((d) => d.max_unit), render: (d) => <Coins copper={d.max_unit} />, help: Fmt.GLOSSARY.prezzo_massimo() },
    {
      key: "expected",
      title: L("Rende in media (l'uno)", "Gives on average (each)"),
      num: true,
      sort: byNum((d) => d.expected),
      render: (d) => <Coins copper={d.expected} />,
      help: L(
        "Quanto dà disincantarne uno, in media, al netto del taglio: il singolo disincanto può dare di più o di meno.",
        "What disenchanting one gives on average, after the cut: a single disenchant may give more or less.",
      ),
    },
    {
      key: "skill",
      title: L("Incantamento", "Enchanting"),
      num: true,
      width: 110,
      sort: byNum((d) => d.skill),
      render: (d) =>
        skill !== null && skill >= d.skill ? (
          <span title={Lf("Serve Incantamento {skill}: un tuo personaggio ce l'ha.", "Needs Enchanting {skill}: one of your characters has it.", { skill: d.skill })}>{Fmt.int(d.skill)}</span>
        ) : (
          <span class="caution" title={L("Nessun tuo personaggio di questa casa d'aste arriva a questo livello di Incantamento.", "None of your characters at this auction house reaches this Enchanting skill.")}>
            {Lf("serve {skill}", "needs {skill}", { skill: d.skill })}
          </span>
        ),
    },
    {
      key: "results",
      title: L("Danno in tutto", "In all they give"),
      help: L(
        "In media, per tutti i pezzi della colonna Quantità, non per uno.",
        "On average, for all the pieces in the Qty column, not for one.",
      ),
      sort: byText(resultsText),
      render: (d) => (
        <span class="muted tr-name" title={resultsText(d)}>
          {resultsText(d)}
        </span>
      ),
    },
    {
      key: "qty",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      sort: byNum((d) => d.quantity),
      render: (d) => <span title={d.evidence}>{Fmt.int(d.quantity)}</span>,
      help: L(
        "I pezzi in vendita entro il prezzo massimo, non più di quanti polveri, essenze e frammenti che danno si vendono per te in un giorno.",
        "The pieces on sale within the price ceiling, no more than the dust, essences and shards they give sell for you in a day.",
      ),
    },
    { key: "profit", title: L("Profitto in media", "Profit on average"), num: true, sort: byNum((d) => d.profit), render: (d) => <Money copper={d.profit} signed /> },
  ];
}

/** The bargains to resell at auction; the profit's bars share `scale`, the table's (none at the simple level of detail). */
function flipColumns(scale: RangeScale | null, simple: boolean): Column<Flip>[] {
  return [
    {
      key: "name",
      title: L("Oggetto", "Item"),
      sort: byText((f) => f.name),
      render: (f) =>
        f.warning ? (
          <span class="row" style={{ gap: "6px" }}>
            {itemLink(f.item_id, f.name)}
            {f.paid_in_ten != null ? (
              <Chip text={Lf("{n} su 10", "{n} in 10", { n: f.paid_in_ten })} color="var(--secondary)" title={f.warning} />
            ) : (
              <Chip text={L("più rischio", "more risk")} color="var(--caution)" title={f.warning} />
            )}
          </span>
        ) : (
          itemLink(f.item_id, f.name)
        ),
    },
    { key: "buy", title: L("Prezzo l'uno", "Price each"), num: true, sort: byNum((f) => f.buy_unit), render: (f) => <Coins copper={f.buy_unit} />, help: L("Quanto paghi un'unità all'asta oggi.", "What one unit costs at auction today.") },
    {
      key: "qty",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      sort: byNum((f) => f.quantity),
      render: (f) => (
        <span
          title={
            f.quantity_estimated
              ? Lf("Dal riepilogo dei prezzi è certa solo l'asta al prezzo minimo: in gioco il prezzo massimo ne compra fino a {max_quantity}.", "The price summary vouches only for the listing at the lowest price: in game the price ceiling buys up to {max_quantity}.", { max_quantity: f.max_quantity })
              : L("Unità contate sulle inserzioni sotto il prezzo massimo.", "Units counted on the listings under the price ceiling.")
          }
        >
          {f.quantity_estimated ? `≥ ${Fmt.int(f.quantity)}` : Fmt.int(f.quantity)}
        </span>
      ),
    },
    { key: "usual", title: L("Prezzo normale", "Usual price"), num: true, sort: byNum((f) => f.reference_price), render: (f) => <Coins copper={f.reference_price} /> },
    { key: "discount", title: L("Sconto", "Discount"), num: true, width: 84, sort: byNum((f) => f.discount), render: (f) => Fmt.ratio(f.discount), help: L("Quanto costa meno del prezzo a cui conta di rivenderlo, che può non essere il prezzo normale.", "How much less it costs than the price it counts on reselling at, which may not be the usual one.") },
    { key: "sell", title: L("Rivendi a (l'uno)", "Resell at (each)"), num: true, sort: byNum((f) => f.sell_unit), render: (f) => <Coins copper={f.sell_unit} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, sort: byNum((f) => Fmt.median(f.outcome, f.total_profit)), render: (f) => <OutcomeFigure o={f.outcome} fallback={f.total_profit} loss scale={scale} bar={!simple} /> },
    { key: "roi", title: L("Resa", "Return"), num: true, width: 74, sort: byNum((f) => f.roi), render: (f) => Fmt.ratio(f.roi) },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 84, sort: byNum((f) => f.sold_per_day), render: (f) => Fmt.sales(f.sold_per_day) },
  ];
}

/** The items bargains come back on. */
function spotColumns(): Column<SpotInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), sort: byText((s) => s.name), render: (s) => itemLink(s.item_id, s.name) },
    {
      key: "days",
      title: L("Giorni con un affare", "Days with a bargain"),
      num: true,
      sort: byNum((s) => s.days),
      render: (s) => Lf("{days} di 7", "{days} of 7", { days: s.days }),
      help: L("In quanti degli ultimi sette giorni il suo prezzo più basso è sceso abbastanza da essere un affare.", "On how many of the last seven days its lowest price fell far enough to be a bargain."),
    },
    {
      key: "max",
      title: L("Prezzo massimo", "Price ceiling"),
      num: true,
      sort: byNum((s) => s.max_buy),
      render: (s) => <Coins copper={s.max_buy} />,
      help: L("Entro questo prezzo rivenderlo rende almeno un quinto in più di quanto spendi, tolti taglio e depositi.", "Up to this price reselling it earns at least a fifth more than you spend, after the cut and deposits."),
    },
    {
      key: "lowest",
      title: L("Adesso da", "Now from"),
      num: true,
      sort: byNum((s) => s.lowest),
      render: (s) => (
        <span class={s.standing ? "profit" : undefined}>
          <Coins copper={s.lowest} />
        </span>
      ),
      help: L("Il prezzo più basso all'ultimo aggiornamento: in verde quando era già un affare.", "The lowest price at the last update: in green when it already was a bargain."),
    },
    { key: "sell", title: L("Rivendi a (l'uno)", "Resell at (each)"), num: true, sort: byNum((s) => s.sell_unit), render: (s) => <Coins copper={s.sell_unit} /> },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, sort: byNum((s) => s.quantity), render: (s) => Fmt.int(s.quantity) },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 84, sort: byNum((s) => s.sold_per_day), render: (s) => Fmt.sales(s.sold_per_day) },
  ];
}

function vendorColumns(): Column<VendorFlipInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), sort: byText((f) => f.name), render: (f) => itemLink(f.item_id, f.name) },
    { key: "vendor", title: L("Il mercante paga", "Vendor pays"), num: true, sort: byNum((f) => f.vendor_sell), render: (f) => <Coins copper={f.vendor_sell} /> },
    { key: "max", title: L("Prezzo massimo", "Price ceiling"), num: true, sort: byNum((f) => f.max_unit), render: (f) => <Coins copper={f.max_unit} />, help: Fmt.GLOSSARY.prezzo_massimo() },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, sort: byNum((f) => f.quantity), render: (f) => Fmt.int(f.quantity) },
    { key: "cost", title: L("Spendi", "You spend"), num: true, sort: byNum((f) => f.cost), render: (f) => <Coins copper={f.cost} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, sort: byNum((f) => f.profit), render: (f) => <Money copper={f.profit} signed /> },
  ];
}

function favorColumns(): Column<FavorValueInfo>[] {
  return [
    { key: "name", title: L("Ricompensa", "Reward"), sort: byText((v) => v.name), render: (v) => name(v.stack > 1 ? `${v.name} ×${v.stack}` : v.name) },
    { key: "favor", title: L("Favore", "Favor"), num: true, width: 80, sort: byNum((v) => v.favor), render: (v) => Fmt.int(v.favor) },
    { key: "sale", title: L("Si vende per (netto)", "Sells for (net)"), num: true, sort: byNum((v) => v.sale_value), render: (v) => <Coins copper={v.sale_value} /> },
    {
      key: "gpf",
      title: L("Oro per Favore", "Gold per Favor"),
      num: true,
      sort: byNum((v) => v.gold_per_favor),
      render: (v) => (
        <span class="gold">
          <Coins copper={v.gold_per_favor} />
        </span>
      ),
    },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 84, sort: byNum((v) => v.sold_per_day), render: (v) => Fmt.sales(v.sold_per_day) },
    { key: "from", title: L("Da", "From"), sort: byText((v) => v.merchant), render: (v) => <span class="muted tr-name">{v.merchant}</span> },
  ];
}

/** A tab's content in a card. */
function Sheet(p: { children: ComponentChildren }) {
  return (
    <div class="card tr-sheet">
      <div class="tr-sheet-body">{p.children}</div>
    </div>
  );
}

/** The first tab with rows, in the tabs' order (the sure profit first): the page never opens on an empty list when another has some. */
function firstWithRows(d: TradingView | undefined): Tab {
  if (!d) return "vendor";
  if (d.vendor_flips.length > 0) return "vendor";
  if (d.flips.length > 0) return "flips";
  if (d.spots.length > 0) return "spots";
  if (d.merchant_resales.length > 0) return "resale";
  if (d.disenchant_deals.length > 0) return "disenchant";
  if (d.favor_values.length > 0) return "favor";
  return "vendor";
}

export function TradingPage() {
  // The simple level of detail: no range bars, no line of evidence.
  const simple = store.simple();
  // Until a tab is chosen, the first one with rows.
  const [chosen, setTab] = useKept<Tab | null>("tab", null);
  const [budget, setBudget] = useKept<number | null>("budget", null);
  const loaded = useLoad(() => engine.trading(market(), budget), [budget]);
  const data = loaded.data;
  const tab: Tab = chosen ?? firstWithRows(data);

  let content: ComponentChildren;
  switch (tab) {
    case "flips":
      content = (
        <Sheet>
          {data && data.flips.length > 0 ? (
            <Table rows={data.flips} columns={flipColumns(rangeScale(data.flips.map((f) => f.outcome)), simple)} rowKey={(r) => data.flips.indexOf(r)} />
          ) : (
            <NoRows of={loaded} prices sheet>
              <EmptyState art="moon"
                icon={Tag}
                title={L("Nessuna occasione all'asta adesso", "No bargain at auction right now")}
                message={L(
                  "Oggi nulla che si vende spesso è abbastanza sotto il suo prezzo normale. Le occasioni cambiano a ogni aggiornamento dei prezzi: riguarda più tardi.",
                  "Nothing that sells often is far enough below its usual price today. Bargains change with every price update: look again later.",
                )}
              />
            </NoRows>
          )}
        </Sheet>
      );
      break;
    case "spots":
      content = (
        <Sheet>
          {data && data.spots.length > 0 ? (
            <Table rows={data.spots} columns={spotColumns()} rowKey={(r) => r.item_id} />
          ) : (
            <NoRows of={loaded} prices sheet>
              <EmptyState art="moon"
                icon={History}
                title={L("Nessuna lista per questa casa d'aste ancora", "No list for this auction house yet")}
                message={L(
                  "La lista arriva una volta al giorno con l'aggiornamento dei prezzi, e serve sapere le vendite al giorno: riguarda dopo il prossimo.",
                  "The list comes once a day with the price update, and it takes the daily sales: look again after the next one.",
                )}
              />
            </NoRows>
          )}
        </Sheet>
      );
      break;
    case "resale":
      content = (
        <Sheet>
          {data && data.merchant_resales.length > 0 ? (
            <Table rows={data.merchant_resales} columns={resaleColumns()} rowKey={(r) => data.merchant_resales.indexOf(r)} />
          ) : (
            <NoRows of={loaded} prices sheet>
              {data?.merchants_seen === 0 ? (
                <EmptyState art="satchel"
                  icon={StoreIcon}
                  title={L("Nessun mercante da rivendere finora", "No merchant to resell from yet")}
                  message={L(
                    "Apri un mercante in gioco (l'addon ne legge la merce) o aspetta il catalogo del mondo, che arriva con l'aggiornamento dei prezzi: nessuno dei suoi mercanti vende ora qualcosa che all'asta renda di più.",
                    "Open a merchant in game (the addon reads what it sells) or wait for the world catalogue, which comes with the price refresh: none of its merchants sells anything that nets more at auction now.",
                  )}
                />
              ) : (
                <EmptyState art="satchel"
                  icon={StoreIcon}
                  title={L("Niente da rivendere dai mercanti adesso", "Nothing from a merchant to resell right now")}
                  message={L(
                    "Né i mercanti visti né quelli del catalogo del mondo vendono qualcosa che all'asta renda di più, tolti taglio e depositi, tra le merci di cui si conoscono le vendite al giorno. Riguarda dopo il prossimo aggiornamento dei prezzi.",
                    "Neither the merchants seen nor those of the world catalogue sell anything that nets more at auction after the cut and deposits, among the goods whose daily sales are known. Look again after the next price update.",
                  )}
                />
              )}
            </NoRows>
          )}
        </Sheet>
      );
      break;
    case "disenchant":
      content = (
        <Sheet>
          {data && data.disenchant_deals.length > 0 ? (
            <Table rows={data.disenchant_deals} columns={disenchantColumns(data.enchanting)} rowKey={(r) => data.disenchant_deals.indexOf(r)} />
          ) : (
            <NoRows of={loaded} prices sheet>
              <EmptyState art="moon"
                icon={Sparkles}
                title={L("Niente da disincantare adesso", "Nothing to disenchant right now")}
                message={L(
                  "Nessun pezzo all'asta costa abbastanza meno di quanto dà disincantarlo, in media. Servono prezzi di polveri, essenze e frammenti di meno di due giorni, e le loro vendite al giorno.",
                  "No piece on sale costs far enough below what disenchanting it gives, on average. It takes prices of the dust, essences and shards under two days old, and their daily sales.",
                )}
              />
            </NoRows>
          )}
        </Sheet>
      );
      break;
    case "vendor":
      content = (
        <Sheet>
          {data && data.vendor_flips.length > 0 ? (
            <Table rows={data.vendor_flips} columns={vendorColumns()} rowKey={(r) => data.vendor_flips.indexOf(r)} />
          ) : (
            <NoRows of={loaded} prices sheet>
              <EmptyState art="scale"
                icon={ShoppingCart}
                title={L("Nessuna asta sotto il prezzo del mercante adesso", "No auction below a merchant's price right now")}
                message={L(
                  "Capita di rado: compare quando qualcuno mette all'asta un oggetto a meno di quanto lo paga un mercante. Guarda la scheda All'asta, o riguarda dopo il prossimo aggiornamento dei prezzi.",
                  "It is rare: it shows when someone lists an item for less than a merchant pays. Look at the At auction tab, or again after the next price update.",
                )}
              />
            </NoRows>
          )}
        </Sheet>
      );
      break;
    default:
      content = (
        <Sheet>
          {data && data.favor_values.length > 0 ? (
            <Table rows={data.favor_values} columns={favorColumns()} rowKey={(r) => data.favor_values.indexOf(r)} />
          ) : (
            <NoRows of={loaded} prices sheet>
              <EmptyState art="lens" icon={Badge} title={L("Valore del Favore sconosciuto", "Favor value unknown")} message={L("Apri in gioco il quartiermastro, con l'addon attivo.", "Open the quartermaster in game, with the addon enabled.")} />
            </NoRows>
          )}
        </Sheet>
      );
  }

  return (
    <div class={`page fill tr-page ${simple ? "tr-simple" : ""}`}>
      <Tabs<Tab>
        class="tr-bar"
        value={tab}
        onChange={setTab}
        tabs={[
          { value: "vendor", label: L("Al mercante", "To a vendor"), title: explain("vendor") },
          { value: "flips", label: L("All'asta", "At auction"), title: explain("flips") },
          { value: "spots", label: L("Affari ricorrenti", "Recurring bargains"), title: explain("spots") },
          { value: "resale", label: L("Dal mercante all'asta", "Merchant to auction"), title: explain("resale") },
          { value: "disenchant", label: L("Da disincantare", "To disenchant"), title: explain("disenchant") },
          { value: "favor", label: L("Favore", "Favor"), title: explain("favor") },
        ]}
        help={[explain(tab), ...note(tab)]}
        trailing={
          <>
            <label class="row tr-budget">
              <span class="muted">{L("Budget", "Budget")}</span>
              <BudgetField value={budget} placeholder={L("tutto l'oro", "all gold")} label={L("Budget", "Budget")} onBudget={setBudget} />
            </label>
            {loaded.loading && data && <Spinner />}
          </>
        }
      />
      {tab === "disenchant" && data && data.disenchant_deals.length > 0 && data.enchanting === null && (
        <div class="row caution small tr-warning">
          <TriangleExclamationPoint size={14} style={{ flex: "none" }} />
          <span>
            {L(
              "Nessun tuo personaggio di questa casa d'aste ha Incantamento: ogni riga dice il livello che serve per disincantarla.",
              "None of your characters at this auction house has Enchanting: each row says the skill it takes to disenchant it.",
            )}
          </span>
        </div>
      )}
      {data && !data.history_backed && (
        <div class="row caution small tr-warning">
          <TriangleExclamationPoint size={14} style={{ flex: "none" }} />
          <span>
            {L(
              "Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile. Lascia l'app aggiornare per qualche giorno.",
              "Little local history yet: the reference is the current median, less reliable. Let the app refresh for a few days.",
            )}
          </span>
        </div>
      )}
      {tab === "flips" && data?.proof && (
        // How the bargains of this rule turned out, in both levels of detail.
        <div class="row small tr-warning tr-proof">
          <BadgeCheck size={14} class="profit" style={{ flex: "none" }} />
          <span>
            {data.proof} <a {...link(() => void act(() => call("app.open_url", { url: SCORECARD })))}>{L("Come li contiamo", "How we count them")}</a>
          </span>
        </div>
      )}
      {data?.still && ((tab === "flips" && data.flips.length > 0) || (tab === "vendor" && data.vendor_flips.length > 0) || (tab === "disenchant" && data.disenchant_deals.length > 0)) && (
        // Bargains go: how many are still there at the age of these prices.
        <div class="row muted small tr-warning">
          <Clock size={14} style={{ flex: "none" }} />
          <span>
            {data.still} {L("In gioco «Cerca gli affari», alla casa d'aste, li controlla in un clic.", "In game «Find bargains», at the auction house, checks them in one click.")}
          </span>
        </div>
      )}
      {data?.history_origin && !simple && (
        // Where the usual prices come from, as the pages show their evidence: one small line.
        <div class="row muted small tr-warning" title={data.history_origin}>
          <History size={14} style={{ flex: "none" }} />
          <span class="tr-name">{data.history_origin}</span>
        </div>
      )}
      {content}
      <button class="btn link tr-cross" onClick={() => store.go("markets")}>
        {L("Scambi tra le case → Tra mercati", "Trades between houses → Cross-market")}
      </button>
    </div>
  );
}
