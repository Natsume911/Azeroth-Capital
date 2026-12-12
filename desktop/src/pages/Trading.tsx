// Bargains: auctions to resell to a vendor or at auction, and what a
// Merchant's Favor point is worth; trades between houses have their own page
// (Cross-market), linked from the tabs row. As the Mac app's TradingView.swift.

import { useRef, useState } from "preact/hooks";
import type { ComponentChildren } from "preact";
import { Badge, ShoppingCart, Tag, TriangleExclamationPoint } from "lucide-preact";
import { L } from "../i18n";
import * as Fmt from "../format";
import { market, store, useLoad } from "../store";
import { engine, type FavorValueInfo, type Flip, type TradingView, type VendorFlipInfo } from "../generated/engine";
import { Coins, EmptyState, Money, MoneyField, OutcomeFigure, Table, Tabs, rangeScale, type Column, type RangeScale } from "../components/ui";
import "./Trading.css";

type Tab = "vendor" | "flips" | "favor";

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

/** The bargains to resell at auction; the profit's bars share `scale`, the table's. */
function flipColumns(scale: RangeScale | null): Column<Flip>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), render: (f) => name(f.name) },
    { key: "buy", title: L("Prezzo l'uno", "Price each"), num: true, render: (f) => <Coins copper={f.buy_unit} />, help: L("Quanto paghi un'unità all'asta oggi.", "What one unit costs at auction today.") },
    {
      key: "qty",
      title: L("Quantità", "Qty"),
      num: true,
      width: 80,
      render: (f) => (
        <span
          title={
            f.quantity_estimated
              ? L(
                  `Dal riepilogo dei prezzi è certa solo l'asta al prezzo minimo: in gioco il prezzo massimo ne compra fino a ${f.max_quantity}.`,
                  `The price summary vouches only for the listing at the lowest price: in game the price ceiling buys up to ${f.max_quantity}.`,
                )
              : L("Unità contate sulle inserzioni sotto il prezzo massimo.", "Units counted on the listings under the price ceiling.")
          }
        >
          {f.quantity_estimated ? `≥ ${Fmt.int(f.quantity)}` : Fmt.int(f.quantity)}
        </span>
      ),
    },
    { key: "usual", title: L("Prezzo normale", "Usual price"), num: true, render: (f) => <Coins copper={f.reference_price} /> },
    { key: "discount", title: L("Sconto", "Discount"), num: true, width: 84, render: (f) => Fmt.ratio(f.discount) },
    { key: "sell", title: L("Rivendi a (l'uno)", "Resell at (each)"), num: true, render: (f) => <Coins copper={f.sell_unit} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, render: (f) => <OutcomeFigure o={f.outcome} fallback={f.total_profit} loss scale={scale} /> },
    { key: "roi", title: L("Resa", "Return"), num: true, width: 74, render: (f) => Fmt.ratio(f.roi) },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 84, render: (f) => Fmt.number(f.sold_per_day) },
  ];
}

function vendorColumns(): Column<VendorFlipInfo>[] {
  return [
    { key: "name", title: L("Oggetto", "Item"), render: (f) => name(f.name) },
    { key: "vendor", title: L("Il mercante paga", "Vendor pays"), num: true, render: (f) => <Coins copper={f.vendor_sell} /> },
    { key: "max", title: L("Prezzo massimo", "Price ceiling"), num: true, render: (f) => <Coins copper={f.max_unit} />, help: Fmt.GLOSSARY.prezzo_massimo() },
    { key: "qty", title: L("Quantità", "Qty"), num: true, width: 80, render: (f) => Fmt.int(f.quantity) },
    { key: "cost", title: L("Spendi", "You spend"), num: true, render: (f) => <Coins copper={f.cost} /> },
    { key: "profit", title: L("Profitto", "Profit"), num: true, render: (f) => <Money copper={f.profit} signed /> },
  ];
}

function favorColumns(): Column<FavorValueInfo>[] {
  return [
    { key: "name", title: L("Ricompensa", "Reward"), render: (v) => name(v.stack > 1 ? `${v.name} ×${v.stack}` : v.name) },
    { key: "favor", title: L("Favore", "Favor"), num: true, width: 80, render: (v) => Fmt.int(v.favor) },
    { key: "sale", title: L("Si vende per (netto)", "Sells for (net)"), num: true, render: (v) => <Coins copper={v.sale_value} /> },
    {
      key: "gpf",
      title: L("Oro per Favore", "Gold per Favor"),
      num: true,
      render: (v) => (
        <span class="gold">
          <Coins copper={v.gold_per_favor} />
        </span>
      ),
    },
    { key: "sold", title: L("Venduti/gg", "Sold/day"), num: true, width: 84, render: (v) => Fmt.number(v.sold_per_day) },
    { key: "from", title: L("Da", "From"), render: (v) => <span class="muted tr-name">{v.merchant}</span> },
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
  if (d.favor_values.length > 0) return "favor";
  return "vendor";
}

export function TradingPage() {
  // Until a tab is chosen, the first one with rows.
  const [chosen, setTab] = useState<Tab | null>(null);
  const budget = useRef<number | null>(null);
  const [applied, setApplied] = useState<number | null>(null);
  const loaded = useLoad(() => engine.trading(market(), applied), [applied]);
  const data = loaded.data;
  const tab: Tab = chosen ?? firstWithRows(data);

  const compute = () => {
    if (budget.current === applied) loaded.reload();
    else setApplied(budget.current);
  };

  let content: ComponentChildren;
  switch (tab) {
    case "flips":
      content = (
        <Sheet>
          {data && data.flips.length > 0 ? (
            <Table rows={data.flips} columns={flipColumns(rangeScale(data.flips.map((f) => f.outcome)))} rowKey={(r) => data.flips.indexOf(r)} />
          ) : (
            <EmptyState
              icon={Tag}
              title={L("Nessuna occasione all'asta adesso", "No bargain at auction right now")}
              message={L(
                "Oggi nulla che si vende spesso è abbastanza sotto il suo prezzo normale. Le occasioni cambiano a ogni aggiornamento dei prezzi: riguarda più tardi.",
                "Nothing that sells often is far enough below its usual price today. Bargains change with every price update: look again later.",
              )}
            />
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
            <EmptyState
              icon={ShoppingCart}
              title={L("Nessuna asta sotto il prezzo del mercante adesso", "No auction below a merchant's price right now")}
              message={L(
                "Capita di rado: compare quando qualcuno mette all'asta un oggetto a meno di quanto lo paga un mercante. Guarda la scheda All'asta, o riguarda dopo il prossimo aggiornamento dei prezzi.",
                "It is rare: it shows when someone lists an item for less than a merchant pays. Look at the At auction tab, or again after the next price update.",
              )}
            />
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
            <EmptyState icon={Badge} title={L("Valore del Favore sconosciuto", "Favor value unknown")} message={L("Apri in gioco il quartiermastro, con l'addon attivo.", "Open the quartermaster in game, with the addon enabled.")} />
          )}
        </Sheet>
      );
  }

  return (
    <div class="page fill tr-page">
      <Tabs<Tab>
        class="tr-bar"
        value={tab}
        onChange={setTab}
        tabs={[
          { value: "vendor", label: L("Al mercante", "To a vendor"), title: explain("vendor") },
          { value: "flips", label: L("All'asta", "At auction"), title: explain("flips") },
          { value: "favor", label: L("Favore", "Favor"), title: explain("favor") },
        ]}
        help={[explain(tab), ...note(tab)]}
        trailing={
          <>
            <label class="row tr-budget">
              <span class="muted">{L("Budget", "Budget")}</span>
              <MoneyField value={null} placeholder={L("tutto l'oro", "all gold")} label={L("Budget", "Budget")} onChange={(v) => (budget.current = v)} onEnter={compute} />
            </label>
            <button class="btn primary" onClick={compute}>
              {L("Calcola", "Compute")}
            </button>
            <button class="btn link tr-cross" onClick={() => store.go("markets")}>
              {L("Scambi tra le case → Tra mercati", "Trades between houses → Cross-market")}
            </button>
          </>
        }
      />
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
      {content}
    </div>
  );
}
